#!/bin/bash
#
# tests/test_fail2ban.sh - the jail must see OpenSSH 9.9+ (sshd-session) logins
#

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source "$REPO_ROOT/lib/security.sh"

write_jail() {
    FAIL2BAN_JAIL="$(mktemp -d)/jail.local"
    DRY_RUN=false
    CONFIG_SSH_PORT="1809"
    protect_file() { return 0; }
    cmd_exists() { return 0; }
    systemctl() { return 0; }
    fail2ban-client() { return 0; }
    configure_fail2ban >/dev/null 2>&1
}

test_jail_reads_sshd_session_from_ssh_unit() {
    write_jail || return 1
    assert_true "grep -qxF 'journalmatch = _SYSTEMD_UNIT=ssh.service + _COMM=sshd + _COMM=sshd-session' '$FAIL2BAN_JAIL'" || return 1
}

test_jail_filter_matches_sshd_session_messages() {
    write_jail || return 1
    assert_true "grep -qxF 'filter = sshd[mode=aggressive, _daemon=\"sshd(?:-session)?\"]' '$FAIL2BAN_JAIL'" || return 1
}
