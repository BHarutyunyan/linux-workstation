#!/usr/bin/env bash
# Guard: the free-space check reads apt's plan correctly, and DRY_RUN stops before any change.
# Runs the real function from install.sh; nothing on the system changes.
set -euo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
eval "$(sed -n '/^plan_size_mb() {/,/^}/p' "$repo/install.sh")"
fail() { echo "FAIL $*"; exit 1; }
declare -F plan_size_mb > /dev/null || fail "plan_size_mb is missing"

got="$(plan_size_mb $'Need to get 38.2 MB of archives.\nAfter this operation, 154 MB of additional disk space will be used.')"
[ "$got" = "193" ] || fail "MB plan gave $got, expected 193"
got="$(plan_size_mb $'Need to get 1,234 kB of archives.\nAfter this operation, 2 GB of additional disk space will be used.')"
[ "$got" = "2050" ] || fail "kB/GB plan gave $got, expected 2050"
got="$(plan_size_mb "0 upgraded, 0 newly installed")"
[ "$got" = "0" ] || fail "empty plan gave $got, expected 0"

# DRY_RUN must stop main() right after the package plan, before the firewall and the rest.
sed -n '/^main() {/,/^}/p' "$repo/install.sh" | awk '/setup_packages/ {f=1} f && /DRY_RUN/ {ok=1} /setup_terminal/ {exit} END {exit !ok}' \
	|| fail "main() does not stop on DRY_RUN before the other steps"
echo PASS
