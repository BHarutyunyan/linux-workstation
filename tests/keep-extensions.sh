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
# The function has to be used around the load, or the guard means nothing.
sed -n '/^setup_desktop() {/,/^}/p' "$repo/install.sh" | grep -q 'merge_lists ' || fail "setup_desktop does not merge"
# Soft Brightness gave a double cursor and stacked sliders: never switch it on.
if grep -q 'soft-brightness' "$repo/gnome/settings.ini" "$repo/install.sh"; then
	fail "soft-brightness is back"
fi
sed -n '/^setup_desktop() {/,/^}/p' "$repo/install.sh" | grep -q 'dconf dump / >' || fail "no backup before loading settings"
echo PASS
