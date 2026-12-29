//! Native Rust `zbus 6.6` D-Bus system & session service layer.
//! Replaces external CLI wrappers (`nmcli`, `bluetoothctl`, `busctl`, `playerctl`,
//! `brightnessctl`, `powerprofilesctl`, `systemd-inhibit`, `notify-send`, and Python helpers).

pub mod backlight;
pub mod bluetooth;
pub mod inhibit;
pub mod mpris;
pub mod network;
pub mod notifications;
pub mod portal;
pub mod power;
pub mod udisks;

use std::future::Future;

/// Runs an async D-Bus future safely from synchronous contexts (e.g. Live tool dispatch
/// or `spawn_blocking` workers) without panicking inside an active Tokio runtime.
pub fn run_async_blocking<F, T>(fut: F) -> T
where
    F: Future<Output = T>,
{
    match tokio::runtime::Handle::try_current() {
        Ok(handle) => match handle.runtime_flavor() {
            tokio::runtime::RuntimeFlavor::MultiThread => {
                tokio::task::block_in_place(|| handle.block_on(fut))
            }
            _ => {
                let rt = tokio::runtime::Builder::new_current_thread()
                    .enable_all()
                    .build()
                    .expect("temp tokio runtime");
                rt.block_on(fut)
            }
        },
        Err(_) => {
            let rt = tokio::runtime::Builder::new_current_thread()
                .enable_all()
                .build()
                .expect("temp tokio runtime");
            rt.block_on(fut)
        }
    }
}

pub async fn system_bus_available() -> bool {
    zbus::Connection::system().await.is_ok()
}
