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
	"zsh/alias.common.zsh|$HOME/.config/zsh/alias.common.zsh"
	"zsh/alias.local.zsh|$HOME/.config/zsh/alias.local.zsh"
	"yabai|$HOME/.config/yabai"
	"skhd|$HOME/.config/skhd"
	"sketchybar|$HOME/.config/sketchybar"
	"nvim|$HOME/.config/nvim"
	"karabiner/karabiner.json|$HOME/.config/karabiner/karabiner.json"
	"rex/init.lua|$HOME/.config/rex/init.lua"
)

MANIFEST_REMOTE=(
	"starship.toml|$HOME/.config/starship.toml"
	"zsh/zshrc.remote|$HOME/.zshrc"
	"zsh/zshenv.remote|$HOME/.zshenv"
	"zsh/alias.common.zsh|$HOME/.config/zsh/alias.common.zsh"
	"zsh/alias.remote.zsh|$HOME/.config/zsh/alias.remote.zsh"
	"nvim|$HOME/.config/nvim"
	"rex/init.lua|$HOME/.config/rex/init.lua"
)

# Declarative leaves only; credentials, installed packages and runtime state stay local.
MANIFEST_PI=(
	"agent/AGENTS.md|$HOME/.pi/agent/AGENTS.md"
	"agent/pi/models.json|$HOME/.pi/agent/models.json"
	"agent/pi/settings.json|$HOME/.pi/agent/settings.json"
	"agent/pi/starline.json|$HOME/.pi/agent/starline.json"
	"agent/pi/web-search.json|$HOME/.pi/agent/web-search.json"
	"agent/pi/extensions/list-models.ts|$HOME/.pi/agent/extensions/list-models.ts"
	"agent/pi/extensions/session-cleanup.ts|$HOME/.pi/agent/extensions/session-cleanup.ts"
	"agent/skills/rex/SKILL.md|$HOME/.pi/agent/skills/rex/SKILL.md"
	"agent/skills/worklog/SKILL.md|$HOME/.pi/agent/skills/worklog/SKILL.md"
	"agent/skills/worklog/INDEX.md|$HOME/.pi/agent/skills/worklog/INDEX.md"
	"agent/skills/worklog/scripts/plot_dynamics.py|$HOME/.pi/agent/skills/worklog/scripts/plot_dynamics.py"
	"agent/skills/worklog/scripts/lint_worklog.py|$HOME/.pi/agent/skills/worklog/scripts/lint_worklog.py"
)

# Orchestrator-only skills linked on the macOS entry point, never on remote workers.
MANIFEST_PI_LOCAL=(
	"agent/skills/rexian/SKILL.md|$HOME/.pi/agent/skills/rexian/SKILL.md"
	"agent/skills/rexian/scripts/rexian|$HOME/.pi/agent/skills/rexian/scripts/rexian"
	"agent/skills/rexian/scripts/rexian.lua|$HOME/.pi/agent/skills/rexian/scripts/rexian.lua"
)

# Declarative Gemini / Antigravity CLI leaves; credentials, conversations and runtime state stay local.
MANIFEST_GEMINI=(
	"agent/AGENTS.md|$HOME/.gemini/config/AGENTS.md"
	"agent/gemini/config/mcp_config.json|$HOME/.gemini/config/mcp_config.json"
	"agent/gemini/config/skills.json|$HOME/.gemini/config/skills.json"
	"agent/gemini/antigravity-cli/settings.json|$HOME/.gemini/antigravity-cli/settings.json"
	"agent/gemini/antigravity-cli/statusline.sh|$HOME/.gemini/antigravity-cli/statusline.sh"
	"agent/gemini/antigravity-cli/title.sh|$HOME/.gemini/antigravity-cli/title.sh"
	"agent/skills/rex/SKILL.md|$HOME/.gemini/config/skills/rex/SKILL.md"
	"agent/skills/worklog/SKILL.md|$HOME/.gemini/config/skills/worklog/SKILL.md"
	"agent/skills/worklog/INDEX.md|$HOME/.gemini/config/skills/worklog/INDEX.md"
	"agent/skills/worklog/scripts/plot_dynamics.py|$HOME/.gemini/config/skills/worklog/scripts/plot_dynamics.py"
	"agent/skills/worklog/scripts/lint_worklog.py|$HOME/.gemini/config/skills/worklog/scripts/lint_worklog.py"
)

MANIFEST_GEMINI_LOCAL=(
	"agent/gemini/config/hooks.json|$HOME/.gemini/config/hooks.json"
	"agent/gemini/config/block-carbon-subagent.py|$HOME/.gemini/config/block-carbon-subagent.py"
	"agent/skills/rexian/SKILL.md|$HOME/.gemini/config/skills/rexian/SKILL.md"
	"agent/skills/rexian/scripts/rexian|$HOME/.gemini/config/skills/rexian/scripts/rexian"
	"agent/skills/rexian/scripts/rexian.lua|$HOME/.gemini/config/skills/rexian/scripts/rexian.lua"
)
