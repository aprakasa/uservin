#!/bin/bash
#
# tests/test_postquantum.sh - post-quantum by default, ML-KEM build opt-in
#

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source "$REPO_ROOT/lib/report.sh"

CLASSIC="curve25519-sha256"
SNTRUP_OLD="sntrup761x25519-sha512@openssh.com"

# $@ = algorithms the fake OpenSSH supports
fake_openssh() {
    FAKE_KEX=$(printf '%s\n' "$@")
    ssh() { echo "$FAKE_KEX"; }
    DRY_RUN=false
}

test_kex_ubuntu_stock_uses_only_supported_names() {
    fake_openssh "$CLASSIC" "$SNTRUP_OLD"
    local kex
    kex=$(build_kex_algorithms)
    assert_equals "$SNTRUP_OLD" "${kex%%,*}" "post-quantum first" || return 1
    assert_false "[[ ',$kex,' == *,sntrup761x25519-sha512,* ]]" "unsupported name written" || return 1
    assert_false "[[ '$kex' == *mlkem* ]]" || return 1
}

test_kex_new_openssh_prefers_mlkem() {
    fake_openssh "$CLASSIC" "$SNTRUP_OLD" sntrup761x25519-sha512 mlkem768x25519-sha256
    local kex
    kex=$(build_kex_algorithms)
    assert_contains "$kex" "mlkem768x25519-sha256,sntrup761x25519-sha512,$SNTRUP_OLD," || return 1
}

test_kex_without_post_quantum_is_classic() {
    fake_openssh "$CLASSIC"
    local kex
    kex=$(build_kex_algorithms)
    assert_equals "curve25519-sha256@libssh.org" "${kex%%,*}" || return 1
}

# Record whether upgrade_openssh tried to install anything
stub_upgrade() {
    fake_openssh "$@"
    CALLS=$(mktemp)
    apt-cache() { echo "  Candidate: 1:9.6p1"; }
    execute_cmd() { echo "$1" >> "$CALLS"; }
    backup_file() { :; }
    download_openssh_deb() { echo download >> "$CALLS"; }
}

test_openssh_untouched_by_default() {
    stub_upgrade "$SNTRUP_OLD"
    CONFIG_ENABLE_MLKEM=""
    upgrade_openssh >/dev/null || return 1
    assert_equals "" "$(cat "$CALLS")" || return 1
}

test_openssh_upgraded_when_mlkem_requested() {
    stub_upgrade "$SNTRUP_OLD"
    CONFIG_ENABLE_MLKEM="true"
    upgrade_openssh >/dev/null || return 1
    assert_equals "download" "$(cat "$CALLS")" || return 1
}

test_openssh_untouched_when_mlkem_already_there() {
    stub_upgrade mlkem768x25519-sha256
    CONFIG_ENABLE_MLKEM="true"
    upgrade_openssh >/dev/null || return 1
    assert_equals "" "$(cat "$CALLS")" || return 1
}

test_status_reports_active_algorithm() {
    sshd() { echo "kexalgorithms $SNTRUP_OLD,$CLASSIC"; }
    assert_equals "$SNTRUP_OLD" "$(active_pq_kex)" || return 1
    sshd() { echo "kexalgorithms $CLASSIC"; }
    assert_equals "" "$(active_pq_kex)" || return 1
}

load_mlkem_setting() {
    local tmp
    tmp=$(mktemp)
    printf '[system]\nhostname = h\n[user]\nusername = admin\nssh_key = ssh-ed25519 AAAA t@x\n%b' "$1" > "$tmp"
    timedatectl() { echo "UTC"; }
    CONFIG_FILE="$tmp"
    CONFIG_TIMEZONE=""
    CONFIG_ENABLE_MLKEM=""
    load_config_file >/dev/null 2>&1 || return 1
    rm -f "$tmp"
    get_config enable_mlkem
}

test_config_mlkem_defaults_to_false() {
    assert_equals "false" "$(load_mlkem_setting '')" || return 1
}

test_config_mlkem_can_be_enabled() {
    assert_equals "true" "$(load_mlkem_setting '[ssh]\nenable_mlkem = true\n')" || return 1
}
