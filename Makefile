CC      := gcc
CFLAGS  := -O2 -Wall -Wextra -Werror=format-security -fstack-protector-strong -D_FORTIFY_SOURCE=3 -fPIE
LDFLAGS := -pie -Wl,-z,relro,-z,now
LDLIBS  := -lm

SHELL_DIR   := shell
SYSMON_DIR  := native/nova-sysmon
SYSMON_SRCS := $(wildcard $(SYSMON_DIR)/*.c)
SYSMON_HDRS := $(wildcard $(SYSMON_DIR)/*.h)
SYSMON_BIN  := $(SHELL_DIR)/scripts/nova-sysmon
SYSMON_TMP  := $(SHELL_DIR)/scripts/nova-sysmon.new
QS_LINK    := $(HOME)/.config/quickshell/nova
BIN_DIR    := $(HOME)/.local/share/nova/bin

.PHONY: all build-sysmon build-daemon check-daemon test-daemon test-sysmon test-js test-qml test-e2e test-perf test-security test-resilience stress check-binary dev-link install-bins impact lint smoke

all: build-sysmon build-daemon

build-sysmon: $(SYSMON_BIN)

$(SYSMON_BIN): $(SYSMON_SRCS) $(SYSMON_HDRS)
	$(CC) $(CFLAGS) -I$(SYSMON_DIR) -o $(SYSMON_TMP) $(SYSMON_SRCS) $(LDFLAGS) $(LDLIBS)
	mv -f $(SYSMON_TMP) $(SYSMON_BIN)

build-daemon:
	cargo build --release --workspace

check-daemon:
	cargo check --workspace

test-daemon:
	cargo test --workspace

test-sysmon: $(SYSMON_BIN)
	@echo "=== nova-sysmon full NDJSON protocol test ==="
	@printf 'STATIC\nQUICK\nSAMPLE\nSAMPLE_NOGPU\nINSPECT 1\nQUIT\n' | ./$(SYSMON_BIN) | python3 -c '\
import json, sys; \
lines = [json.loads(l) for l in sys.stdin if l.strip()]; \
types = [o.get("type") for o in lines]; \
assert types == ["static", "quick", "sample", "sample", "inspect"], f"Unexpected types: {types}"; \
req = ("cpuPct", "ramUsedKb", "diskReadBps", "netRxBps", "gpuPct", "uptimeSec"); \
assert all(k in lines[1] and k in lines[2] for k in req), "Missing required scalar key"; \
assert lines[4].get("ok") is True and lines[4].get("pid") == 1, f"Bad inspect: {lines[4]}"; \
print(f"nova-sysmon protocol: OK ({types})")'

test-js:
	@if command -v qml6 >/dev/null 2>&1; then \
		QT_QPA_PLATFORM=offscreen qml6 tests/js/run_qml.qml; \
	elif command -v node >/dev/null 2>&1; then \
		node tests/js/run_node.js; \
	else \
		echo "ERROR: neither qml6 nor node is installed"; exit 1; \
	fi

test-qml:
	@command -v qml6 >/dev/null 2>&1 || (echo "ERROR: qml6 is required for test-qml"; exit 1)
	@QT_QPA_PLATFORM=offscreen qml6 tests/qml/test_island_expand.qml
	@QT_QPA_PLATFORM=offscreen qml6 tests/qml/test_wallpaper_strip.qml
	@QT_QPA_PLATFORM=offscreen qml6 tests/qml/test_clip_sizing.qml
	@QT_QPA_PLATFORM=offscreen qml6 tests/qml/test_lock_service.qml
	@QT_QPA_PLATFORM=offscreen qml6 tests/qml/test_lock_dots.qml
	@QT_QPA_PLATFORM=offscreen qml6 tests/qml/test_fault_guard.qml

test-e2e:
	@bash tests/e2e_live.sh

test-perf:
	@python3 tests/stress_perf.py

test-security:
	@python3 tests/stress_security.py

test-resilience:
	@python3 tests/stress_resilience.py

stress:
	@bash tests/stress_all.sh

check-binary: $(SYSMON_BIN)
	@echo "=== Binary hardening check: $(SYSMON_BIN) ==="
	@readelf -h $(SYSMON_BIN) | grep -qE 'Type:\s+DYN' && echo "PIE: OK (DYN)" || (echo "PIE: MISSING"; exit 1)
	@readelf -l $(SYSMON_BIN) | grep -q 'GNU_RELRO' && echo "RELRO: OK (GNU_RELRO)" || (echo "RELRO: MISSING"; exit 1)
	@readelf -d $(SYSMON_BIN) | grep -q 'BIND_NOW' && echo "BIND_NOW: OK (Full RELRO)" || (echo "BIND_NOW: MISSING"; exit 1)
	@readelf -l $(SYSMON_BIN) | grep -qE 'GNU_STACK.*RWE' && (echo "NX: MISSING (RWE stack)"; exit 1) || echo "NX: OK (non-exec stack)"

dev-link:
	@if [ -e "$(QS_LINK)" ] && [ ! -L "$(QS_LINK)" ]; then \
		echo "ERROR: $(QS_LINK) exists and is not a symlink. Move it away first."; \
		exit 1; \
	fi
	@mkdir -p "$(dir $(QS_LINK))"
	@ln -sfn "$(CURDIR)/$(SHELL_DIR)" "$(QS_LINK)"
	@echo "Linked $(QS_LINK) -> $$(readlink -f "$(QS_LINK)")"

install-bins: build-daemon
	@mkdir -p "$(BIN_DIR)" "$(HOME)/.local/bin"
	@cp -f target/release/nova-daemon "$(BIN_DIR)/nova-daemon.new" && mv -f "$(BIN_DIR)/nova-daemon.new" "$(BIN_DIR)/nova-daemon"
	@cp -f target/release/nova-hook "$(BIN_DIR)/nova-hook.new" && mv -f "$(BIN_DIR)/nova-hook.new" "$(BIN_DIR)/nova-hook"
	@cp -f target/release/nova "$(BIN_DIR)/nova.new" && mv -f "$(BIN_DIR)/nova.new" "$(BIN_DIR)/nova"
	@ln -sfn "$(BIN_DIR)/nova" "$(HOME)/.local/bin/nova"
	@echo "Installed nova-daemon, nova-hook, and nova CLI to $(BIN_DIR) (symlinked ~/.local/bin/nova)"

impact:
	@python3 scripts/nova-impact.py $(if $(BASE),--base $(BASE),)

lint:
	@echo "=== Python syntax ==="
	@python3 -m py_compile $(SHELL_DIR)/scripts/*.py scripts/nova-impact.py tests/log_audit.py tests/stress_features.py tests/stress_perf.py tests/stress_security.py tests/stress_resilience.py && rm -rf $(SHELL_DIR)/scripts/__pycache__ scripts/__pycache__ tests/__pycache__ && echo "py_compile: OK"
	@echo "=== Bash syntax ==="
	@bash -n scripts/nova-voice scripts/nova-voice-demo install.sh packaging/PKGBUILD tests/e2e_live.sh shell/scripts/nova-lock tests/stress_all.sh tests/nested/stress_lock.sh && echo "bash -n: OK"
	@echo "=== Backup clutter check ==="
	@baks=$$(find . -maxdepth 5 -not -path './.git/*' -not -path './target/*' -name '*.bak*' | wc -l); \
	if [ "$$baks" -ne 0 ]; then echo "ERROR: $$baks .bak* files found"; find . -maxdepth 5 -not -path './.git/*' -not -path './target/*' -name '*.bak*'; exit 1; fi; \
	echo "No .bak* files: OK"
	@echo "=== Health metrics (strict gates) ==="
	@hex=$$(grep -rnE --include='*.qml' --include='*.js' '#[0-9a-fA-F]{6,8}' $(SHELL_DIR)/config $(SHELL_DIR)/components $(SHELL_DIR)/utils $(SHELL_DIR)/modules $(SHELL_DIR)/services $(SHELL_DIR)/shell.qml $(SHELL_DIR)/lock_entry.qml $(SHELL_DIR)/lock_fallback.qml 2>/dev/null | grep -v '^$(SHELL_DIR)/config/Theme.qml:' | wc -l); \
	home=$$(grep -rnE --include='*.qml' --include='*.js' --include='*.py' --include='*.sh' --include='*.c' --include='*.h' '/home/[a-zA-Z0-9._-]+' $(SHELL_DIR)/config $(SHELL_DIR)/components $(SHELL_DIR)/utils $(SHELL_DIR)/modules $(SHELL_DIR)/services $(SHELL_DIR)/scripts $(SHELL_DIR)/shell.qml $(SHELL_DIR)/lock_entry.qml $(SHELL_DIR)/lock_fallback.qml $(SYSMON_DIR) scripts/nova-impact.py 2>/dev/null | wc -l); \
	modproc=$$(grep -rnE --include='*.qml' '\bProcess\s*\{' $(SHELL_DIR)/modules $(SHELL_DIR)/components 2>/dev/null | wc -l); \
	newfn=$$(grep -rnE --include='*.qml' --include='*.js' '\bnew Function\b' $(SHELL_DIR)/config $(SHELL_DIR)/components $(SHELL_DIR)/utils $(SHELL_DIR)/modules $(SHELL_DIR)/services $(SHELL_DIR)/shell.qml $(SHELL_DIR)/lock_entry.qml $(SHELL_DIR)/lock_fallback.qml 2>/dev/null | wc -l); \
	borders=$$(grep -rnE --include='*.qml' 'border\.width\s*:' $(SHELL_DIR) 2>/dev/null | grep -vE 'border\.width\s*:\s*0(\s|$$)' | grep -vE '(CaptureOverlayWindow\.qml|CaptureAnnotateWindow\.qml|CalendarSpecialEditor\.qml):.*border\.width\s*:\s*[0-9]+(\s|$$)' | wc -l); \
	unguarded=$$(python3 -c 'import pathlib, re; bad=[]; [bad.append((str(p), m.start(), m.group(0).strip())) for p in sorted(pathlib.Path("shell").rglob("*.qml")) for t in [p.read_text(encoding="utf-8")] for m in re.finditer(r"readonly\s+property\s+\w+\s+\w+\s*:\s*(?:\{[^}]*\}|[^\n]+)", t) if ".itemAt(" in m.group(0) and ".count" not in m.group(0)]; [print("  UNGUARDED:", b[0], b[2]) for b in bad]; print(len(bad))' | tail -n 1); \
	echo "  hardcoded hex outside Theme.qml : $$hex"; \
	echo "  hardcoded /home/<user> paths    : $$home"; \
	echo "  Process {} inside modules/      : $$modproc"; \
	echo "  new Function calls              : $$newfn"; \
	echo "  disallowed border.width         : $$borders"; \
	echo "  unguarded Repeater.itemAt()     : $$unguarded"; \
	fail=0; \
	if [ "$$hex" -ne 0 ]; then echo "ERROR: hardcoded hex outside Theme.qml must be 0"; fail=1; fi; \
	if [ "$$home" -ne 0 ]; then echo "ERROR: hardcoded /home/<user> paths must be 0"; fail=1; fi; \
	if [ "$$modproc" -ne 0 ]; then echo "ERROR: Process {} inside modules/ must be 0"; fail=1; fi; \
	if [ "$$newfn" -ne 0 ]; then echo "ERROR: new Function calls must be 0"; fail=1; fi; \
	if [ "$$borders" -ne 0 ]; then echo "ERROR: disallowed or fractional border.width must be 0"; grep -rnE --include='*.qml' 'border\.width\s*:' $(SHELL_DIR) 2>/dev/null | grep -vE 'border\.width\s*:\s*0(\s|$$)' | grep -vE '(CaptureOverlayWindow\.qml|CaptureAnnotateWindow\.qml|CalendarSpecialEditor\.qml):.*border\.width\s*:\s*[0-9]+(\s|$$)'; fail=1; fi; \
	if [ "$$unguarded" -ne 0 ]; then echo "ERROR: unguarded Repeater.itemAt() property binding must be 0"; fail=1; fi; \
	exit $$fail

smoke: $(SYSMON_BIN)
	@echo "=== nova-sysmon JSON smoke test ==="
	@printf 'STATIC\nQUICK\nQUIT\n' | ./$(SYSMON_BIN) | python3 -c '\
import json, sys; \
lines = [l.strip() for l in sys.stdin if l.strip()]; \
assert len(lines) >= 2, f"Expected >=2 JSON lines, got {len(lines)}"; \
[json.loads(l) for l in lines]; \
print(f"nova-sysmon: OK ({len(lines)} valid JSON lines)")'
	@echo "=== Quickshell symlink check ==="
	@target=$$(readlink -f "$(QS_LINK)" 2>/dev/null || true); \
	test "$$target" = "$(CURDIR)/$(SHELL_DIR)" && echo "symlink: OK ($$target)" || (echo "ERROR: $(QS_LINK) -> $$target (expected $(CURDIR)/$(SHELL_DIR))"; exit 1)
	@echo "=== Live Quickshell IPC check ==="
	@qs list -c nova 2>/dev/null | grep -q 'Process ID:' && echo "qs -c nova running: OK" || (echo "qs -c nova not running"; exit 1)
	@qs -c nova ipc call island snapshot >/dev/null && echo "ipc call island snapshot: OK" || (qs -c nova ipc show >/dev/null && echo "ipc show: OK")
