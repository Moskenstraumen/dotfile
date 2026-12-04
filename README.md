# dotfiles

Shared workstation and remote-server configuration. On macOS the repository
lives directly at `~/.config`; on remote Linux boxes it can be cloned anywhere
and symlinked into place.

## Usage

```sh
git clone git@github.com:Moskenstraumen/dotfile.git
cd dotfile
./setup.sh                  # auto: local on macOS, remote everywhere else
bash setup.sh --local       # force macOS workstation profile
bash setup.sh --remote      # force no-root remote profile
bash bootstrap/pi.sh        # re-link Pi config only
bash bootstrap/gemini.sh    # re-link Gemini / Antigravity CLI config only
```

Both profiles install Node (via `nvm`) and agent CLIs (`pi`, `agy`) when missing,
link shell/editor/agent configuration, and install declared Pi packages on first
use. Credentials, permission rules, installed packages, and host-specific skills
stay local to each machine.

## Layout

```text
setup.sh               profile dispatcher
bootstrap/
  common.sh            shared helpers, linking, GitHub release installer
  manifest.sh          per-profile symlink manifests (MANIFEST_LOCAL / REMOTE / PI / GEMINI)
  pins.sh              explicit version holds (Node major, yabai)
  local.sh             macOS: Homebrew bundle, config links, window manager services
  remote.sh            Linux no-root: static/release binaries into ~/.local/bin
  pi.sh                Pi config linking and first-use package bootstrap
  gemini.sh            Gemini / Antigravity CLI config linking
  Brewfile             macOS packages, casks, and global npm CLIs
zsh/                   zshenv (per-host proxy/no_proxy), zshrc, and common/local/remote aliases
orca/                  Tailscale mesh peer table, multi-target TCP forwarder, and bridge script
nvim/                  LazyVim config and lazy-lock.json
starship.toml          shell prompt
yabai/ skhd/ sketchybar/ karabiner/   macOS window management and status bar
agent/
  .gitignore           explicit allowlist for declarative agent config
  AGENTS.md            shared global instructions (linked to ~/.pi/agent and ~/.gemini/config)
  pi/
    models.json        gateway cache/thinking overrides atop list-models.ts
    settings.json      default provider/model, tools, and declared npm packages (merged by pi.sh)
    starline.json      status-line layout
    web-search.json    deferred web search settings
    extensions/
      list-models.ts   live gateway model discovery and session affinity
      session-cleanup.ts  30-day session retention sweep
  gemini/
    antigravity-cli/   settings.json, statusline.sh, title.sh
    config/            block-subagent.py (PreToolUse hook merged into local hooks.json)
  skills/
    worklog/           Feishu research worklog rules, templates, INDEX.md, linter, and TB plotter
```

## Agent Workflow (`agy` and `pi`)

- `agent/AGENTS.md` and shared skills under `agent/skills/` are linked into both
  `~/.pi/agent/` and `~/.gemini/config/`, so Antigravity (`agy`) and Pi share
  the same global instructions and `worklog` skill (`SKILL.md`, `INDEX.md`,
  `scripts/lint_worklog.py`, `scripts/plot_dynamics.py`).
- Parallel, isolated worktree, or cross-host (`ali`, `stepmind`) delegation runs
  through native Orca orchestration (`orca orchestration worker-start` with
  `--on <host>`), while native `agy` subagents are blocked by `block-subagent.py`.
