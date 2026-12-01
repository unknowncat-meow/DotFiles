#!/usr/bin/env bash
#
# Server Bootstrap & Hardening Setup Script (TUI)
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

while [[ $# -gt 0 ]]; do
    case "$1" in
        --non-interactive) NON_INTERACTIVE="yes"; shift ;;
        --user)            ARG_USER="$2"; shift 2 ;;
        --pass)            ARG_PASS="$2"; shift 2 ;;
        --ssh-key)         ARG_SSH_KEY="$2"; shift 2 ;;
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

ensure_whiptail() {
    command -v whiptail >/dev/null 2>&1 && return 0
    log_info "Installing whiptail for TUI..."
    case "$OS_FAMILY" in
        debian)
            DEBIAN_FRONTEND=noninteractive apt-get update -qq >> "$LOG_FILE" 2>&1
            DEBIAN_FRONTEND=noninteractive apt-get install -y -qq whiptail >> "$LOG_FILE" 2>&1
            ;;
        arch)
            pacman -Sy --noconfirm --needed libnewt >> "$LOG_FILE" 2>&1
            ;;
    esac
}

# -----------------------------------------------------------------------------
# TUI Helpers
# -----------------------------------------------------------------------------
readonly TUI_TITLE="Server Bootstrap & Hardening Setup"
export NEWT_COLORS='
root=,black
window=white,black
border=cyan,black
title=cyan,black
textbox=white,black
button=black,cyan
actbutton=black,green
entry=white,blue
checkbox=cyan,black
actcheckbox=black,cyan
'

tui_msg()      { whiptail --title "$TUI_TITLE" --msgbox "$1" 15 72 < /dev/tty; }
tui_yesno()    { whiptail --title "$TUI_TITLE" --yesno "$1" 13 72 < /dev/tty; }
tui_input()    { whiptail --title "$TUI_TITLE" --inputbox "$1" 11 72 "${2:-}" < /dev/tty 3>&1 1>&2 2>&3; }
tui_password() { whiptail --title "$TUI_TITLE" --passwordbox "$1" 11 72 < /dev/tty 3>&1 1>&2 2>&3; }

# -----------------------------------------------------------------------------
# Gather Inputs (TUI or --non-interactive)
# -----------------------------------------------------------------------------
NEW_USER="$ARG_USER"
NEW_PASS="$ARG_PASS"
COPY_ROOT_KEYS="no"
PASTED_SSH_KEY="$ARG_SSH_KEY"
EXTRAS_SELECTED='"ssh-hardening" "timesync"'

if [[ "$NON_INTERACTIVE" == "no" ]]; then
    ensure_whiptail

    tui_msg "Welcome to the Server Bootstrap & Hardening Setup!

Detected OS: $OS_NAME ($OS_FAMILY)

This script will:
  1. Update system packages
  2. Install: git, ufw, wget, curl, fastfetch/neofetch, btop,
     neovim, vi (vim), fail2ban, tmux, unattended-upgrades (Debian)
  3. Create your sudo-enabled user account
  4. Configure UFW firewall (deny all incoming except SSH)
  5. Apply optional SSH/time hardening

Full log: $LOG_FILE"

    while true; do
        NEW_USER="$(tui_input "Enter username to create (lowercase, digits, - or _):" "keval")" || {
            log_warn "Cancelled by user."
            exit 0
        }
        if [[ "$NEW_USER" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then
            break
        fi
        tui_msg "Invalid username: '$NEW_USER'. Must match ^[a-z_][a-z0-9_-]{0,31}$."
    done

    while true; do
        pass1="$(tui_password "Enter password for '$NEW_USER':")" || exit 0
        if [[ -z "$pass1" ]]; then
            tui_msg "Password cannot be empty."
            continue
        fi
        pass2="$(tui_password "Confirm password for '$NEW_USER':")" || exit 0
        if [[ "$pass1" == "$pass2" ]]; then
            NEW_PASS="$pass1"
            unset pass1 pass2
            break
        fi
        tui_msg "Passwords did not match. Try again."
    done

    if [[ -f /root/.ssh/authorized_keys ]]; then
        if tui_yesno "Found /root/.ssh/authorized_keys on this server.

Copy root's SSH authorized_keys to /home/$NEW_USER/.ssh/authorized_keys?"; then
            COPY_ROOT_KEYS="yes"
        fi
    fi

    PASTED_SSH_KEY="$(tui_input "Optional: Paste an SSH public key for '$NEW_USER' (leave blank to skip):" "")" || PASTED_SSH_KEY=""

    EXTRAS_SELECTED="$(whiptail --title "$TUI_TITLE" --checklist \
        "Select optional hardening extras (Space to toggle, Enter to confirm):" \
        13 74 3 \
        "ssh-hardening" "Disable root password login (PermitRootLogin prohibit-password)" ON \
        "timesync"      "Enable NTP time synchronization (timedatectl)" ON \
        < /dev/tty 3>&1 1>&2 2>&3)" || exit 0

    if ! tui_yesno "Ready to apply setup:

  OS:            $OS_NAME ($OS_FAMILY)
  User:          $NEW_USER (sudo group: $SUDO_GROUP)
  SSH keys:      copy_root=$COPY_ROOT_KEYS, pasted=$( [[ -n "$PASTED_SSH_KEY" ]] && echo yes || echo no )
  Core packages: git, ufw, wget, curl, fastfetch/neofetch, btop,
                 neovim, vim (vi), fail2ban, tmux (+unattended-upgrades)
  Firewall:      UFW enabled — deny all incoming except SSH
  Extras:        ${EXTRAS_SELECTED:-none}

Proceed?"; then
        log_warn "User declined confirmation."
        exit 0
    fi
    clear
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
user_ssh_dir="/home/${NEW_USER}/.ssh"
auth_keys="${user_ssh_dir}/authorized_keys"
if [[ "$COPY_ROOT_KEYS" == "yes" && -f /root/.ssh/authorized_keys ]] || [[ -n "$PASTED_SSH_KEY" ]]; then
    mkdir -p "$user_ssh_dir"
    touch "$auth_keys"
    if [[ "$COPY_ROOT_KEYS" == "yes" && -f /root/.ssh/authorized_keys ]]; then
        cat /root/.ssh/authorized_keys >> "$auth_keys"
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

log_step "Server setup complete! Log: $LOG_FILE"

if [[ "$NON_INTERACTIVE" == "no" ]]; then
    tui_msg "Server setup finished successfully!

  OS:       $OS_NAME
  User:     $NEW_USER ($SUDO_GROUP)
  Firewall: UFW configured (SSH only incoming)
  Log:      $LOG_FILE

Next:
  Test logging in as '$NEW_USER' in a NEW terminal before closing root:
    ssh $NEW_USER@<server-ip>"
fi
