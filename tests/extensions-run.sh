#!/usr/bin/env bash
# Guard: install.sh names every GNOME extension that is switched on but does not run.
# It runs the real functions from install.sh with a made-up GNOME; nothing changes.
set -euo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail() { echo "FAIL $*"; exit 1; }
eval "$(sed -n '/^merge_lists() {/,/^}/p' "$repo/install.sh")"
eval "$(sed -n '/^check_extensions() {/,/^}/p' "$repo/install.sh")"
declare -F check_extensions > /dev/null || fail "check_extensions is missing"
info() { echo "  $*"; }
warn() { echo "! $*"; }
export SKIP_DESKTOP=0
export DBUS_SESSION_BUS_ADDRESS=made-up
dconf() { echo "$fake_on"; }
gnome-extensions() {
	[ "$1" = info ] || fail "asked GNOME for more than info: $*"
	case "$2" in
		good@a) printf '%s\n  State: ACTIVE\n' "$2" ;;
		talks@a) printf '%s\n  State: of the art\n  State: ACTIVE\n' "$2" ;;
		dead@b) printf '%s\n  State: INACTIVE\n' "$2" ;;
		broken@c) printf '%s\n  State: ERROR\n' "$2" ;;
		*) echo "doesn't exist" >&2; return 2 ;;
	esac
}

fake_on="['good@a', 'talks@a']"
got="$(check_extensions)"
grep -q 'PASS' <<< "$got" || fail "all run, but no PASS: $got"
if grep -q 'CHECK' <<< "$got"; then fail "false alarm: $got"; fi

fake_on="['good@a', 'dead@b', 'broken@c', 'new@d']"
got="$(check_extensions)"
grep -q 'CHECK dead@b.*INACTIVE' <<< "$got" || fail "a dead extension is not named: $got"
grep -q 'CHECK broken@c.*ERROR' <<< "$got" || fail "a broken extension is not named: $got"
grep -q 'CHECK new@d.*next login' <<< "$got" || fail "a new extension is not explained: $got"
if grep -q 'PASS\|good@a' <<< "$got"; then fail "wrong PASS or alarm: $got"; fi

fake_on=""
check_extensions | grep -q PASS || fail "an empty list must not stop the script"

# The check stands after "Done", when the settings have long been loaded.
sed -n '/^main() {/,/^}/p' "$repo/install.sh" | grep -A1 'step "Done"' | grep -q check_extensions \
	|| fail "main does not call check_extensions after Done"
echo "PASS extensions that do not run are named"
