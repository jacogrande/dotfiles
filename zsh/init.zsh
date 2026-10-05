# OS detection (used throughout these dotfiles)
[[ "$(uname)" == "Darwin" ]] && export DOTFILES_OS="mac" || export DOTFILES_OS="linux"

# directory jumping: autojump (macOS/brew) or zoxide (linux)
if [[ "$DOTFILES_OS" == "mac" ]]; then
  # autojump (https://github.com/wting/autojump)
  [[ -s $(brew --prefix)/etc/autojump.sh ]] && . $(brew --prefix)/etc/autojump.sh
elif command -v zoxide > /dev/null; then
  eval "$(zoxide init zsh)"
  # keep autojump muscle memory, including -i/-d weight adjustment
  j() {
    case "$1" in
      -i)
        # autojump bumps weight by 10 by default; zoxide add increments by 1
        local weight="${2:-10}"
        if ! [[ "$weight" == <-> ]]; then
          echo "usage: j -i [weight]" >&2; return 1
        fi
        local i
        for (( i = 0; i < weight; i++ )); do zoxide add "$PWD"; done
        zoxide query --list --score | awk -v p=" $PWD" \
          'substr($0, length($0) - length(p) + 1) == p { print $1 ": " substr(p, 2); exit }'
        ;;
      -d)
        # zoxide has no decrement; edit the db interactively instead
        zoxide edit
        ;;
      *)
        z "$@"
        ;;
    esac
  }
fi

# local binaries (claude, user-installed tools)
export PATH="$HOME/.local/bin:$PATH"

# npm path
export PATH=~/.npm-global/bin:$PATH;

# asdf (https://asdf-vm.com/guide/getting-started.html)
# . $HOME/.asdf/asdf.sh
export PATH="${ASDF_DATA_DIR:-$HOME/.asdf}/shims:$PATH"

# nvm (https://github.com/neovim/neovim/wiki/Installing-Neovim)
export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"  # This loads nvm
[ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"  # This loads nvm bash_completion

# starship
# https://starship.rs/guide/#%F0%9F%9A%80-installation
# https://starship.rs/presets/#pure-prompt
command -v starship > /dev/null && eval "$(starship init zsh)"

# fzf
command -v fzf > /dev/null && eval "$(fzf --zsh)"

# fuck
command -v thefuck > /dev/null && eval "$(thefuck --alias)"

# zsh-autosuggestions
if [[ "$DOTFILES_OS" == "mac" ]]; then
  source $(brew --prefix)/share/zsh-autosuggestions/zsh-autosuggestions.zsh
else
  [ -f /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh ] && \
    source /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh
fi

# bat
export BAT_THEME="base16"
