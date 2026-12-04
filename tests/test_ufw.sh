#!/bin/bash
#
# tests/test_ufw.sh - the firewall must never lock out the current SSH port
#

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/lib/security.sh"

stub_firewall() {
    UFW_CALLS=$(mktemp)
    DRY_RUN=false
    CONFIG_SSH_PORT="2222"
    SSHD_PORTS="22"
    SS_OUTPUT=""
    SOCKET_LISTEN=""
    unset SSH_CONNECTION
    cmd_exists() { return 0; }
    ufw() { echo "$*" >> "$UFW_CALLS"; }
    sshd() { local p; for p in $SSHD_PORTS; do echo "port $p"; done; }
    ss() { echo "$SS_OUTPUT"; }
    systemctl() { echo "$SOCKET_LISTEN"; }
}

allowed() { grep -q "^allow $1/tcp" "$UFW_CALLS"; }

test_ufw_keeps_current_port_from_sshd() {
    stub_firewall
    configure_ufw >/dev/null 2>&1 || return 1
    assert_true "allowed 2222" "new port allowed" || return 1
    assert_true "allowed 22" "current port stays allowed" || return 1
}

test_ufw_keeps_port_of_active_session() {
    stub_firewall
    SSHD_PORTS=""
    SSH_CONNECTION="203.0.113.5 50000 198.51.100.7 2200"
    configure_ufw >/dev/null 2>&1 || return 1
    assert_true "allowed 2200" "session port stays allowed" || return 1
}

test_ufw_keeps_listening_and_socket_ports() {
    stub_firewall
    SSHD_PORTS=""
    SS_OUTPUT='LISTEN 0 128 [::]:2022 [::]:* users:(("sshd",pid=1,fd=3))
LISTEN 0 128 0.0.0.0:80 0.0.0.0:* users:(("nginx",pid=2,fd=3))'
    SOCKET_LISTEN="Listen=[::]:2023 (Stream)"
    configure_ufw >/dev/null 2>&1 || return 1
    assert_true "allowed 2022" "listening port" || return 1
    assert_true "allowed 2023" "socket port" || return 1
    assert_false "allowed 80" "non-SSH ports are not opened" || return 1
}

test_ufw_falls_back_to_port_22() {
    stub_firewall
    SSHD_PORTS=""
    configure_ufw >/dev/null 2>&1 || return 1
    assert_true "allowed 22" || return 1
}

test_ufw_not_enabled_when_allow_fails() {
    stub_firewall
    ufw() { echo "$*" >> "$UFW_CALLS"; [[ "$1" != "allow" ]]; }
    local rc=0
    configure_ufw >/dev/null 2>&1 || rc=$?
    assert_equals "1" "$rc" || return 1
    assert_false "grep -qx enable '$UFW_CALLS'" "must not enable" || return 1
}
