#!/usr/bin/env bats
bats_load_library bats-support
bats_load_library bats-assert

SCRIPT="$BATS_TEST_DIRNAME/../../scripts/with-ntfs3.sh"

# Fake modprobe and sudo, so nothing is loaded. DRIVER says what the machine
# is like: blacklisted, auto (loads when needed) or missing.
setup() {
    export DRIVER=blacklisted SUDO_STATUS=0 CALLS="$BATS_TEST_TMPDIR/calls"
    export FILESYSTEMS="$BATS_TEST_TMPDIR/filesystems" PATH="$BATS_TEST_TMPDIR/bin:$PATH"
    unset CI
    printf '\text4\n' > "$FILESYSTEMS"
    : > "$CALLS"
    mkdir "$BATS_TEST_TMPDIR/bin"
    cat > "$BATS_TEST_TMPDIR/bin/modprobe" <<'SH'
#!/bin/sh
[ "$DRIVER" != missing ] || exit 1
[ "$*" != "-n -v -b fs-ntfs3" ] || [ "$DRIVER" != auto ] || echo "insmod ntfs3.ko"
SH
    cat > "$BATS_TEST_TMPDIR/bin/sudo" <<'SH'
#!/bin/sh
echo "sudo $*" >> "$CALLS"
exit "$SUDO_STATUS"
SH
    printf '#!/bin/sh\necho tests >> "$CALLS"\nexit "${1:-0}"\n' > "$BATS_TEST_TMPDIR/bin/tests"
    chmod +x "$BATS_TEST_TMPDIR"/bin/*
}

# Runs the script on a terminal, typing $1 at the prompt.
on_terminal() {  # <answer> <command...>
    local answer=$1; shift
    script -qec "bash '$SCRIPT' $*" /dev/null <<< "$answer"
}

@test "ntfs3: yes loads the driver, runs the tests, then unloads it" {
    run on_terminal y tests
    assert_success
    assert_output --partial "Load it for this run"
    run cat "$CALLS"
    assert_output "$(printf '%s\n' 'sudo modprobe ntfs3' tests 'sudo modprobe -r ntfs3')"
}

@test "ntfs3: a test failure is still reported after unloading" {
    run on_terminal y tests 3
    assert_failure 3
    assert_equal "$(tail -1 "$CALLS")" "sudo modprobe -r ntfs3"
}

@test "ntfs3: no (or just Enter) runs the tests without loading it" {
    for answer in n ""; do
        : > "$CALLS"
        run on_terminal "$answer" tests
        assert_success
        assert_equal "$(cat "$CALLS")" tests
    done
}

@test "ntfs3: if loading fails, the tests still run and nothing is unloaded" {
    export SUDO_STATUS=1
    run on_terminal y tests
    assert_success
    assert_output --partial "will be skipped"
    assert_equal "$(cat "$CALLS")" "$(printf '%s\n' 'sudo modprobe ntfs3' tests)"
}

@test "ntfs3: without a terminal it says how to load it and doesn't wait" {
    run bash "$SCRIPT" tests < /dev/null
    assert_success
    assert_output --partial "sudo modprobe ntfs3"
    assert_equal "$(cat "$CALLS")" tests
}

@test "ntfs3: no prompt when it's loaded, loads by itself, isn't installed, or in CI" {
    DRIVER=auto run on_terminal y tests; refute_output --partial "ntfs3"
    DRIVER=missing run on_terminal y tests; refute_output --partial "ntfs3"
    CI=true run on_terminal y tests; refute_output --partial "ntfs3"
    printf '\tntfs3\n' >> "$FILESYSTEMS"
    run on_terminal y tests; refute_output --partial "ntfs3"
    assert_equal "$(sort -u "$CALLS")" tests
}
