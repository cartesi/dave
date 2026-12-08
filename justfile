# PRT build orchestration. `just --list` shows these recipes. The test
# machine image and the geometry benchmark are modules:
# `just --list programs`, `just --list geometry`.

mod programs 'test/programs'
mod geometry 'script/measure_constants'

# Recipe lines with pipes fail honestly instead of reporting the
# last stage's status (no recipe here pipes to head/tail, where
# pipefail would surface benign SIGPIPEs).
set shell := ["bash", "-o", "pipefail", "-cu"]

# Recipe arguments also arrive as real positional arguments ($1...),
# so recipes like `logged` can pass them through verbatim instead of
# rejoining them with spaces (which destroys shell quoting).
set positional-arguments

FOUNDRY_VERSION := "1.5.1"
DEPLOYMENTS_DIR := "./deployments"

[private]
default:
    @just --list

# print the Foundry release used by CI and checked by doctor
print-foundry-version:
    @echo "{{FOUNDRY_VERSION}}"

# Foundry {{FOUNDRY_VERSION}} cannot download a solc newer than 0.8.30 on
# Linux arm64; the script says why and when to delete it. It also fails on
# every platform when the compiler pin and the script disagree.
# install the pinned solc where Foundry finds it (a no-op except on Linux arm64)
install-solc:
    ./script/solc-linux-arm64.sh install

# Shell pipelines like `cmd | tail` report the LAST stage's status,
# silently laundering failures - this recipe retires that trap for
# long builds and test runs. Arguments pass through verbatim
# (positional-arguments above), so quoting survives: plain commands
# run as argv, and shell constructs work as written via
# `just logged <file> bash -c 'a && b'`.
# run a command with full output to a log file; print the tail and the TRUE exit code
logged log +cmd:
    #!/usr/bin/env bash
    set -uo pipefail
    log="$1"; shift
    status=0
    "$@" > "$log" 2>&1 || status=$?
    tail -n 40 "$log"
    echo "[logged] exit: $status (full log: $log)"
    exit $status

# Safe to re-run: every step keeps what is already valid, except the image,
# which is rebuilt.
# everything the suites need: compiler, dependencies and the yield image
setup:
    just install-solc
    just install-deps
    just programs::download-deps
    just programs::build-yield

# diagnose build and test readiness; every problem prints its fixing command
[script]
doctor:
    ./script/doctor.sh

build:
    forge build

# remove compiler output and deployment records
clean:
    forge clean
    rm -rf {{DEPLOYMENTS_DIR}}

test-all: test-disputes test-stf test-stf-fuzzy test-gas

test-disputes:
    forge test --no-match-contract ".*FfiTest"

# validate every retained refund-gas witness against the configured allocations
test-gas:
    ./script/machine-image-fingerprint.sh verify yield
    forge test --match-path "test/gas/*" --ffi

# reproduce every retained refund-gas measurement and its environment
measure-gas:
    ./script/measure-prt-gas.sh

# The stateful invariants run in test-disputes. Their deterministic companion
# traces map the same production lifecycle without slow IR instrumentation.
# summarize dispute-game coverage without instrumenting FFI or gas witnesses
coverage:
    #!/usr/bin/env bash
    set -euo pipefail
    # Gas instrumentation changes the production gasleft quantity that the
    # calibration and refund-formula suites are designed to observe.
    excluded_contracts='.*(FfiTest|GasTest|RefundFormulaTest|StateTransitionTest|TournamentLifecycle.*InvariantTest)'
    RUST_LOG="${COVERAGE_RUST_LOG:-error}" forge coverage \
      --ir-minimum \
      --fuzz-runs 256 \
      --fuzz-seed 0x5eed \
      --color never \
      --no-match-contract "$excluded_contracts" \
      --no-match-coverage \
        "(^|/)(test|script|dependencies)(/|$)|(^|/)src/state-transition(/|$)" \
      --report summary

# replay proofs the emulator logs through the state-transition adapter
test-stf:
    ./script/machine-image-fingerprint.sh verify yield
    forge test --match-contract ".*FfiTest" --no-match-path "test/gas/*" \
      --no-match-test ".*Fuzzy" --ffi

# the fuzz cases of the same suites
test-stf-fuzzy:
    ./script/machine-image-fingerprint.sh verify yield
    forge test --match-contract ".*FfiTest" --no-match-path "test/gas/*" \
      --match-test ".*Fuzzy" --ffi

fmt:
    forge fmt

# Forge's formatter changes wrapping heuristics across releases; when
# this disagrees with CI, align FOUNDRY_VERSION above and the local forge
# rather than hand-formatting around either.
# check Solidity formatting
check-fmt:
    forge fmt --check

# lint the emulator wrappers of the step suites and the geometry benchmark
lint-lua:
    luacheck test/step script/measure_constants/measure.lua

# focused tests for the build tooling shell code (receipts, checkers, prune)
test-build-tooling:
    ./script/tests/machine-image-fingerprint.sh
    ./script/tests/soldeer-prune.sh
    ./script/tests/solc-linux-arm64.sh

# CI runs these same recipes; if you are about to commit, run this.
# the pre-commit gate: formatting, lints, tooling tests and every suite
check: check-fmt lint-lua test-build-tooling test-all

# print wire-compatibility and deployment-impact fingerprints
compatibility-hashes:
    #!/usr/bin/env bash
    set -euo pipefail
    echo "Tournament wire ABI sha256:"
    forge inspect --json Tournament abi | jq -S . | sha256sum
    echo "Tournament semantic storage-layout fingerprint sha256:"
    forge inspect --json Tournament storageLayout \
      | jq -S -f script/storage-layout-semantic.jq | sha256sum
    echo "Tournament metadata-free creation-bytecode fingerprint sha256:"
    forge inspect --no-metadata Tournament bytecode | sha256sum
    echo "Tournament metadata-free runtime-bytecode fingerprint sha256:"
    forge inspect --no-metadata Tournament deployedBytecode | sha256sum
    # Metadata-included bytecode exposes source-only drift that changes CREATE2
    # initcode. Deployment-specific constructor arguments remain separate.
    echo "Tournament metadata-included creation-bytecode fingerprint sha256:"
    forge inspect Tournament bytecode | sha256sum
    echo "Tournament metadata-included runtime-bytecode fingerprint sha256:"
    forge inspect Tournament deployedBytecode | sha256sum
    echo "MultiLevelTournamentFactory wire ABI sha256:"
    forge inspect --json MultiLevelTournamentFactory abi | jq -S . | sha256sum
    echo "MultiLevelTournamentFactory semantic storage-layout fingerprint sha256:"
    forge inspect --json MultiLevelTournamentFactory storageLayout \
      | jq -S -f script/storage-layout-semantic.jq | sha256sum
    echo "MultiLevelTournamentFactory metadata-free creation-bytecode fingerprint sha256:"
    forge inspect --no-metadata MultiLevelTournamentFactory bytecode | sha256sum
    echo "MultiLevelTournamentFactory metadata-free runtime-bytecode fingerprint sha256:"
    forge inspect --no-metadata MultiLevelTournamentFactory deployedBytecode | sha256sum
    echo "MultiLevelTournamentFactory metadata-included creation-bytecode fingerprint sha256:"
    forge inspect MultiLevelTournamentFactory bytecode | sha256sum
    echo "MultiLevelTournamentFactory metadata-included runtime-bytecode fingerprint sha256:"
    forge inspect MultiLevelTournamentFactory deployedBytecode | sha256sum

# install the locked dependencies and prune versions the lock no longer names
install-deps:
    forge soldeer install
    ./script/soldeer-prune.sh
