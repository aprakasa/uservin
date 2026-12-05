#!/bin/bash
#
# tests/test_debverify.sh - the pre-built OpenSSH package must match a pinned hash
#

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source "$REPO_ROOT/lib/system.sh"

# Fake download of a package whose content is "payload"
deb_setup() {
    CALLS=$(mktemp)
    DRY_RUN=false
    detect_ubuntu_version() { echo "24.04"; }
    dpkg-architecture() { echo "amd64"; }
    curl() {
        local out=""
        while [[ $# -gt 0 ]]; do [[ "$1" == "-o" ]] && out="$2"; shift; done
        echo "curl" >> "$CALLS"
        echo payload > "$out"
    }
    execute_cmd() { eval "$1"; }
    dpkg-deb() { echo "extract" >> "$CALLS"; }
    install() { :; }
    install_openssh_binaries() { echo "install" >> "$CALLS"; }
    ssh() { :; }
}

test_published_package_hash_is_pinned() {
    deb_setup
    assert_equals "3b86789d0ac50f9e5075ce2df3faec7e4d6add2c5a0f4342fbeb28af3e17b1b8" \
        "$(get_openssh_deb_sha256 openssh-9.9p1-ubuntu24.04-amd64.deb)" || return 1
}

test_tampered_package_is_not_extracted() {
    deb_setup
    local rc=0
    download_openssh_deb >/dev/null 2>&1 || rc=$?
    assert_equals "1" "$rc" || return 1
    assert_false "grep -qE 'extract|install' '$CALLS'" || return 1
}

test_unpinned_package_is_not_downloaded() {
    deb_setup
    detect_ubuntu_version() { echo "22.04"; }
    local rc=0
    download_openssh_deb >/dev/null 2>&1 || rc=$?
    assert_equals "1" "$rc" || return 1
    assert_equals "" "$(cat "$CALLS")" || return 1
}

test_matching_package_is_installed() {
    deb_setup
    get_openssh_deb_sha256() { echo payload | sha256sum | awk '{print $1}'; }
    download_openssh_deb >/dev/null 2>&1 || return 1
    assert_true "grep -qx install '$CALLS'" || return 1
}
