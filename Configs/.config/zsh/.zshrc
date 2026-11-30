# Add user configurations here
# For HyDE to not touch your beloved configurations,
# we added 2 files to the project structure:
# 1. ~/.hyde.zshrc - for customizing the shell related hyde configurations
# 2. ~/.zshenv - for updating the zsh environment variables handled by HyDE // this will be modified across updates

#  Plugins 
# oh-my-zsh plugins are loaded  in ~/.hyde.zshrc file, see the file for more information

# python venv auto start hook
autoload -U add-zsh-hook

auto_venv() {
    if [[ -f ".venv/bin/activate" ]]; then
        # Activate if not already active
        if [[ "$VIRTUAL_ENV" != "$PWD/.venv" ]]; then
            source .venv/bin/activate
        fi
    elif [[ -n "$VIRTUAL_ENV" ]]; then
        # Leave the environment when entering a directory without one
        deactivate
    fi
}

auto_nvm() {
    [[ -f "$PWD/.nvmrc" ]] || return

    nvm use >/dev/null 2>&1 || {
        nvm install
        nvm use
    }
}

add-zsh-hook chpwd auto_venv
add-zsh-hook chpwd auto_nvm

# run on shell startup
auto_venv
auto_nvm

#  Aliases 
alias vi=nvim
alias sudo='sudo WAYLAND_DISPLAY=$WAYLAND_DISPLAY XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR '

#  This is your file 
# Add your configurations here
# export EDITOR=nvim
export EDITOR=code

# ssh alias for kitty
alias ssh="kitty +kitten ssh"

# ssh keys

# Start ssh-agent only if one isn't already available
if [[ -z "$SSH_AUTH_SOCK" ]] || ! ssh-add -l >/dev/null 2>&1; then
    eval "$(ssh-agent -s)" >/dev/null 2>&1
fi

ssh-add ~/.ssh/keval-personal 2>/dev/null
ssh-add ~/.ssh/keval-codezee 2>/dev/null
ssh-add ~/.ssh/unknowncat-meow 2>/dev/null

# nvm
source /usr/share/nvm/init-nvm.sh

# flutter
export CHROME_EXECUTABLE=chromium

export PATH="$PATH":"$HOME/.pub-cache/bin"

export PATH=$PATH:/opt/android-sdk/tools/bin

# web
export PATH="/home/keval/.cache/.bun/bin:$PATH"

export ANDROID_AVD_HOME="$HOME/.config/.android/avd"

# gcp vertex setup
export GOOGLE_CLOUD_PROJECT="gemini-argon-513114"
export GOOGLE_APPLICATION_CREDENTIALS="$HOME/.config/gcloud/opencode-key.json"
