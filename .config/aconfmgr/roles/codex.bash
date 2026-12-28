AddPackage openai-codex # OpenAIs lightweight coding agent that runs in your terminal

# System hooks are trusted by policy without interactive /hooks review.
# The hook script lives in yadm (~/.config/codex/hooks/vault-memory.py) and
# resolves each host's real vault path through ~/.config/claude/HOST.md.
CopyFile /etc/codex/hooks.json

# Keep hooks enabled and Codex's built-in memories off so every local session
# reads and validates the shared Obsidian vault instead.
CopyFile /etc/codex/requirements.toml
