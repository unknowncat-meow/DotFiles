# DotFiles

Personal dotfiles and server bootstrap scripts (Debian/Ubuntu & Arch Linux).

## Run Server Scripts Without Cloning

All scripts in [`scripts/server/`](scripts/server/) support interactive TUI (`whiptail`) and `--non-interactive` modes, and can be executed directly over `curl` without cloning this repository.

> **Note:** Run `setup.sh` and `setup_backend.sh` as `root` (or via `sudo`).

### 1. Server Bootstrap & Hardening (`setup.sh`)
Installs `git`, `ufw` (SSH-only incoming), `wget`, `curl`, `fastfetch`/`neofetch`, `btop`, `neovim`, `vim` (`vi`), `fail2ban`, `tmux`, `sudo`, and `unattended-upgrades` (Debian/Ubuntu), and creates a sudo-enabled user.

```bash
curl -fsSL https://raw.githubusercontent.com/unknowncat-meow/DotFiles/main/scripts/server/setup.sh | sudo bash
```

Non-interactive example:
```bash
curl -fsSL https://raw.githubusercontent.com/unknowncat-meow/DotFiles/main/scripts/server/setup.sh | sudo bash -s -- \
  --non-interactive --user keval --pass 'StrongPasswordHere'
```

### 2. Zsh + Oh My Zsh + Starship (`setup-zsh.sh`)
Installs `zsh`, `fzf`, `eza`, `starship`, Oh My Zsh + plugins (`zsh-autosuggestions`, `zsh-syntax-highlighting`, `zsh-256color`), and fetches clean server configs directly from `Configs/`.

```bash
curl -fsSL https://raw.githubusercontent.com/unknowncat-meow/DotFiles/main/scripts/server/setup-zsh.sh | sudo bash
```

Non-interactive example:
```bash
curl -fsSL https://raw.githubusercontent.com/unknowncat-meow/DotFiles/main/scripts/server/setup-zsh.sh | sudo bash -s -- \
  --non-interactive --user keval
```

### 3. Backend Runtime Setup (`setup_backend.sh`)
Installs Node.js (default `22.x` + LTS via NVM), `npm`, `yarn`, `pnpm`, `pm2`, `bun`, build tools, and adds `auto_nvm` hooks to `.zshrc`/`.bashrc`.

```bash
curl -fsSL https://raw.githubusercontent.com/unknowncat-meow/DotFiles/main/scripts/server/setup_backend.sh | sudo bash
```

Non-interactive example:
```bash
curl -fsSL https://raw.githubusercontent.com/unknowncat-meow/DotFiles/main/scripts/server/setup_backend.sh | sudo bash -s -- \
  --non-interactive --user keval --node-major 22
```

> **Arch Linux note:** `setup_backend.sh` requires `yay` to be installed for `bun-bin` (AUR) and expects a non-root `--user`.
