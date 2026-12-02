#!/usr/bin/env bash
# All-in-one Linux auto-setup, build, load (P2P + ReBAR + 3D SLI unlock),
# verification, persistent logging, and automatic reboot script for nvdriver.
#
# Usage (from repo root):
#   sudo bash tools/linux_usb_auto_setup_and_verify.sh
#
# Optional environment overrides:
#   LOG_DIR=/path/to/logs      (default: <repo>/reports)
#   SKIP_APT=1                 (skip apt-get dependency installation)
#   SKIP_GIT_PULL=1            (skip git pull --ff-only)
#   FORCE_P2P=0x211            (default: 0x211 = Read+Write+Atomics; 0x11 = Read+Write)
#   UNLOCK_SLI=1               (default: 1 = unlocked 3D SLI with auto single-GPU fallback)
#   REBOOT_DELAY=10            (seconds before reboot; default: 10)
#   NO_REBOOT=1                (do not reboot automatically)
#   REBOOT_ON_ERROR=1          (reboot even if a step fails; default: 0)
#   AUTORUN_ONESHOT=1          (set by nvdriver-autorun.service: on success the service
#                               disables itself before rebooting; after MAX_ATTEMPTS failed
#                               boots it also disables itself so a crash can never loop)
#   MAX_ATTEMPTS=3             (boot-time attempts before the service gives up)

set -Eeuo pipefail

AUTORUN_ONESHOT="${AUTORUN_ONESHOT:-0}"
MAX_ATTEMPTS="${MAX_ATTEMPTS:-3}"
AUTORUN_UNIT="nvdriver-autorun.service"
AUTORUN_STATE_DIR="/var/lib/nvdriver-autorun"
SYSTEM_LOG_DIR="/var/log/nvdriver-autorun"

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_DIR"

TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
LOG_DIR="${LOG_DIR:-$REPO_DIR/reports}"
mkdir -p "$LOG_DIR"
LOG_FILE="$LOG_DIR/linux-usb-autorun-${TIMESTAMP}.log"
LATEST_LOG="$LOG_DIR/linux-usb-autorun-latest.log"

FORCE_P2P="${FORCE_P2P:-0x211}"
UNLOCK_SLI="${UNLOCK_SLI:-1}"
REBOOT_DELAY="${REBOOT_DELAY:-10}"
NO_REBOOT="${NO_REBOOT:-0}"
REBOOT_ON_ERROR="${REBOOT_ON_ERROR:-0}"
SKIP_APT="${SKIP_APT:-0}"
SKIP_GIT_PULL="${SKIP_GIT_PULL:-0}"

# Tee all stdout/stderr to the persistent log file.
exec > >(tee -a "$LOG_FILE") 2>&1

log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

flush_logs() {
  cp -f "$LOG_FILE" "$LATEST_LOG" 2>/dev/null || true
  # Second copy outside the repo so the log survives even if the checkout is replaced.
  mkdir -p "$SYSTEM_LOG_DIR" 2>/dev/null || true
  cp -f "$LOG_FILE" "$SYSTEM_LOG_DIR/" 2>/dev/null || true
  cp -f "$LOG_FILE" "$SYSTEM_LOG_DIR/latest.log" 2>/dev/null || true
  sync || true
}

# Removes the boot-time auto-run so it never runs (or reboots) again.
disable_autorun() {
  local reason="$1"
  if [ "$AUTORUN_ONESHOT" != "1" ]; then
    return 0
  fi
  log "Disabling $AUTORUN_UNIT ($reason)."
  systemctl disable "$AUTORUN_UNIT" 2>/dev/null \
    || rm -f "/etc/systemd/system/multi-user.target.wants/$AUTORUN_UNIT"
  mkdir -p "$AUTORUN_STATE_DIR" 2>/dev/null || true
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$reason" >"$AUTORUN_STATE_DIR/done" 2>/dev/null || true
  sync || true
}

do_reboot() {
  local reason="$1"
  log "=== Rebooting ($reason) in ${REBOOT_DELAY}s (Ctrl+C to cancel) ==="
  log "Log saved to: $LOG_FILE"
  log "Latest copy : $LATEST_LOG"
  flush_logs
  if [ "$NO_REBOOT" = "1" ]; then
    log "NO_REBOOT=1 set; skipping automatic reboot."
    return 0
  fi
  sleep "$REBOOT_DELAY"
  flush_logs
  if command -v systemctl >/dev/null 2>&1; then
    systemctl reboot
  else
    reboot
  fi
}

on_error() {
  local rc=$?
  local line=$1
  log "ERROR: command failed at line $line (exit code $rc)"
  log "--- Recent dmesg (last 60 lines) ---"
  dmesg | tail -n 60 || true
  if [ "$AUTORUN_ONESHOT" = "1" ] && [ "${ATTEMPT:-0}" -ge "$MAX_ATTEMPTS" ]; then
    disable_autorun "gave up after $ATTEMPT failed attempts"
  fi
  flush_logs
  if [ "$REBOOT_ON_ERROR" = "1" ]; then
    do_reboot "error exit=$rc"
  else
    log "Auto-reboot skipped on error (set REBOOT_ON_ERROR=1 to reboot on failure)."
  fi
  exit "$rc"
}

trap 'on_error $LINENO' ERR

if [ "$(id -u)" -ne 0 ]; then
  log "ERROR: please run as root (e.g. sudo bash tools/linux_usb_auto_setup_and_verify.sh)"
  exit 1
fi

ATTEMPT=0
if [ "$AUTORUN_ONESHOT" = "1" ]; then
  mkdir -p "$AUTORUN_STATE_DIR"
  ATTEMPT=$(( $(cat "$AUTORUN_STATE_DIR/attempts" 2>/dev/null || echo 0) + 1 ))
  echo "$ATTEMPT" >"$AUTORUN_STATE_DIR/attempts"
  sync || true
  if [ "$ATTEMPT" -gt "$MAX_ATTEMPTS" ]; then
    log "Boot-time attempt $ATTEMPT exceeds MAX_ATTEMPTS=$MAX_ATTEMPTS; not running again."
    disable_autorun "attempt limit exceeded"
    flush_logs
    exit 0
  fi
  # A crash/panic in a previous attempt must not turn into a reboot loop.
  REBOOT_ON_ERROR=0
  log "Boot-time auto-run attempt $ATTEMPT/$MAX_ATTEMPTS"
fi

log "============================================================"
log "nvdriver Linux Auto-Setup & Verification Started"
log "Repo   : $REPO_DIR"
log "Log    : $LOG_FILE"
log "Kernel : $(uname -a)"
log "============================================================"

# ------------------------------------------------------------------
# 1. Hardware & PCIe link snapshot (before driver load)
# ------------------------------------------------------------------
log "[Step 1/6] Capturing GPU PCIe topology & link capabilities..."
if command -v lspci >/dev/null 2>&1; then
  lspci -nn | grep -iE 'nvidia|10de:' || log "No NVIDIA PCI devices found via lspci."
  for bdf in $(lspci -D -d 10de: | awk '{print $1}'); do
    log "--- PCIe link info for $bdf ---"
    lspci -vv -s "$bdf" | grep -E 'VGA|3D|LnkCap:|LnkSta:|Region 1:|Resizable BAR' || true
  done
else
  log "lspci not installed yet; will re-check after dependencies."
fi

# ------------------------------------------------------------------
# 2. Dependencies (Debian/Ubuntu) & Rust toolchain
# ------------------------------------------------------------------
log "[Step 2/6] Checking build dependencies & Rust toolchain..."
if [ "$SKIP_APT" != "1" ] && command -v apt-get >/dev/null 2>&1; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y || log "WARN: apt-get update failed (offline?); continuing with installed packages."
  apt-get install -y build-essential git curl python3 pciutils "linux-headers-$(uname -r)" \
    || log "WARN: some apt packages failed to install; continuing."
fi

ARCH_NAME="$(uname -m)"
if [ "$ARCH_NAME" = "aarch64" ]; then
  RUST_TARGET="aarch64-unknown-none"
else
  RUST_TARGET="x86_64-unknown-none"
fi

# Preserve invoking user's cargo/rustup if present, otherwise use root's.
if [ -n "${SUDO_USER:-}" ] && [ -f "/home/${SUDO_USER}/.cargo/env" ]; then
  # shellcheck disable=SC1090
  source "/home/${SUDO_USER}/.cargo/env"
elif [ -f "$HOME/.cargo/env" ]; then
  # shellcheck disable=SC1090
  source "$HOME/.cargo/env"
fi

if ! command -v rustc >/dev/null 2>&1; then
  log "Installing Rust 1.100.0 + target $RUST_TARGET via rustup..."
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y \
    --default-toolchain 1.100.0 --profile minimal \
    --component rustfmt,clippy --target "$RUST_TARGET"
  # shellcheck disable=SC1090
  source "$HOME/.cargo/env"
else
  rustup target add "$RUST_TARGET" 2>/dev/null || true
fi
log "rustc: $(rustc --version) | cargo: $(cargo --version)"

# ------------------------------------------------------------------
# 3. Optional git pull
# ------------------------------------------------------------------
log "[Step 3/6] Updating repository (if online and clean)..."
if [ "$SKIP_GIT_PULL" != "1" ] && command -v git >/dev/null 2>&1 && [ -d "$REPO_DIR/.git" ]; then
  git pull --ff-only || log "WARN: git pull skipped (offline or local changes)."
fi
git rev-parse --short HEAD 2>/dev/null | xargs -I{} echo "Current commit: {}" || true

# ------------------------------------------------------------------
# 4. Build, sign (if Secure Boot), install & load nvidia_rs.ko
# ------------------------------------------------------------------
log "[Step 4/6] Building and installing nvdriver via install.sh..."
export MODPROBE_ARGS="runtime_engines=1 dyn_bar1_p2p=1 force_p2p=${FORCE_P2P} enable_resizable_bar=1 unlock_sli=${UNLOCK_SLI}"
log "MODPROBE_ARGS=$MODPROBE_ARGS"
bash "$REPO_DIR/install.sh"

# ------------------------------------------------------------------
# 5. Post-load verification (modules, sysfs params, hwmon, nvidia-smi)
# ------------------------------------------------------------------
log "[Step 5/6] Verifying loaded driver, P2P, ReBAR, SLI & telemetry..."
lsmod | grep -i nvidia || true

if [ -d /sys/module/nvidia_rs/parameters ]; then
  log "--- /sys/module/nvidia_rs/parameters ---"
  for p in dyn_bar1_p2p force_p2p enable_resizable_bar unlock_sli v100_hbm_ndiv v100_p0_gpc_ndiv unpriv_profiling disable_ecc gsp_abi; do
    if [ -r "/sys/module/nvidia_rs/parameters/$p" ]; then
      printf '  %s = %s\n' "$p" "$(cat "/sys/module/nvidia_rs/parameters/$p")"
    fi
  done
fi

log "--- /sys/class/hwmon (nvdriver) ---"
for h in /sys/class/hwmon/hwmon*; do
  if [ -r "$h/name" ] && [ "$(cat "$h/name" 2>/dev/null)" = "nvdriver" ]; then
    temp_mc="$(cat "$h/temp1_input" 2>/dev/null || echo 0)"
    pwr_uw="$(cat "$h/power1_average" 2>/dev/null || echo 0)"
    gpc="$(cat "$h/gpc_clock_mhz" 2>/dev/null || echo '?')"
    mem="$(cat "$h/mem_clock_mhz" 2>/dev/null || echo '?')"
    util="$(cat "$h/gpu_util_pct" 2>/dev/null || echo '?')"
    log "  $h: temp=$((temp_mc / 1000))C power=$((pwr_uw / 1000000))W gpc=${gpc}MHz mem=${mem}MHz util=${util}%"
  fi
done

if command -v nvidia-smi >/dev/null 2>&1; then
  log "--- nvidia-smi ---"
  timeout 15 nvidia-smi || log "WARN: nvidia-smi exited non-zero"
  log "--- nvidia-smi topo -m ---"
  timeout 15 nvidia-smi topo -m || true
  log "--- nvidia-smi topo -p2p rwa ---"
  timeout 15 nvidia-smi topo -p2p rwa || true
else
  log "nvidia-smi not found in PATH; skipping NVML CLI checks."
fi

log "--- dmesg (nvidia_rs / P2P / ReBAR / SLI) ---"
dmesg | grep -iE 'nvidia_rs|nvdriver|rebar|p2p|sli' | tail -n 80 || true

# ------------------------------------------------------------------
# 6. Flush logs and reboot
# ------------------------------------------------------------------
log "[Step 6/6] All checks completed successfully!"
disable_autorun "completed successfully"
do_reboot "completed successfully"
