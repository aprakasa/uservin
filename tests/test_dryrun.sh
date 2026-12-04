#!/bin/bash
#
# tests/test_dryrun.sh - --dry-run must not change the system
#

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/lib/report.sh"

# Replace every mutating command with a recorder
stub_mutators() {
    CALLS=$(mktemp)
    local cmd
    for cmd in apt-get rm cp mv mkdir install ln chmod chown systemctl sysctl \
               curl tar make ufw useradd usermod chpasswd hostnamectl \
               mkswap modprobe fallocate dd dpkg-deb; do
        eval "$cmd() { echo \"$cmd \$*\" >> \"\$CALLS\"; }"
    done
    timedatectl() {
        case "$1" in
            list-timezones) echo "UTC" ;;
            show) echo "UTC" ;;
            *) echo "timedatectl $*" >> "$CALLS" ;;
        esac
    }
    swapon() { [[ "$1" == "--show" ]] || echo "swapon $*" >> "$CALLS"; }
    ssh() { echo "OpenSSH_8.9p1" >&2; }
    DRY_RUN=true
    CONFIG_HOSTNAME="test-server"
    CONFIG_TIMEZONE="UTC"
    CONFIG_USERNAME="uservin_dryrun_user"
    CONFIG_SSH_PORT="2222"
    CONFIG_SSH_KEY="ssh-ed25519 AAAA test@example.com"
    CONFIG_ENABLE_AUTO_UPDATES="true"
    CONFIG_ENABLE_SWAP="true"
    CONFIG_ENABLE_ZRAM="true"
    CONFIG_ENABLE_MLKEM="true"
}

# Run a function and fail if it touched anything or tried to write a system file
assert_no_changes() {
    local output rc calls
    output=$("$@" 2>&1)
    rc=$?
    calls=$(command cat "$CALLS")
    command rm -f "$CALLS"
    assert_equals "0" "$rc" "$1 should succeed in dry-run" || return 1
    assert_equals "" "$calls" "$1 ran mutating commands" || return 1
    assert_false "[[ \"\$output\" == *'Permission denied'* || \"\$output\" == *'No such file'* ]]" \
        "$1 tried to write a file: $output" || return 1
}

test_dryrun_update_system() { stub_mutators; assert_no_changes update_system; }
test_dryrun_upgrade_openssh() { stub_mutators; assert_no_changes upgrade_openssh; }
test_dryrun_optimize_performance() { stub_mutators; assert_no_changes optimize_performance; }
test_dryrun_configure_auto_updates() { stub_mutators; assert_no_changes configure_auto_updates; }
test_dryrun_show_completion() { stub_mutators; assert_no_changes show_completion; }
test_dryrun_execute_setup() { stub_mutators; assert_no_changes execute_setup; }
