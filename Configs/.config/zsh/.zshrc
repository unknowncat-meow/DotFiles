# Zsh configuration

export PATH="$HOME/.local/bin:$PATH"

# History
HISTFILE="${HISTFILE:-${ZDOTDIR:-$HOME/.config/zsh}/.zsh_history}"
HISTSIZE=10000
SAVEHIST=10000
setopt HIST_IGNORE_DUPS SHARE_HISTORY

# Completions
fpath=("${ZDOTDIR:-$HOME/.config/zsh}/completions" $fpath)
autoload -Uz compinit
compinit -C

# Oh My Zsh & plugins
export ZSH="${ZSH:-$HOME/.oh-my-zsh}"
plugins=(git sudo)
for p in zsh-256color zsh-autosuggestions zsh-syntax-highlighting; do
  [[ -d "${ZSH_CUSTOM:-$ZSH/custom}/plugins/$p" ]] && plugins+=("$p")
done
if [[ -r "$ZSH/oh-my-zsh.sh" ]]; then
  source "$ZSH/oh-my-zsh.sh"
fi

# Functions & extra completions
for file in "${ZDOTDIR:-$HOME/.config/zsh}/functions/"*.zsh(N); do
  [[ -r "$file" ]] && source "$file"
done
for file in "${ZDOTDIR:-$HOME/.config/zsh}/completions/"*.zsh(N); do
  [[ -r "$file" ]] && source "$file"
done

# Prompt (Starship)
if command -v starship >/dev/null 2>&1; then
  export STARSHIP_CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/starship"
  export STARSHIP_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/starship/starship.toml"
  eval "$(starship init zsh)"
fi

# Auto Python virtualenv & nvm hooks
autoload -U add-zsh-hook

auto_venv() {
  if [[ -f ".venv/bin/activate" ]]; then
    if [[ "$VIRTUAL_ENV" != "$PWD/.venv" ]]; then
      source .venv/bin/activate
    fi
  elif [[ -n "$VIRTUAL_ENV" ]]; then
    deactivate
  fi
}

auto_nvm() {
  [[ -f "$PWD/.nvmrc" ]] || return
  command -v nvm >/dev/null 2>&1 || return
  nvm use >/dev/null 2>&1 || { nvm install && nvm use; }
}

add-zsh-hook chpwd auto_venv
add-zsh-hook chpwd auto_nvm
auto_venv
auto_nvm

# Aliases & Editor
alias vi=nvim
export EDITOR=nvim
