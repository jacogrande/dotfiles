# git
gc() { [[ $# -eq 0 ]] && git commit || git commit -m "$*"; }
alias gs='git status -sb'
alias ga='git add'
alias gps='git push'
alias gpl='git pull'
alias gr='git restore'
alias gco='git checkout'
alias gm='git checkout main'

# claude
alias c='claude --dangerously-skip-permissions'
if [[ "$(uname)" == "Darwin" ]]; then
  alias mcp="vim ~/Library/'Application Support'/Claude/claude_desktop_config.json"
else
  alias mcp="vim ~/.config/Claude/claude_desktop_config.json"
fi

# nvim
alias vim='nvim'

# python
alias python='python3'

# system
alias mv="mv -i" # prompt for confirmation before overwrites
alias cp="cp -i" # prompt for confirmation before overwrites
if [[ "$(uname)" == "Darwin" ]]; then
  alias myip="ifconfig en0 | grep inet | grep -v inet6 | cut -d ' ' -f2"
else
  alias myip="ip -4 -o addr show scope global | awk '{print \$4}' | cut -d/ -f1"
fi
alias back='cd "$OLDPWD"'
alias home="cd ~"

# kitty
alias ssh="kitten ssh"
alias ktheme="$HOME/.config/dotfiles/kitty/theme-switcher.sh"
alias ktls="ktheme list"
alias ktd="ktheme dark"
alias ktl="ktheme light"
alias ktr="ktheme auto"
alias ktcurrent="grep -m 1 'name:' $HOME/.config/dotfiles/kitty/current-theme.conf | sed 's/^## name: *//'"

# lsd
alias ls="lsd"
alias lss="lsd --blocks name,size" # display file size

# pnpm
alias p="pnpm"

# macOS timeout (not available by default; linux has coreutils timeout)
if ! command -v timeout > /dev/null; then
  function timeout() { perl -e 'alarm shift; exec @ARGV' "$@"; }
fi

# clipboard shim: pbcopy/pbpaste everywhere (wayland via wl-clipboard)
if ! command -v pbcopy > /dev/null && command -v wl-copy > /dev/null; then
  alias pbcopy='wl-copy'
  alias pbpaste='wl-paste'
fi

# copy file contents to clipboard
function copy() {
    if [[ $# -eq 0 ]]; then
        echo "Usage: copy <filename>"
        return 1
    fi

    if [[ ! -f "$1" ]]; then
        echo "Error: File '$1' not found"
        return 1
    fi

    cat "$1" | pbcopy
    echo "Copied contents of '$1' to clipboard"
}

# open the daily note for a given `date -d` spec in yggdrasil (created from the daily template if missing)
function _open_daily_note() {
    local vault="$HOME/Projects/yggdrasil"
    local day="$(date -d "$1" +%Y-%m-%d)" || return 1
    local daily_dir="$vault/Inbox/Daily"
    local template="$vault/System/Schemas/daily-template.md"
    local file="$daily_dir/$day.md"
    mkdir -p "$daily_dir"

    if [[ ! -e "$file" ]]; then
        if [[ -f "$template" ]]; then
            # fill in the Templater date tags, since Templater only runs inside Obsidian
            sed -e "s/<% tp.date.now(\"YYYY-MM-DD dddd\") %>/$(date -d "$day" '+%Y-%m-%d %A')/g" \
                -e "s/<% tp.date.now(\"YYYY-MM-DD\") %>/$day/g" \
                "$template" > "$file"
        else
            print -u2 "note: template not found at $template, creating empty note"
            : > "$file"
        fi
    fi

    nvim "$file"
}

# open today's daily note in yggdrasil
# `note <name>` instead opens a named note in the inbox
function note() {
    if [[ $# -gt 0 ]]; then
        local notes_dir="$HOME/Projects/yggdrasil/Inbox/Notes"
        mkdir -p "$notes_dir"
        nvim "$notes_dir/$*.md"
        return
    fi

    _open_daily_note today
}

# open yesterday's daily note in yggdrasil
function yesterday() {
    _open_daily_note yesterday
}

# open a markdown file in vivaldi
function mdv() {
    if [[ $# -eq 0 ]]; then
        echo "Usage: mdv <file.md>"
        return 1
    fi

    if [[ ! -f "$1" ]]; then
        echo "Error: File '$1' not found"
        return 1
    fi

    vivaldi "file://$(realpath "$1")" > /dev/null 2>&1 &!
}

# enable autocompletion for copy/mdv functions
if command -v compdef > /dev/null; then
    compdef '_files' copy
    compdef '_files -g "*.md"' mdv
fi
