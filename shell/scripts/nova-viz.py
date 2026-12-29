#!/usr/bin/env python3
"""Stereo center-out 24-band PipeWire visualizer (30 FPS, Mid-Gentle).

Captures @DEFAULT_MONITOR@ at native 48 kHz stereo with low-latency unbuffered
os.read(), runs a 2048-pt numpy rfft with a right-skewed Hann window
(peak=0.59) every 1600 samples (33.33 ms / 30 FPS), and maps 12 log-spaced bands
center-out:
  - Bars 11..0  = Left channel  (bass in center -> highs at left wing)
  - Bars 12..23 = Right channel (bass in center -> highs at right wing)

Outputs 24 comma-separated integers (0..1000) per line.
"""

import ctypes
import math
import os
import select
import signal
import subprocess
import sys

# Limit BLAS thread pool before importing numpy for a tiny 2048-pt FFT
os.environ.setdefault("OPENBLAS_NUM_THREADS", "1")
os.environ.setdefault("OMP_NUM_THREADS", "1")
os.environ.setdefault("MKL_NUM_THREADS", "1")

_running = True


def _stop(_signum, _frame):
    global _running
    _running = False


def _set_self_pdeathsig():
    """Ensure this process terminates cleanly if Quickshell exits unexpectedly."""
    try:
        libc = ctypes.CDLL("libc.so.6")
        libc.prctl.argtypes = [ctypes.c_int, ctypes.c_ulong, ctypes.c_ulong, ctypes.c_ulong, ctypes.c_ulong]
        libc.prctl.restype = ctypes.c_int
        libc.prctl(1, signal.SIGTERM, 0, 0, 0)  # PR_SET_PDEATHSIG = 1
    except Exception:
        pass


SAMPLE_RATE = 48000
FFT_SIZE = 2048
FFT_N = 2048
HOP_SAMPLES = 1600        # 33.33 ms per frame (30.0 FPS)
HALF_BANDS = 12
NUM_BANDS = HALF_BANDS * 2
F_MIN = 45.0
F_MAX = 11500.0
DYNAMIC_RANGE_DB = 24.0
WINDOW_PEAK = 0.59        # asymmetric peak age inside 42.7 ms FFT buffer
TILT_EXP = 0.36
ALPHA_UP = 0.65
ALPHA_DOWN = 0.28
FLUX_MAX = 0.0175


def _read_exact(fd, nbytes):
    chunks = []
    remaining = nbytes
    while remaining > 0 and _running:
        try:
            rlist, _, _ = select.select([fd], [], [], 0.15)
        except InterruptedError:
            continue
        if not rlist:
            continue
        try:
            chunk = os.read(fd, remaining)
        except InterruptedError:
            continue
        if not chunk:
            return None
        chunks.append(chunk)
        remaining -= len(chunk)
    if remaining > 0:
        return None
    return b"".join(chunks)


def _run_stdlib_goertzel(proc):
    """Pure-stdlib stereo 24-band Goertzel fallback when numpy is unavailable."""
    import array

    ds_rate = SAMPLE_RATE // 4  # 12 kHz (Nyquist 6 kHz)
    ds_hop = HOP_SAMPLES // 4   # 400 samples (33.33 ms / 30 FPS)
    win_len = 400
    f_min = F_MIN
    f_max = min(F_MAX, ds_rate * 0.45)
    edges = [
        f_min * ((f_max / f_min) ** (i / HALF_BANDS))
        for i in range(HALF_BANDS + 1)
    ]
    coeffs = []
    tilts = []
    for i in range(HALF_BANDS):
        f_c = math.sqrt(edges[i] * edges[i + 1])
        omega = 2.0 * math.pi * f_c / ds_rate
        coeffs.append(2.0 * math.cos(omega))
        tilts.append((f_c / 180.0) ** TILT_EXP)

    # Precompute right-skewed Hann window for stdlib loop
    win = [
        0.5 * (1.0 - math.cos(math.pi * (n / (win_len - 1)) / WINDOW_PEAK))
        if (n / (win_len - 1)) <= WINDOW_PEAK
        else 0.5 * (1.0 + math.cos(math.pi * ((n / (win_len - 1)) - WINDOW_PEAK) / (1.0 - WINDOW_PEAK)))
        for n in range(win_len)
    ]

    hop_bytes = HOP_SAMPLES * 2 * 2
    smooth = [0.0] * NUM_BANDS
    bed_dbs = [-60.0] * NUM_BANDS
    ref_db = -18.0
    silent_zero_frames = 0
    fd = proc.stdout.fileno() if proc.stdout is not None else -1

    def emit():
        sys.stdout.write(
            ",".join(str(int(round(max(0.0, min(100.0, v)) * 10.0))) for v in smooth) + "\n"
        )
        sys.stdout.flush()

    def goertzel_mag(samples, coeff):
        s0 = s1 = s2 = 0.0
        for x in samples:
            s0 = x + coeff * s1 - s2
            s2 = s1
            s1 = s0
        power = s1 * s1 + s2 * s2 - coeff * s1 * s2
        if power < 0.0:
            power = 0.0
        return math.sqrt(power) * (2.0 / win_len)

    try:
        while _running and fd >= 0:
            raw = _read_exact(fd, hop_bytes)
            if raw is None:
                break
            arr = array.array("h")
            arr.frombytes(raw)
            if sys.byteorder != "little":
                arr.byteswap()
            inv = 1.0 / 32768.0
            # Downsample stereo by 4 with simple box average to avoid harsh aliasing
            buf_l = [0.0] * ds_hop
            buf_r = [0.0] * ds_hop
            sq_sum = 0.0
            for j in range(ds_hop):
                base = j * 8
                l_val = (arr[base] + arr[base + 2] + arr[base + 4] + arr[base + 6]) * (0.25 * inv)
                r_val = (arr[base + 1] + arr[base + 3] + arr[base + 5] + arr[base + 7]) * (0.25 * inv)
                buf_l[j] = l_val * win[j]
                buf_r[j] = r_val * win[j]
                sq_sum += l_val * l_val + r_val * r_val
            rms = math.sqrt(0.5 * sq_sum / ds_hop)
            if rms < 1e-4:
                all_zero = True
                for i in range(NUM_BANDS):
                    smooth[i] *= 0.70
                    if smooth[i] < 0.5:
                        smooth[i] = 0.0
                    else:
                        all_zero = False
                    bed_dbs[i] += 0.36 * (-60.0 - bed_dbs[i])
                if all_zero:
                    silent_zero_frames += 1
                    if silent_zero_frames <= 2:
                        emit()
                else:
                    silent_zero_frames = 0
                    emit()
                continue

            silent_zero_frames = 0
            dbs = [-80.0] * NUM_BANDS
            frame_max = -80.0
            for b in range(HALF_BANDS):
                c = coeffs[b]
                mag_l = goertzel_mag(buf_l, c) * tilts[b]
                mag_r = goertzel_mag(buf_r, c) * tilts[b]
                db_l = 20.0 * math.log10(mag_l + 1e-7)
                db_r = 20.0 * math.log10(mag_r + 1e-7)
                dbs[HALF_BANDS - 1 - b] = db_l
                dbs[HALF_BANDS + b] = db_r
                if db_l > frame_max:
                    frame_max = db_l
                if db_r > frame_max:
                    frame_max = db_r

            if frame_max > ref_db:
                ref_db += 0.088 * (frame_max - ref_db)
            else:
                ref_db += 0.007 * (frame_max - ref_db)
            ref_db = max(-42.0, min(-4.0, ref_db))
            floor_db = ref_db - DYNAMIC_RANGE_DB

            raw_targets = []
            for i in range(NUM_BANDS):
                flux_db = dbs[i] - bed_dbs[i]
                bed_dbs[i] += 0.50 * (dbs[i] - bed_dbs[i])
                norm = max(0.0, min(1.0, (dbs[i] - floor_db) / DYNAMIC_RANGE_DB))
                if flux_db > 2.5 and norm > 0.02:
                    boost = min(FLUX_MAX, ((flux_db - 2.5) / 14.0) * FLUX_MAX)
                    norm = min(1.0, norm + boost)
                raw_targets.append((norm ** 1.65) * 100.0)

            for i in range(NUM_BANDS):
                left = raw_targets[i - 1] if i > 0 else raw_targets[i]
                right = raw_targets[i + 1] if i < NUM_BANDS - 1 else raw_targets[i]
                target = 0.16 * left + 0.68 * raw_targets[i] + 0.16 * right
                if target < 1.2:
                    target = 0.0
                alpha = ALPHA_UP if target > smooth[i] else ALPHA_DOWN
                smooth[i] += alpha * (target - smooth[i])

            emit()
    except (BrokenPipeError, OSError):
        pass
    finally:
        try:
            proc.terminate()
            proc.wait(timeout=1.0)
        except Exception:
            try:
                proc.kill()
                proc.wait(timeout=0.5)
            except Exception:
                pass


def main():
    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)
    _set_self_pdeathsig()

    # Spawn parec before importing numpy so fork never hits OpenBLAS mutexes
    proc = subprocess.Popen(
        [
            "parec",
            "--raw",
            "--device=@DEFAULT_MONITOR@",
            "--format=s16le",
            "--channels=2",
            "--rate=" + str(SAMPLE_RATE),
            "--latency-msec=30",
            "--process-time-msec=15",
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        bufsize=0,
        preexec_fn=_set_self_pdeathsig,
    )

    try:
        import numpy as np
    except ModuleNotFoundError:
        _run_stdlib_goertzel(proc)
        return

    def make_asym_window(size, peak):
        t = np.linspace(0.0, 1.0, size, dtype=np.float32)
        return np.where(
            t <= peak,
            0.5 * (1.0 - np.cos(np.pi * t / peak)),
            0.5 * (1.0 + np.cos(np.pi * (t - peak) / (1.0 - peak))),
        ).astype(np.float32)

    def build_bands(freqs, f_min, f_max, tilt_exp):
        edges = np.geomspace(f_min, f_max, HALF_BANDS + 1)
        bands = []
        tilts = []
        max_bin = len(freqs)
        for i in range(HALF_BANDS):
            lo = int(np.searchsorted(freqs, edges[i], side="left"))
            hi = int(np.searchsorted(freqs, edges[i + 1], side="left"))
            if lo >= max_bin:
                lo = max_bin - 1
            if hi <= lo:
                hi = min(max_bin, lo + 1)
            f_center = math.sqrt(edges[i] * edges[i + 1])
            bands.append((lo, hi))
            tilts.append((f_center / 180.0) ** tilt_exp)
        return bands, tilts

    window = make_asym_window(FFT_SIZE, WINDOW_PEAK)
    freqs = np.fft.rfftfreq(FFT_N, d=1.0 / SAMPLE_RATE)
    bands, tilts = build_bands(freqs, F_MIN, F_MAX, TILT_EXP)

    hop_bytes = HOP_SAMPLES * 2 * 2  # stereo s16le
    ring_l = np.zeros(FFT_SIZE, dtype=np.float32)
    ring_r = np.zeros(FFT_SIZE, dtype=np.float32)
    smooth = [0.0] * NUM_BANDS
    bed_dbs = [-60.0] * NUM_BANDS
    ref_db = -18.0
    silent_zero_frames = 0
    fd = proc.stdout.fileno() if proc.stdout is not None else -1

    def emit():
        sys.stdout.write(
            ",".join(str(int(round(max(0.0, min(100.0, v)) * 10.0))) for v in smooth) + "\n"
        )
        sys.stdout.flush()

    try:
        while _running and fd >= 0:
            raw = _read_exact(fd, hop_bytes)
            if raw is None:
                break

            inter = np.frombuffer(raw, dtype="<i2").astype(np.float32) * (1.0 / 32768.0)
            hop_l = inter[0::2]
            hop_r = inter[1::2]

            ring_l[:-HOP_SAMPLES] = ring_l[HOP_SAMPLES:]
            ring_l[-HOP_SAMPLES:] = hop_l
            ring_r[:-HOP_SAMPLES] = ring_r[HOP_SAMPLES:]
            ring_r[-HOP_SAMPLES:] = hop_r

            rms = float(np.sqrt(0.5 * (np.mean(hop_l * hop_l) + np.mean(hop_r * hop_r))))
            if rms < 1e-4:
                all_zero = True
                for i in range(NUM_BANDS):
                    smooth[i] *= 0.70
                    if smooth[i] < 0.5:
                        smooth[i] = 0.0
                    else:
                        all_zero = False
                    bed_dbs[i] += 0.36 * (-60.0 - bed_dbs[i])
                if all_zero:
                    silent_zero_frames += 1
                    if silent_zero_frames <= 2:
                        emit()
                else:
                    silent_zero_frames = 0
                    emit()
                continue

            silent_zero_frames = 0
            spec_l = np.abs(np.fft.rfft(ring_l * window, n=FFT_N)) * (2.0 / FFT_SIZE)
            spec_r = np.abs(np.fft.rfft(ring_r * window, n=FFT_N)) * (2.0 / FFT_SIZE)

            dbs = [-80.0] * NUM_BANDS
            frame_max = -80.0
            for b, (lo, hi) in enumerate(bands):
                sl_l = spec_l[lo:hi]
                mag_l = (0.55 * float(np.max(sl_l)) + 0.45 * float(np.sqrt(np.mean(sl_l * sl_l)))) * tilts[b]
                db_l = 20.0 * math.log10(mag_l + 1e-7)

                sl_r = spec_r[lo:hi]
                mag_r = (0.55 * float(np.max(sl_r)) + 0.45 * float(np.sqrt(np.mean(sl_r * sl_r)))) * tilts[b]
                db_r = 20.0 * math.log10(mag_r + 1e-7)

                dbs[HALF_BANDS - 1 - b] = db_l
                dbs[HALF_BANDS + b] = db_r

                if db_l > frame_max:
                    frame_max = db_l
                if db_r > frame_max:
                    frame_max = db_r

            if frame_max > ref_db:
                ref_db += 0.088 * (frame_max - ref_db)
            else:
                ref_db += 0.007 * (frame_max - ref_db)
            ref_db = max(-42.0, min(-4.0, ref_db))
            floor_db = ref_db - DYNAMIC_RANGE_DB

            raw_targets = []
            for i in range(NUM_BANDS):
                flux_db = dbs[i] - bed_dbs[i]
                bed_dbs[i] += 0.50 * (dbs[i] - bed_dbs[i])

                norm = (dbs[i] - floor_db) / DYNAMIC_RANGE_DB
                if norm < 0.0:
                    norm = 0.0
                elif norm > 1.0:
                    norm = 1.0
                if flux_db > 2.5 and norm > 0.02:
                    boost = min(FLUX_MAX, ((flux_db - 2.5) / 14.0) * FLUX_MAX)
                    norm = min(1.0, norm + boost)
                raw_targets.append((norm ** 1.65) * 100.0)

            for i in range(NUM_BANDS):
                left = raw_targets[i - 1] if i > 0 else raw_targets[i]
                right = raw_targets[i + 1] if i < NUM_BANDS - 1 else raw_targets[i]
                target = 0.16 * left + 0.68 * raw_targets[i] + 0.16 * right
                if target < 1.2:
                    target = 0.0
                alpha = ALPHA_UP if target > smooth[i] else ALPHA_DOWN
                smooth[i] += alpha * (target - smooth[i])

            emit()
    except (BrokenPipeError, OSError):
        pass
    finally:
        try:
            proc.terminate()
            proc.wait(timeout=1.0)
        except Exception:
            try:
                proc.kill()
                proc.wait(timeout=0.5)
            except Exception:
                pass


if __name__ == "__main__":
    main()
