//! Native Wayland Night Light (color temperature gamma ramps) via `zwlr_gamma_control_manager_v1`.

use super::{connect_wayland, create_shm_file};
use rustix::event::{poll, PollFd, PollFlags};
use rustix::pipe::{pipe_with, PipeFlags};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::io::{Read, Seek, Write};
use std::os::fd::{AsFd, OwnedFd};
use std::sync::{mpsc, Arc, Mutex};
use std::thread::JoinHandle;
use std::time::Duration;
use wayland_client::protocol::{wl_output, wl_registry};
use wayland_client::{delegate_noop, Connection, Dispatch, Proxy, QueueHandle};
use wayland_protocols_wlr::gamma_control::v1::client::{
    zwlr_gamma_control_manager_v1, zwlr_gamma_control_v1,
};

pub const MIN_TEMP_K: u32 = 2500;
pub const MAX_TEMP_K: u32 = 6500;
pub const DEFAULT_TEMP_K: u32 = 4000;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct NightLightStatus {
    pub enabled: bool,
    pub temperature: u32,
    pub supported: bool,
    pub active_outputs: usize,
}

/// Computes normalized RGB channel multipliers `(r, g, b)` in `[0.0, 1.0]` for a color temperature
/// in Kelvin using Tanner Helland's blackbody approximation. Returns exact `(1.0, 1.0, 1.0)` at 6500K.
pub fn kelvin_to_rgb_multipliers(kelvin: u32) -> (f64, f64, f64) {
    let k = kelvin.clamp(1000, 10000);
    if k == 6500 {
        return (1.0, 1.0, 1.0);
    }
    let temp = (k as f64) / 100.0;

    let r = if temp <= 66.0 {
        255.0
    } else {
        329.698727446 * (temp - 60.0).powf(-0.1332047592)
    };

    let g = if temp <= 66.0 {
        99.4708025861 * temp.ln() - 161.1195681661
    } else {
        288.1221695283 * (temp - 60.0).powf(-0.0755148492)
    };

    let b = if temp >= 66.0 {
        255.0
    } else if temp <= 19.0 {
        0.0
    } else {
        138.5177312231 * (temp - 10.0).ln() - 305.0447927307
    };

    let norm = |v: f64| (v.clamp(0.0, 255.0) / 255.0).clamp(0.0, 1.0);
    (norm(r), norm(g), norm(b))
}

/// Builds raw native-endian gamma ramp bytes: `R[0..n], G[0..n], B[0..n]` of `u16` values.
/// Total size is `3 * gamma_size * 2` bytes (`gamma_size * 6`).
pub fn build_gamma_ramp_bytes(gamma_size: u32, kelvin: u32) -> Vec<u8> {
    let n = gamma_size as usize;
    let (mr, mg, mb) = kelvin_to_rgb_multipliers(kelvin);
    let mut out = Vec::with_capacity(n.saturating_mul(6));
    if n == 0 {
        return out;
    }
    let denom = if n > 1 { (n - 1) as f64 } else { 1.0 };
    for mult in [mr, mg, mb] {
        for i in 0..n {
            let linear = (i as f64) / denom;
            let val = (linear * mult * 65535.0).round().clamp(0.0, 65535.0) as u16;
            out.extend_from_slice(&val.to_ne_bytes());
        }
    }
    out
}

enum WorkerCmd {
    SetTemperature(u32, mpsc::Sender<Result<usize, String>>),
    Disable,
}

struct WorkerHandle {
    tx: mpsc::Sender<WorkerCmd>,
    wake_tx: OwnedFd,
    join: JoinHandle<()>,
}

impl WorkerHandle {
    fn poke(&self) {
        let f = self.wake_tx.as_fd();
        let _ = rustix::io::write(f, &[1u8]);
    }
}

struct Inner {
    enabled: bool,
    temperature: u32,
    active_outputs: usize,
    worker: Option<WorkerHandle>,
}

pub struct NightLightController {
    inner: Mutex<Inner>,
}

impl Default for NightLightController {
    fn default() -> Self {
        Self::new()
    }
}

impl NightLightController {
    pub fn new() -> Self {
        Self {
            inner: Mutex::new(Inner {
                enabled: false,
                temperature: DEFAULT_TEMP_K,
                active_outputs: 0,
                worker: None,
            }),
        }
    }

    pub fn is_supported() -> bool {
        super::probe_wayland_capabilities().gamma_control
    }

    pub fn status(&self) -> NightLightStatus {
        let g = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        let supported = Self::is_supported();
        NightLightStatus {
            enabled: g.enabled && g.worker.is_some(),
            temperature: g.temperature,
            supported,
            active_outputs: if g.enabled { g.active_outputs } else { 0 },
        }
    }

    pub fn set_state(
        &self,
        enabled: Option<bool>,
        temperature: Option<u32>,
        toggle: bool,
    ) -> Result<NightLightStatus, String> {
        let (target_enabled, target_temp, old_worker) = {
            let mut g = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            if let Some(t) = temperature {
                g.temperature = t.clamp(MIN_TEMP_K, MAX_TEMP_K);
            }
            let want = if toggle {
                !g.enabled
            } else {
                enabled.unwrap_or(g.enabled)
            };
            if !want {
                g.enabled = false;
                g.active_outputs = 0;
                (false, g.temperature, g.worker.take())
            } else {
                (true, g.temperature, None)
            }
        };

        if let Some(w) = old_worker {
            let _ = w.tx.send(WorkerCmd::Disable);
            w.poke();
            let _ = w.join.join();
        }

        if !target_enabled {
            return Ok(NightLightStatus {
                enabled: false,
                temperature: target_temp,
                supported: Self::is_supported(),
                active_outputs: 0,
            });
        }

        // Reuse existing worker if alive, otherwise spawn a new dedicated Wayland thread.
        let mut need_spawn = false;
        let existing_tx = {
            let mut g = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            if let Some(ref w) = g.worker {
                if w.join.is_finished() {
                    g.worker = None;
                    need_spawn = true;
                    None
                } else {
                    Some((w.tx.clone(), w.wake_tx.try_clone().ok()))
                }
            } else {
                need_spawn = true;
                None
            }
        };

        if !need_spawn {
            if let Some((tx, wake_opt)) = existing_tx {
                let (rep_tx, rep_rx) = mpsc::channel();
                if tx
                    .send(WorkerCmd::SetTemperature(target_temp, rep_tx))
                    .is_ok()
                {
                    if let Some(wake) = wake_opt {
                        let _ = rustix::io::write(wake.as_fd(), &[1u8]);
                    }
                    match rep_rx.recv_timeout(Duration::from_secs(2)) {
                        Ok(Ok(count)) => {
                            let mut g = self.inner.lock().unwrap_or_else(|e| e.into_inner());
                            g.enabled = true;
                            g.active_outputs = count;
                            return Ok(NightLightStatus {
                                enabled: true,
                                temperature: target_temp,
                                supported: true,
                                active_outputs: count,
                            });
                        }
                        Ok(Err(e)) => {
                            self.disable_internal();
                            return Err(e);
                        }
                        Err(_) => {
                            return Err("Timed out waiting for gamma control update.".to_string());
                        }
                    }
                }
            }
        }

        // Spawn fresh worker thread and wait up to 2s for initial ramp application.
        let (cmd_tx, cmd_rx) = mpsc::channel::<WorkerCmd>();
        let (wake_rx, wake_tx) = pipe_with(PipeFlags::CLOEXEC | PipeFlags::NONBLOCK)
            .map_err(|e| format!("Failed creating gamma wakeup pipe: {e}"))?;
        let (init_tx, init_rx) = mpsc::channel::<Result<usize, String>>();
        let shared_outputs = Arc::new(Mutex::new(0usize));
        let shared_out_thread = Arc::clone(&shared_outputs);

        let join = std::thread::Builder::new()
            .name("nova-night-light".to_string())
            .spawn(move || {
                run_gamma_worker(target_temp, cmd_rx, wake_rx, init_tx, shared_out_thread);
            })
            .map_err(|e| format!("Failed spawning night light worker: {e}"))?;

        let init_res = init_rx
            .recv_timeout(Duration::from_secs(2))
            .map_err(|_| "Timed out initializing Wayland gamma control.".to_string())?;

        match init_res {
            Ok(count) => {
                let mut g = self.inner.lock().unwrap_or_else(|e| e.into_inner());
                g.enabled = true;
                g.temperature = target_temp;
                g.active_outputs = count;
                g.worker = Some(WorkerHandle {
                    tx: cmd_tx,
                    wake_tx,
                    join,
                });
                Ok(NightLightStatus {
                    enabled: true,
                    temperature: target_temp,
                    supported: true,
                    active_outputs: count,
                })
            }
            Err(err) => {
                let _ = cmd_tx.send(WorkerCmd::Disable);
                let _ = rustix::io::write(wake_tx.as_fd(), &[1u8]);
                let _ = join.join();
                let mut g = self.inner.lock().unwrap_or_else(|e| e.into_inner());
                g.enabled = false;
                g.active_outputs = 0;
                g.worker = None;
                Err(err)
            }
        }
    }

    fn disable_internal(&self) {
        let old = {
            let mut g = self.inner.lock().unwrap_or_else(|e| e.into_inner());
            g.enabled = false;
            g.active_outputs = 0;
            g.worker.take()
        };
        if let Some(w) = old {
            let _ = w.tx.send(WorkerCmd::Disable);
            w.poke();
            let _ = w.join.join();
        }
    }

    pub fn shutdown(&self) {
        self.disable_internal();
    }
}

impl Drop for NightLightController {
    fn drop(&mut self) {
        self.shutdown();
    }
}

struct OutputGammaEntry {
    output: wl_output::WlOutput,
    control: Option<zwlr_gamma_control_v1::ZwlrGammaControlV1>,
    gamma_size: Option<u32>,
    failed: bool,
}

struct GammaState {
    manager: Option<zwlr_gamma_control_manager_v1::ZwlrGammaControlManagerV1>,
    outputs: HashMap<u32, OutputGammaEntry>,
    control_to_output: HashMap<wayland_client::backend::ObjectId, u32>,
    temperature: u32,
}

fn write_gamma_shm_file(gamma_size: u32, temperature: u32) -> Result<std::fs::File, String> {
    let bytes = build_gamma_ramp_bytes(gamma_size, temperature);
    let mut file = create_shm_file("nova-gamma", bytes.len())?;
    file.write_all(&bytes)
        .map_err(|e| format!("Failed writing gamma ramp: {e}"))?;
    file.flush()
        .map_err(|e| format!("Failed flushing gamma ramp: {e}"))?;
    // Rewind to offset 0 because compositors like Hyprland read(fd) from the current cursor.
    file.rewind()
        .map_err(|e| format!("Failed rewinding gamma ramp fd: {e}"))?;
    Ok(file)
}

impl GammaState {
    fn new(temperature: u32) -> Self {
        Self {
            manager: None,
            outputs: HashMap::new(),
            control_to_output: HashMap::new(),
            temperature,
        }
    }

    fn ensure_controls(&mut self, qh: &QueueHandle<Self>) {
        let Some(mgr) = self.manager.clone() else {
            return;
        };
        for (&name, entry) in &mut self.outputs {
            if entry.control.is_none() && !entry.failed {
                let ctrl = mgr.get_gamma_control(&entry.output, qh, ());
                self.control_to_output.insert(ctrl.id(), name);
                entry.control = Some(ctrl);
            }
        }
    }

    fn apply_ramp_to_entry(entry: &OutputGammaEntry, temperature: u32) -> bool {
        if entry.failed {
            return false;
        }
        let (Some(ctrl), Some(size)) = (entry.control.as_ref(), entry.gamma_size) else {
            return false;
        };
        if size == 0 {
            return false;
        }
        let Ok(file) = write_gamma_shm_file(size, temperature) else {
            return false;
        };
        ctrl.set_gamma(file.as_fd());
        true
    }

    fn apply_all(&mut self, temperature: u32) -> usize {
        self.temperature = temperature;
        let mut active = 0usize;
        for entry in self.outputs.values() {
            if Self::apply_ramp_to_entry(entry, temperature) {
                active += 1;
            }
        }
        active
    }

    fn active_count(&self) -> usize {
        self.outputs
            .values()
            .filter(|e| !e.failed && e.control.is_some() && e.gamma_size.unwrap_or(0) > 0)
            .count()
    }

    fn destroy_all(&mut self) {
        for (_, entry) in self.outputs.drain() {
            if let Some(ctrl) = entry.control {
                ctrl.destroy();
            }
            entry.output.release();
        }
        self.control_to_output.clear();
        if let Some(mgr) = self.manager.take() {
            mgr.destroy();
        }
    }
}

delegate_noop!(GammaState: ignore wl_output::WlOutput);
delegate_noop!(GammaState: ignore zwlr_gamma_control_manager_v1::ZwlrGammaControlManagerV1);

impl Dispatch<wl_registry::WlRegistry, ()> for GammaState {
    fn event(
        state: &mut Self,
        registry: &wl_registry::WlRegistry,
        event: wl_registry::Event,
        _data: &(),
        _conn: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        match event {
            wl_registry::Event::Global {
                name,
                interface,
                version,
            } => {
                if interface == "zwlr_gamma_control_manager_v1" && state.manager.is_none() {
                    let mgr: zwlr_gamma_control_manager_v1::ZwlrGammaControlManagerV1 =
                        registry.bind(name, version.min(1), qh, ());
                    state.manager = Some(mgr);
                    state.ensure_controls(qh);
                } else if interface == "wl_output" {
                    let out: wl_output::WlOutput = registry.bind(name, version.min(4), qh, ());
                    state.outputs.insert(
                        name,
                        OutputGammaEntry {
                            output: out,
                            control: None,
                            gamma_size: None,
                            failed: false,
                        },
                    );
                    state.ensure_controls(qh);
                }
            }
            wl_registry::Event::GlobalRemove { name } => {
                if let Some(entry) = state.outputs.remove(&name) {
                    if let Some(ctrl) = entry.control {
                        state.control_to_output.remove(&ctrl.id());
                        ctrl.destroy();
                    }
                    entry.output.release();
                }
            }
            _ => {}
        }
    }
}

impl Dispatch<zwlr_gamma_control_v1::ZwlrGammaControlV1, ()> for GammaState {
    fn event(
        state: &mut Self,
        ctrl: &zwlr_gamma_control_v1::ZwlrGammaControlV1,
        event: zwlr_gamma_control_v1::Event,
        _data: &(),
        _conn: &Connection,
        _qh: &QueueHandle<Self>,
    ) {
        let Some(&out_name) = state.control_to_output.get(&ctrl.id()) else {
            return;
        };
        match event {
            zwlr_gamma_control_v1::Event::GammaSize { size } => {
                if let Some(entry) = state.outputs.get_mut(&out_name) {
                    if size == 0 {
                        entry.failed = true;
                    } else {
                        entry.gamma_size = Some(size);
                        let _ = GammaState::apply_ramp_to_entry(entry, state.temperature);
                    }
                }
            }
            zwlr_gamma_control_v1::Event::Failed => {
                state.control_to_output.remove(&ctrl.id());
                if let Some(entry) = state.outputs.get_mut(&out_name) {
                    entry.failed = true;
                    if let Some(c) = entry.control.take() {
                        c.destroy();
                    }
                }
            }
            _ => {}
        }
    }
}

fn drain_pipe(fd: &OwnedFd) {
    let mut f = std::fs::File::from(match fd.try_clone() {
        Ok(c) => c,
        Err(_) => return,
    });
    let mut buf = [0u8; 64];
    loop {
        match f.read(&mut buf) {
            Ok(0) | Err(_) => break,
            Ok(_) => {}
        }
    }
}

fn run_gamma_worker(
    initial_temp: u32,
    cmd_rx: mpsc::Receiver<WorkerCmd>,
    wake_rx: OwnedFd,
    init_tx: mpsc::Sender<Result<usize, String>>,
    shared_outputs: Arc<Mutex<usize>>,
) {
    let conn = match connect_wayland() {
        Ok(c) => c,
        Err(e) => {
            let _ = init_tx.send(Err(e));
            return;
        }
    };

    let mut queue = conn.new_event_queue::<GammaState>();
    let qh = queue.handle();
    let display = conn.display();
    let _registry = display.get_registry(&qh, ());

    let mut state = GammaState::new(initial_temp);

    // Roundtrip 1: discover manager and outputs, bind gamma controls.
    if let Err(e) = queue.roundtrip(&mut state) {
        let _ = init_tx.send(Err(format!("Wayland registry roundtrip failed: {e}")));
        return;
    }

    if state.manager.is_none() {
        state.destroy_all();
        let _ = conn.flush();
        let _ = init_tx.send(Err(
            "Compositor does not advertise zwlr_gamma_control_manager_v1.".to_string(),
        ));
        return;
    }

    state.ensure_controls(&qh);

    // Roundtrip 2: receive gamma_size (or failed) events and apply initial ramps.
    if let Err(e) = queue.roundtrip(&mut state) {
        state.destroy_all();
        let _ = conn.flush();
        let _ = init_tx.send(Err(format!("Wayland gamma init roundtrip failed: {e}")));
        return;
    }

    // Roundtrip 3: confirm compositor accepted set_gamma without protocol errors or Failed.
    if let Err(e) = queue.roundtrip(&mut state) {
        state.destroy_all();
        let _ = conn.flush();
        let _ = init_tx.send(Err(format!("Wayland set_gamma roundtrip failed: {e}")));
        return;
    }

    let _ = conn.flush();
    let initial_active = state.active_count();
    *shared_outputs.lock().unwrap_or_else(|e| e.into_inner()) = initial_active;

    if initial_active == 0 {
        state.destroy_all();
        let _ = conn.flush();
        let _ = init_tx.send(Err(
            "No outputs accepted gamma control (another client may hold exclusive gamma access)."
                .to_string(),
        ));
        return;
    }

    let _ = init_tx.send(Ok(initial_active));

    // Event loop: 0% CPU while idle, wakes immediately on compositor events or commands.
    let mut running = true;
    while running {
        let _ = queue.dispatch_pending(&mut state);
        let _ = conn.flush();

        while let Ok(cmd) = cmd_rx.try_recv() {
            match cmd {
                WorkerCmd::SetTemperature(temp, reply) => {
                    state.ensure_controls(&qh);
                    let _ = state.apply_all(temp);
                    let res = match queue.roundtrip(&mut state) {
                        Ok(_) => {
                            let active = state.active_count();
                            *shared_outputs.lock().unwrap_or_else(|e| e.into_inner()) = active;
                            if active > 0 {
                                Ok(active)
                            } else {
                                Err("No outputs accepted gamma ramp update.".to_string())
                            }
                        }
                        Err(e) => Err(format!("Wayland set_gamma roundtrip failed: {e}")),
                    };
                    let _ = conn.flush();
                    let _ = reply.send(res);
                }
                WorkerCmd::Disable => {
                    running = false;
                    break;
                }
            }
        }
        if !running {
            break;
        }

        let Some(guard) = queue.prepare_read() else {
            continue;
        };

        let wl_fd = guard.connection_fd();
        let mut fds = [
            PollFd::new(&wl_fd, PollFlags::IN),
            PollFd::new(&wake_rx, PollFlags::IN),
        ];

        let poll_res = poll(&mut fds, None);
        if poll_res.is_err() {
            drop(guard);
            continue;
        }

        let wl_ready = fds[0].revents().intersects(PollFlags::IN);
        let wl_err = fds[0]
            .revents()
            .intersects(PollFlags::ERR | PollFlags::HUP | PollFlags::NVAL);
        let wake_ready = fds[1].revents().intersects(PollFlags::IN);

        if wl_ready {
            if guard.read().is_err() {
                break;
            }
            if queue.dispatch_pending(&mut state).is_err() {
                break;
            }
        } else {
            drop(guard);
            if wl_err {
                break;
            }
        }

        if wake_ready {
            drain_pipe(&wake_rx);
        }
    }

    state.destroy_all();
    let _ = queue.roundtrip(&mut state);
    let _ = conn.flush();
    *shared_outputs.lock().unwrap_or_else(|e| e.into_inner()) = 0;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn kelvin_curve_is_identity_at_6500_and_warmer_below() {
        assert_eq!(kelvin_to_rgb_multipliers(6500), (1.0, 1.0, 1.0));
        let (r25, g25, b25) = kelvin_to_rgb_multipliers(2500);
        let (r40, g40, b40) = kelvin_to_rgb_multipliers(4000);
        let (r60, g60, b60) = kelvin_to_rgb_multipliers(6000);

        assert_eq!(r25, 1.0);
        assert_eq!(r40, 1.0);
        assert_eq!(r60, 1.0);
        assert!(g25 < g40 && g40 < g60 && g60 <= 1.0);
        assert!(b25 < b40 && b40 < b60 && b60 <= 1.0);
    }

    #[test]
    fn gamma_ramp_bytes_have_exact_size_and_endpoints() {
        let size = 256u32;
        let identity = build_gamma_ramp_bytes(size, 6500);
        assert_eq!(identity.len(), (size as usize) * 6);

        let read_u16 = |buf: &[u8], idx: usize| -> u16 {
            u16::from_ne_bytes([buf[idx * 2], buf[idx * 2 + 1]])
        };
        // First sample of each channel is 0, last sample is 65535 at 6500K.
        assert_eq!(read_u16(&identity, 0), 0);
        assert_eq!(read_u16(&identity, 255), 65535);
        assert_eq!(read_u16(&identity, 256), 0);
        assert_eq!(read_u16(&identity, 511), 65535);
        assert_eq!(read_u16(&identity, 512), 0);
        assert_eq!(read_u16(&identity, 767), 65535);

        let warm = build_gamma_ramp_bytes(size, 3500);
        assert_eq!(warm.len(), (size as usize) * 6);
        assert_eq!(read_u16(&warm, 0), 0);
        assert_eq!(read_u16(&warm, 255), 65535);
        assert!(read_u16(&warm, 511) < 65535);
        assert!(read_u16(&warm, 767) < read_u16(&warm, 511));
    }

    #[test]
    fn gamma_shm_file_is_rewound_to_zero_with_exact_payload_size() {
        let size = 256u32;
        let mut file = write_gamma_shm_file(size, 4200).unwrap();
        assert_eq!(file.stream_position().unwrap(), 0);
        let mut buf = Vec::new();
        file.read_to_end(&mut buf).unwrap();
        assert_eq!(buf.len(), (size as usize) * 6);
    }
}
