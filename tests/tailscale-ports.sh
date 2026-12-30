#!/usr/bin/env bash
# Guard: install.sh opens GSConnect and SSH only through Tailscale and never opens Deskflow.
# It runs the real functions from install.sh with a fake sudo; nothing on the system changes.
# shellcheck disable=SC2034,SC2329  # used by the functions loaded with eval
set -euo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail() { echo "FAIL $*"; exit 1; }
for f in allow_from_tailscale close_port setup_firewall port_expected; do
	eval "$(sed -n "/^$f() {/,/^}/p" "$repo/install.sh")"
	declare -F "$f" > /dev/null || fail "$f is missing"
done

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
HOME="$tmp" STAMP=test LAN_SUBNET=192.168.15.0/24
step() { :; }
apt_install() { :; }
sudo() { echo "$*" >> "$tmp/calls"; }
warn() { :; }
tailscale() { [ "$signed_in" = 1 ]; }

for ROLE in main test; do
	: > "$tmp/calls"
	if [ "$ROLE" = test ]; then ENABLE_SSH=1; else ENABLE_SSH=0; fi
	signed_in=1
	setup_firewall
	opened="$(grep '^ufw allow' "$tmp/calls" | grep -v ' in on tailscale0 ' || true)"
	[ -z "$opened" ] || fail "$ROLE opens outside Tailscale: $opened"
	for proto in tcp udp; do
		grep -qx "ufw allow in on tailscale0 to any port 1714:1764 proto $proto" "$tmp/calls" || fail "$ROLE: GSConnect $proto not on tailscale0"
		grep -qx "ufw delete allow from $LAN_SUBNET to any port 1714:1764 proto $proto" "$tmp/calls" || fail "$ROLE: old home rule stays ($proto)"
	done
	if port_expected 24800; then fail "$ROLE: 24800 counts as expected"; fi
done
# SSH: moved to Tailscale; the old rule goes only when Tailscale is signed in (no lockout).
grep -qx "ufw allow in on tailscale0 to any port 22 proto tcp" "$tmp/calls" || fail "SSH is not on tailscale0"
grep -qx "ufw delete allow 22/tcp" "$tmp/calls" || fail "the old SSH rule stays"
: > "$tmp/calls"
signed_in=0
setup_firewall
if grep -q "^ufw delete allow 22/tcp" "$tmp/calls"; then fail "SSH would be closed without Tailscale"; fi
if grep -vE '^[[:space:]]*#' "$repo/apps.txt" | grep -qi deskflow; then fail "Deskflow is back in apps.txt"; fi
sed -n '/^main() {/,/^}/p' "$repo/install.sh" | grep -q 'setup_tailscale' || fail "main does not install Tailscale"
echo PASS
