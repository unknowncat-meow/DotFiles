# Ctrl-R fzf completion (supports fzf >= 0.48 --zsh and older Debian apt packages)
if command -v fzf &>/dev/null; then
    if fzf --zsh &>/dev/null; then
        eval "$(fzf --zsh)"
    else
        [[ -r /usr/share/doc/fzf/examples/key-bindings.zsh ]] && source /usr/share/doc/fzf/examples/key-bindings.zsh
        [[ -r /usr/share/doc/fzf/examples/completion.zsh ]] && source /usr/share/doc/fzf/examples/completion.zsh
    fi
fi
