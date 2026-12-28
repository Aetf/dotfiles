# 记忆系统（Obsidian vault 直连）

本机通过系统级 hook（`/etc/codex/hooks.json`）直连 Obsidian vault 的 `Claude/`，开场与压缩后自动注入本机画像、全局规则与索引，写入 `memory/` 时校验 frontmatter。

- **不使用 Codex 内建 `memories`，也不在本机接入远程 memhub MCP。**
- 如果 hook 提示共享记忆不可用（vault 未挂载或缺失），不要写记忆，也不要自行创建目录，直接告知用户。
