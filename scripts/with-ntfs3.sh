#!/bin/bash
# Runs a command (the functional tests), first offering to load the kernel's
# ntfs3 driver if this machine only loads it by hand (Linux Mint blacklists it).
# The NTFS test skips without it. Unloads it afterwards if it was loaded here.
# Usage: with-ntfs3.sh <command...>
set -u
PATH=$PATH:/usr/sbin:/sbin
FILESYSTEMS=${FILESYSTEMS:-/proc/filesystems}  # tests pass a fixture

# True if ntfs3 is installed but not loaded, and mounting an NTFS drive
# wouldn't load it: with -b, modprobe finds nothing to do for a blacklisted one.
needs_loading() {
    ! grep -qw ntfs3 "$FILESYSTEMS" 2>/dev/null &&
        modprobe -n ntfs3 2>/dev/null &&
        [ -z "$(modprobe -n -v -b fs-ntfs3 2>/dev/null)" ]
}

unload() {
    echo "Unloading ntfs3." >&2
    sudo modprobe -r ntfs3 ||
        echo "ntfs3 is still loaded. Unload it with: sudo modprobe -r ntfs3" >&2
}

# CI's runners load the driver themselves, and nobody is there to answer.
if [ -z "${CI:-}" ] && needs_loading; then
    echo "The NTFS test needs the kernel's ntfs3 driver, which this machine doesn't load by itself." >&2
    if [ -t 0 ]; then
        echo "While it's loaded, don't mount other NTFS drives: they might use it too." >&2
        read -r -p "Load it for this run (sudo modprobe ntfs3)? [y/N] " answer
        if [[ "$answer" == [yY]* ]]; then
            if sudo modprobe ntfs3; then
                trap unload EXIT
            else
                echo "Couldn't load ntfs3; the NTFS test will be skipped." >&2
            fi
        fi
    else
        echo "To include that test, run: sudo modprobe ntfs3 (and afterwards: sudo modprobe -r ntfs3)" >&2
    fi
fi

"$@"
