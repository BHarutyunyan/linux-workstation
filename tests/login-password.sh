#!/usr/bin/env bash
# Guard: the login screen must ask for the password without waiting for a finger,
# and must never lose the password check itself. Real function, copied rules, fake sudo.
set -euo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail() { echo "FAIL $*"; exit 1; }
eval "$(sed -n '/^setup_login() {/,/^}/p' "$repo/install.sh")"
declare -F setup_login > /dev/null || fail "setup_login is missing"
grep -q '^	setup_login$' "$repo/install.sh" || fail "main does not call setup_login"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
export PAM_DIR="$work/pam.d" PAM_BACKUP_DIR="$work/backup" TMP_DIR="$work" STAMP=test
mkdir "$PAM_DIR" "$PAM_BACKUP_DIR"
info() { said="$*"; }
warn() { said="WARN $*"; }
sudo() { [ "$1" = install ] || fail "sudo $*"; install -m 644 "${@: -2}"; }

unix='auth	[success=2 default=ignore]	pam_unix.so nullok try_first_pass'
deny='auth	requisite			pam_deny.so'
rules() {
	printf '%s\n' '# comment' "$@" "$unix" "$deny" 'auth	required	pam_permit.so' > "$PAM_DIR/common-auth"
	printf '%s\n' '#%PAM-1.0' 'auth    requisite       pam_nologin.so' '@include common-auth' '@include common-account' > "$PAM_DIR/gdm-password"
	cp "$PAM_DIR/gdm-password" "$work/before"
}
finger='auth	[success=3 default=ignore]	pam_fprintd.so max-tries=1 timeout=10 # debug'

rules "$finger"; cp "$PAM_DIR/common-auth" "$work/common"
setup_login
grep -q '^[^#]*pam_fprintd' "$PAM_DIR/gdm-password" && fail "still waits for a finger"
grep -qxF "$unix" "$PAM_DIR/gdm-password" || fail "the password check is gone"
grep -qxF "$deny" "$PAM_DIR/gdm-password" || fail "the refusal is gone"
grep -qx '@include common-account' "$PAM_DIR/gdm-password" || fail "other rules lost"
cmp -s "$PAM_DIR/common-auth" "$work/common" || fail "common-auth (sudo) was changed"
cmp -s "$PAM_BACKUP_DIR/gdm-password.before-test" "$work/before" || fail "no backup"
cp "$PAM_DIR/gdm-password" "$work/once"; setup_login
cmp -s "$PAM_DIR/gdm-password" "$work/once" || fail "a second run changes it again"

rules; setup_login
cmp -s "$PAM_DIR/gdm-password" "$work/before" || fail "changed without a fingerprint reader"
rules 'auth	required	pam_other.so' "$finger"; setup_login
cmp -s "$PAM_DIR/gdm-password" "$work/before" || fail "changed rules it does not know"
[[ "$said" == WARN* ]] || fail "no warning about unknown rules"
echo PASS
