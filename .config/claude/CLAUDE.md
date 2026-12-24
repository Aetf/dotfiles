@~/.config/claude/HOST.md

# 记忆系统（Obsidian vault 直连）

记忆统一存放在 Obsidian vault 的 `Claude/` 下，怎么写见其中的 `global/memory-writing.md`（随 `GLOBAL.md` 加载）。vault 的路径每台机器不同（见本机画像），**一律用真实路径，不经 symlink**：经 symlink 的写入，Claude Code 每次都弹权限窗。路径由两处按主机声明——yadm 的 `HOST.md##h.<hostname>`（import 本机画像与 `global/GLOBAL.md`）与 aconfmgr 的 `files-<hostname>/etc/claude-code/managed-settings.d/10-memory.json`（`autoMemoryDirectory`）。两个目录：`global/` 是每会话经 `HOST.md` import 全额加载的规则；`memory/` 是内建 auto-memory 的目录（`MEMORY.md` 索引开场加载，事实文件要用时自己去读）。**所有机器、所有项目共用这一个 `memory/`**，不按项目分目录。机器画像在 `machines/<hostname>.md`（本机那份经 `HOST.md` import 已加载），agent 面的画像在 `agents/`；改机器事实改那里，不改 yadm。

**本机 vault 目录不存在时不要写记忆**（NAS 没挂载、Syncthing 目录缺失，症状是本机画像与全局规则都没加载进来）：harness 会按 `autoMemoryDirectory` 建出真目录，之后与 vault 冲突。告诉用户 vault 不在。新机器接入见 vault 的 `Claude/README.md`。
