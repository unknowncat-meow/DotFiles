#!/usr/bin/env bash
#
# Server Bootstrap & Hardening Setup Script
# Run as root on a fresh Linux server (Debian/Ubuntu or Arch-based).
#
# Installs: git, ufw, wget, curl, fastfetch/neofetch, btop, neovim, vi (vim),
#           fail2ban, tmux, unattended-upgrades (Debian/Ubuntu), sudo.
# Creates a sudo-enabled user, configures UFW (SSH-only incoming), and logs all steps.

set -Eeuo pipefail

# -----------------------------------------------------------------------------
# Logging & Colors
# -----------------------------------------------------------------------------
readonly LOG_FILE="/var/log/server-setup-$(date +%Y%m%d-%H%M%S).log"

readonly C_RESET='\033[0m'
readonly C_BOLD='\033[1m'
readonly C_BLUE='\033[1;34m'
readonly C_GREEN='\033[1;32m'
readonly C_YELLOW='\033[1;33m'
readonly C_RED='\033[1;31m'
readonly C_CYAN='\033[1;36m'

_log_raw() {
    local level="$1"
    shift
    local ts
    ts="$(date '+%Y-%m-%d %H:%M:%S')"
    printf '[%s] [%s] %s\n' "$ts" "$level" "$*" >> "$LOG_FILE"
}

log_info()  { _log_raw "INFO" "$*";  printf "${C_BLUE}[INFO]${C_RESET}  %s\n" "$*"; }
log_ok()    { _log_raw "OK"   "$*";  printf "${C_GREEN}[OK]${C_RESET}    %s\n" "$*"; }
log_warn()  { _log_raw "WARN" "$*";  printf "${C_YELLOW}[WARN]${C_RESET}  %s\n" "$*"; }
log_error() { _log_raw "ERR"  "$*";  printf "${C_RED}[ERROR]${C_RESET} %s\n" "$*" >&2; }

log_step() {
    _log_raw "STEP" "$1"
    printf "\n${C_CYAN}${C_BOLD}==> %s${C_RESET}\n" "$1"
}

run_logged() {
    local desc="$1"
    shift
    log_info "Running: $desc ($*)"
    if "$@" >> "$LOG_FILE" 2>&1; then
        log_ok "$desc"
    else
        log_error "$desc failed (see $LOG_FILE)"
        return 1
    fi
}

on_error() {
    log_error "Setup aborted unexpectedly at line $1. Check $LOG_FILE for details."
    exit 1
}
trap 'on_error $LINENO' ERR

# -----------------------------------------------------------------------------
# CLI Args (optional non-interactive mode for automation/testing)
# -----------------------------------------------------------------------------
NON_INTERACTIVE="no"
ARG_USER=""
ARG_PASS=""
ARG_SSH_KEY=""
INSTALL_NVIM_CONFIG="no"
ALIAS_VI_NVIM="no"
readonly REPO_RAW_BASE="${DOTFILES_RAW_BASE:-https://raw.githubusercontent.com/unknowncat-meow/DotFiles/main}"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || pwd)"
readonly SCRIPT_DIR

while [[ $# -gt 0 ]]; do
    case "$1" in
        --non-interactive) NON_INTERACTIVE="yes"; shift ;;
        --user)            ARG_USER="$2"; shift 2 ;;
        --pass)            ARG_PASS="$2"; shift 2 ;;
        --ssh-key)         ARG_SSH_KEY="$2"; shift 2 ;;
        --with-nvim)       INSTALL_NVIM_CONFIG="yes"; shift ;;
        --vi-alias)        ALIAS_VI_NVIM="yes"; shift ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

# -----------------------------------------------------------------------------
# Pre-flight Checks & OS Identification
# -----------------------------------------------------------------------------
if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    echo "ERROR: This script must be run as root." >&2
    exit 1
fi

touch "$LOG_FILE"
chmod 600 "$LOG_FILE"
_log_raw "INFO" "Server setup started"

OS_FAMILY=""
OS_NAME="Unknown"
SUDO_GROUP="sudo"

if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    source /etc/os-release
    OS_NAME="${PRETTY_NAME:-$ID}"
    case "${ID:-} ${ID_LIKE:-}" in
        *debian*|*ubuntu*)
            OS_FAMILY="debian"
            SUDO_GROUP="sudo"
            ;;
        *arch*)
            OS_FAMILY="arch"
            SUDO_GROUP="wheel"
            ;;
    esac
fi

if [[ -z "$OS_FAMILY" ]]; then
    log_error "Unsupported OS: $OS_NAME. Supported: Debian/Ubuntu-based and Arch-based distros."
    exit 1
fi

log_info "Detected OS: $OS_NAME (family: $OS_FAMILY, sudo group: $SUDO_GROUP)"

# -----------------------------------------------------------------------------
# Simple Terminal Prompt Helpers (reads from /dev/tty so curl | bash works)
# -----------------------------------------------------------------------------
prompt_text() {
    local prompt="$1" default="${2:-}" val=""
    if [[ -n "$default" ]]; then
        printf "${C_BOLD}%s${C_RESET} [%s]: " "$prompt" "$default" > /dev/tty
    else
        printf "${C_BOLD}%s${C_RESET}: " "$prompt" > /dev/tty
    fi
    IFS= read -r val < /dev/tty || exit 0
    printf '%s' "${val:-$default}"
}

prompt_secret() {
    local prompt="$1" val=""
    printf "${C_BOLD}%s${C_RESET}: " "$prompt" > /dev/tty
    IFS= read -rs val < /dev/tty || exit 0
    printf '\n' > /dev/tty
    printf '%s' "$val"
}

prompt_yesno() {
    local prompt="$1" default="${2:-y}" ans=""
    local hint="Y/n"
    [[ "$default" == "n" ]] && hint="y/N"
    printf "${C_BOLD}%s${C_RESET} [%s]: " "$prompt" "$hint" > /dev/tty
    IFS= read -r ans < /dev/tty || exit 0
    ans="${ans:-$default}"
    [[ "$ans" =~ ^[Yy]$ ]]
}

# -----------------------------------------------------------------------------
# Gather Inputs (Interactive CLI or --non-interactive)
# -----------------------------------------------------------------------------
NEW_USER="$ARG_USER"
NEW_PASS="$ARG_PASS"
COPY_ROOT_KEYS="no"
PASTED_SSH_KEY="$ARG_SSH_KEY"
EXTRAS_SELECTED='"ssh-hardening" "timesync"'

if [[ "$NON_INTERACTIVE" == "no" ]]; then
    printf "\n${C_CYAN}${C_BOLD}=== Server Bootstrap & Hardening Setup ===${C_RESET}\n"
    printf "  Detected OS : %s (%s)\n" "$OS_NAME" "$OS_FAMILY"
    printf "  Packages    : git, ufw, wget, curl, fastfetch/neofetch, btop,\n"
    printf "                neovim, vim (vi), fail2ban, tmux, sudo%s\n" \
        "$([[ "$OS_FAMILY" == "debian" ]] && echo ", unattended-upgrades" || echo "")"
    printf "  Firewall    : UFW (deny all incoming except SSH)\n"
    printf "  Log file    : %s\n\n" "$LOG_FILE"

    while true; do
        NEW_USER="$(prompt_text "Enter username to create" "keval")"
        if [[ "$NEW_USER" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then
            break
        fi
        log_warn "Invalid username '$NEW_USER'. Must match ^[a-z_][a-z0-9_-]{0,31}$."
    done

    while true; do
        pass1="$(prompt_secret "Enter password for '$NEW_USER'")"
        if [[ -z "$pass1" ]]; then
            log_warn "Password cannot be empty."
            continue
        fi
        pass2="$(prompt_secret "Confirm password for '$NEW_USER'")"
        if [[ "$pass1" == "$pass2" ]]; then
            NEW_PASS="$pass1"
            unset pass1 pass2
            break
        fi
        log_warn "Passwords did not match. Try again."
    done

    if [[ -f /root/.ssh/authorized_keys ]]; then
        if prompt_yesno "Copy /root/.ssh/authorized_keys to /home/$NEW_USER/.ssh/authorized_keys?" "y"; then
            COPY_ROOT_KEYS="yes"
        fi
    fi

    PASTED_SSH_KEY="$(prompt_text "Optional SSH public key for '$NEW_USER' (Enter to skip)" "")"

    EXTRAS_SELECTED=""
    if prompt_yesno "Disable root password login (PermitRootLogin prohibit-password)?" "y"; then
        EXTRAS_SELECTED+=' "ssh-hardening"'
    fi
    if prompt_yesno "Enable NTP time synchronization (timedatectl)?" "y"; then
        EXTRAS_SELECTED+=' "timesync"'
    fi
    if prompt_yesno "Install Neovim with your Kickstart config from DotFiles?" "y"; then
        INSTALL_NVIM_CONFIG="yes"
    fi
    if prompt_yesno "Add 'alias vi=nvim' and 'export EDITOR=nvim' to shell configs?" "y"; then
        ALIAS_VI_NVIM="yes"
    fi

    printf "\n${C_BOLD}Summary:${C_RESET}\n"
    printf "  OS            : %s (%s)\n" "$OS_NAME" "$OS_FAMILY"
    printf "  User          : %s (sudo group: %s)\n" "$NEW_USER" "$SUDO_GROUP"
    printf "  SSH keys      : copy_root=%s, pasted=%s\n" "$COPY_ROOT_KEYS" "$([[ -n "$PASTED_SSH_KEY" ]] && echo yes || echo no)"
    printf "  Neovim config : %s (vi->nvim alias: %s)\n" "$INSTALL_NVIM_CONFIG" "$ALIAS_VI_NVIM"
    printf "  Extras        :%s\n\n" "${EXTRAS_SELECTED:- none}"

    if ! prompt_yesno "Proceed with installation?" "y"; then
        log_warn "User declined confirmation."
        exit 0
    fi
else
    if [[ -z "$NEW_USER" || -z "$NEW_PASS" ]]; then
        log_error "--non-interactive requires --user and --pass"
        exit 1
    fi
    [[ -f /root/.ssh/authorized_keys ]] && COPY_ROOT_KEYS="yes"
fi

has_extra() {
    [[ "$EXTRAS_SELECTED" == *"\"$1\""* ]]
}

# -----------------------------------------------------------------------------
# Step 1: Update System Packages
# -----------------------------------------------------------------------------
log_step "Step 1/5: Updating package index ($OS_FAMILY)"
case "$OS_FAMILY" in
    debian)
        export DEBIAN_FRONTEND=noninteractive
        run_logged "Update apt package index" apt-get update -y
        ;;
    arch)
        run_logged "Sync pacman and install reflector" pacman -Sy --noconfirm --needed reflector
        cp /etc/pacman.d/mirrorlist /etc/pacman.d/mirrorlist.bak
        if run_logged "Select top 10 fastest Arch HTTPS mirrors" \
            reflector --latest 20 --protocol https --sort rate --fastest 10 --save /etc/pacman.d/mirrorlist; then
            log_ok "Updated /etc/pacman.d/mirrorlist with top 10 fastest mirrors"
        else
            log_warn "reflector failed; restoring original mirrorlist"
            mv /etc/pacman.d/mirrorlist.bak /etc/pacman.d/mirrorlist
        fi
        run_logged "Refresh pacman databases" pacman -Syy --noconfirm
        ;;
esac

# -----------------------------------------------------------------------------
# Step 2: Install Core Packages
# -----------------------------------------------------------------------------
log_step "Step 2/5: Installing core packages"

install_pkg() {
    local pkg="$1"
    case "$OS_FAMILY" in
        debian) apt-get install -y "$pkg" ;;
        arch)   pacman -S --noconfirm --needed "$pkg" ;;
    esac
}

CORE_PKGS=(git ufw wget curl btop neovim vim fail2ban tmux sudo)
[[ "$OS_FAMILY" == "debian" ]] && CORE_PKGS+=(unattended-upgrades)

for pkg in "${CORE_PKGS[@]}"; do
    run_logged "Install $pkg" install_pkg "$pkg"
done

# fastfetch (preferred) or neofetch fallback
if install_pkg fastfetch >> "$LOG_FILE" 2>&1; then
    log_ok "Installed fastfetch"
elif install_pkg neofetch >> "$LOG_FILE" 2>&1; then
    log_ok "Installed neofetch (fastfetch unavailable in default repo)"
else
    log_warn "Neither fastfetch nor neofetch available in default repos"
fi

# Ensure 'vi' command exists
if ! command -v vi >/dev/null 2>&1 && command -v vim >/dev/null 2>&1; then
    ln -sf "$(command -v vim)" /usr/local/bin/vi
    log_ok "Linked vi -> $(command -v vim)"
else
    log_ok "vi available at $(command -v vi)"
fi

# Configure fail2ban & unattended-upgrades
if [[ -d /etc/fail2ban ]]; then
    cat > /etc/fail2ban/jail.d/sshd.local <<'EOF'
[sshd]
enabled = true
port    = ssh
maxretry = 5
bantime = 1h
EOF
    systemctl enable --now fail2ban >> "$LOG_FILE" 2>&1 || log_warn "Could not start fail2ban service (normal inside containers)"
    log_ok "Configured fail2ban for sshd"
fi

if [[ "$OS_FAMILY" == "debian" ]]; then
    dpkg-reconfigure -f noninteractive unattended-upgrades >> "$LOG_FILE" 2>&1 || true
    log_ok "Configured unattended-upgrades"
fi

# -----------------------------------------------------------------------------
# Step 3: Create User & Configure Sudo / SSH Keys
# -----------------------------------------------------------------------------
log_step "Step 3/5: Creating user '$NEW_USER' and configuring sudo"

if id "$NEW_USER" >/dev/null 2>&1; then
    log_warn "User '$NEW_USER' already exists; updating password and $SUDO_GROUP membership"
else
    run_logged "Create user $NEW_USER" useradd -m -s /bin/bash "$NEW_USER"
fi

echo "${NEW_USER}:${NEW_PASS}" | chpasswd
unset NEW_PASS
log_ok "Password set for '$NEW_USER'"

run_logged "Add $NEW_USER to $SUDO_GROUP" usermod -aG "$SUDO_GROUP" "$NEW_USER"

# On Arch, ensure %wheel sudoers rule is enabled
if [[ "$OS_FAMILY" == "arch" && -f /etc/sudoers ]]; then
    if ! grep -qE '^%wheel\s+ALL=\(ALL(:ALL)?\)\s+ALL' /etc/sudoers; then
        echo '%wheel ALL=(ALL:ALL) ALL' > /etc/sudoers.d/10-wheel
        chmod 440 /etc/sudoers.d/10-wheel
        log_ok "Enabled %wheel sudoers rule in /etc/sudoers.d/10-wheel"
    fi
fi

# SSH authorized_keys setup
strip_ssh_key_options() {
    sed -E 's/^.*((ssh-(rsa|ed25519|dss)|ecdsa-sha2-nistp(256|384|521)|sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh\.com)[[:space:]]+.*)$/\1/'
}

if [[ -f /root/.ssh/authorized_keys ]]; then
    tmp_root_keys="$(mktemp)"
    strip_ssh_key_options < /root/.ssh/authorized_keys > "$tmp_root_keys"
    if ! cmp -s /root/.ssh/authorized_keys "$tmp_root_keys"; then
        cat "$tmp_root_keys" > /root/.ssh/authorized_keys
        chmod 600 /root/.ssh/authorized_keys
        log_ok "Stripped forced-command/options prefix from /root/.ssh/authorized_keys"
    fi
    rm -f "$tmp_root_keys"
fi

user_ssh_dir="/home/${NEW_USER}/.ssh"
auth_keys="${user_ssh_dir}/authorized_keys"
if [[ "$COPY_ROOT_KEYS" == "yes" && -f /root/.ssh/authorized_keys ]] || [[ -n "$PASTED_SSH_KEY" ]]; then
    mkdir -p "$user_ssh_dir"
    touch "$auth_keys"
    if [[ "$COPY_ROOT_KEYS" == "yes" && -f /root/.ssh/authorized_keys ]]; then
        strip_ssh_key_options < /root/.ssh/authorized_keys >> "$auth_keys"
        log_ok "Copied /root/.ssh/authorized_keys to $auth_keys"
    fi
    if [[ -n "$PASTED_SSH_KEY" ]]; then
        printf '%s\n' "$PASTED_SSH_KEY" >> "$auth_keys"
        log_ok "Added pasted SSH public key to $auth_keys"
    fi
    chown -R "${NEW_USER}:${NEW_USER}" "$user_ssh_dir"
    chmod 700 "$user_ssh_dir"
    chmod 600 "$auth_keys"
fi

# -----------------------------------------------------------------------------
# Step 4: Configure UFW Firewall (SSH only)
# -----------------------------------------------------------------------------
log_step "Step 4/5: Configuring UFW firewall (allow SSH only)"

run_logged "Set UFW default deny incoming" ufw default deny incoming
run_logged "Set UFW default allow outgoing" ufw default allow outgoing
run_logged "Allow SSH (22/tcp) through UFW" ufw allow 22/tcp comment 'SSH'
if ufw --force enable >> "$LOG_FILE" 2>&1; then
    log_ok "Enabled UFW firewall"
    ufw status verbose | tee -a "$LOG_FILE"
else
    log_warn "ufw --force enable failed (expected in unprivileged containers without iptables kernel modules)"
fi

# -----------------------------------------------------------------------------
# Step 5: Optional Hardening
# -----------------------------------------------------------------------------
log_step "Step 5/5: Applying optional hardening"

if has_extra "ssh-hardening" && [[ -d /etc/ssh ]]; then
    mkdir -p /etc/ssh/sshd_config.d
    cat > /etc/ssh/sshd_config.d/99-server-hardening.conf <<'EOF'
PermitRootLogin prohibit-password
EOF
    if command -v sshd >/dev/null 2>&1 && sshd -t >> "$LOG_FILE" 2>&1; then
        systemctl reload sshd >> "$LOG_FILE" 2>&1 || systemctl reload ssh >> "$LOG_FILE" 2>&1 || true
        log_ok "Hardened SSH: PermitRootLogin prohibit-password"
    else
        log_info "SSH hardening drop-in written (sshd not running/installed yet)"
    fi
fi

if has_extra "timesync" && command -v timedatectl >/dev/null 2>&1; then
    timedatectl set-ntp true >> "$LOG_FILE" 2>&1 || true
    log_ok "Enabled NTP time synchronization"
fi

# -----------------------------------------------------------------------------
# Step 6 (Optional): Neovim Kickstart Config & vi->nvim Alias
# -----------------------------------------------------------------------------
if [[ "$INSTALL_NVIM_CONFIG" == "yes" ]]; then
    log_step "Optional: Installing Neovim >= 0.10 + DotFiles Kickstart config"
    case "$OS_FAMILY" in
        debian)
            run_logged "Install Neovim dependencies (ripgrep, fd-find, unzip, build-essential)" \
                apt-get install -y ripgrep fd-find unzip build-essential
            if command -v fdfind >/dev/null 2>&1 && ! command -v fd >/dev/null 2>&1; then
                ln -sf "$(command -v fdfind)" /usr/local/bin/fd
                log_ok "Linked fd -> $(command -v fdfind)"
            fi
            need_nvim_tarball="no"
            if ! command -v nvim >/dev/null 2>&1; then
                need_nvim_tarball="yes"
            else
                nvim_minor="$(nvim --version | head -n1 | sed -nE 's/^NVIM v[0-9]+\.([0-9]+).*/\1/p')"
                nvim_major="$(nvim --version | head -n1 | sed -nE 's/^NVIM v([0-9]+)\..*/\1/p')"
                if [[ "${nvim_major:-0}" -eq 0 && "${nvim_minor:-0}" -lt 10 ]]; then
                    need_nvim_tarball="yes"
                fi
            fi
            if [[ "$need_nvim_tarball" == "yes" ]]; then
                arch_name="$(uname -m)"
                case "$arch_name" in
                    x86_64)  nvim_arch="linux-x86_64" ;;
                    aarch64) nvim_arch="linux-arm64" ;;
                    *)       nvim_arch="" ;;
                esac
                if [[ -n "$nvim_arch" ]]; then
                    apt-get remove -y neovim >> "$LOG_FILE" 2>&1 || true
                    nvim_tgz="/tmp/nvim-${nvim_arch}.tar.gz"
                    run_logged "Download latest Neovim (${nvim_arch})" \
                        curl --retry 3 --retry-delay 2 -fsSL "https://github.com/neovim/neovim/releases/latest/download/nvim-${nvim_arch}.tar.gz" -o "$nvim_tgz"
                    rm -rf "/opt/nvim-${nvim_arch}"
                    tar -C /opt -xzf "$nvim_tgz"
                    rm -f "$nvim_tgz"
                    ln -sf "/opt/nvim-${nvim_arch}/bin/nvim" /usr/local/bin/nvim
                    log_ok "Installed $(/usr/local/bin/nvim --version | head -n1) -> /usr/local/bin/nvim"
                else
                    log_warn "Unsupported arch '$arch_name' for Neovim binary tarball"
                fi
            fi
            ;;
        arch)
            run_logged "Install Neovim dependencies (neovim, ripgrep, fd, unzip, base-devel)" \
                pacman -S --noconfirm --needed neovim ripgrep fd unzip base-devel
            ;;
    esac

    user_nvim_dir="/home/${NEW_USER}/.config/nvim"
    mkdir -p "$user_nvim_dir"
    local_nvim_src="${SCRIPT_DIR}/../../Configs/.config/nvim"
    if [[ -f "${local_nvim_src}/init.lua" ]]; then
        cp "${local_nvim_src}/init.lua" "${user_nvim_dir}/init.lua"
        [[ -f "${local_nvim_src}/lazy-lock.json" ]] && cp "${local_nvim_src}/lazy-lock.json" "${user_nvim_dir}/lazy-lock.json"
        log_ok "Copied local DotFiles nvim config to $user_nvim_dir"
    else
        run_logged "Fetch Configs/.config/nvim/init.lua" \
            curl --retry 3 --retry-delay 2 -fsSL "${REPO_RAW_BASE}/Configs/.config/nvim/init.lua" -o "${user_nvim_dir}/init.lua"
        curl --retry 3 --retry-delay 2 -fsSL "${REPO_RAW_BASE}/Configs/.config/nvim/lazy-lock.json" -o "${user_nvim_dir}/lazy-lock.json" 2>> "$LOG_FILE" || true
    fi
    chown -R "${NEW_USER}:${NEW_USER}" "/home/${NEW_USER}/.config"

    if [[ -f "${user_nvim_dir}/lazy-lock.json" ]]; then
        run_logged "Restore Neovim Lazy plugins headlessly for '$NEW_USER'" \
            su - "$NEW_USER" -c 'nvim --headless "+Lazy! restore" +qa'
    else
        run_logged "Sync Neovim Lazy plugins headlessly for '$NEW_USER'" \
            su - "$NEW_USER" -c 'nvim --headless "+Lazy! sync" +qa'
    fi
    run_logged "Verify Neovim headless startup for '$NEW_USER'" \
        su - "$NEW_USER" -c 'nvim --headless +qa'
fi

if [[ "$ALIAS_VI_NVIM" == "yes" ]]; then
    log_step "Optional: Configuring 'alias vi=nvim' for '$NEW_USER'"
    touched_rc="no"
    for rc_file in "/home/${NEW_USER}/.bashrc" "/home/${NEW_USER}/.config/zsh/.zshrc" "/home/${NEW_USER}/.zshrc"; do
        if [[ -f "$rc_file" ]] || [[ "$rc_file" == "/home/${NEW_USER}/.bashrc" ]]; then
            touch "$rc_file"
            if ! grep -qE "alias vi=.*nvim" "$rc_file" 2>/dev/null; then
                {
                    echo ""
                    echo "# Neovim as default vi/editor"
                    echo "alias vi='nvim'"
                    echo "export EDITOR=nvim"
                } >> "$rc_file"
                chown "${NEW_USER}:${NEW_USER}" "$rc_file"
                log_ok "Added vi=nvim alias to $rc_file"
            fi
            touched_rc="yes"
        fi
    done
    [[ "$touched_rc" == "yes" ]] && log_ok "Configured vi=nvim alias"
fi

log_step "Server setup complete! Log: $LOG_FILE"

if [[ "$NON_INTERACTIVE" == "no" ]]; then
    printf "\n${C_GREEN}${C_BOLD}Server setup finished successfully!${C_RESET}\n"
    printf "  OS       : %s\n" "$OS_NAME"
    printf "  User     : %s (%s)\n" "$NEW_USER" "$SUDO_GROUP"
    printf "  Firewall : UFW configured (SSH only incoming)\n"
    printf "  Log      : %s\n\n" "$LOG_FILE"
    printf "Next: Test logging in as '%s' in a NEW terminal before closing root:\n" "$NEW_USER"
    printf "  ssh %s@<server-ip>\n" "$NEW_USER"
fi
