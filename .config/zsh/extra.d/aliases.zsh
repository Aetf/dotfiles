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

# DeepSeek Harness. Reads the Claude memory in the Obsidian vault read-only:
# every launch renders $DSH_HOME/AGENTS.md (dsh's user-global instructions)
# from the vault's agents/dsh.md, the @-imports of the per-host
# ~/.config/claude/HOST.md, and memory/MEMORY.md. dsh's own memories go to
# <vault>/Claude/dsh-memory via the dsh-auto-memory plugin
# ($DSH_HOME/cordis.patch.yml). The API key comes from deepseek.env.
function _dsh_expand_imports() {
  emulate -L zsh
  local file=$1 line target
  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $line =~ '^@[^[:space:]]+$' ]]; then
      target=${line#@}
      [[ $target == /* ]] || target=${file:h}/$target
      _dsh_expand_imports $target || return
    else
      print -r -- "$line"
    fi
  done < $file
}
function dsh() {
  emulate -L zsh
  local host_md=$XDG_CONFIG_HOME/claude/HOST.md
  local global_md=$(sed -n 's|^@\(/.*/global/GLOBAL\.md\)$|\1|p' $host_md 2>/dev/null)
  local vault=${global_md:h:h}
  if [[ -z $global_md || ! -f $global_md || ! -f $vault/memory/MEMORY.md ]]; then
    # Starting anyway would let the plugin create <vault>/Claude/dsh-memory on
    # the bare mount point, which later collides with the synced vault.
    print -u2 "dsh: Claude vault not found (from $host_md); is the NAS mounted?"
    return 1
  fi
  local home=${DSH_HOME:-$HOME/.dsh}
  local out=$home/AGENTS.md
  mkdir -p $home
  {
    cat $vault/agents/dsh.md
    print '\n---\n'
    _dsh_expand_imports $host_md
    print '\n---\n'
    print "# 共享记忆索引（$vault/memory/MEMORY.md；文件名相对 $vault/memory/）\n"
    sed '1{/^# /d}' $vault/memory/MEMORY.md
  } > $out.tmp.$$ && mv -f $out.tmp.$$ $out || { rm -f $out.tmp.$$; return 1 }
  (
    source $XDG_CONFIG_HOME/claude-code-keys/deepseek.env
    export DEEPSEEK_API_KEY=$ANTHROPIC_AUTH_TOKEN
    unset -m 'ANTHROPIC_*' 'CLAUDE_CODE_*'
    command dsh "$@"
  )
}
