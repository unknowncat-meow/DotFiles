#!/usr/bin/env bash
#
# Zsh + Oh My Zsh + Starship Server Setup Script
# Supports Debian/Ubuntu and Arch-based distros.
# Installs zsh, fzf, eza, starship, Oh My Zsh + plugins, and deploys clean
# server-ready zsh configs from this DotFiles repo.

set -Eeuo pipefail

readonly REPO_RAW_BASE="${DOTFILES_RAW_BASE:-https://raw.githubusercontent.com/unknowncat-meow/DotFiles/main}"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || pwd)"
TMP_CONFIGS_DIR=""
if [[ -d "${SCRIPT_DIR}/../../Configs/.config/zsh" ]]; then
    DOTFILES_CONFIGS="$(cd -- "${SCRIPT_DIR}/../../Configs" && pwd)"
else
    DOTFILES_CONFIGS=""
fi
readonly SCRIPT_DIR REPO_RAW_BASE

readonly C_RESET='\033[0m'
readonly C_BOLD='\033[1m'
readonly C_BLUE='\033[1;34m'
readonly C_GREEN='\033[1;32m'
readonly C_YELLOW='\033[1;33m'
readonly C_RED='\033[1;31m'
readonly C_CYAN='\033[1;36m'

LOG_FILE="/tmp/zsh-setup-$(date +%Y%m%d-%H%M%S).log"
touch "$LOG_FILE"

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

cleanup_tmp() {
    [[ -n "$TMP_CONFIGS_DIR" && -d "$TMP_CONFIGS_DIR" ]] && rm -rf "$TMP_CONFIGS_DIR"
}
trap cleanup_tmp EXIT
trap 'log_error "Zsh setup failed at line $LINENO (see $LOG_FILE)"; exit 1' ERR

# -----------------------------------------------------------------------------
# CLI Args
# -----------------------------------------------------------------------------
NON_INTERACTIVE="no"
TARGET_USER=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --non-interactive) NON_INTERACTIVE="yes"; shift ;;
        --user)            TARGET_USER="$2"; shift 2 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
done

# -----------------------------------------------------------------------------
# OS Detection & Privilege Helper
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
# Interactive CLI Prompt (if not --non-interactive)
# -----------------------------------------------------------------------------
if [[ "$NON_INTERACTIVE" == "no" ]]; then
    printf "\n${C_CYAN}${C_BOLD}=== Zsh Server Setup ===${C_RESET}\n"
    printf "  Detected OS : %s (%s)\n" "$OS_NAME" "$OS_FAMILY"
    printf "  Log file    : %s\n\n" "$LOG_FILE"
    printf "${C_BOLD}Enter target user for Zsh setup${C_RESET} [%s]: " "$TARGET_USER" > /dev/tty
    IFS= read -r _input_user < /dev/tty || exit 0
    TARGET_USER="${_input_user:-$TARGET_USER}"
    printf "${C_BOLD}Install Zsh + Oh My Zsh + Starship + fzf + eza for '%s'?${C_RESET} [Y/n]: " "$TARGET_USER" > /dev/tty
    IFS= read -r _confirm < /dev/tty || exit 0
    _confirm="${_confirm:-y}"
    [[ "$_confirm" =~ ^[Yy]$ ]] || exit 0
fi

if ! id "$TARGET_USER" >/dev/null 2>&1; then
    log_error "User '$TARGET_USER' does not exist."
    exit 1
fi

TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
BIN_DIR="/usr/local/bin"
if [[ "${EUID:-$(id -u)}" -ne 0 ]] && ! sudo -n true 2>/dev/null; then
    BIN_DIR="${TARGET_HOME}/.local/bin"
fi

log_info "Detected OS: $OS_NAME ($OS_FAMILY) | Target user: $TARGET_USER ($TARGET_HOME)"

# -----------------------------------------------------------------------------
# Step 1: Install Zsh, Git, Curl, fzf, eza, Starship
# -----------------------------------------------------------------------------
log_step "Step 1/4: Installing zsh, fzf, eza, and starship ($OS_FAMILY)"

case "$OS_FAMILY" in
    arch)
        run_logged "Sync pacman and install zsh packages" \
            run_priv pacman -Sy --noconfirm --needed zsh git curl fzf eza starship
        ;;
    debian)
        export DEBIAN_FRONTEND=noninteractive
        run_logged "Update apt package index" run_priv apt-get update -y
        run_logged "Install zsh, git, curl, fzf" run_priv apt-get install -y zsh git curl fzf

        # Debian 12 apt ships fzf 0.38 which lacks --zsh; upgrade to latest GitHub release
        if ! fzf --zsh >/dev/null 2>&1; then
            arch_name="$(uname -m)"
            case "$arch_name" in
                x86_64)  fzf_arch="linux_amd64" ;;
                aarch64) fzf_arch="linux_arm64" ;;
                *)       fzf_arch="" ;;
            esac
            if [[ -n "$fzf_arch" ]]; then
                fzf_ver="$(curl -s https://api.github.com/repos/junegunn/fzf/releases/latest | grep -Po '"tag_name": "v?\K[^"]*')"
                if [[ -n "$fzf_ver" ]]; then
                    run_logged "Upgrade fzf to v${fzf_ver} (supports --zsh)" bash -c "curl -sL 'https://github.com/junegunn/fzf/releases/download/v${fzf_ver}/fzf-${fzf_ver}-${fzf_arch}.tar.gz' | tar -C /tmp -xz fzf && $( [[ "${EUID:-$(id -u)}" -eq 0 ]] && echo "" || echo "sudo " )install -m 0755 /tmp/fzf '$BIN_DIR/fzf' && rm -f /tmp/fzf"
                fi
            fi
        fi

        if ! command -v starship >/dev/null 2>&1; then
            run_logged "Install starship" bash -c "curl -sS https://starship.rs/install.sh | $( [[ "${EUID:-$(id -u)}" -eq 0 ]] && echo "" || echo "sudo " )sh -s -- -y -b '$BIN_DIR'"
        else
            log_ok "starship already installed"
        fi

        if ! command -v eza >/dev/null 2>&1; then
            arch_name="$(uname -m)"
            case "$arch_name" in
                x86_64)  eza_target="x86_64-unknown-linux-gnu" ;;
                aarch64) eza_target="aarch64-unknown-linux-gnu" ;;
                *)       eza_target="" ;;
            esac
            if [[ -n "$eza_target" ]]; then
                eza_ver="$(curl -s https://api.github.com/repos/eza-community/eza/releases/latest | grep -Po '"tag_name": "v?\K[^"]*')"
                run_logged "Install eza v${eza_ver}" bash -c "curl -sL 'https://github.com/eza-community/eza/releases/download/v${eza_ver}/eza_${eza_target}.tar.gz' | tar -C /tmp -xz && $( [[ "${EUID:-$(id -u)}" -eq 0 ]] && echo "" || echo "sudo " )install -m 0755 /tmp/eza '$BIN_DIR/eza' && rm -f /tmp/eza"
            else
                log_warn "Skipping eza binary install on unsupported arch: $arch_name"
            fi
        else
            log_ok "eza already installed"
        fi
        ;;
esac

# -----------------------------------------------------------------------------
# Step 2: Install Oh My Zsh & Plugins
# -----------------------------------------------------------------------------
log_step "Step 2/4: Installing Oh My Zsh and plugins"

as_target() {
    if [[ "$(id -un)" == "$TARGET_USER" ]]; then
        "$@"
    else
        su -s /bin/bash "$TARGET_USER" -c "$(printf '%q ' "$@")"
    fi
}

OMZ_DIR="${TARGET_HOME}/.oh-my-zsh"
if [[ ! -d "$OMZ_DIR" ]]; then
    run_logged "Clone Oh My Zsh" as_target git clone --depth=1 https://github.com/ohmyzsh/ohmyzsh.git "$OMZ_DIR"
else
    log_ok "Oh My Zsh already present at $OMZ_DIR"
fi

OMZ_PLUGINS="${OMZ_DIR}/custom/plugins"
as_target mkdir -p "$OMZ_PLUGINS"

clone_plugin() {
    local name="$1" url="$2"
    if [[ ! -d "${OMZ_PLUGINS}/${name}" ]]; then
        run_logged "Clone plugin $name" as_target git clone --depth=1 "$url" "${OMZ_PLUGINS}/${name}"
    else
        log_ok "Plugin $name already present"
    fi
}

clone_plugin "zsh-autosuggestions"     "https://github.com/zsh-users/zsh-autosuggestions.git"
clone_plugin "zsh-syntax-highlighting" "https://github.com/zsh-users/zsh-syntax-highlighting.git"
clone_plugin "zsh-256color"            "https://github.com/chrissicool/zsh-256color.git"

# -----------------------------------------------------------------------------
# Step 3: Deploy Clean Server Zsh & Starship Configs
# -----------------------------------------------------------------------------
log_step "Step 3/4: Deploying clean Zsh & Starship configs"

ZCONF_DIR="${TARGET_HOME}/.config/zsh"
SCONF_DIR="${TARGET_HOME}/.config/starship"
as_target mkdir -p "$ZCONF_DIR" "$SCONF_DIR" "${ZCONF_DIR}/completions" "${ZCONF_DIR}/functions"

if [[ -z "$DOTFILES_CONFIGS" ]]; then
    TMP_CONFIGS_DIR="$(mktemp -d)"
    DOTFILES_CONFIGS="$TMP_CONFIGS_DIR"
    log_info "No local Configs directory found; fetching configs from $REPO_RAW_BASE"
    mkdir -p \
        "${DOTFILES_CONFIGS}/.config/zsh/functions" \
        "${DOTFILES_CONFIGS}/.config/zsh/completions" \
        "${DOTFILES_CONFIGS}/.config/starship"
    for rel_path in \
        ".zshenv" \
        ".config/zsh/.zshrc" \
        ".config/zsh/functions/eza.zsh" \
        ".config/zsh/functions/fzf.zsh" \
        ".config/zsh/completions/fzf.zsh" \
        ".config/starship/starship.toml"
    do
        run_logged "Fetch Configs/${rel_path}" \
            curl --retry 3 --retry-delay 2 -fsSL "${REPO_RAW_BASE}/Configs/${rel_path}" -o "${DOTFILES_CONFIGS}/${rel_path}"
    done
fi

cp "${DOTFILES_CONFIGS}/.zshenv" "${TARGET_HOME}/.zshenv"
cp "${DOTFILES_CONFIGS}/.config/zsh/.zshrc" "${ZCONF_DIR}/.zshrc"
cp "${DOTFILES_CONFIGS}/.config/zsh/functions/eza.zsh" "${ZCONF_DIR}/functions/"
cp "${DOTFILES_CONFIGS}/.config/zsh/functions/fzf.zsh" "${ZCONF_DIR}/functions/"
cp "${DOTFILES_CONFIGS}/.config/zsh/completions/fzf.zsh" "${ZCONF_DIR}/completions/"
cp "${DOTFILES_CONFIGS}/.config/starship/starship.toml" "${SCONF_DIR}/starship.toml"

if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    chown -R "${TARGET_USER}:${TARGET_USER}" "${TARGET_HOME}/.zshenv" "${TARGET_HOME}/.config"
fi
log_ok "Deployed clean Zsh & Starship configs to $TARGET_HOME"

# -----------------------------------------------------------------------------
# Step 4: Set Zsh as Default Shell
# -----------------------------------------------------------------------------
log_step "Step 4/4: Setting Zsh as default shell for '$TARGET_USER'"

ZSH_BIN="$(command -v zsh)"
if [[ -n "$ZSH_BIN" ]]; then
    run_logged "Set default shell to $ZSH_BIN" run_priv chsh -s "$ZSH_BIN" "$TARGET_USER"
fi

log_step "Zsh setup complete for '$TARGET_USER'! Log: $LOG_FILE"
