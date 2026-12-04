#!/bin/bash
#
# tests/test_rollback.sh - failures are detected and rollback really restores
#

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source "$REPO_ROOT/lib/report.sh"

rollback_setup() {
    WORK=$(mktemp -d)
    BACKUP_DIR="$WORK/backups"
    mkdir -p "$BACKUP_DIR" "$WORK/etc/ssh" "$WORK/etc/ufw"
    BACKUP_FILES=()
    CREATED_FILES=()
    ROLLBACK_NEEDED=false
    DRY_RUN=false
    SERVICE_CALLS="$WORK/calls"
    : > "$SERVICE_CALLS"
    systemctl() { echo "systemctl $*" >> "$SERVICE_CALLS"; }
    sshd() { return 0; }
    ufw() { echo "ufw $*" >> "$SERVICE_CALLS"; }
    hostnamectl() { echo "hostnamectl $*" >> "$SERVICE_CALLS"; }
    CONFIG_USERNAME="uservin_test_user"
    CONFIG_SSH_PORT="2222"
    CONFIG_SSH_KEY="ssh-ed25519 AAAA test@example.com"
}

called() { grep -qx "$1" "$SERVICE_CALLS"; }

test_rollback_restores_every_file_under_set_e() {
    rollback_setup
    echo a > "$WORK/a"; echo b > "$WORK/b"
    backup_file "$WORK/a"; backup_file "$WORK/b"
    echo changed > "$WORK/a"; echo changed > "$WORK/b"
    # A separate bash keeps 'set -e' active, as it is in the EXIT trap. A subshell
    # would not: the runner calls tests from an 'if', which disables it.
    bash -c 'set -e
        source "$1/lib/utils.sh"; source "$1/lib/safety.sh"
        BACKUP_FILES=("$2/a|$2/backups/a" "$2/b|$2/backups/b")
        rollback_changes' _ "$REPO_ROOT" "$WORK" >/dev/null 2>&1
    local rc=$?
    assert_equals "0" "$rc" || return 1
    assert_equals "a b" "$(cat "$WORK/a") $(cat "$WORK/b")" || return 1
}

test_rollback_removes_files_that_did_not_exist() {
    rollback_setup
    protect_file "$WORK/new.conf" || return 1
    echo x > "$WORK/new.conf"
    rollback_changes >/dev/null
    assert_false "[[ -e '$WORK/new.conf' ]]" "created file should be removed" || return 1
}

test_restore_script_works_from_any_directory() {
    rollback_setup
    echo original > "$WORK/file"
    backup_file "$WORK/file"
    protect_file "$WORK/new.conf"
    echo changed > "$WORK/file"; echo x > "$WORK/new.conf"
    create_restore_script
    (cd / && bash "$BACKUP_DIR/restore.sh" >/dev/null)
    assert_equals "original" "$(cat "$WORK/file")" || return 1
    assert_false "[[ -e '$WORK/new.conf' ]]" || return 1
}

test_rollback_reloads_ssh_and_fail2ban() {
    rollback_setup
    mkdir -p "$WORK/etc/fail2ban"
    echo a > "$WORK/etc/ssh/sshd_config"; echo b > "$WORK/etc/fail2ban/jail.local"
    backup_file "$WORK/etc/ssh/sshd_config"; backup_file "$WORK/etc/fail2ban/jail.local"
    rollback_changes >/dev/null
    assert_true "called 'systemctl reload ssh'" || return 1
    assert_true "called 'systemctl restart fail2ban'" || return 1
}

test_rollback_does_not_reload_invalid_sshd_config() {
    rollback_setup
    sshd() { return 1; }
    echo a > "$WORK/etc/ssh/sshd_config"
    backup_file "$WORK/etc/ssh/sshd_config"
    rollback_changes >/dev/null
    assert_false "called 'systemctl reload ssh'" || return 1
}

test_rollback_disables_ufw_that_was_inactive() {
    rollback_setup
    echo "ENABLED=no" > "$WORK/etc/ufw/ufw.conf"
    backup_file "$WORK/etc/ufw/ufw.conf"
    echo "ENABLED=yes" > "$WORK/etc/ufw/ufw.conf"
    rollback_changes >/dev/null
    assert_true "called 'ufw disable'" || return 1
}

test_rollback_reloads_ufw_that_was_active() {
    rollback_setup
    echo "ENABLED=yes" > "$WORK/etc/ufw/ufw.conf"
    backup_file "$WORK/etc/ufw/ufw.conf"
    rollback_changes >/dev/null
    assert_true "called 'ufw reload'" || return 1
}

test_rollback_restores_runtime_hostname() {
    rollback_setup
    echo oldname > "$WORK/etc/hostname"
    backup_file "$WORK/etc/hostname"
    echo newname > "$WORK/etc/hostname"
    rollback_changes >/dev/null
    assert_true "called 'hostnamectl set-hostname oldname'" || return 1
}

test_rollback_runs_only_once() {
    rollback_setup
    echo original > "$WORK/f"
    backup_file "$WORK/f"
    set_rollback_needed
    check_rollback >/dev/null
    echo later > "$WORK/f"
    check_rollback >/dev/null
    assert_equals "later" "$(cat "$WORK/f")" || return 1
}

# Steps must report failure themselves: 'set -e' is off inside execute_setup
expect_failure() {
    local rc=0
    "$@" >/dev/null 2>&1 || rc=$?
    assert_equals "1" "$rc" "$1 should fail" || return 1
}

test_create_admin_user_fails_when_usermod_fails() {
    rollback_setup
    id() { return 1; }
    useradd() { return 0; }
    openssl() { echo secret; }
    chpasswd() { cat >/dev/null; }
    usermod() { return 1; }
    expect_failure create_admin_user
}

test_setup_ssh_keys_fails_when_chown_fails() {
    rollback_setup
    id() { return 0; }
    getent() { echo "u:x:1:1::$WORK:/bin/bash"; }
    chown() { return 1; }
    expect_failure setup_ssh_keys
}

test_steps_stop_when_backup_fails() {
    rollback_setup
    protect_file() { return 1; }
    cmd_exists() { return 0; }
    expect_failure harden_ssh || return 1
    expect_failure configure_ufw || return 1
    expect_failure configure_fail2ban || return 1
    expect_failure optimize_performance || return 1
    expect_failure set_hostname || return 1
    assert_false "grep -q reset '$SERVICE_CALLS'" "firewall untouched" || return 1
}
