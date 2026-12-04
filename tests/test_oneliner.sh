#!/bin/bash
#
# tests/test_oneliner.sh - 'wget -qO- .../uservin.sh | sudo bash'
#

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/lib/wizard.sh"

test_piped_script_runs() {
    local output
    output=$(cat "$SCRIPT_DIR/uservin.sh" | bash -s -- --version 2>&1)
    assert_equals "uservin version $(cat "$SCRIPT_DIR/VERSION")" "$output" || return 1
}

test_attach_terminal_input_reads_from_tty_device() {
    local tty_file output
    tty_file=$(mktemp)
    echo "from-terminal" > "$tty_file"
    output=$(echo "from-pipe" | { TTY_DEVICE="$tty_file"; attach_terminal_input && read -r line && echo "$line"; })
    rm -f "$tty_file"
    assert_equals "from-terminal" "$output" || return 1
}

test_attach_terminal_input_fails_without_tty() {
    local rc=0
    ( TTY_DEVICE="/nonexistent/tty"; attach_terminal_input ) </dev/null >/dev/null 2>&1 || rc=$?
    assert_equals "1" "$rc" || return 1
}
