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

# DeepSeek Harness 的启动函数。每次启动重渲染 $DSH_HOME/AGENTS.md（dsh 的
# user-global 指令）：vault 的 agents/dsh.md + ~/.config/claude/HOST.md 的展开
# （本机画像 + global/ 规则）+ 记忆索引的域入口。
#
# global/ 规则按 frontmatter 的 `load:` 分档，缺省查 $DSH_HOME/recall.list：
# 缺省（always）全文进上下文；`recall` 只留一行 stub（文件名、description、
# 全文路径），要用时再读。
# 整份必须留在 harness 的 workspace instruction 预算内（65,536 字节）：超了
# harness 从尾部静默截断，丢掉的正是文件末尾的规则与索引，所以渲染后自检。
# dsh 自己的记忆在 <vault>/dsh-memory（dsh-auto-memory，$DSH_HOME/cordis.patch.yml）；
# API key 来自 deepseek.env。
typeset -g _dsh_budget=${DSH_AGENTS_BUDGET:-65536}

function _dsh_frontmatter() {
  awk 'NR == 1 && $0 != "---" { exit } NR == 1 { next } $0 == "---" { exit } { print }' "$1"
}

function _dsh_rule_load() {
  local v=$( _dsh_frontmatter "$1" | sed -n 's/^load:[[:space:]]*\([a-z]*\).*/\1/p' | head -1 )
  if [[ -z $v ]]; then
    # 加载档位是消费方的选择，不是规则自身的属性：共享规则没写 load: 时查本机清单。
    local list=${DSH_HOME:-$HOME/.dsh}/recall.list
    [[ -f $list ]] && grep -qxF "${1:t}" $list && v=recall
  fi
  print -r -- "${v:-always}"
}

function _dsh_rule_desc() {
  local d=$( _dsh_frontmatter "$1" | sed -n 's/^description:[[:space:]]*//p' | head -1 )
  d=${d#\"}; d=${d%\"}; d=${d#\'}; d=${d%\'}
  print -r -- "$d"
}

function _dsh_recall_stub() {
  local f=$1 d=$(_dsh_rule_desc "$1")
  print -r -- "- 按需规则 ${f:t} — ${d:-（无 description）}（全文：$f）"
}

function _dsh_expand_imports() {
  emulate -L zsh
  local file=$1 line target
  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $line =~ '^@[^[:space:]]+$' ]]; then
      target=${line#@}
      [[ $target == /* ]] || target=${file:h}/$target
      if [[ $target == */global/*.md && ${target:t} != GLOBAL.md ]]; then
        _dsh_rules_seen=$(( _dsh_rules_seen + 1 ))
        if [[ $(_dsh_rule_load $target) == recall ]]; then
          _dsh_recall_stub $target
        else
          _dsh_expand_imports $target || return
        fi
      else
        _dsh_expand_imports $target || return
      fi
    else
      print -r -- "$line"
    fi
  done < $file
}

function _dsh_memory_index() {
  emulate -L zsh
  local vault=$1 mem=$1/memory/MEMORY.md
  print '# 共享记忆索引（域入口）'
  print ''
  print "全文在 ${mem}（$(grep -c '^- \[' $mem) 条）。要用哪条就按文件名去读；下面只是域入口。"
  print ''
  grep -E -e '^- \[.*\]\(hub-' -e '【入口】' $mem || true
}

function _dsh_own_memory_line() {
  emulate -L zsh
  local dir=$(sed -n 's/^[[:space:]]*memoryDir:[[:space:]]*//p' ${DSH_HOME:-$HOME/.dsh}/cordis.patch.yml 2>/dev/null | head -1)
  [[ -n $dir && -f $dir/_user/MEMORY.md ]] || return 0
  local total=$(grep -c '^- ' $dir/_user/MEMORY.md || true)
  local props=$(grep -c 'proposal-' $dir/_user/MEMORY.md || true)
  local extra=''
  (( props > 0 )) && extra="，其中 proposal ${props} 条待收编"
  print "（自己的记忆 ${total} 条${extra}）"
}

function _dsh_render_agents() {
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
  local out=$home/AGENTS.md body=$home/AGENTS.body.$$
  local full stub
  typeset -g _dsh_rules_seen=0
  mkdir -p $home
  {
    cat $vault/agents/dsh.md
    print '\n---\n'
    _dsh_expand_imports $host_md
    print '\n---\n'
    _dsh_memory_index $vault
  } > $body || { rm -f $body; return 1 }

  stub=$(grep -c '^- 按需规则 ' $body)
  full=$(( _dsh_rules_seen - stub ))
  local head="（dsh 指令：全文规则 ${full} 条 · 按需 ${stub} 条 · 预算 ${_dsh_budget} 字节 · 源 ${vault}）"
  {
    print -r -- "$head"
    _dsh_own_memory_line
    print ''
    cat $body
  } > $out.tmp.$$ || { rm -f $body $out.tmp.$$; return 1 }

  local size=$(wc -c < $out.tmp.$$)
  if (( size > _dsh_budget )); then
    print -u2 "dsh: AGENTS.md ${size} bytes, over the ${_dsh_budget}-byte budget; the tail will be truncated."
    {
      print -r -- "> 本文 ${size} 字节，超出 ${_dsh_budget} 预算：harness 会从尾部截断，下面不完整。缺的规则去 ${vault} 读。"
      print ''
      cat $out.tmp.$$
    } > $out.tmp.$$.over && mv -f $out.tmp.$$.over $out.tmp.$$
  fi

  mv -f $out.tmp.$$ $out
  rm -f $body
}

# dsh-agy-link does not forward the agent-instructions message (dsh's rendered
# AGENTS.md) to agy, so agy models would run without any user-global rule. agy
# loads ~/.gemini/config/rules/*.md itself, and the plugin mirrors that
# directory into its pool accounts. agy cuts one rule file at about 24,000
# bytes, hence the parts. The number of parts is fixed because the mirror never
# deletes a file. Drop this function, its call and the three files once the
# plugin forwards agent-instructions.
function _dsh_render_agy_rules() {
  emulate -L zsh
  local dir=$HOME/.gemini/config/rules
  mkdir -p $dir || return 1
  LC_ALL=C awk -v dir=$dir -v cap=23000 -v parts=3 '
    function start(i) {
      out = dir "/dsh-" i ".md"
      printf "---\ntrigger: always_on\ndescription: DSH user-global instructions, part %d of %d\n---\n", i, parts > out
      size = 0
    }
    BEGIN { start(n = 1) }
    {
      len = length($0) + 1
      if (size > 0 && size + len > cap && n < parts) { close(out); start(++n) }
      print > out
      size += len
    }
    END { while (n < parts) { close(out); start(++n) } }
  ' ${DSH_HOME:-$HOME/.dsh}/AGENTS.md
}

function dsh() {
  emulate -L zsh
  _dsh_render_agents || return 1
  _dsh_render_agy_rules || print -u2 "dsh: could not write the agy rule files; agy models will miss the user-global instructions."
  (
    source $XDG_CONFIG_HOME/claude-code-keys/deepseek.env
    export DEEPSEEK_API_KEY=$ANTHROPIC_AUTH_TOKEN
    unset -m 'ANTHROPIC_*' 'CLAUDE_CODE_*'
    path=($HOME/.local/libexec/dsh $path)
    command dsh "$@"
  )
}
