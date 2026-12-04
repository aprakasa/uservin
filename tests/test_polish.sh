#!/bin/bash
#
# tests/test_polish.sh - zram sizing, config mode, credentials box, SSH detection
#

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source "$REPO_ROOT/lib/report.sh"

zram_setup() {
    WORK=$(mktemp -d)
    CALLS="$WORK/calls"; : > "$CALLS"
    ZRAMSWAP_CONFIG="$WORK/zramswap"
    BACKUP_DIR="$WORK"; BACKUP_FILES=(); CREATED_FILES=()
    DRY_RUN=false
    CONFIG_ENABLE_ZRAM="true"
    systemctl() { echo "systemctl $*" >> "$CALLS"; }
}

# The package starts zram itself with 256 MiB, so it must be reconfigured
test_zram_tools_is_configured_even_when_already_active() {
    zram_setup
    echo "#ALGO=lz4" > "$ZRAMSWAP_CONFIG"
    configure_zram >/dev/null 2>&1 || return 1
    assert_true "grep -qx PERCENT=50 '$ZRAMSWAP_CONFIG'" || return 1
    assert_true "grep -qx ALGO=zstd '$ZRAMSWAP_CONFIG'" || return 1
    assert_true "grep -qx 'systemctl restart zramswap' '$CALLS'" || return 1
}

test_zram_falls_back_to_lz4() {
    zram_setup
    echo "#x" > "$ZRAMSWAP_CONFIG"
    systemctl() { [[ "$1" != "restart" ]] || grep -qx ALGO=lz4 "$ZRAMSWAP_CONFIG"; }
    configure_zram >/dev/null 2>&1 || return 1
    assert_true "grep -qx ALGO=lz4 '$ZRAMSWAP_CONFIG'" || return 1
}

test_zram_reports_failure() {
    zram_setup
    systemctl() { [[ "$1" != "restart" ]]; }
    echo "#x" > "$ZRAMSWAP_CONFIG"
    local rc=0
    configure_zram >/dev/null 2>&1 || rc=$?
    assert_equals "1" "$rc" || return 1
}

packages_requested() {
    CONFIG_ENABLE_ZRAM="$1"
    apt-cache() { return 0; }
    upgrade_openssh() { :; }
    execute_cmd() { echo "$1"; }
    install_packages
}

test_zram_tools_installed_only_when_wanted() {
    assert_contains "$(packages_requested true)" "zram-tools" || return 1
    assert_false "[[ \"\$(packages_requested false)\" == *'-qq'*zram-tools* ]]" || return 1
}

test_config_mode_does_not_ask_to_continue() {
    CONFIG_FILE="config.ini"
    prompt_yesno() { echo "ASKED"; }
    local output
    output=$(show_welcome)
    assert_false "[[ \"\$output\" == *ASKED* ]]" || return 1
}

test_credentials_box_has_no_raw_escapes() {
    local output
    output=$(show_credentials bob s3cret)
    assert_contains "$output" "Password: s3cret" || return 1
    assert_false "[[ \"\$output\" == *'\\033'* ]]" "literal escape printed" || return 1
}

# sudo drops SSH_* variables, so the process tree has to be checked
test_ssh_session_detected_under_sudo() {
    unset SSH_CLIENT SSH_TTY SSH_CONNECTION
    ps() {
        case "$*" in
            *"comm="*" $$") echo bash ;;
            *"ppid="*" $$") echo 500 ;;
            *"comm="*" 500") echo sshd ;;
            *) echo 1 ;;
        esac
    }
    assert_true "is_ssh_session" || return 1
}

test_console_session_is_not_ssh() {
    unset SSH_CLIENT SSH_TTY SSH_CONNECTION
    ps() { case "$*" in *comm=*) echo bash ;; *) echo 1 ;; esac; }
    assert_false "is_ssh_session" || return 1
}
