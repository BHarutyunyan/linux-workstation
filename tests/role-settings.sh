#!/usr/bin/env bash
# Guard: the main machine keeps its own GNOME values after the shared ones are
# loaded, and the test machine never gets them. Real files, a throwaway dconf.
set -euo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail() { echo "FAIL $*"; exit 1; }
if [ "${1:-}" != inside ]; then
	work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
	mkdir -m 700 "$work/config" "$work/run"
	XDG_CONFIG_HOME="$work/config" XDG_RUNTIME_DIR="$work/run" dbus-run-session -- "$0" inside 2> /dev/null
	exit
fi
eval "$(sed -n '/^load_role_settings() {/,/^}/p' "$repo/install.sh")"
declare -F load_role_settings > /dev/null || fail "load_role_settings is missing"
# shellcheck disable=SC2016  # the text is searched as it stands in install.sh
grep -A 1 'load_gnome_settings "$REPO_DIR' "$repo/install.sh" | grep -q '^	load_role_settings$' \
	|| fail "the role's values are not loaded right after the shared ones"
info() { :; }
export REPO_DIR="$repo"
sleep_key=/org/gnome/settings-daemon/plugins/power/sleep-inactive-ac-timeout
bar_key=/org/gnome/shell/extensions/hidetopbar/pressure-threshold
values() { echo "$(dconf read "$sleep_key") $(dconf read "$bar_key")"; }

[ -z "$(dconf read "$sleep_key")" ] || fail "this is not a throwaway dconf"
dconf load / < "$repo/gnome/settings.ini"
shared="$(values)"
export ROLE='test'; load_role_settings
[ "$(values)" = "$shared" ] || fail "the test machine got other values: $(values)"
ROLE='main'; load_role_settings
[ "$(values)" = "7200 0" ] || fail "the main machine lost its own values: $(values)"
[ "$shared" != "7200 0" ] || fail "settings.ini already has these values: the file is not needed"
echo PASS
