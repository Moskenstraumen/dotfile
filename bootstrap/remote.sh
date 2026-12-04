#!/usr/bin/env bash
# Bootstrap a remote box (login node, VPS, container) with no root access.
#
# Most tools are prebuilt release binaries under $HOME/.local; Node and Pi
# use the user's nvm tree, so no toolchain or root privileges are required.
set -euo pipefail

: "${DOTFILES_ROOT:?run this through setup.sh}"
. "$DOTFILES_ROOT/bootstrap/common.sh"
. "$DOTFILES_ROOT/bootstrap/manifest.sh"
. "$DOTFILES_ROOT/bootstrap/pins.sh"

require curl git tar

HAVE_ZSH="${DOTFILES_HAVE_ZSH:-0}"

os="$(platform_os)"
arch="$(platform_arch)"

# Prefer statically linked musl builds: remote glibc is often older than the
# release binaries expect. Fall back to gnu where musl is not published.
case "$os" in
	linux)
		triple_first="${arch}-unknown-linux-musl"
		triple_then="${arch}-unknown-linux-gnu"
		;;
	darwin)
		triple_first="${arch}-apple-darwin"
		triple_then="${arch}-apple-darwin"
		;;
	*) die "unsupported OS for the remote profile: $os" ;;
esac

# lazygit and fzf name assets by os and arch rather than by target triple,
# and disagree with each other about what to call x86_64.
case "$arch" in
	aarch64) lazygit_arch="arm64";  go_arch="arm64" ;;
	x86_64)  lazygit_arch="x86_64"; go_arch="amd64" ;;
	*)       lazygit_arch="$arch";  go_arch="$arch" ;;
esac

# neovim and tree-sitter have their own spellings too.
case "$arch" in
	aarch64) nvim_arch="arm64";  ts_arch="arm64" ;;
	x86_64)  nvim_arch="x86_64"; ts_arch="x64" ;;
	*)       nvim_arch="$arch";  ts_arch="$arch" ;;
esac
case "$os" in
	darwin) release_os="macos" ;;
	*)      release_os="$os" ;;
esac

# Neovim is not a single binary: the release tarball carries its runtime
# next to bin/, so unpack the whole tree under ~/.local/lib and link it in.
install_nvim() {
	local json tag latest current url tmp dest="$HOME/.local/lib/nvim"

	if ! json="$(gh_api "https://api.github.com/repos/neovim/neovim/releases/latest")"; then
		warn "GitHub API request for neovim/neovim failed; set GITHUB_TOKEN if rate limited"
		return 1
	fi

	tag="$(printf '%s\n' "$json" | json_field tag_name | head -n1)"
	latest="$(printf '%s\n' "$tag" | first_semver)"
	current="$(installed_version nvim)"
	if [ -n "$current" ] && [ "$current" = "$latest" ]; then
		log "nvim $current is up to date"
		return 0
	fi

	url="$(printf '%s\n' "$json" | json_field browser_download_url |
		grep -E "nvim-${release_os}-${nvim_arch}\\.tar\\.gz$" | head -n1)"
	if [ -z "$url" ]; then
		warn "no neovim asset in $tag for ${release_os}-${nvim_arch}"
		return 1
	fi

	tmp="$(mktemp -d)" || return 1
	if ! curl -fsSL "$url" | tar -xz -C "$tmp" --strip-components=1; then
		warn "download failed: $url"
		rm -rf "$tmp"
		return 1
	fi

	rm -rf "$dest"
	mv "$tmp" "$dest"
	ln -sfn "$dest/bin/nvim" "$INSTALL_DIR/nvim"
	hash -r 2>/dev/null || true
	log "installed nvim ${latest:-$tag}${current:+ (was $current)}"
}

mkdir -p "$INSTALL_DIR" "$HOME/.local/share" "$HOME/.local/lib"
export PATH="$INSTALL_DIR:$PATH"

# Restore persisted remote binaries/state (sing-box, tailscale, lark-cli, agy)
# when running in an ephemeral-HOME container with persistent storage.
restore_persistent_remote_state() {
	local persist_root
	persist_root="$(detect_persist_root)"
	[ -n "$persist_root" ] || return 0

	# sing-box binaries & config (secrets stay on persistent storage, never in git)
	[ -x "$persist_root/.sing-box/bin/sing-box" ] &&
		ln -sfn "$persist_root/.sing-box/bin/sing-box" "$INSTALL_DIR/sing-box"
	[ -x "$persist_root/.sing-box/bin/start-sing-box" ] &&
		ln -sfn "$persist_root/.sing-box/bin/start-sing-box" "$INSTALL_DIR/start-sing-box"
	if [ -f "$persist_root/.sing-box/config.json" ]; then
		mkdir -p "$HOME/.config/sing-box"
		chmod 700 "$HOME/.config/sing-box"
		ln -sfn "$persist_root/.sing-box/config.json" "$HOME/.config/sing-box/config.json"
	fi

	# tailscale binaries (tailscaled.state stays directly on persistent storage;
	# tailscaled.sock and logs stay on local rootfs)
	[ -x "$persist_root/.tailscale/bin/tailscale" ] &&
		ln -sfn "$persist_root/.tailscale/bin/tailscale" "$INSTALL_DIR/tailscale"
	[ -x "$persist_root/.tailscale/bin/tailscaled" ] &&
		ln -sfn "$persist_root/.tailscale/bin/tailscaled" "$INSTALL_DIR/tailscaled"

	# lark-cli config & encrypted credentials (master.key + *.enc live under .local/share/lark-cli)
	link_persist_dir "$persist_root/.lark-cli" "$HOME/.lark-cli"
	link_persist_dir "$persist_root/.local/share/lark-cli" "$HOME/.local/share/lark-cli"
	[ -x "$persist_root/.local/bin/lark-cli" ] &&
		ln -sfn "$persist_root/.local/bin/lark-cli" "$INSTALL_DIR/lark-cli"

	# agy binary
	[ -x "$persist_root/.gemini/bin/agy" ] &&
		ln -sfn "$persist_root/.gemini/bin/agy" "$INSTALL_DIR/agy"
}

restore_persistent_remote_state

# "No root" is what this profile is built for, but it is not a given either
# way: a DSW/devbox container often runs as root, and a cluster login node
# never does. Try the package manager, then fall back to a static build that
# needs no privileges at all. Has to run before install_zsh_framework, which
# skips oh-my-zsh when zsh is missing, and after PATH picks up INSTALL_DIR,
# which is where the static build lands.
if [ "$HAVE_ZSH" -eq 0 ]; then
	log "installing zsh"
	if install_system_zsh; then
		zsh_source="the system package manager"
	elif install_static_zsh; then
		zsh_source="a static build in $HOME/.local"
	else
		zsh_source=""
	fi

	hash -r
	if [ -n "$zsh_source" ] && have zsh; then
		HAVE_ZSH=1
		log "zsh $(zsh -c 'print -r -- $ZSH_VERSION' 2>/dev/null) via $zsh_source"
	else
		warn "could not install zsh"
		warn "the linked config will sit unused until zsh is available"
	fi
fi

log "linking configuration"
apply_manifest "${MANIFEST_REMOTE[@]}"

log "syncing zsh framework and plugins"
install_zsh_framework

log "installing tools into $INSTALL_DIR"
failed=()

install_release_binary starship/starship starship \
	"starship-${triple_first}\\.tar\\.gz$" \
	"starship-${triple_then}\\.tar\\.gz$" || failed+=(starship)

install_release_binary BurntSushi/ripgrep rg \
	"ripgrep-[^/]+-${triple_first}\\.tar\\.gz$" \
	"ripgrep-[^/]+-${triple_then}\\.tar\\.gz$" || failed+=(ripgrep)

install_release_binary sharkdp/fd fd \
	"fd-[^/]+-${triple_first}\\.tar\\.gz$" \
	"fd-[^/]+-${triple_then}\\.tar\\.gz$" || failed+=(fd)

install_release_binary jesseduffield/lazygit lazygit \
	"lazygit_[^/]+_${os}_${lazygit_arch}\\.tar\\.gz$" || failed+=(lazygit)

install_release_binary ajeetdsouza/zoxide zoxide \
	"zoxide-[^/]+-${triple_first}\\.tar\\.gz$" \
	"zoxide-[^/]+-${triple_then}\\.tar\\.gz$" || failed+=(zoxide)

install_release_binary junegunn/fzf fzf \
	"fzf-[^/]+-${os}_${go_arch}\\.tar\\.gz$" || failed+=(fzf)

install_nvim || failed+=(neovim)

# LazyVim builds treesitter parsers with this, plus whatever cc is around.
install_release_binary tree-sitter/tree-sitter tree-sitter \
	"/tree-sitter-${release_os}-${ts_arch}\\.gz$" || failed+=(tree-sitter)

# Required by agy statusline.sh and title.sh.
install_release_binary jqlang/jq jq \
	"/jq-${release_os}-${go_arch}$" || failed+=(jq)

log "installing nvm and node ${NODE_VERSION}"
install_nvm || failed+=(nvm)

# install_nvm exports this exact NVM_DIR and selects its default Node in this
# shell. Reuse current/bin, or load an existing install if the network failed.
export NVM_DIR="$HOME/.nvm"
if [ -x "$NVM_DIR/current/bin/node" ]; then
	export PATH="$NVM_DIR/current/bin:$PATH"
elif [ -s "$NVM_DIR/nvm.sh" ]; then
	. "$NVM_DIR/nvm.sh"
	nvm use default >/dev/null 2>&1 || warn "could not select nvm's default node"
fi

if ! have pi; then
	if have npm; then
		log "installing Pi"
		npm install -g @earendil-works/pi-coding-agent || failed+=(pi)
	else
		warn "npm is unavailable; could not install pi"
		failed+=(pi)
	fi
fi
bash "$DOTFILES_ROOT/bootstrap/pi.sh" || failed+=(pi-config)

if ! have agy; then
	install_agy() {
		local agy_os agy_arch platform base="https://antigravity-cli-auto-updater-974169037036.us-central1.run.app"
		local manifest url sha512 actual tmp bin_src

		case "$os" in
			darwin) agy_os="darwin" ;;
			linux)
				if [ -f /lib/libc.musl-x86_64.so.1 ] || [ -f /lib/libc.musl-aarch64.so.1 ] || ldd /bin/ls 2>&1 | grep -q musl; then
					agy_os="linux_musl"
				else
					agy_os="linux"
				fi
				;;
			*) return 1 ;;
		esac
		case "$arch" in
			aarch64) agy_arch="arm64" ;;
			x86_64)  agy_arch="amd64" ;;
			*)       return 1 ;;
		esac
		if [ "$agy_os" = "linux_musl" ]; then
			platform="linux_${agy_arch}_musl"
		else
			platform="${agy_os}_${agy_arch}"
		fi

		manifest="$(curl -fsSL "$base/manifests/$platform.json")" || return 1
		url="$(printf '%s\n' "$manifest" | json_field url | head -n1)"
		sha512="$(printf '%s\n' "$manifest" | json_field sha512 | head -n1)"
		[ -n "$url" ] && [ -n "$sha512" ] || return 1

		tmp="$(mktemp -d)" || return 1
		if ! curl -fsSL "$url" -o "$tmp/payload"; then
			rm -rf "$tmp"
			return 1
		fi
		if [ "$os" = "darwin" ]; then
			actual="$(shasum -a 512 "$tmp/payload" | cut -d' ' -f1 || true)"
		else
			actual="$(sha512sum "$tmp/payload" | cut -d' ' -f1 || true)"
		fi
		if [ "$actual" != "$sha512" ]; then
			warn "agy checksum mismatch"
			rm -rf "$tmp"
			return 1
		fi
		case "$url" in
			*.tar.gz*)
				tar -xzf "$tmp/payload" -C "$tmp" antigravity || { rm -rf "$tmp"; return 1; }
				bin_src="$tmp/antigravity"
				;;
			*)
				bin_src="$tmp/payload"
				;;
		esac
		persist_root="$(detect_persist_root)"
		if [ -n "$persist_root" ]; then
			mkdir -p "$persist_root/.gemini/bin" "$INSTALL_DIR"
			install -m 0755 "$bin_src" "$persist_root/.gemini/bin/agy"
			ln -sfn "$persist_root/.gemini/bin/agy" "$INSTALL_DIR/agy"
		else
			install -m 0755 "$bin_src" "$INSTALL_DIR/agy"
		fi
		rm -rf "$tmp"
		hash -r 2>/dev/null || true
		"$INSTALL_DIR/agy" install --dir "$INSTALL_DIR" --skip-aliases --skip-path >/dev/null 2>&1 || true
		log "installed agy $(installed_version agy)"
	}

	log "installing Antigravity CLI (agy)"
	install_agy || failed+=(agy)
fi
bash "$DOTFILES_ROOT/bootstrap/gemini.sh" || failed+=(gemini-config)

# Pull plugins at the versions pinned in nvim/lazy-lock.json, so every box
# runs exactly what the workstation does. Mason tools are left to :Mason.
if have nvim; then
	log "restoring neovim plugins from lazy-lock.json"
	nvim --headless "+Lazy! restore" +qa >/dev/null 2>&1 || failed+=(nvim-plugins)
fi

if [ "${#failed[@]}" -gt 0 ]; then
	warn "could not install: ${failed[*]}"
	warn "re-run after setting GITHUB_TOKEN if this was an API rate limit"
fi

HANDOFF_BEGIN="# >>> dotfiles: prefer zsh >>>"
HANDOFF_END="# <<< dotfiles: prefer zsh <<<"

# Drop the hand-off block, and the blank line written ahead of it, from every
# bash startup file: which one received it depended on what existed at the
# time. The result is copied back with cat rather than moved into place, so a
# startup file that is a symlink stays one and the edit lands in its target.
remove_zsh_handoff() {
	local f tmp

	for f in "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile"; do
		[ -f "$f" ] && grep -Fxq "$HANDOFF_BEGIN" "$f" || continue
		tmp="$(mktemp)" || continue

		# A blank line is held back until the next line shows whether it was
		# the separator in front of the block.
		awk -v begin="$HANDOFF_BEGIN" -v end="$HANDOFF_END" '
			$0 == begin { skip = 1; held = 0; next }
			skip { if ($0 == end) skip = 0; next }
			held { print ""; held = 0 }
			$0 == "" { held = 1; next }
			{ print }
			END { if (held) print "" }
		' "$f" > "$tmp" && cat "$tmp" > "$f" &&
			log "removed the zsh hand-off from $(basename "$f")"
		rm -f "$tmp"
	done
}

# Make zsh the real login shell where that is possible, and fall back to a
# hand-off from the bash startup file where it is not. Only a real login
# shell gives `ssh host cmd`, scp and rsync the environment in ~/.zshenv;
# the hand-off covers interactive logins alone.
#
# chsh is only tried as root. For anyone else it prompts for a password in
# the middle of the bootstrap, and LDAP-managed cluster accounts refuse it
# outright. It also rejects any shell missing from /etc/shells, which a
# static build in ~/.local never is.
ensure_zsh_login_shell() {
	local zsh_path current="" target block

	zsh_path="$(command -v zsh)" || return 0

	# getent also covers LDAP accounts, which never appear in /etc/passwd.
	# Without it the current shell is unknown, so carry on as if it were bash.
	if have getent; then
		current="$(getent passwd "$(id -un)" | cut -d: -f7)" || current=""
	fi

	if [ "$(basename "${current:-none}")" = zsh ]; then
		remove_zsh_handoff
		log "login shell is already zsh"
		return 0
	fi

	if [ "$(id -u)" -eq 0 ] && grep -Fxq "$zsh_path" /etc/shells 2>/dev/null; then
		if chsh -s "$zsh_path" >/dev/null 2>&1 ||
			usermod -s "$zsh_path" "$(id -un)" >/dev/null 2>&1; then
			remove_zsh_handoff
			log "login shell is now zsh; open a new connection"
			return 0
		fi
		warn "could not change the login shell to $zsh_path"
	else
		log "chsh needs root and $zsh_path in /etc/shells; falling back to a bash hand-off"
	fi

	if [ -f "$HOME/.bash_profile" ]; then
		target="$HOME/.bash_profile"
	elif [ -f "$HOME/.bash_login" ]; then
		target="$HOME/.bash_login"
	else
		target="$HOME/.profile"
	fi

	if [ -f "$target" ] && grep -Fq "$HANDOFF_BEGIN" "$target"; then
		log "login shell already hands off to zsh via $(basename "$target")"
		return 0
	fi

	# PATH comes first: everything this profile installs lands in ~/.local/bin,
	# including zsh itself when it had to be a static build, and a bash login
	# shell has no reason to be looking there yet.
	block="$HANDOFF_BEGIN
case \":\$PATH:\" in
	*\":\$HOME/.local/bin:\"*) ;;
	*) PATH=\"\$HOME/.local/bin:\$PATH\"; export PATH ;;
esac

case \$- in
	*i*)
		if [ -z \"\${ZSH_VERSION:-}\" ] && [ -t 1 ] && command -v zsh >/dev/null 2>&1; then
			export SHELL=\"\$(command -v zsh)\"
			exec zsh -l
		fi
		;;
esac
$HANDOFF_END"

	printf '\n%s\n' "$block" >> "$target"
	log "added a zsh hand-off to $(basename "$target")"
}

if [ "$HAVE_ZSH" -eq 1 ]; then
	ensure_zsh_login_shell
fi

if [ ! -f "$HOME/.config/zsh/secrets.zsh" ]; then
	log "no secrets file yet; copy zsh/secrets.zsh.example to ~/.config/zsh/secrets.zsh"
fi

log "done — restart your shell or run: exec zsh"
