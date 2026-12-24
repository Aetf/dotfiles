# Alias

## --group --header --modified --accessed are for long mode, but is ignored in normal mode
## --links shows hardlink count
alias ls='eza --hyperlink --classify --icons --links --group --header --modified --accessed --time-style=long-iso'
alias ll='ls -l'
alias la='ls -aa'
alias lla='ls -aal'
alias p='paru'
# unar picks the format from the content and only adds a wrapper directory
# when the archive has more than one top-level entry
(( $+commands[unar] )) && alias x='unar'

if [[ "$OSTYPE" == "linux-gnu"* ]]; then
    alias open='xdg-open'
fi

if [[ "$OSTYPE" == "darwin"* ]]; then
    # macOS equivalent (flat view, wide output)
    alias ps='ps axww -o pid,user,command'
elif [[ "$OSTYPE" == "linux-gnu"* ]]; then
    # Linux equivalent (forest view)
    alias ps='ps xawf -eo pid,user,args'
fi

() {{
    touch /tmp/test
    if rm --preserve-root /tmp/test &>/dev/null ; then
        alias rm='rm -I --preserve-root'
    else
        alias rm='rm -I'
    fi
} always {
    command rm -f /tmp/test
}}

() {
    if ! hash nproc &>/dev/null; then
        alias nproc='sysctl -n hw.physicalcpu'
    fi
}

function cdmk() {
    mkdir -p "$@"
    cd $1
}
function htop() {
    local htoprc=$XDG_CONFIG_HOME/htop/htoprc.low
    if [[ $(tput lines) -gt 50 ]]; then
        htoprc=$XDG_CONFIG_HOME/htop/htoprc.high
    fi
    env TERM=screen HTOPRC=$htoprc htop "$@"
}

# Better cd that goes to file's parent directory automatically
function cd() {
    if [[ -n "$1" && ! -d "$1" ]]; then
        builtin cd "${1%/*}"
    else
        builtin cd "$@"
    fi
}

# Gmailctl doesn't support xdg config dir
# See https://github.com/mbrt/gmailctl/issues/144
function gmailctl() {
    mkdir -p "$GMAILCTL_CONFIG_DIR"
    command gmailctl --config="$GMAILCTL_CONFIG_DIR" "$@"
}

# A handy in mem workspace,
# created by systemd-tmpfiles-setup
# and have a shortcurt: alias work='cd ~work'
export work=/dev/shm/$USER/workspace
alias work='cd ~work'

# Mounted at the same path it has on the host, so one config file serves both
# the CLI and the Python SDK (which reads key_file as a host path).
alias oci='podman run --rm -it --user 0:0 -e HOME="$HOME" -e OCI_CLI_CONFIG_FILE="$HOME/.config/oci/config" -v "$HOME/.config/oci:$HOME/.config/oci" ghcr.io/oracle/oci-cli:latest'
alias b2='podman run --rm -it --user 0:0 -e HOME=/root -v "$HOME/.config/b2:/root/.config/b2" docker.io/backblazeit/b2:latest'

# Deepseek Claude
function deepseek() {
  (source $XDG_CONFIG_HOME/claude-code-keys/deepseek.env; claude "$@")
}
function cc-api() {
  (source $XDG_CONFIG_HOME/claude-code-keys/claude-api.env; claude "$@")
}

# DeepSeek Harness：带上 deepseek.env 里的 API key，去掉留给 Claude Code 的变量，
# 并让文件沙箱里的 ssh 用得上（~/.local/libexec/dsh）。
function dsh() {
  (
    source $XDG_CONFIG_HOME/claude-code-keys/deepseek.env
    export DEEPSEEK_API_KEY=$ANTHROPIC_AUTH_TOKEN
    unset -m 'ANTHROPIC_*' 'CLAUDE_CODE_*'
    path=($HOME/.local/libexec/dsh $path)
    command dsh "$@"
  )
}
