#!/usr/bin/env bash
# Guard: running install.sh must not switch off extensions this machine already has.
# It runs the real function from install.sh; nothing on the system changes.
set -euo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
eval "$(sed -n '/^merge_lists() {/,/^}/p' "$repo/install.sh")"
fail() { echo "FAIL $*"; exit 1; }
declare -F merge_lists > /dev/null || fail "merge_lists is missing"

got="$(merge_lists "['saved@a', 'both@b']" "['both@b', 'local@c']")"
[ "$got" = "['saved@a', 'both@b', 'local@c']" ] || fail "merge: $got"
got="$(merge_lists "['saved@a']" "@as []")"
[ "$got" = "['saved@a']" ] || fail "empty local list: $got"
# Soft Brightness is wanted on both laptops since 30 December 2026. With the lid
# closed its slider exists only while use-backlight is false.
grep -A2 '^\[org/gnome/shell/extensions/soft-brightness-plus\]' "$repo/gnome/settings.ini" \
	| grep -qx 'use-backlight=false' || fail "soft-brightness would lose its slider"
# Below 100% it draws its own copy of the cursor, which Hide Cursor cannot hide.
grep -A2 '^\[org/gnome/shell/extensions/soft-brightness-plus\]' "$repo/gnome/settings.ini" \
	| grep -qx 'clone-mouse=false' || fail "the cursor would stay on the screen when dimmed"
# Extensions I switched off on one machine stay off there.
if grep -q '^disabled-extensions=' "$repo/gnome/settings.ini"; then fail "the list of switched-off extensions is overwritten"; fi
sed -n '/^setup_desktop() {/,/^}/p' "$repo/install.sh" | grep -q 'dconf dump / >' || fail "no backup before loading settings"
body="$(sed -n '/^setup_desktop() {/,/^}/p' "$repo/install.sh")"
# Every single write must already hold this machine's extensions and dock. A short
# list repaired a moment later still switches extensions off (30 December 2026).
eval "$(sed -n '/^load_gnome_settings() {/,/^}/p' "$repo/install.sh")"
declare -F load_gnome_settings > /dev/null || fail "load_gnome_settings is missing"
grep -q 'load_gnome_settings ' <<< "$body" || fail "setup_desktop does not use load_gnome_settings"
if grep -qE 'dconf load / <|gsettings set org.gnome.shell' <<< "$(grep -v '^[[:space:]]*#' <<< "$body")"; then
	fail "setup_desktop writes the lists itself"
fi
out="$(mktemp)"; trap 'rm -f "$out"' EXIT
dconf() {
	case "$*" in
		"read /org/gnome/shell/enabled-extensions") echo "$fake_on" ;;
		"read /org/gnome/shell/favorite-apps") echo "$fake_dock" ;;
		"load /") echo "=== load" >> "$out"; cat >> "$out" ;;
		*) echo "unexpected: dconf $*" >> "$out" ;;
	esac
}
fake_on="['local@c', 'ding@rastersoft.com']" fake_dock="['my.desktop']"
load_gnome_settings "$repo/gnome/settings.ini"
[ "$(grep -c '=== load' "$out")" = 1 ] || fail "not one single load"
if grep unexpected "$out"; then fail "an extra write"; fi
grep -qF "enabled-extensions=['local@c', 'ding@rastersoft.com', 'ubuntu-dock@ubuntu.com'" "$out" || fail "local extension missing in the load"
grep -qxF "favorite-apps=['my.desktop']" "$out" || fail "the dock is overwritten"
[ "$(wc -l < "$out")" = "$(($(wc -l < "$repo/gnome/settings.ini") + 1))" ] || fail "other settings lost"
# A new machine without its own lists gets the saved ones.
: > "$out"; fake_on="" fake_dock=""
load_gnome_settings "$repo/gnome/settings.ini"
[ "$(sed 1d "$out")" = "$(cat "$repo/gnome/settings.ini")" ] || fail "new machine: settings differ from the saved ones"
# GSConnect has an open port, so it must also be installed and switched on.
for ext in gsconnect@andyholmes.github.io caffeine@patapon.info soft-brightness-plus@joelkitching.com; do
	grep -q "install_ego_extension $ext" <<< "$body" || fail "$ext is not installed"
	grep '^enabled-extensions=' "$repo/gnome/settings.ini" | grep -q "$ext" || fail "$ext is not switched on"
done
echo PASS
