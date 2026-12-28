#!/usr/bin/env python3
"""Shared Obsidian vault memory hook for OpenAI Codex CLI.

Mirrors the local vault-memory contract used by Claude Code and dsh:
- `session-start`: resolves the host's real vault path from
  `~/.config/claude/HOST.md` (single source of truth across machines), loads
  `agents/codex.md`, the host profile, `global/GLOBAL.md` and its `@` imports
  (collapsing long on-demand rules to one-line pointers), and
  `memory/MEMORY.md`, and returns them as SessionStart `additionalContext`.
- `post-tool-use`: checks files written under `<vault>/Claude/memory/*.md`
  (except `MEMORY.md`) via `apply_patch`/file tools and blocks with concrete
  feedback when `name`, `description`, or `source: codex@<hostname>` fails.
"""

from __future__ import annotations

import json
import re
import socket
import sys
from pathlib import Path

HOST_FILE = Path.home() / '.config' / 'claude' / 'HOST.md'
INDEX_FILE = 'MEMORY.md'
MAX_NAME = 100
MAX_DESCRIPTION = 1000

# Matches the on-demand rule set used by dsh's vault-memory plugin.
ON_DEMAND = frozenset(
    {
        'claude-parallel-agents-and-quota.md',
        'feedback-field-work-hygiene.md',
        'feedback-no-diy-lowlevel-primitives.md',
        'feedback-progress-output.md',
        'feedback-public-repo-standards.md',
    }
)

_FRONT_MATTER = re.compile(r'^---[ \t]*\r?\n([\s\S]*?)^---[ \t]*(?:\r?\n|$)', re.M)
_IMPORT = re.compile(r'^@(\S+)[ \t]*$', re.M)
_PATCH_FILE = re.compile(r'^\*\*\* (?:Add File|Update File|Move to):[ \t]+(.+?)[ \t]*$', re.M)
_YAML_SPECIAL_INNER = re.compile(r': |\s#|:$')
_YAML_SPECIAL_LEAD = re.compile(r'^[\[\]{}&*!%@`,#?-]')


def _front_matter(text: str) -> str | None:
    if not text.startswith('---'):
        return None
    match = _FRONT_MATTER.match(text)
    return match.group(1) if match else None


def _without_front_matter(text: str) -> str:
    return _FRONT_MATTER.sub('', text, count=1) if _front_matter(text) is not None else text


def _field(yaml_block: str, key: str) -> str | None:
    match = re.search(rf'^{re.escape(key)}:[ \t]*(.*(?:\r?\n[ \t]+.*)*)', yaml_block, re.M)
    if not match:
        return None
    return re.sub(r'\s+', ' ', match.group(1)).strip()


def _unquoted(value: str | None) -> str | None:
    if value is None:
        return None
    if len(value) >= 2 and value[0] == value[-1] and value[0] in ('"', "'"):
        value = value[1:-1]
    return re.sub(r'^[>|][+-]? ', '', value)


def _imports_of(file_path: Path, text: str) -> list[Path]:
    resolved: list[Path] = []
    for raw in _IMPORT.findall(text):
        if raw.startswith('~/'):
            resolved.append(Path.home() / raw[2:])
        else:
            p = Path(raw)
            resolved.append(p if p.is_absolute() else (file_path.parent / p).resolve())
    return resolved


def _vault_root(host_file: Path = HOST_FILE) -> tuple[Path, list[Path]]:
    host_text = host_file.read_text(encoding='utf-8')
    host_imports = _imports_of(host_file, host_text)
    global_path = next((p for p in host_imports if p.name == 'GLOBAL.md'), None)
    if global_path is None:
        raise FileNotFoundError(f'{host_file} imports no GLOBAL.md')
    if not global_path.is_file():
        raise FileNotFoundError(f'{global_path} not found')
    return global_path.parent.parent, host_imports


def _rule_section(path: Path) -> str:
    body = _without_front_matter(path.read_text(encoding='utf-8'))
    body = _IMPORT.sub('', body).strip()
    return f'（来自 {path}）\n\n{body}'


def _on_demand_summary(paths: list[Path]) -> str:
    lines: list[str] = []
    for path in paths:
        text = path.read_text(encoding='utf-8')
        fm = _front_matter(text)
        desc = _unquoted(_field(fm, 'description')) if fm else None
        if not desc:
            heading = re.search(r'^#+[ \t]+(.+)$', text, re.M)
            if heading:
                desc = heading.group(1).strip()
            else:
                first = _without_front_matter(text).strip().splitlines()[0]
                desc = first.replace('*', '')[:120]
        lines.append(f'- {path} — {desc}')
    if not lines:
        return ''
    return '# 按需规则\n\n下面几篇规则同样适用，这里只列一行；做到相关的事之前先读全文。\n\n' + '\n'.join(lines)


def _build_session_context(host_file: Path = HOST_FILE) -> str:
    try:
        root, host_imports = _vault_root(host_file)
    except OSError as exc:
        return (
            '# 共享记忆不可用\n\n'
            f'vault 读不到（{exc}）。不要写记忆，也不要自己建它的目录；告诉用户 vault 不在。'
        )

    whole: list[Path] = []
    listed: list[Path] = []

    agent_profile = root / 'agents' / 'codex.md'
    if agent_profile.is_file():
        whole.append(agent_profile)

    for path in host_imports:
        if path.is_file():
            whole.append(path)
        if path.name != 'GLOBAL.md':
            continue
        for rule in _imports_of(path, path.read_text(encoding='utf-8')):
            if not rule.is_file():
                continue
            (listed if rule.name in ON_DEMAND else whole).append(rule)

    sections = [_rule_section(path) for path in whole]
    if on_demand := _on_demand_summary(listed):
        sections.append(on_demand)

    index_path = root / 'memory' / INDEX_FILE
    if index_path.is_file():
        index_text = index_path.read_text(encoding='utf-8').strip()
        sections.append(f'（来自 {index_path}；笔记在同一目录下，按文件名读）\n\n{index_text}')

    return '\n\n'.join(sections)


def _fault(text: str, expected_source: str) -> str | None:
    yaml_block = _front_matter(text)
    if yaml_block is None:
        return '笔记开头要有 YAML frontmatter（--- 包起来），至少含 name、description、source。'

    for key, limit in (('name', MAX_NAME), ('description', MAX_DESCRIPTION)):
        raw = _field(yaml_block, key)
        if not raw:
            return f'frontmatter 缺 `{key}`。'
        unquoted = _unquoted(raw) or ''
        if len(unquoted) > limit:
            return f'frontmatter 的 `{key}` 超过 {limit} 个字符。'
        if not raw.startswith(('"', "'", '>', '|')) and (
            _YAML_SPECIAL_INNER.search(raw) or _YAML_SPECIAL_LEAD.search(raw)
        ):
            return f'frontmatter 的 `{key}` 含有 YAML 的特殊字符，要用引号包起来。'

    actual_source = _unquoted(_field(yaml_block, 'source'))
    if actual_source != expected_source:
        return (
            f'frontmatter 顶层要有一行 `source: {expected_source}`，标明最后是谁写的；已有 source 就改成它。'
        )
    return None


def _touched_paths(payload: dict[str, object]) -> list[Path]:
    cwd_raw = payload.get('cwd')
    cwd = Path(cwd_raw) if isinstance(cwd_raw, str) and cwd_raw else Path.cwd()
    tool_input = payload.get('tool_input')
    if not isinstance(tool_input, dict):
        return []

    raw_paths: list[str] = []
    command = tool_input.get('command')
    if isinstance(command, str):
        raw_paths.extend(_PATCH_FILE.findall(command))
    for key in ('file_path', 'path'):
        val = tool_input.get(key)
        if isinstance(val, str) and val:
            raw_paths.append(val)

    resolved: list[Path] = []
    seen: set[Path] = set()
    for raw in raw_paths:
        p = Path(raw).expanduser()
        full = (p if p.is_absolute() else cwd / p).resolve()
        if full not in seen:
            seen.add(full)
            resolved.append(full)
    return resolved


def _handle_session_start() -> int:
    # Consume stdin cleanly (Codex sends hook JSON on stdin).
    _ = sys.stdin.read()
    context = _build_session_context()
    print(
        json.dumps(
            {
                'hookSpecificOutput': {
                    'hookEventName': 'SessionStart',
                    'additionalContext': context,
                }
            },
            ensure_ascii=False,
        )
    )
    return 0


def _handle_post_tool_use() -> int:
    raw = sys.stdin.read().strip()
    if not raw:
        return 0
    try:
        payload = json.loads(raw)
    except json.JSONDecodeError:
        return 0
    if not isinstance(payload, dict):
        return 0

    try:
        root, _ = _vault_root()
    except OSError:
        return 0

    memory_dir = (root / 'memory').resolve()
    expected_source = f'codex@{socket.gethostname()}'
    problems: list[str] = []

    for path in _touched_paths(payload):
        if path.parent != memory_dir or path.name == INDEX_FILE or path.suffix != '.md':
            continue
        if not path.is_file():
            continue
        if problem := _fault(path.read_text(encoding='utf-8'), expected_source):
            problems.append(f'{path}: {problem}')

    if problems:
        reason = '记忆格式不合格：' + '；'.join(problems) + ' 文件已经写到磁盘上，用 apply_patch 改对。'
        print(json.dumps({'decision': 'block', 'reason': reason}, ensure_ascii=False))
    return 0


def main() -> int:
    mode = sys.argv[1] if len(sys.argv) > 1 else 'session-start'
    if mode == 'session-start':
        return _handle_session_start()
    if mode == 'post-tool-use':
        return _handle_post_tool_use()
    print(f'unknown mode: {mode}', file=sys.stderr)
    return 2


if __name__ == '__main__':
    raise SystemExit(main())
