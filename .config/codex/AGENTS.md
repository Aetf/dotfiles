# 记忆系统（Obsidian vault 直连）

共享持久记忆统一存放在 Obsidian vault 的 `Claude/` 下，与 Claude Code、dsh 及其他端共用，**直接读写本地文件**。

- 开场、恢复、清空与压缩后，系统级 `SessionStart` hook（`/etc/codex/hooks.json` → `~/.config/codex/hooks/vault-memory.py`）会自动读取 `~/.config/claude/HOST.md` 的真实路径导入，注入 `agents/codex.md`、本机画像、`global/GLOBAL.md` 及其规则，以及 `memory/MEMORY.md` 索引。
- 写笔记用 `apply_patch`（先读后改），遵循 `global/memory-writing.md`，顶层 `source` 写 `codex@<主机名>`；`PostToolUse` hook 会校验 `memory/` 下笔记的 frontmatter。
- **不使用 Codex 内建 `memories`，也不在本机配置远程 memhub MCP。**
- 如果 hook 提示共享记忆不可用（NAS 未挂载或同步目录缺失），不要写记忆，也不要自行创建目录，直接告知用户。
