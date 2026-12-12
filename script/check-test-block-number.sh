#!/usr/bin/env bash
# Fail if a tracked Solidity file under test/ reads `block.number`. The
# compiler takes it for constant within a call, so optimized test code may
# read it on the other side of a `vm.roll` and run another schedule than its
# source says, and Foundry's lint reports only some of these reads. Test
# code asks `vm.getBlockNumber()` (docs/prt-contract-testing.md, "Block
# numbers in test code"). A `//` comment may name it: what follows `//` on
# a line is not searched. Anything else that names it fails, a block comment
# included: its lines cannot be told from a wrapped multiplication.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

if ! git ls-files -z -- 'test/*.sol' | xargs -0 awk '
    {
        code = $0
        sub(/\/\/.*$/, "", code)
    }
    code ~ /block\.number/ {
        printf "%s:%d:%s\n", FILENAME, FNR, $0
        found = 1
    }
    END { exit found }
' >&2; then
    echo 'test code reads block.number: ask vm.getBlockNumber() instead' >&2
    exit 1
fi
