#!/usr/bin/env bash
#
# Backend Runtime Setup Script
# Run as root on Debian/Ubuntu or Arch-based distros.
# Installs Node.js + npm, NVM (+ zsh auto_nvm hook), Bun, Yarn, pnpm, PM2, and build tools.
#

set -Eeuo pipefail

readonly LOG_FILE="/tmp/backend-setup-$(date +%Y%m%d-%H%M%S).log"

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
NVM_VERSION="v0.40.1"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --non-interactive) NON_INTERACTIVE="yes"; shift ;;
        --user)            TARGET_USER="$2"; shift 2 ;;
        --node-major)      NODE_MAJOR="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

# -----------------------------------------------------------------------------
# Root & OS Pre-flight Checks
# -----------------------------------------------------------------------------
if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    echo "ERROR: This script must be run as root." >&2
    exit 1
fi

touch "$LOG_FILE"
chmod 600 "$LOG_FILE"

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

if [[ "$OS_FAMILY" == "arch" ]] && ! command -v yay >/dev/null 2>&1; then
    log_error "'yay' is required on Arch Linux so all packages/binaries are managed via pacman/yay. Install yay first and re-run."
    exit 1
fi

if [[ -z "$TARGET_USER" ]]; then
    TARGET_USER="${SUDO_USER:-root}"
fi

# -----------------------------------------------------------------------------
# Interactive CLI Prompt (if not --non-interactive)
# -----------------------------------------------------------------------------
if [[ "$NON_INTERACTIVE" == "no" ]]; then
    printf "\n${C_CYAN}${C_BOLD}=== Backend Runtime Setup ===${C_RESET}\n"
    printf "  Detected OS : %s (%s)\n" "$OS_NAME" "$OS_FAMILY"
    printf "  Log file    : %s\n\n" "$LOG_FILE"
    printf "${C_BOLD}Enter target user (for AUR/yay, NVM, and shell profiles)${C_RESET} [%s]: " "$TARGET_USER" > /dev/tty
    IFS= read -r _input_user < /dev/tty || exit 0
    TARGET_USER="${_input_user:-$TARGET_USER}"
    printf "${C_BOLD}Install Node.js (%s.x) + npm, NVM, Bun, Yarn, pnpm, PM2 for '%s'?${C_RESET} [Y/n]: " "$NODE_MAJOR" "$TARGET_USER" > /dev/tty
    IFS= read -r _confirm < /dev/tty || exit 0
    _confirm="${_confirm:-y}"
    [[ "$_confirm" =~ ^[Yy]$ ]] || exit 0
fi

if ! id "$TARGET_USER" >/dev/null 2>&1; then
    log_error "User '$TARGET_USER' does not exist."
    exit 1
fi

TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
TARGET_SHELL="$(getent passwd "$TARGET_USER" | cut -d: -f7)"

as_target() {
    if [[ "$TARGET_USER" == "root" ]]; then
        HOME="$TARGET_HOME" "$@"
    else
        su -s /bin/bash "$TARGET_USER" -c "HOME=$(printf '%q' "$TARGET_HOME") $(printf '%q ' "$@")"
    fi
}

log_info "Detected OS: $OS_NAME ($OS_FAMILY) | Target user: $TARGET_USER ($TARGET_HOME, shell: $TARGET_SHELL)"

# -----------------------------------------------------------------------------
# Step 1 & 2: Install Runtimes, Package Managers, NVM & Build Tools
# -----------------------------------------------------------------------------
case "$OS_FAMILY" in
    arch)
        log_step "Step 1/4: Installing Node.js, npm, Yarn, pnpm, NVM, and base-devel via pacman"
        run_logged "Sync pacman and install nodejs, npm, yarn, pnpm, nvm, base-devel" \
            pacman -Sy --noconfirm --needed curl unzip ca-certificates base-devel nodejs npm yarn pnpm nvm

        log_step "Step 2/4: Installing Bun (AUR via yay) and PM2"
        if ! command -v bun >/dev/null 2>&1; then
            if [[ "$TARGET_USER" == "root" ]]; then
                log_error "yay cannot build AUR packages (bun-bin) as root. Pass --user <non-root-user> or run via sudo."
                exit 1
            fi
            run_logged "Install bun-bin via yay" as_target yay -S --noconfirm --needed bun-bin
        else
            log_ok "bun already installed"
        fi

        run_logged "Install pm2 globally via npm" npm install -g pm2
        run_logged "Install Node.js LTS via NVM" \
            as_target bash -c '[[ -r /usr/share/nvm/init-nvm.sh ]] && source /usr/share/nvm/init-nvm.sh && nvm install --lts && nvm alias default "lts/*"'
        ;;
    debian)
        log_step "Step 1/4: Installing Node.js ${NODE_MAJOR}.x, npm, and build tools (debian)"
        export DEBIAN_FRONTEND=noninteractive
        run_logged "Update apt package index" apt-get update -y
        run_logged "Install curl, unzip, ca-certificates, gnupg, build-essential, python3" \
            apt-get install -y curl unzip ca-certificates gnupg build-essential python3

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
                curl --retry 3 --retry-delay 2 -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" -o "$nodesource_script"
            run_logged "Configure NodeSource ${NODE_MAJOR}.x repo" \
                bash "$nodesource_script"
            rm -f "$nodesource_script"
            run_logged "Install nodejs (includes npm)" \
                apt-get install -y nodejs
        fi

        log_step "Step 2/4: Installing Yarn, pnpm, PM2, NVM, and Bun"
        run_logged "Install yarn, pnpm, pm2 via npm" npm install -g yarn pnpm pm2

        NVM_DIR="${TARGET_HOME}/.nvm"
        if [[ ! -s "${NVM_DIR}/nvm.sh" ]]; then
            run_logged "Install NVM ${NVM_VERSION} for '$TARGET_USER'" \
                as_target bash -c "curl --retry 3 --retry-delay 2 -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh | PROFILE=/dev/null bash"
        else
            log_ok "NVM already installed at $NVM_DIR"
        fi
        run_logged "Install Node.js LTS via NVM" \
            as_target bash -c 'export NVM_DIR="$HOME/.nvm" && [ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" && nvm install --lts && nvm alias default "lts/*"'

        BUN_DIR="${TARGET_HOME}/.bun"
        BUN_BIN="${BUN_DIR}/bin/bun"
        if [[ ! -x "$BUN_BIN" ]]; then
            run_logged "Install Bun for '$TARGET_USER'" as_target bash -c 'curl --retry 3 --retry-delay 2 -fsSL https://bun.sh/install | bash'
        else
            log_ok "Bun already installed at $BUN_BIN"
        fi

        if [[ -x "$BUN_BIN" ]]; then
            run_logged "Link bun into /usr/local/bin/bun" ln -sf "$BUN_BIN" /usr/local/bin/bun
        fi
        ;;
esac

# -----------------------------------------------------------------------------
# Step 3: Configure NVM, Bun PATH (Debian), and auto_nvm Hook Across All Profiles
# -----------------------------------------------------------------------------
log_step "Step 3/4: Updating shell profiles for '$TARGET_USER'"

configure_nvm_in_profile() {
    local rc_file="$1"
    if [[ "$OS_FAMILY" == "arch" ]]; then
        if ! grep -q 'init-nvm.sh' "$rc_file" 2>/dev/null; then
            {
                echo ""
                echo "# NVM"
                echo '[[ -r /usr/share/nvm/init-nvm.sh ]] && source /usr/share/nvm/init-nvm.sh'
            } >> "$rc_file"
            log_ok "Added Arch NVM init to $rc_file"
        fi
    else
        if ! grep -q 'NVM_DIR' "$rc_file" 2>/dev/null; then
            {
                echo ""
                echo "# NVM"
                echo 'export NVM_DIR="$HOME/.nvm"'
                echo '[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"'
                echo '[ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"'
            } >> "$rc_file"
            log_ok "Added NVM init to $rc_file"
        fi
    fi
}

configure_bun_in_profile() {
    local rc_file="$1"
    [[ "$OS_FAMILY" == "debian" ]] || return 0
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

configure_auto_nvm_zsh() {
    local rc_file="$1"
    if ! grep -q 'auto_nvm' "$rc_file" 2>/dev/null; then
        {
            echo ""
            echo "# Auto NVM (.nvmrc)"
            echo 'autoload -U add-zsh-hook'
            echo 'auto_nvm() {'
            echo '  [[ -f "$PWD/.nvmrc" ]] || return'
            echo '  command -v nvm >/dev/null 2>&1 || return'
            echo '  nvm use >/dev/null 2>&1 || { nvm install && nvm use; }'
            echo '}'
            echo 'add-zsh-hook chpwd auto_nvm'
            echo 'auto_nvm'
        } >> "$rc_file"
        log_ok "Added auto_nvm chpwd hook to $rc_file"
    else
        log_ok "auto_nvm hook already present in $rc_file"
    fi
}

configure_auto_nvm_bash() {
    local rc_file="$1"
    if ! grep -q 'auto_nvm' "$rc_file" 2>/dev/null; then
        {
            echo ""
            echo "# Auto NVM (.nvmrc)"
            echo '__nvm_prev_pwd=""'
            echo 'auto_nvm() {'
            echo '  [[ "$PWD" == "$__nvm_prev_pwd" ]] && return 0'
            echo '  __nvm_prev_pwd="$PWD"'
            echo '  [[ -f "$PWD/.nvmrc" ]] || return 0'
            echo '  command -v nvm >/dev/null 2>&1 || return 0'
            echo '  nvm use >/dev/null 2>&1 || { nvm install && nvm use; }'
            echo '}'
            echo 'case ";${PROMPT_COMMAND:-};" in'
            echo '  *";auto_nvm;"*) ;;'
            echo '  *) PROMPT_COMMAND="auto_nvm${PROMPT_COMMAND:+; $PROMPT_COMMAND}" ;;'
            echo 'esac'
            echo 'auto_nvm'
        } >> "$rc_file"
        log_ok "Added auto_nvm PROMPT_COMMAND hook to $rc_file"
    else
        log_ok "auto_nvm hook already present in $rc_file"
    fi
}

updated_any="no"
for zsh_rc in "${TARGET_HOME}/.config/zsh/.zshrc" "${TARGET_HOME}/.zshrc"; do
    if [[ -f "$zsh_rc" ]]; then
        updated_any="yes"
        configure_nvm_in_profile "$zsh_rc"
        configure_bun_in_profile "$zsh_rc"
        configure_auto_nvm_zsh "$zsh_rc"
        chown "${TARGET_USER}:${TARGET_USER}" "$zsh_rc"
    fi
done

BASH_RC="${TARGET_HOME}/.bashrc"
if [[ -f "$BASH_RC" ]]; then
    updated_any="yes"
    configure_nvm_in_profile "$BASH_RC"
    configure_bun_in_profile "$BASH_RC"
    configure_auto_nvm_bash "$BASH_RC"
    chown "${TARGET_USER}:${TARGET_USER}" "$BASH_RC"
fi

if [[ "$updated_any" == "no" ]]; then
    log_warn "No .zshrc or .bashrc found in $TARGET_HOME; skipped shell profile updates."
fi

# -----------------------------------------------------------------------------
# Step 4: Verify Installed Versions & Notify
# -----------------------------------------------------------------------------
log_step "Step 4/4: Verifying installed runtimes & package managers"

as_target bash -c '
    printf "  node : %s\n" "$(node -v)"
    printf "  npm  : %s\n" "$(npm -v)"
    printf "  bun  : %s\n" "$(bun -v)"
    printf "  yarn : %s\n" "$(yarn -v)"
    printf "  pnpm : %s\n" "$(pnpm -v)"
    printf "  pm2  : %s\n" "$(pm2 -v)"
'

if command -v notify-send >/dev/null 2>&1; then
    as_target notify-send "Backend Setup Complete" "Installed Node.js, npm, NVM, Bun, Yarn, pnpm, and PM2." >/dev/null 2>&1 || true
fi

log_ok "Backend setup complete! Log: $LOG_FILE"
log_info "Tip: To auto-start PM2 apps on reboot, run 'pm2 startup' and 'pm2 save' as '$TARGET_USER'."
