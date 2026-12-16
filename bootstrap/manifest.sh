#!/usr/bin/env bash
# What gets linked where, per environment.
#
# Each entry is "source|target". Relative sources resolve against the repo
# root, so the checkout can live anywhere. Linking something onto itself is
# a no-op, which is what happens locally where the repo is ~/.config.
#
# There is deliberately no shared list: every environment enumerates its own
# files in full, so you can read either array and know exactly what that
# machine gets without cross-referencing the other.

MANIFEST_LOCAL=(
	"starship.toml|$HOME/.config/starship.toml"
	"zsh/zshrc.local|$HOME/.zshrc"
	"zsh/zshenv.local|$HOME/.zshenv"
	"zsh/zprofile.local|$HOME/.zprofile"
	"zsh/alias.common.zsh|$HOME/.config/zsh/alias.common.zsh"
	"zsh/alias.local.zsh|$HOME/.config/zsh/alias.local.zsh"
	"yabai|$HOME/.config/yabai"
	"skhd|$HOME/.config/skhd"
	"sketchybar|$HOME/.config/sketchybar"
	"nvim|$HOME/.config/nvim"
	"rex|$HOME/.config/rex"
	"karabiner/karabiner.json|$HOME/.config/karabiner/karabiner.json"
)

MANIFEST_REMOTE=(
	"starship.toml|$HOME/.config/starship.toml"
	"zsh/zshrc.remote|$HOME/.zshrc"
	"zsh/zshenv.remote|$HOME/.zshenv"
	"zsh/zprofile.remote|$HOME/.zprofile"
	"zsh/alias.common.zsh|$HOME/.config/zsh/alias.common.zsh"
	"zsh/alias.remote.zsh|$HOME/.config/zsh/alias.remote.zsh"
	"nvim|$HOME/.config/nvim"
)

# Shared engine leaves, independent of either client. Runtime memory stays local.
MANIFEST_AGENT=(
	"agent/memory/__init__.py|$HOME/.agent/lib/memory/__init__.py"
	"agent/memory/core.py|$HOME/.agent/lib/memory/core.py"
	"agent/memory/sync.py|$HOME/.agent/lib/memory/sync.py"
	"agent/memory/cli.py|$HOME/.agent/lib/memory/cli.py"
	"agent/memory/mcp_server.py|$HOME/.agent/lib/memory/mcp_server.py"
	"agent/memory/cli.py|$HOME/.agent/bin/memory-ctl"
	"agent/memory/mcp_server.py|$HOME/.agent/bin/memory-mcp"
	"agent/memory/cli.py|${INSTALL_DIR:-$HOME/.local/bin}/memory-ctl"
)

# Declarative leaves only; credentials, installed packages and runtime state stay local.
# agent/pi/settings.json is merged by bootstrap/pi.sh instead of symlinked so pi's
# runtime changelog version writes do not dirty the repository.
MANIFEST_PI=(
	"agent/AGENTS.md|$HOME/.pi/agent/AGENTS.md"
	"agent/pi/models.json|$HOME/.pi/agent/models.json"
	"agent/pi/starline.json|$HOME/.pi/agent/starline.json"
	"agent/pi/web-search.json|$HOME/.pi/agent/web-search.json"
	"agent/pi/extensions/list-models.ts|$HOME/.pi/agent/extensions/list-models.ts"
	"agent/pi/extensions/session-cleanup.ts|$HOME/.pi/agent/extensions/session-cleanup.ts"
	"agent/pi/extensions/memory-startup.ts|$HOME/.pi/agent/extensions/memory-startup.ts"
	"agent/skills/memory/SKILL.md|$HOME/.pi/agent/skills/memory/SKILL.md"
	"agent/skills/dream/SKILL.md|$HOME/.pi/agent/skills/dream/SKILL.md"
	"agent/skills/dream/scripts/dream-gather|$HOME/.pi/agent/skills/dream/scripts/dream-gather"
	"agent/skills/worklog/SKILL.md|$HOME/.pi/agent/skills/worklog/SKILL.md"
	"agent/skills/rexian/SKILL.md|$HOME/.pi/agent/skills/rexian/SKILL.md"
	"agent/skills/rexian/scripts/rexian|$HOME/.pi/agent/skills/rexian/scripts/rexian"
	"agent/skills/rexian/scripts/rexian.lua|$HOME/.pi/agent/skills/rexian/scripts/rexian.lua"
	"agent/skills/rexian/scripts/rexian-ask-user-bridge.ts|$HOME/.pi/agent/skills/rexian/scripts/rexian-ask-user-bridge.ts"
	"agent/skills/worklog/scripts/plot_dynamics.py|$HOME/.pi/agent/skills/worklog/scripts/plot_dynamics.py"
	"agent/skills/worklog/scripts/lint_worklog.py|$HOME/.pi/agent/skills/worklog/scripts/lint_worklog.py"
)

# Declarative Gemini / Antigravity CLI leaves; credentials, conversations, mcp_config,
# skills.json, and runtime state stay local.
MANIFEST_GEMINI=(
	"agent/AGENTS.md|$HOME/.gemini/config/AGENTS.md"
	"agent/gemini/config/block-subagent.py|$HOME/.gemini/config/block-subagent.py"
	"agent/gemini/antigravity-cli/settings.json|$HOME/.gemini/antigravity-cli/settings.json"
	"agent/gemini/antigravity-cli/statusline.sh|$HOME/.gemini/antigravity-cli/statusline.sh"
	"agent/gemini/antigravity-cli/title.sh|$HOME/.gemini/antigravity-cli/title.sh"
	"agent/skills/worklog/SKILL.md|$HOME/.gemini/config/skills/worklog/SKILL.md"
	"agent/gemini/config/inject-memory.py|$HOME/.gemini/config/inject-memory.py"
	"agent/gemini/config/rex-ops-launch|$HOME/.gemini/config/rex-ops-launch"
	"agent/skills/memory/SKILL.md|$HOME/.gemini/config/skills/memory/SKILL.md"
	"agent/skills/dream/SKILL.md|$HOME/.gemini/config/skills/dream/SKILL.md"
	"agent/skills/dream/scripts/dream-gather|$HOME/.gemini/config/skills/dream/scripts/dream-gather"
	"agent/skills/rexian/SKILL.md|$HOME/.gemini/config/skills/rexian/SKILL.md"
	"agent/skills/rexian/scripts/rexian|$HOME/.gemini/config/skills/rexian/scripts/rexian"
	"agent/skills/rexian/scripts/rexian.lua|$HOME/.gemini/config/skills/rexian/scripts/rexian.lua"
	"agent/skills/rexian/scripts/rexian-ask-user-bridge.ts|$HOME/.gemini/config/skills/rexian/scripts/rexian-ask-user-bridge.ts"
	"agent/skills/worklog/scripts/plot_dynamics.py|$HOME/.gemini/config/skills/worklog/scripts/plot_dynamics.py"
	"agent/skills/worklog/scripts/lint_worklog.py|$HOME/.gemini/config/skills/worklog/scripts/lint_worklog.py"
)
