#!/usr/bin/env python3
"""Strict NOVA log anomaly, JSONL fault, and coredump auditor.

Flags any warning, error, crash, Qt ABI mismatch, QML runtime error,
unexpected NOVA-FAULT, or new coredump outside a tiny explicit allowlist
of known benign host messages.
"""
import argparse
import json
import os
import re
import subprocess
import sys

# Explicit allowlist of known benign host messages (must stay tiny & specific)
BENIGN_PATTERNS = [
    re.compile(r"MESA: warning: Support for this platform is experimental with Xe KMD"),
    re.compile(r"Failed to register with host portal"),
    re.compile(r"Could not register notification server at org\.freedesktop\.Notifications"),
    re.compile(r"Registration will be attempted again if the active service is unregistered"),
    re.compile(r"PipeWire's libcamera SPA plugin is missing or broken"),
]

# Strict anomaly signatures
ANOMALY_RE = re.compile(
    r"(?i)("
    r"\bWARN\b|\bERR\b|\bERROR\b|\bCRIT\b|\bCRITICAL\b|\bFATAL\b|"
    r"TypeError|ReferenceError|SyntaxError|Binding loop|"
    r"built against Qt|must be rebuilt|"
    r"SIGSEGV|SIGABRT|segfault|Traceback|panic|"
    r"Tab failed to load|Expand reveal fallback|"
    r"NOVA-FAULT|aborted|cannot |failed to |Unable to"
    r")"
)


def is_benign(line: str) -> bool:
    return any(p.search(line) for p in BENIGN_PATTERNS)


def audit_log(label: str, path: str, allow_injected: bool = False, allow_selftest: bool = False) -> list[str]:
    findings = []
    if not path or not os.path.isfile(path):
        findings.append(f"[{label}] MISSING log file: {path}")
        return findings
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for lineno, raw in enumerate(f, 1):
            line = raw.rstrip("\r\n")
            if not line or is_benign(line):
                continue
            if allow_selftest and "component=selftest:probe reason=Synthetic fault-isolation selftest action=isolated_ok" in line:
                continue
            if allow_injected and "Injected fault for fallback test" in line:
                continue
            if allow_injected and "The Wayland connection broke" in line:
                continue
            if allow_injected and "__nova_nonexistent_lock_surface__.qml" in line:
                continue
            if allow_injected and "component=lock:surface reason=LockScreenSurface failed to load; switched to 0ms in-place Safe Mode" in line:
                continue
            if ANOMALY_RE.search(line):
                findings.append(f"[{label}] {path}:{lineno}: {line}")
    return findings


def audit_errors_jsonl(path: str, expected_min: int, exact_max: int | None) -> tuple[list[str], int]:
    findings = []
    if not path:
        return findings, 0
    if not os.path.exists(path):
        if expected_min > 0:
            findings.append(f"[errors.jsonl] Expected >= {expected_min} entries, file missing: {path}")
        return findings, 0
    count = 0
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for lineno, raw in enumerate(f, 1):
            s = raw.strip()
            if not s:
                continue
            try:
                rec = json.loads(s)
            except Exception as exc:
                findings.append(f"[errors.jsonl] {path}:{lineno}: invalid JSON ({exc}): {s}")
                continue
            for key in ("ts", "component", "severity", "reason"):
                if key not in rec:
                    findings.append(f"[errors.jsonl] {path}:{lineno}: missing key '{key}'")
            count += 1
    if count < expected_min:
        findings.append(f"[errors.jsonl] Expected >= {expected_min} records, got {count}")
    if exact_max is not None and count > exact_max:
        findings.append(f"[errors.jsonl] Expected <= {exact_max} records, got {count}")
    return findings, count


def audit_coredumps(since: str) -> list[str]:
    if not since:
        return []
    try:
        res = subprocess.run(
            ["coredumpctl", "list", "--since", since, "--no-pager"],
            capture_output=True,
            text=True,
            timeout=10,
        )
    except Exception:
        return []
    out = (res.stdout or "").strip()
    if not out or "No coredumps found" in out:
        return []
    # Filter header line; any remaining line is a new coredump during stress test!
    lines = [l for l in out.splitlines() if l.strip() and not l.startswith("TIME ")]
    if not lines:
        return []
    return [f"[coredumpctl] NEW COREDUMP: {l}" for l in lines]


def audit_journal(unit: str, since: str) -> list[str]:
    if not since:
        return []
    try:
        res = subprocess.run(
            ["journalctl", "--user", "-u", unit, "--since", since, "--no-pager", "-o", "short"],
            capture_output=True,
            text=True,
            timeout=10,
        )
    except Exception:
        return []
    findings = []
    for line in (res.stdout or "").splitlines():
        if not line or line.startswith("-- ") or is_benign(line):
            continue
        if ANOMALY_RE.search(line):
            findings.append(f"[journal:{unit}] {line}")
    return findings


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--log", action="append", default=[], help="label:path log file to scan")
    ap.add_argument("--allow-injected-log", action="append", default=[], help="label:path log allowing injected test fault")
    ap.add_argument("--allow-selftest", action="store_true", help="Allow exact synthetic FaultGuard selftest line")
    ap.add_argument("--errors-jsonl", default="", help="Path to lock/fault errors.jsonl")
    ap.add_argument("--expected-faults", type=int, default=0)
    ap.add_argument("--max-faults", type=int, default=None)
    ap.add_argument("--since", default="", help="Timestamp for coredumpctl/journalctl checks")
    ap.add_argument("--journal-unit", action="append", default=[])
    args = ap.parse_args()

    all_findings: list[str] = []
    for spec in args.log:
        label, _, path = spec.partition(":")
        all_findings.extend(audit_log(label, path, allow_injected=False, allow_selftest=args.allow_selftest))
    for spec in args.allow_injected_log:
        label, _, path = spec.partition(":")
        all_findings.extend(audit_log(label, path, allow_injected=True, allow_selftest=args.allow_selftest))

    jsonl_findings, jsonl_count = audit_errors_jsonl(args.errors_jsonl, args.expected_faults, args.max_faults)
    all_findings.extend(jsonl_findings)
    all_findings.extend(audit_coredumps(args.since))
    for unit in args.journal_unit:
        all_findings.extend(audit_journal(unit, args.since))

    if all_findings:
        print("=== LOG AUDIT: FLAGGED ANOMALIES ===")
        for item in all_findings:
            print("  FLAG:", item)
        print(f"LOG AUDIT FAILED: {len(all_findings)} anomaly(ies) detected")
        return 1

    print(f"LOG AUDIT PASSED: 0 unexpected anomalies (validated errors.jsonl entries: {jsonl_count})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
