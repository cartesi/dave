# Dave build orchestration.
#
# Subsystem recipes live in their own justfiles, exposed here as modules:
# run `just <module>::<recipe>`, e.g. `just prt-contracts::test-disputes`.
# `just --list` shows root recipes; `just --list <module>` shows a module's.

mod prt-contracts 'prt/contracts'
mod rollups-contracts 'cartesi-rollups/contracts'
mod rollups-tests 'test/e2e/rollups'
mod programs 'test/programs'
mod machine 'machine'
mod geometry 'prt/measure_constants'

# Recipe lines with pipes fail honestly instead of reporting the
# last stage's status (no recipe here pipes to head/tail, where
# pipefail would surface benign SIGPIPEs).
set shell := ["bash", "-o", "pipefail", "-cu"]

# Recipe arguments also arrive as real positional arguments ($1...),
# so recipes like `logged` can pass them through verbatim instead of
# rejoining them with spaces (which destroys shell quoting).
set positional-arguments

FOUNDRY_VERSION := "1.5.1"

# Parallel machine-backed tests keep each loaded machine's files open, past
# macOS's default soft limit of 256 (18 test threads peak near 512). Raises
# the soft limit for the recipe's shell; a lower hard limit leaves it as is.
RAISE_OPEN_FILES := "ulimit -Sn 4096 2>/dev/null || true;"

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

# ------------------------------------------------------------------
# Setup: preparation. Safe to re-run; rebuild recipes may replace their own
# regenerable artifacts, but setup does not wipe runtime state.
# ------------------------------------------------------------------

# Everything the Rust workspace needs to compile and run its standard tests.
setup:
    just machine::setup
    just install-solc
    just prt-contracts::install-deps
    just rollups-contracts::install-deps
    just programs::download-deps
    just programs::build-programs

# The honeypot image is opt-in: just programs::build-honeypot (needs docker).
# setup plus everything the e2e smoke needs
setup-local: setup
    just rollups-contracts::build-devnet

# diagnose build/check readiness
[script]
doctor:
    ./script/doctor.sh base

# diagnose machine images, devnet, and E2E forensic state
[script]
doctor-e2e:
    ./script/doctor.sh e2e

# aggregate build/check and E2E readiness
[script]
doctor-all:
    ./script/doctor.sh all

# ------------------------------------------------------------------
# Contracts and Rust bindings
# ------------------------------------------------------------------

build-smart-contracts:
    just prt-contracts::build-smart-contracts
    just rollups-contracts::build-smart-contracts

test-smart-contracts:
    just prt-contracts::test-disputes
    just rollups-contracts::test

# validate every retained PRT refund-gas witness
test-prt-gas:
    just prt-contracts::test-gas
    just rollups-contracts::test-prt-leaf-gas

# reproduce every retained PRT refund-gas measurement and its environment
measure-prt-gas:
    ./cartesi-rollups/contracts/script/measure-prt-gas.sh

# regenerate Rust bindings from the contracts (no-op when sources unchanged)
bind:
    just prt-contracts::bind
    just rollups-contracts::bind

bind-force:
    just prt-contracts::bind-force
    just rollups-contracts::bind-force

# ------------------------------------------------------------------
# Validation. `just check` is the pre-commit gate: every fast check
# in one command, cheapest first (e2e stays separate - see the
# end-to-end section). CI runs these same targets; if you are about
# to commit, run `just check`.
# ------------------------------------------------------------------

# everything fast: formatting, lints, bootstrap regressions, and unit tests
check: \
    check-fmt \
    check-solidity-license \
    lint-lua \
    test-build-tooling \
    test-lua-client \
    test-smart-contracts \
    clippy-rust-workspace \
    test-rust-workspace

# format everything (rust workspace + both contract dirs)
fmt: fmt-rust-workspace
    just prt-contracts::fmt
    just rollups-contracts::fmt

# Forge's formatter changes wrapping heuristics across releases; when
# this disagrees with CI, align the root FOUNDRY_VERSION pin and the
# devshell forge rather than hand-formatting around either.
# check formatting everywhere (rust workspace + both contract dirs)
check-fmt: check-fmt-rust-workspace
    just prt-contracts::check-fmt
    just rollups-contracts::check-fmt

# lint the Lua client and test harness
lint-lua:
    luacheck prt/client-lua prt/measure_constants/measure.lua test/e2e \
      --exclude-files "**/dependencies/**"

# check that every Solidity file declares the plain Apache-2.0 SPDX identifier
check-solidity-license:
    ./script/check-solidity-license.sh

# focused tests for the build tooling shell code (receipts, checkers, prune)
test-build-tooling:
    ./script/tests/devnet-fingerprint.sh
    ./script/tests/machine-image-fingerprint.sh
    ./script/tests/soldeer-prune.sh
    ./script/tests/solc-linux-arm64.sh

# A stale event layout would otherwise surface only as logs the client's
# filter silently drops; the ABI step needs forge and the contract deps.
# fast, provider-free Lua client tests, and its event layouts against the ABI
test-lua-client:
    lua5.4 prt/client-lua/tests/run.lua
    forge inspect --root prt/contracts ITournament abi --json | \
      lua5.4 prt/client-lua/tests/event_abi_check.lua

clippy-rust-workspace: bind
    cargo clippy --workspace --all-targets -- -D warnings

# ------------------------------------------------------------------
# Rust workspace. All recipes depend on bind because the bindings
# crates are generated code (gitignored); bind is incremental, so
# this costs nothing when contracts are unchanged.
# ------------------------------------------------------------------

fmt-rust-workspace: bind
    cargo fmt

check-fmt-rust-workspace: bind
    cargo fmt --check

# CI and setup prepare the echo/yield images these use; expensive machine
# differentials, the release corpus and the docker-backed KMS tests stay
# explicit below.
# rust workspace tests
test-rust-workspace: bind
    ./script/machine-image-fingerprint.sh verify echo
    ./script/machine-image-fingerprint.sh verify yield
    {{ RAISE_OPEN_FILES }} cargo test

# The one Rust test that needs docker; ensure-docker wakes a sleeping
# Docker Desktop, whose failures read like code bugs.
# the AWS KMS signer against LocalStack
test-kms: bind
    ./script/ensure-docker.sh
    cargo test -p cartesi-sling-node --lib kms:: -- --ignored

# Extra arguments go to cargo, as in `--release --target <triple>`. A
# libtest filter that matches nothing exits 0, so a renamed test would
# leave the run green and empty: each test's own result line is required.
# The output goes through a file, not a pipe, so the status is cargo's.
# the two machine tests that vouch for a built provider; fails unless both ran
test-machine-provider *CARGO_ARGS:
    #!/usr/bin/env bash
    set -uo pipefail
    tests=(
      machine::tests::uarch_pristine_hash_is_what_a_uarch_reset_restores
      config::machine::tests::test_emulator_version_pin
    )
    log=$(mktemp)
    trap 'rm -f "$log"' EXIT
    status=0
    cargo test -p cartesi-machine "$@" -- --exact "${tests[@]}" \
      > "$log" 2>&1 || status=$?
    cat "$log"
    [ "$status" -eq 0 ] || exit "$status"
    for test in "${tests[@]}"; do
      grep -qxF "test $test ... ok" "$log" || {
        echo "error: $test did not run: renamed or moved?" >&2
        exit 1
      }
    done

# fail-loud real-machine differentials and golden fixtures
test-engine-machine: bind
    ./script/machine-image-fingerprint.sh verify echo
    ./script/machine-image-fingerprint.sh verify yield
    {{ RAISE_OPEN_FILES }} cargo test -p cartesi-sling-node --test engine_machine -- \
      --ignored --skip computation_hash_corpus --skip reference_cli_goldens_hold

# the node's workers against a deterministic anvil (see
# cartesi-rollups/node/src/harness/mod.rs; needs the devnet bundle), with
# every other test that spawns anvil. One test at a time: a child spawned
# from one thread inherits, until its exec, the open files of machines the
# other threads hold, and with them their locks (docs/test-harness.md)
test-node-harness: bind
    ./script/machine-image-fingerprint.sh verify echo
    ./script/devnet-fingerprint.sh verify
    cargo test -p cartesi-sling-node --lib -- --ignored --test-threads 1 \
      harness:: blockchain_reader:: provider:: args::

# eth_getLogs splitting against live providers, outside check and CI: export
# any of INFURA_MAINNET_URL, ALCHEMY_MAINNET_URL, INFURA_SEPOLIA_URL and
# ALCHEMY_SEPOLIA_URL first (it spends their quota)
test-live-rpc: bind
    cargo test -p cartesi-sling-node --test live_rpc -- --ignored --nocapture --test-threads 1

# the released CLI's answers behind the runner goldens (needs the pinned
# cartesi-machine on PATH; UPDATE_FIXTURES=1 regenerates them)
test-reference-cli-goldens: bind
    ./script/machine-image-fingerprint.sh verify echo
    ./script/machine-image-fingerprint.sh verify yield
    cargo test -p cartesi-sling-node --test engine_machine \
      reference_cli_goldens_hold -- --ignored --exact --nocapture

# download and verify the pinned release's computation-hash corpus
download-computation-hash-corpus:
    ./script/computation-hash-corpus.sh download

# replay every released mcycle and uarch case through the pinned CLI
test-computation-hash-corpus-cli: bind download-computation-hash-corpus
    ./script/computation-hash-corpus.sh test-cli

# compare Dave's supported mcycle computation hashes with the released answers
test-computation-hash-corpus-dave: bind download-computation-hash-corpus
    ./script/computation-hash-corpus.sh test-dave

# complete explicit release gate; intentionally outside setup and just check
test-computation-hash-corpus: \
    test-computation-hash-corpus-cli \
    test-computation-hash-corpus-dave

# regenerate the measurement baselines (docs/measurements/)
measure *ARGS: bind
    ./script/machine-image-fingerprint.sh verify echo
    cargo run --release -p cartesi-sling-node --example measure -- \
      --machine test/programs/echo/machine-image \
      --out docs/measurements/measurements.md --profile echo "$@"

measure-stress *ARGS: bind
    ./script/machine-image-fingerprint.sh verify stress
    cargo run --release -p cartesi-sling-node --example measure -- \
      --machine test/programs/stress/machine-image \
      --out docs/measurements/measurements-stress.md --profile stress "$@"

# time a cold leaf join and a deep proof against the emulator (runbook;
# about an hour at the defaults, and TMPDIR should be the node's filesystem)
measure-node-vs-emulator *ARGS: bind
    ./script/machine-image-fingerprint.sh verify stress
    cargo run --release -p cartesi-sling-node --example measure -- \
      --machine test/programs/stress/machine-image --node-vs-emulator \
      --out docs/measurements/node-vs-emulator.md "$@"

# derive tournament level constants (docs/measurements/constants.md)
measure-level-constants *ARGS: bind
    ./script/machine-image-fingerprint.sh verify stress
    cargo run --release -p cartesi-sling-node --example measure -- \
      --machine test/programs/stress/machine-image --constants \
      --out docs/measurements/constants.md --profile stress "$@"

build-rust-workspace *ARGS: bind
    cargo build "$@"

build-release-rust-workspace *ARGS: bind
    cargo build --release "$@"

build: build-smart-contracts build-rust-workspace

# ------------------------------------------------------------------
# Worktree janitor. Session worktrees accumulate regenerable bulk
# (target/ at 5-15 GB, e2e state at ~5 GB per retained scenario) long after their
# sessions end; 2026-07-11 found ~90 GB of it. Run the report when
# disk feels tight, the sweep at the end of a work session.
# ------------------------------------------------------------------

# survey every registered worktree: size, dirtiness, last activity
worktrees-report:
    ./script/worktrees.sh report

# Copied artifacts are accepted only when their recorded inputs match
# this checkout. Machine-image fingerprints also bind the semantic
# machine root; the devnet state, deployments, and marker move as one
# bundle. Doctor verdicts the result either way.
# bootstrap a fresh worktree; SOURCE=<green sibling worktree> copies its images and devnet
bootstrap-worktree SOURCE="":
    ./script/bootstrap-worktree.sh "$@"

# Dirty worktrees are refused; sources and branches are never touched.
# remove regenerables (target/, e2e litter) from every clean session worktree except this one
worktrees-sweep:
    ./script/worktrees.sh sweep

# ------------------------------------------------------------------
# Clean
# ------------------------------------------------------------------

# remove contract outputs, bindings, deployments and the Rust target dir
clean:
    just prt-contracts::clean
    just rollups-contracts::clean
    cargo clean

# ------------------------------------------------------------------
# End-to-end tests (see docs/test-harness.md)
# ------------------------------------------------------------------

# run one e2e scenario, e.g. just e2e echo simple (chaos takes CHAOS_SEED=<n>)
e2e PROGRAM SCENARIO: build-rust-workspace
    just rollups-tests::test "$1" "$2"

# run the e2e smoke CI runs (list in test/e2e/rollups/justfile); exit status = failures
e2e-smoke: build-rust-workspace
    just rollups-tests::smoke

# follow an e2e node log (TEST_INSTANCE=<id> picks that instance's)
e2e-logs:
    just rollups-tests::read-node-logs
