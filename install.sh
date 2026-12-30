#!/usr/bin/env bash
# linux-workstation/install.sh
#
# One command that turns a fresh Ubuntu 26.04 LTS desktop into my workstation:
# terminal settings, ufw firewall, my apps, and my GNOME desktop (keys,
# layouts, theme, extensions). Each machine also gets its role:
#     main  (ThinkPad E16)  n8n in Docker and Ollama with a small local model,
#                           both listening only on this machine; no SSH server
#     test  (Lenovo Legion) SSH key-only login, Wi-Fi power saving off
# GSConnect (shared clipboard) and SSH are reachable only through Tailscale.
#
# One command on a fresh machine (wget and tar are there from the start;
# git and curl are not), run as your normal user from the home folder:
#     cd ~ && wget -qO- https://github.com/BHarutyunyan/linux-workstation/archive/main.tar.gz | tar xz && ~/linux-workstation-main/install.sh
# Or from a clone:  ./install.sh
# It asks for your sudo password once. It is safe to run again: every step
# checks before it changes anything.
#
# Options (environment variables):
#     GITHUB_USER=name   whose public SSH keys to trust   (default BHarutyunyan)
#     ROLE=main|test     what this machine is for         (default from hostname)
#     ENABLE_SSH=1|0     install the SSH server           (default: test yes, main no)
#     LAN_SUBNET=a.b.c.0/24  home network whose old firewall rules are removed
#                                                         (default 192.168.15.0/24)
#     OLLAMA_MODEL=name  which model to download          (default qwen2.5:1.5b)
#     GIT_EMAIL=address  git commit email; skipped if empty
#     SKIP_APPS=1        skip desktop apps (faster test runs)
#     SKIP_DESKTOP=1     skip GNOME settings and extensions
#     DRY_RUN=1          show the apt update/upgrade plan; change nothing
#
# Only one copy runs at a time (a lock file), the way sysup.sh by Gevorg
# Hovhannisyan does it; a few other ideas below are from the same script.

set -euo pipefail

DRY_RUN="${DRY_RUN:-0}"
LOCK_FILE="/run/lock/linux-workstation-install.lock"

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GITHUB_USER="${GITHUB_USER:-BHarutyunyan}"
OLLAMA_MODEL="${OLLAMA_MODEL:-qwen2.5:1.5b}"
GIT_NAME="${GIT_NAME:-Anmahana}"
GIT_EMAIL="${GIT_EMAIL:-}"
SKIP_APPS="${SKIP_APPS:-0}"
SKIP_DESKTOP="${SKIP_DESKTOP:-0}"
LAN_SUBNET="${LAN_SUBNET:-192.168.15.0/24}"
LOG="$HOME/linux-workstation-install.log"
STAMP="$(date +%Y%m%d-%H%M%S)"
TMP_DIR="$(mktemp -d)"
export DEBIAN_FRONTEND=noninteractive

# ---------------------------------------------------------------- helpers ---

step() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
warn() { printf '\033[1;33m    ! %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mError: %s\033[0m\n' "$*" >&2; exit 1; }

apt_install() {
	if [ "$DRY_RUN" = "1" ]; then
		info "DRY-RUN, not installing: $*"
		return 0
	fi
	sudo apt-get install -y -q "$@"
}

is_installed() {
	dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q "ok installed"
}

# Put a symlink at $2 that points to $1 in this repo.
# An existing real file is kept as <name>.bak-<date>, never deleted.
link_file() {
	local src="$1" dest="$2"
	if [ "$(readlink "$dest" 2>/dev/null || true)" = "$src" ]; then
		info "ok      $dest"
		return 0
	fi
	mkdir -p "$(dirname "$dest")"
	if [ -e "$dest" ] || [ -L "$dest" ]; then
		mv "$dest" "$dest.bak-$STAMP"
		info "backup  $dest -> $dest.bak-$STAMP"
	fi
	ln -s "$src" "$dest"
	info "linked  $dest"
}

cleanup() {
	rm -rf "$TMP_DIR"
	if [ -n "${SUDO_KEEPALIVE_PID:-}" ]; then
		kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true
	fi
}
trap cleanup EXIT

# ------------------------------------------------------------------- role ---

# Which job does this machine have? The same idea as host= in apps.txt.
# An unknown hostname gets no role on purpose: the script asks "main or test?"
# instead of guessing what may be installed there.
default_role() {
	local host
	host="$(hostname)"
	case "${host,,}" in
		*liferpg*) echo main ;;
		*y520*)    echo test ;;
		*)         echo "" ;;
	esac
}

set_role() {
	ROLE="${ROLE:-$(default_role)}"
	if [ -z "$ROLE" ]; then
		# No answer (no keyboard, or Enter) falls through to the stop below.
		read -r -p "Unknown machine \"$(hostname)\". Is it main or test? " ROLE || ROLE=""
	fi
	case "$ROLE" in
		main) ENABLE_SSH="${ENABLE_SSH:-0}" ;;
		test) ENABLE_SSH="${ENABLE_SSH:-1}" ;;
		*)    die "Role must be main or test (ROLE=main or ROLE=test). Nothing was changed." ;;
	esac
}

# -------------------------------------------------------------- preflight ---

preflight() {
	[ "$EUID" -ne 0 ] || die "Run as your normal user, not with sudo. The script asks for sudo itself."

	# Only one copy of the script runs at a time (flock on a lock file).
	exec 9>"$LOCK_FILE"
	flock -n 9 || die "Another install.sh is already running (lock: $LOCK_FILE)."
	# shellcheck source=/dev/null
	. /etc/os-release
	[ "${ID:-}" = "ubuntu" ] || die "This script is for Ubuntu (found: ${ID:-unknown})."
	if [ "${VERSION_ID:-}" != "26.04" ]; then
		warn "Made for Ubuntu 26.04; this is ${VERSION_ID:-unknown}. GNOME extensions may not match."
	fi

	# Guard against running it on the wrong laptop (it happened once).
	if [ "${ASSUME_YES:-0}" != "1" ]; then
		local answer
		read -r -p "Set up THIS machine, \"$(hostname)\", as \"$ROLE\"? Type yes: " answer
		[ "$answer" = "yes" ] || die "Stopped. Nothing was changed."
	fi

	step "Asking for the sudo password once"
	sudo -v
	# Keep sudo alive until the script ends, so long downloads don't ask again.
	while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done &
	SUDO_KEEPALIVE_PID=$!
}

# ------------------------------------------------------ 2. terminal settings ---

setup_terminal() {
	step "2. Terminal settings: .bashrc, vim, git"
	link_file "$REPO_DIR/dotfiles/bashrc"                         "$HOME/.bashrc"
	link_file "$REPO_DIR/dotfiles/.bash_aliases"                  "$HOME/.bash_aliases"
	link_file "$REPO_DIR/dotfiles/.vimrc"                         "$HOME/.vimrc"
	link_file "$REPO_DIR/dotfiles/.vim/mycolors.vim"              "$HOME/.vim/mycolors.vim"
	link_file "$REPO_DIR/dotfiles/.vim/after/plugin/42header.vim" "$HOME/.vim/after/plugin/42header.vim"

	git config --global user.name "$GIT_NAME"
	git config --global color.ui true
	if [ -n "$GIT_EMAIL" ]; then
		git config --global user.email "$GIT_EMAIL"
	else
		info "GIT_EMAIL not set: run later  git config --global user.email you@example.com"
	fi
}

# ---------------------------------------------- 1. updates and basic tools ---

# Megabytes apt wants for the plan it printed (download + extra disk space).
# Units kB, MB and GB are understood; commas in numbers are ignored.
plan_size_mb() {
	printf '%s\n' "$1" | awk '
		function mb(n, u) { gsub(",", "", n); return n * (u == "kB" ? 1/1024 : u == "GB" ? 1024 : u == "B" ? 1/1048576 : 1) }
		/^Need to get /                { total += mb($4, $5) }
		/of additional disk space will/ { for (i = 1; i < NF; i++) if ($(i+1) ~ /^(B|kB|MB|GB)$/ && $i ~ /^[0-9]/) { total += mb($i, $(i+1)); break } }
		END { printf "%d", total + 0.999 }'
}

# Free space needed for the plan, plus a safety margin, both on the apt cache
# and on /usr (where packages are unpacked).
check_upgrade_space() {
	local margin_mb=512 need_mb free_cache free_usr
	need_mb=$(( $(plan_size_mb "$1") + margin_mb ))
	free_cache="$(df -Pm /var/cache/apt/archives | awk 'NR==2 {print $4}')"
	free_usr="$(df -Pm /usr | awk 'NR==2 {print $4}')"
	if [ "$free_cache" -lt "$need_mb" ] || [ "$free_usr" -lt "$need_mb" ]; then
		die "Not enough free space for the upgrade: need about ${need_mb} MB, have ${free_cache} MB (apt cache) / ${free_usr} MB (/usr)."
	fi
}

setup_packages() {
	step "1. System update and basic tools"
	sudo apt-get update -q
	if [ "$DRY_RUN" = "1" ]; then
		info "DRY-RUN, not upgrading. Plan:"
		apt-get -s upgrade | tee -a "$LOG"
		return 0
	fi
	check_upgrade_space "$(sudo apt-get --assume-no upgrade 2>&1 || true)"
	sudo apt-get upgrade -y -q
	apt_install curl gnupg jq zstd git vim valgrind shellcheck \
		python3-pip python3-venv restic keepassxc gh
	if [ ! -x "$HOME/.venv/bin/python" ]; then
		python3 -m venv "$HOME/.venv"
		info "created ~/.venv"
	fi
}

# ------------------------------------------------- 3. Tailscale and firewall ---

# Tailscale (a private encrypted network between my own devices) from its own
# apt source. The signing key must be the one I checked on 30 December 2026.
TAILSCALE_KEY_SHA256="3e03dacf222698c60b8e2f990b809ca1b3e104de127767864284e6c228f1fb39"

setup_tailscale() {
	step "3. Tailscale: private network between my own devices"
	local keyring=/usr/share/keyrings/tailscale-archive-keyring.gpg
	if is_installed tailscale; then
		info "ok      tailscale"
	else
		curl -fsSL https://pkgs.tailscale.com/stable/ubuntu/resolute.noarmor.gpg -o "$TMP_DIR/tailscale.gpg"
		echo "$TAILSCALE_KEY_SHA256  $TMP_DIR/tailscale.gpg" | sha256sum -c - > /dev/null \
			|| die "The Tailscale signing key is not the one I checked. Nothing was installed from it."
		sudo install -m 644 "$TMP_DIR/tailscale.gpg" "$keyring"
		echo "deb [signed-by=$keyring] https://pkgs.tailscale.com/stable/ubuntu resolute main" \
			| sudo tee /etc/apt/sources.list.d/tailscale.list > /dev/null
		sudo apt-get update -q
		apt_install tailscale
	fi
	sudo systemctl enable --now tailscaled
	if ! tailscale ip -4 > /dev/null 2>&1; then
		warn "Tailscale is not signed in. After this script run:  sudo tailscale up"
	fi
}

# Open $1/$2 on the Tailscale interface only. Older rules for the same port,
# "from anywhere" and "from the home network", are removed (IPv4 and IPv6).
allow_from_tailscale() {
	local port="$1" proto="$2"
	sudo ufw allow in on tailscale0 to any port "$port" proto "$proto"
	close_port "$port" "$proto"
}

close_port() {
	local port="$1" proto="$2"
	sudo ufw delete allow "$port/$proto" > /dev/null 2>&1 || true
	sudo ufw delete allow from "$LAN_SUBNET" to any port "$port" proto "$proto" > /dev/null 2>&1 || true
}

setup_firewall() {
	step "3. Firewall (ufw): block all incoming; GSConnect and SSH only through Tailscale"
	apt_install ufw
	sudo ufw status numbered | tee "$HOME/ufw-before-$STAMP.txt" > /dev/null
	sudo ufw default deny incoming
	sudo ufw default allow outgoing
	if [ "$ENABLE_SSH" = "1" ]; then
		sudo ufw allow in on tailscale0 to any port 22 proto tcp
		# Close SSH to other networks only when Tailscale works: no lockout.
		if tailscale ip -4 > /dev/null 2>&1; then
			close_port 22 tcp
		else
			warn "Tailscale is not signed in: older SSH rules stay. Run  sudo tailscale up,  then this script again."
		fi
	fi
	# GSConnect (shared clipboard), both laptops.
	allow_from_tailscale 1714:1764 tcp
	allow_from_tailscale 1714:1764 udp
	# Deskflow was removed on 30 December 2026: a USB switch does its job.
	close_port 24800 tcp
	sudo ufw --force enable
}

# ------------------------------------------------------ 4. SSH key-only login ---

setup_ssh() {
	step "4. SSH: key-only login"
	if [ "$ENABLE_SSH" != "1" ]; then
		info "role $ROLE: no SSH server (ENABLE_SSH=1 to install one)"
		return 0
	fi
	apt_install openssh-server

	local keys
	keys="$(curl -fsSL "https://github.com/${GITHUB_USER}.keys" || true)"
	if [ -z "$keys" ]; then
		# Never switch passwords off without a key in place: that is a lockout.
		warn "No public keys found at https://github.com/${GITHUB_USER}.keys"
		warn "Password login is left ON. Add a key to GitHub and run the script again."
		return 0
	fi

	install -d -m 700 "$HOME/.ssh"
	touch "$HOME/.ssh/authorized_keys"
	chmod 600 "$HOME/.ssh/authorized_keys"
	local key added=0
	while IFS= read -r key; do
		[ -n "$key" ] || continue
		if ! grep -qxF "$key" "$HOME/.ssh/authorized_keys"; then
			printf '%s\n' "$key" >> "$HOME/.ssh/authorized_keys"
			added=$((added + 1))
		fi
	done <<< "$keys"
	info "keys from GitHub: $added new"

	# sshd uses the FIRST value it reads, and files in sshd_config.d are read
	# in name order, so "00-" wins over Ubuntu's own 50-cloud-init.conf.
	local conf=/etc/ssh/sshd_config.d/00-linux-workstation.conf
	sudo tee "$conf" > /dev/null <<'EOF'
# Written by linux-workstation/install.sh
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
EOF
	sudo install -d -m 755 /run/sshd
	if ! sudo sshd -t; then
		sudo rm -f "$conf"
		die "sshd rejected the new settings; they were removed and SSH was not restarted."
	fi
	sudo systemctl enable --now ssh
	sudo systemctl restart ssh
}

# --------------------------------------------------------------- 5. Docker ---

setup_docker() {
	step "5. Docker"
	apt_install docker.io
	sudo systemctl enable --now docker
	# On purpose I do NOT add myself to the "docker" group: membership in it
	# equals root access. The script uses "sudo docker" instead.
}

# ------------------------------------------------------- 6. n8n in Docker ---

setup_n8n() {
	step "6. n8n in Docker, only on 127.0.0.1:5678 (main machine)"
	if [ "$ROLE" != "main" ]; then
		info "role $ROLE: no n8n"
		return 0
	fi
	if sudo docker container inspect n8n > /dev/null 2>&1; then
		sudo docker start n8n > /dev/null
		info "container n8n already exists; started"
	else
		sudo docker volume create n8n_data > /dev/null
		# "127.0.0.1:" matters: Docker writes its own firewall rules and goes
		# around ufw, so "-p 5678:5678" would open n8n to the whole network.
		sudo docker run -d --name n8n --restart unless-stopped \
			-p 127.0.0.1:5678:5678 \
			-e GENERIC_TIMEZONE=Asia/Yerevan -e TZ=Asia/Yerevan \
			-v n8n_data:/home/node/.n8n \
			docker.n8n.io/n8nio/n8n > /dev/null
		info "container n8n created"
	fi
}

# --------------------------------------------------------------- 7. Ollama ---

setup_ollama() {
	step "7. Ollama, only on 127.0.0.1:11434, model $OLLAMA_MODEL (main machine)"
	if [ "$ROLE" != "main" ]; then
		info "role $ROLE: no Ollama"
		return 0
	fi
	if ! command -v ollama > /dev/null; then
		# Manual install instead of "curl ollama.com/install.sh | sh": that
		# script tries to install NVIDIA CUDA drivers. Here the model runs on
		# the CPU, so the CUDA libraries in the archive are left out too.
		curl -fsSL https://ollama.com/download/ollama-linux-amd64.tar.zst \
			| sudo tar x --zstd -C /usr --wildcards --exclude='*cuda*'
		info "ollama installed to /usr"
	fi
	if ! id ollama > /dev/null 2>&1; then
		sudo useradd -r -s /bin/false -U -m -d /usr/share/ollama ollama
	fi
	sudo usermod -a -G ollama "$USER"

	sudo tee /etc/systemd/system/ollama.service > /dev/null <<'EOF'
[Unit]
Description=Ollama Service
After=network-online.target

[Service]
ExecStart=/usr/bin/ollama serve
User=ollama
Group=ollama
Restart=always
RestartSec=3
Environment="OLLAMA_HOST=127.0.0.1:11434"

[Install]
WantedBy=multi-user.target
EOF
	sudo systemctl daemon-reload
	sudo systemctl enable --now ollama

	local i up=0
	for i in $(seq 1 30); do
		if curl -fs http://127.0.0.1:11434/api/version > /dev/null; then up=1; break; fi
		sleep 1
	done
	[ "$up" = "1" ] || die "Ollama did not start after ${i}s; see: journalctl -u ollama"

	if ollama list | awk 'NR > 1 {print $1}' | grep -qx "$OLLAMA_MODEL"; then
		info "model $OLLAMA_MODEL already downloaded"
	else
		ollama pull "$OLLAMA_MODEL"
	fi
}

# ----------------------------------------------------------------- 8. apps ---

setup_apps() {
	step "8. Apps"
	if [ "$SKIP_APPS" = "1" ]; then
		info "SKIP_APPS=1: skipped"
		return 0
	fi

	# Brave: official key and repository file.
	if [ ! -f /etc/apt/sources.list.d/brave-browser-release.sources ]; then
		sudo curl -fsSLo /usr/share/keyrings/brave-browser-archive-keyring.gpg \
			https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg
		sudo curl -fsSLo /etc/apt/sources.list.d/brave-browser-release.sources \
			https://brave-browser-apt-release.s3.brave.com/brave-browser.sources
	fi
	# Claude Desktop: official key and repository (code.claude.com/docs/en/desktop-linux).
	if [ ! -f /etc/apt/sources.list.d/claude-desktop.list ]; then
		sudo curl -fsSLo /usr/share/keyrings/claude-desktop-archive-keyring.asc \
			https://downloads.claude.ai/claude-desktop/key.asc
		echo "deb [arch=amd64,arm64 signed-by=/usr/share/keyrings/claude-desktop-archive-keyring.asc] https://downloads.claude.ai/claude-desktop/apt/stable stable main" \
			| sudo tee /etc/apt/sources.list.d/claude-desktop.list > /dev/null
	fi
	sudo apt-get update -q
	apt_install brave-browser gnome-shell-extension-manager
	# --no-install-recommends skips QEMU for Cowork: it needs virtualization,
	# which is off on the Legion, and 8 GB is too little for its VM.
	sudo apt-get install -y -q --no-install-recommends claude-desktop

	# ChatGPT and Discord ship as .deb files. The ChatGPT package adds its
	# own apt repository, so later updates come with "apt upgrade".
	if ! is_installed chatgpt; then
		curl -fsSLo "$TMP_DIR/chatgpt_amd64.deb" \
			https://persistent.oaistatic.com/codex-app-prod/linux/deb/latest/chatgpt_amd64.deb
		apt_install "$TMP_DIR/chatgpt_amd64.deb"
	fi
	if ! is_installed zoom; then
		curl -fsSLo "$TMP_DIR/zoom_amd64.deb" https://zoom.us/client/latest/zoom_amd64.deb
		apt_install "$TMP_DIR/zoom_amd64.deb"
	fi
	if ! is_installed discord; then
		curl -fsSLo "$TMP_DIR/discord.deb" \
			"https://discord.com/api/download?platform=linux&format=deb"
		apt_install "$TMP_DIR/discord.deb"
	fi

	# Everything else (apt, snap, Flathub) is listed in apps.txt.
	# APPS_NO_PULL: never "git pull" while install.sh itself is running.
	APPS_NO_PULL=1 "$REPO_DIR/apps.sh"
}

# ------------------------------------------------------- 9. GNOME desktop ---

install_ego_extension() {
	# Download an extension from extensions.gnome.org for this GNOME version.
	local uuid="$1" shell_major url
	if [ -d "$HOME/.local/share/gnome-shell/extensions/$uuid" ]; then
		info "ok      $uuid"
		return 0
	fi
	shell_major="$(gnome-shell --version | grep -oE '[0-9]+' | head -n 1)"
	url="$(curl -fsSL "https://extensions.gnome.org/extension-info/?uuid=${uuid}&shell_version=${shell_major}" \
		| jq -r '.download_url // empty')"
	if [ -z "$url" ]; then
		warn "$uuid: no version for GNOME $shell_major on extensions.gnome.org"
		return 0
	fi
	curl -fsSLo "$TMP_DIR/$uuid.zip" "https://extensions.gnome.org${url}"
	gnome-extensions install --force "$TMP_DIR/$uuid.zip"
	info "installed $uuid"
}

# Two GNOME string lists into one, without doubles: "['a', 'b']" + "['b', 'c']".
merge_lists() {
	python3 -c '
import ast, sys
lists = [ast.literal_eval(a.replace("@as ", "")) for a in sys.argv[1:]]
print(list(dict.fromkeys(x for one in lists for x in one)))' "$@"
}

# Load the saved settings, but keep the extensions and the dock this machine has.
# The lists are merged before the load, not repaired after it: even a moment with
# a shorter list makes GNOME switch extensions off, and not all of them come back.
load_gnome_settings() {
	local saved="$1" had_on had_dock merged
	had_on="$(dconf read /org/gnome/shell/enabled-extensions)"
	had_dock="$(dconf read /org/gnome/shell/favorite-apps)"
	merged="$(merge_lists "${had_on:-[]}" "$(sed -n 's/^enabled-extensions=//p' "$saved")")"
	NEW_EXT="$merged" NEW_DOCK="$had_dock" awk '
		/^enabled-extensions=/ { print "enabled-extensions=" ENVIRON["NEW_EXT"]; next }
		/^favorite-apps=/ && ENVIRON["NEW_DOCK"] != "" { print "favorite-apps=" ENVIRON["NEW_DOCK"]; next }
		{ print }' "$saved" | dconf load /
}

# Values that only one role has, for example gnome/settings-main.ini for the E16.
# Loaded after the shared ones, so they win; a role without a file has none.
load_role_settings() {
	local own="$REPO_DIR/gnome/settings-$ROLE.ini"
	[ -f "$own" ] || return 0
	dconf load / < "$own"
	info "own settings of the $ROLE machine loaded"
}

# "Enabled" is only a wish: an extension can be enabled and still not run (Soft
# Brightness on the Legion, 30 December 2026). Ask GNOME for the state of each.
check_extensions() {
	local uuid state on bad=0
	if [ "$SKIP_DESKTOP" = "1" ] || [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] \
		|| ! command -v gnome-extensions > /dev/null; then
		return 0
	fi
	on="$(dconf read /org/gnome/shell/enabled-extensions)"
	echo "--- GNOME extensions that are switched on:"
	while read -r uuid; do
		[ -n "$uuid" ] || continue
		# A description may hold a line "State:" too, the real one is the last.
		state="$(LC_ALL=C gnome-extensions info "$uuid" 2> /dev/null \
			| sed -n 's/^  State: //p' | tail -n 1 || true)"
		case "$state" in
			ACTIVE) ;;
			"") warn "CHECK $uuid: GNOME does not see it yet; it starts after the next login"; bad=1 ;;
			*) warn "CHECK $uuid: switched on, but it does not run ($state)"; bad=1 ;;
		esac
	done < <(merge_lists "${on:-[]}" | python3 -c 'import ast, sys; print(*ast.literal_eval(sys.stdin.read()), sep="\n")')
	if [ "$bad" = "0" ]; then
		info "PASS  every switched-on extension runs"
	else
		info "After a logout and login ask again:  gnome-extensions list --active"
	fi
}

setup_desktop() {
	step "9. GNOME: extensions, keys, layouts, theme, Windows icon"
	if [ "$SKIP_DESKTOP" = "1" ]; then
		info "SKIP_DESKTOP=1: skipped"
		return 0
	fi
	if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] || ! command -v gnome-shell > /dev/null; then
		warn "No GNOME session here (over SSH?). Run the script in a terminal on the desktop."
		return 0
	fi

	install_ego_extension hidetopbar@mathieu.bidon.ca
	install_ego_extension hide-cursor@elcste.com
	install_ego_extension gsconnect@andyholmes.github.io
	install_ego_extension caffeine@patapon.info
	# Both laptops work with the lid closed on an external screen: GNOME has no
	# brightness slider for it, this extension adds one.
	install_ego_extension soft-brightness-plus@joelkitching.com
	local ext_dir="$HOME/.local/share/gnome-shell/extensions"
	mkdir -p "$ext_dir"
	cp -r "$REPO_DIR/gnome/extensions/dock-keyboard-autohide@boris" "$ext_dir/"
	info "installed dock-keyboard-autohide@boris (my own)"

	# Only chosen sections, never a whole "dconf dump": that would carry
	# E16-only things (screen scale, recent folders) to this machine.
	# A copy of the current settings first, so this step can be undone:
	#   dconf load / < ~/dconf-before-<date>.ini
	dconf dump / > "$HOME/dconf-before-$STAMP.ini"
	load_gnome_settings "$REPO_DIR/gnome/settings.ini"
	load_role_settings
	info "GNOME settings loaded"

	# "Link Up" icon: switches the shared clipboard (GSConnect) on.
	install -D -m 755 "$REPO_DIR/linkup/link-up" "$HOME/.local/bin/link-up"
	sed "s#^Exec=.*#Exec=$HOME/.local/bin/link-up#" "$REPO_DIR/linkup/link-up.desktop" > "$TMP_DIR/link-up.desktop"
	install -D -m 644 "$TMP_DIR/link-up.desktop" "$HOME/.local/share/applications/link-up.desktop"

	# Russian phonetic: ч on the ` key, ю on = (stock layout is the other way).
	# An xkb-data update undoes this: run the script again.
	local ru=/usr/share/X11/xkb/symbols/ru
	if sed -n '/xkb_symbols "phonetic"/,/^};/p' "$ru" | grep -q 'key <TLDE>.*Cyrillic_che'; then
		info "ok      ru(phonetic) ч/ю"
	else
		sudo cp "$ru" "$ru.bak-$STAMP"
		sudo sed -i '/xkb_symbols "phonetic"/,/^};/{
s/\(key <TLDE>.*\)Cyrillic_yu,\s*Cyrillic_YU/\1Cyrillic_che, Cyrillic_CHE/
s/\(key <AE12>.*\)Cyrillic_che,\s*Cyrillic_CHE/\1Cyrillic_yu, Cyrillic_YU/
}' "$ru"
		info "swapped ч/ю in ru(phonetic), original kept as $ru.bak-$STAMP"
	fi

	setup_dualboot
}

setup_dualboot() {
	# One-click "Windows" icon, only on machines that also boot Windows.
	if ! sudo efibootmgr 2>/dev/null | grep -q "Windows Boot Manager"; then
		info "no Windows on this machine: no Windows icon"
		return 0
	fi
	# Root-owned and outside my home: pkexec runs it as root, so a file I can
	# edit without a password must never be what it runs.
	sudo install -m 755 -o root -g root "$REPO_DIR/dualboot/to-windows" /usr/local/sbin/to-windows
	install -D -m 644 "$REPO_DIR/dualboot/to-windows.desktop" \
		"$HOME/.local/share/applications/to-windows.desktop"
	info "installed the Windows icon (/usr/local/sbin/to-windows)"
}

# ------------------------------------------------- Wi-Fi (test machine) ---

# Power saving on the Legion's Wi-Fi card made the home-network link drop.
setup_wifi() {
	[ "$ROLE" = "test" ] || return 0
	local conf=/etc/NetworkManager/conf.d/wifi-powersave-off.conf
	if [ -f "$conf" ]; then
		info "ok      $conf"
		return 0
	fi
	printf '[connection]\nwifi.powersave = 2\n' | sudo tee "$conf" > /dev/null
	info "wrote   $conf (takes effect after a reboot)"
}

# ------------------------------------------------- Legion hardware (test) ---

setup_legion() {
	[ "$ROLE" = "test" ] || return 0
	local dir="$REPO_DIR/legion"

	# A Bluetooth scan during Bluetooth playback makes the sound crackle; this
	# small service quits GNOME Settings when its scan stays on.
	install -D -m 755 "$dir/bt-scan-guard" "$HOME/.local/bin/bt-scan-guard"
	install -D -m 644 "$dir/bt-scan-guard.service" "$HOME/.config/systemd/user/bt-scan-guard.service"
	if systemctl --user daemon-reload 2>/dev/null; then
		systemctl --user enable --now bt-scan-guard.service
		info "bt-scan-guard is on"
	else
		warn "No user session here: later run  systemctl --user enable --now bt-scan-guard"
	fi

	# Its NVIDIA card is faulty: the free driver only waits for it at every boot.
	local conf=/etc/modprobe.d/blacklist-nouveau.conf
	if ! hostname | grep -qi y520; then
		info "not the Legion Y520: nouveau stays allowed"
	elif cmp -s "$dir/blacklist-nouveau.conf" "$conf"; then
		info "ok      $conf"
	else
		sudo install -m 644 -o root -g root "$dir/blacklist-nouveau.conf" "$conf"
		sudo update-initramfs -u -k all
		info "wrote   $conf (takes effect after a reboot)"
	fi
}

# ------------------------------------------------- login screen ---

# With a fingerprint reader, common-auth waits up to 10 seconds for a finger before
# it asks for the password. The login screen already runs the reader on its own
# (gdm-fingerprint), so its password field only froze. sudo keeps the fingerprint.
setup_login() {
	local dir="${PAM_DIR:-/etc/pam.d}" new
	local rules="$dir/gdm-password" common="$dir/common-auth"
	if [ ! -f "$rules" ] || ! grep -q '^auth.*pam_fprintd' "$common"; then
		info "no fingerprint login here: login screen unchanged"
		return 0
	fi
	if grep -q '^# linux-workstation: password without the fingerprint wait' "$rules"; then
		info "ok      login screen asks for the password at once"
		return 0
	fi
	# The other rules count how many lines to skip, so the reader's line may only
	# go when it is the first one.
	if ! grep -v '^#' "$common" | grep -m 1 '^auth' | grep -q pam_fprintd \
		|| ! grep -qx '@include common-auth' "$rules" \
		|| ! grep '^auth' "$common" | grep -q 'pam_unix.so'; then
		warn "login rules are not the ones I know: login screen unchanged"
		return 0
	fi
	new="$TMP_DIR/gdm-password"
	awk -v common="$common" '
		$0 == "@include common-auth" {
			print "# linux-workstation: password without the fingerprint wait (common-auth minus pam_fprintd)"
			while ((getline line < common) > 0)
				if (line ~ /^auth/ && line !~ /pam_fprintd/) print line
			next
		}
		{ print }' "$rules" > "$new"
	# Not into pam.d itself: every file there counts as a login service.
	sudo install -m 644 -o root -g root "$rules" "${PAM_BACKUP_DIR:-/var/backups}/gdm-password.before-$STAMP"
	sudo install -m 644 -o root -g root "$new" "$rules"
	info "login screen asks for the password at once (the finger still works)"
}

# ------------------------------------------------- camera (main machine) ---

# The built-in camera forgets its settings at every power-off. These files put
# them back at boot, on replug and after sleep. Root runs them, so root owns them.
setup_camera() {
	[ "$ROLE" = "main" ] || return 0
	if ! grep -qs ": Integrated C" /sys/class/video4linux/*/name; then
		info "no built-in colour camera here: no camera settings"
		return 0
	fi
	local dir="$REPO_DIR/camera"
	# Settings tuned on this machine win over the saved ones.
	if [ -f /etc/camera-settings.conf ]; then
		info "ok      /etc/camera-settings.conf (kept as it is)"
	else
		sudo install -m 644 -o root -g root "$dir/camera-settings.conf" /etc/camera-settings.conf
	fi
	sudo install -m 755 -o root -g root "$dir/camera-apply" /usr/local/sbin/camera-apply
	sudo install -m 755 -o root -g root "$dir/camera-apply.sleep" /usr/lib/systemd/system-sleep/camera-apply
	sudo install -m 644 -o root -g root "$dir/90-camera-settings.rules" /etc/udev/rules.d/90-camera-settings.rules
	sudo udevadm control --reload
	info "installed the camera settings (used from the next start)"
}

# ---------------------------------------------------- 10. daily updates ---

setup_auto_upgrade() {
	step "10. Daily updates: systemd timer, first start of each day"
	local unit changed=0
	cat > "$TMP_DIR/daily-upgrade.service" <<'EOF'
[Unit]
Description=Daily apt and flatpak upgrade
Wants=network-online.target
After=network-online.target
StartLimitIntervalSec=1h
StartLimitBurst=5

[Service]
Type=oneshot
Environment=DEBIAN_FRONTEND=noninteractive
ExecStart=/usr/bin/apt-get -o DPkg::Lock::Timeout=600 update -q
ExecStart=/usr/bin/apt-get -o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confold -y -q upgrade
ExecStart=-/usr/bin/flatpak update -y --noninteractive
Restart=on-failure
RestartSec=5min
EOF
	cat > "$TMP_DIR/daily-upgrade.timer" <<'EOF'
[Unit]
Description=Upgrade once a day, at the first start of the day

[Timer]
OnCalendar=daily
Persistent=true

[Install]
WantedBy=timers.target
EOF
	for unit in daily-upgrade.service daily-upgrade.timer; do
		if cmp -s "$TMP_DIR/$unit" "/etc/systemd/system/$unit"; then
			info "ok      $unit"
		else
			sudo install -m 644 "$TMP_DIR/$unit" "/etc/systemd/system/$unit"
			info "wrote   $unit"
			changed=1
		fi
	done
	if [ "$changed" = 1 ]; then
		sudo systemctl daemon-reload
	fi
	if systemctl is-enabled --quiet daily-upgrade.timer 2>/dev/null; then
		info "ok      daily-upgrade.timer is enabled"
	else
		sudo systemctl enable --now daily-upgrade.timer
		info "enabled daily-upgrade.timer"
	fi
}

# ----------------------------------------------------------- 11. self-check ---

# Is TCP port $1 one that this role is meant to listen on for the network?
port_expected() {
	local port="$1"
	if [ "$port" = "22" ] && [ "$ENABLE_SSH" = "1" ]; then return 0; fi
	[ "$port" -ge 1714 ] && [ "$port" -le 1764 ]
}

self_check() {
	step "11. Self-check (role: $ROLE)"
	local port unexpected="" open_rules

	echo "--- TCP ports listening outside localhost:"
	local exposed
	exposed="$(sudo ss -Htln | awk '{print $4}' \
		| grep -vE '^(127\.|\[::1\]|\[::ffff:127\.)|%tailscale0:' \
		| sed 's/.*://' | sort -un | tr '\n' ' ' || true)"
	for port in $exposed; do
		port_expected "$port" || unexpected="$unexpected $port"
	done
	if [ -z "$unexpected" ]; then
		info "PASS  nothing unexpected: ${exposed:-none}"
	else
		warn "CHECK unexpected ports:$unexpected"
	fi

	echo "--- Firewall:"
	sudo ufw status verbose
	open_rules="$(sudo ufw status | grep -E '^(22|24800|1714:1764)/' | grep -v ' on tailscale0 ' || true)"
	if [ -z "$open_rules" ]; then
		info "PASS  SSH and GSConnect are open only through Tailscale, Deskflow is closed"
	else
		warn "CHECK open outside Tailscale:"
		printf '%s\n' "$open_rules"
	fi

	echo "--- All listening ports:"
	sudo ss -tuln

	if [ "$ENABLE_SSH" = "1" ]; then
		echo "--- SSH settings in force:"
		sudo sshd -T | grep -Ei '^(pubkeyauthentication|passwordauthentication|kbdinteractiveauthentication|permitrootlogin) '
	fi

	if [ "$ROLE" = "main" ]; then
		echo "--- n8n:"
		sudo docker port n8n
		local code
		code="$(curl -s -o /dev/null -w '%{http_code}' --retry 10 --retry-delay 3 --retry-all-errors http://127.0.0.1:5678 || true)"
		info "http://127.0.0.1:5678 -> HTTP $code"

		echo "--- Ollama:"
		info "version $(curl -fs http://127.0.0.1:11434/api/version | jq -r .version)"
		ollama list
	fi
}

# ------------------------------------------------------------------- main ---

main() {
	exec > >(tee -a "$LOG") 2>&1
	echo "linux-workstation install, $(date), log: $LOG"
	set_role
	preflight
	setup_packages   # first: git and vim must exist before step 2 uses them
	if [ "$DRY_RUN" = "1" ]; then
		step "Dry run finished: nothing was changed"
		return 0
	fi
	setup_terminal
	setup_tailscale
	setup_firewall
	setup_ssh
	setup_docker
	setup_n8n
	setup_ollama
	setup_apps
	setup_desktop
	setup_wifi
	setup_legion
	setup_login
	setup_camera
	setup_auto_upgrade
	self_check
	step "Done"
	check_extensions   # last, so GNOME has had time to switch something off
	if [ -e /var/run/reboot-required ]; then
		warn "A reboot is recommended (see /var/run/reboot-required.pkgs)."
	fi
	info "Log out and back in once, so GNOME turns on the extensions."
	info "Then: sudo tailscale up (if not signed in); in GSConnect connect to the other laptop's Tailscale address."
	info "Then: gh auth login, gh auth setup-git (git uses gh, no token in a plain file)."
}

main "$@"
