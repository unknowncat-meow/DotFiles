#!/usr/bin/env bash
#
# Backend Runtime Setup Script (TUI)
# Supports Debian/Ubuntu and Arch-based distros.
# Installs Node.js + npm, Bun, Yarn, pnpm, and PM2.
#

set -Eeuo pipefail

readonly LOG_FILE="/tmp/backend-setup-$(date +%Y%m%d-%H%M%S).log"
touch "$LOG_FILE"

readonly C_RESET='\033[0m'
readonly C_BOLD='\033[1m'
readonly C_BLUE='\033[1;34m'
readonly C_GREEN='\033[1;32m'
readonly C_YELLOW='\033[1;33m'
readonly C_RED='\033[1;31m'
readonly C_CYAN='\033[1;36m'

_log_raw() {
    local level="$1"; shift
    printf '[%s] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$level" "$*" >> "$LOG_FILE"
}
log_info()  { _log_raw "INFO" "$*"; printf "${C_BLUE}[INFO]${C_RESET}  %s\n" "$*"; }
log_ok()    { _log_raw "OK"   "$*"; printf "${C_GREEN}[OK]${C_RESET}    %s\n" "$*"; }
log_warn()  { _log_raw "WARN" "$*"; printf "${C_YELLOW}[WARN]${C_RESET}  %s\n" "$*"; }
log_error() { _log_raw "ERR"  "$*"; printf "${C_RED}[ERROR]${C_RESET} %s\n" "$*" >&2; }
log_step()  { _log_raw "STEP" "$1"; printf "\n${C_CYAN}${C_BOLD}==> %s${C_RESET}\n" "$1"; }

run_logged() {
    local desc="$1"; shift
    log_info "Running: $desc ($*)"
    if "$@" >> "$LOG_FILE" 2>&1; then
        log_ok "$desc"
    else
        log_error "$desc failed (see $LOG_FILE)"
        return 1
    fi
}

trap 'log_error "Backend setup failed at line $LINENO (see $LOG_FILE)"; exit 1' ERR

# -----------------------------------------------------------------------------
# CLI Args
# -----------------------------------------------------------------------------
NON_INTERACTIVE="no"
TARGET_USER=""
NODE_MAJOR="22"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --non-interactive) NON_INTERACTIVE="yes"; shift ;;
        --user)            TARGET_USER="$2"; shift 2 ;;
        --node-major)      NODE_MAJOR="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

# -----------------------------------------------------------------------------
# OS Detection & Privilege Helpers
# -----------------------------------------------------------------------------
OS_FAMILY=""
OS_NAME="Unknown"
if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    source /etc/os-release
    OS_NAME="${PRETTY_NAME:-$ID}"
    case "${ID:-} ${ID_LIKE:-}" in
        *debian*|*ubuntu*) OS_FAMILY="debian" ;;
        *arch*)            OS_FAMILY="arch" ;;
    esac
fi

if [[ -z "$OS_FAMILY" ]]; then
    log_error "Unsupported OS: $OS_NAME. Supported: Debian/Ubuntu and Arch-based."
    exit 1
fi

run_priv() {
    if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

if [[ -z "$TARGET_USER" ]]; then
    if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
        TARGET_USER="${SUDO_USER:-root}"
    else
        TARGET_USER="$USER"
    fi
fi

# -----------------------------------------------------------------------------
# TUI Prompt (if interactive)
# -----------------------------------------------------------------------------
readonly TUI_TITLE="Backend Runtime Setup"
if [[ "$NON_INTERACTIVE" == "no" ]] && command -v whiptail >/dev/null 2>&1; then
    TARGET_USER="$(whiptail --title "$TUI_TITLE" --inputbox \
        "Detected OS: $OS_NAME ($OS_FAMILY)\n\nEnter target user (for Bun & shell PATH):" \
        12 70 "$TARGET_USER" 3>&1 1>&2 2>&3)" || exit 0
    whiptail --title "$TUI_TITLE" --yesno \
        "Install Node.js (${NODE_MAJOR}.x) + npm, Bun, Yarn, pnpm, and PM2?\n\nTarget user: $TARGET_USER\nLog: $LOG_FILE" \
        12 70 || exit 0
    clear
fi

if ! id "$TARGET_USER" >/dev/null 2>&1; then
    log_error "User '$TARGET_USER' does not exist."
    exit 1
fi

TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"

as_target() {
    if [[ "$(id -un)" == "$TARGET_USER" ]]; then
        "$@"
    else
        su -s /bin/bash "$TARGET_USER" -c "HOME=$(printf '%q' "$TARGET_HOME") $(printf '%q ' "$@")"
    fi
}

log_info "Detected OS: $OS_NAME ($OS_FAMILY) | Target user: $TARGET_USER ($TARGET_HOME)"

# -----------------------------------------------------------------------------
# Step 1: Install Node.js & npm (+ curl, unzip, ca-certificates)
# -----------------------------------------------------------------------------
log_step "Step 1/4: Installing Node.js, npm, and prerequisites ($OS_FAMILY)"

case "$OS_FAMILY" in
    arch)
        run_logged "Sync pacman and install nodejs, npm, curl, unzip" \
            run_priv pacman -Sy --noconfirm --needed curl unzip ca-certificates nodejs npm
        ;;
    debian)
        export DEBIAN_FRONTEND=noninteractive
        run_logged "Update apt package index" run_priv apt-get update -y
        run_logged "Install curl, unzip, ca-certificates, gnupg" \
            run_priv apt-get install -y curl unzip ca-certificates gnupg

        need_node="yes"
        if command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1; then
            cur_major="$(node -v | sed -E 's/^v([0-9]+).*/\1/')"
            if [[ "$cur_major" -ge "$NODE_MAJOR" ]]; then
                need_node="no"
                log_ok "Node.js $(node -v) and npm $(npm -v) already installed"
            fi
        fi

        if [[ "$need_node" == "yes" ]]; then
            nodesource_script="/tmp/nodesource-setup-${NODE_MAJOR}.sh"
            run_logged "Download NodeSource ${NODE_MAJOR}.x setup" \
                curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" -o "$nodesource_script"
            run_logged "Configure NodeSource ${NODE_MAJOR}.x repo" \
                run_priv bash "$nodesource_script"
            rm -f "$nodesource_script"
            run_logged "Install nodejs (includes npm)" \
                run_priv apt-get install -y nodejs
        fi
        ;;
esac

# -----------------------------------------------------------------------------
# Step 2: Install Yarn, pnpm, and PM2 globally via npm
# -----------------------------------------------------------------------------
log_step "Step 2/4: Installing Yarn, pnpm, and PM2 globally"

run_logged "Install yarn, pnpm, pm2 via npm" \
    run_priv npm install -g yarn pnpm pm2

# -----------------------------------------------------------------------------
# Step 3: Install Bun for Target User
# -----------------------------------------------------------------------------
log_step "Step 3/4: Installing Bun for '$TARGET_USER'"

BUN_DIR="${TARGET_HOME}/.bun"
BUN_BIN="${BUN_DIR}/bin/bun"

if [[ ! -x "$BUN_BIN" ]]; then
    run_logged "Install Bun" as_target bash -c 'curl -fsSL https://bun.sh/install | bash'
else
    log_ok "Bun already installed at $BUN_BIN"
fi

if [[ -x "$BUN_BIN" ]]; then
    run_logged "Link bun into /usr/local/bin/bun" \
        run_priv ln -sf "$BUN_BIN" /usr/local/bin/bun
fi

append_bun_path() {
    local rc_file="$1"
    [[ -f "$rc_file" ]] || return 0
    if ! grep -q 'BUN_INSTALL' "$rc_file" 2>/dev/null; then
        {
            echo ""
            echo "# Bun"
            echo 'export BUN_INSTALL="$HOME/.bun"'
            echo 'export PATH="$BUN_INSTALL/bin:$PATH"'
        } >> "$rc_file"
        log_ok "Added Bun PATH to $rc_file"
    fi
}

append_bun_path "${TARGET_HOME}/.config/zsh/.zshrc"
append_bun_path "${TARGET_HOME}/.zshrc"
append_bun_path "${TARGET_HOME}/.bashrc"

# -----------------------------------------------------------------------------
# Step 4: Verify Installed Versions
# -----------------------------------------------------------------------------
log_step "Step 4/4: Verifying installed runtimes & package managers"

as_target bash -c '
    export PATH="$HOME/.bun/bin:/usr/local/bin:$PATH"
    printf "  node : %s\n" "$(node -v)"
    printf "  npm  : %s\n" "$(npm -v)"
    printf "  bun  : %s\n" "$(bun -v)"
    printf "  yarn : %s\n" "$(yarn -v)"
    printf "  pnpm : %s\n" "$(pnpm -v)"
    printf "  pm2  : %s\n" "$(pm2 -v)"
'

log_ok "Backend setup complete! Log: $LOG_FILE"
