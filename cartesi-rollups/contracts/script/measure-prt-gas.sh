#!/usr/bin/env bash
# Reproduce every retained PRT refund-gas measurement and its environment: the
# Tournament-only and leaf-proof witnesses in prt/contracts, then the leaf
# proofs through the InputBox and DaveConsensus here. The pins live in this
# file; the dependency digest covers both projects' trees, so it runs from
# this directory with these find arguments.
set -euo pipefail

readonly EXPECTED_FOUNDRY_VERSION="1.5.1-v1.5.1"
readonly EXPECTED_DEPENDENCIES_SHA256="4b99d8c319347a7e523208595a23b394a515013e857ff774eaf0eb359b931bf1"
readonly EXPECTED_MACHINE_HASH="0196c1b3866fa686317c0ab7aa6097b09cfdc1d04aa3892122125f7f73b48970"
readonly EXPECTED_FOUNDRY_CONFIG='{"solc":"0.8.38","via_ir":true,"optimizer":true,"optimizer_runs":200,"evm_version":"prague"}'

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
contracts_dir=$(cd -- "$script_dir/.." && pwd -P)
cd "$contracts_dir"

diagnostic="${ALLOW_DIAGNOSTIC_GAS_MEASUREMENT:-0}"
foundry_overrides=$(env | sed -n '/^FOUNDRY_/p')
if [ -n "$foundry_overrides" ]; then
    if [ "$diagnostic" != "1" ]; then
        printf '%s\n' \
            'error: clear FOUNDRY_* overrides for gas calibration' >&2
        exit 1
    fi
    printf '%s\n' \
        'warning: FOUNDRY_* overrides make this report diagnostic only' >&2
fi
export FOUNDRY_PROFILE=default

revision=$(git rev-parse HEAD)
if [ -n "$(git status --porcelain --untracked-files=all)" ]; then
    revision="$revision (dirty)"
    if [ "$diagnostic" != "1" ]; then
        printf '%s\n' \
            'error: authoritative gas calibration requires a clean worktree' >&2
        exit 1
    fi
    printf '%s\n' \
        'warning: dirty worktree makes this report diagnostic only' >&2
fi

version_output=$(forge --version)
actual_version=$(printf '%s\n' "$version_output" \
    | sed -n 's/^forge Version: //p')
if [ "$actual_version" != "$EXPECTED_FOUNDRY_VERSION" ]; then
    if [ "$diagnostic" != "1" ]; then
        printf 'error: gas calibration requires Forge %s, found %s\n' \
            "$EXPECTED_FOUNDRY_VERSION" "$actual_version" >&2
        exit 1
    fi
    printf 'warning: unpinned Forge %s; report is diagnostic only\n' \
        "$actual_version" >&2
fi

prt_dir=../../prt/contracts
read_config() {
    (cd "$1" && forge config --json | jq -c \
        '{solc, via_ir, optimizer, optimizer_runs, evm_version}')
}
effective_config=$(read_config .)
prt_effective_config=$(read_config "$prt_dir")
for config in "$effective_config" "$prt_effective_config"; do
    if [ "$config" != "$EXPECTED_FOUNDRY_CONFIG" ]; then
        if [ "$diagnostic" != "1" ]; then
            printf 'error: unexpected effective Foundry config: %s\n' \
                "$config" >&2
            exit 1
        fi
        printf 'warning: unexpected effective config: %s\n' "$config" >&2
    fi
done

# Soldeer may retain nested Git metadata, and dependencies may contain build
# output. Neither is a compiler input or stable across equivalent restores.
dependency_digest=$( \
    find dependencies ../../prt/contracts/dependencies -type f \
    ! -path '*/.git/*' ! -name '.git' \
    ! -path '*/broadcast/*' ! -path '*/cache/*' \
    ! -path '*/deployments/*' ! -path '*/out/*' -print0 \
    | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum \
    | cut -d' ' -f1)
if [ "$dependency_digest" != "$EXPECTED_DEPENDENCIES_SHA256" ]; then
    if [ "$diagnostic" != "1" ]; then
        printf 'error: unexpected dependency digest: %s\n' \
            "$dependency_digest" >&2
        printf '%s\n' \
            'hint: run just prt-contracts::install-deps and' \
            'just rollups-contracts::install-deps, which restore the locked' \
            'versions and prune the ones the locks no longer name' >&2
        exit 1
    fi
    printf 'warning: unexpected dependency digest: %s\n' \
        "$dependency_digest" >&2
fi

if ! command -v cartesi-machine-stored-hash >/dev/null; then
    printf '%s\n' \
        'error: cartesi-machine-stored-hash is required; enter the dev shell' >&2
    exit 1
fi
for tool in lua cartesi-machine; do
    if ! command -v "$tool" >/dev/null; then
        printf 'error: %s is required; enter the dev shell\n' "$tool" >&2
        exit 1
    fi
done

machine_hash=$( \
    cartesi-machine-stored-hash ../../test/programs/yield/machine-image)
machine_hash=${machine_hash#0x}
if [ "$machine_hash" != "$EXPECTED_MACHINE_HASH" ]; then
    if [ "$diagnostic" != "1" ]; then
        printf 'error: unexpected yield machine hash: %s\n' \
            "$machine_hash" >&2
        exit 1
    fi
    printf 'warning: unexpected yield machine hash: %s\n' \
        "$machine_hash" >&2
fi

lua_version=$(lua -v 2>&1)
machine_version=$(cartesi-machine --version)
cartesi_lua=$( \
    lua -e 'io.write(assert(package.searchpath("cartesi", package.cpath)))')
cartesi_lua_hash=$(sha256sum "$cartesi_lua" | cut -d' ' -f1)

printf 'revision: %s\n' "$revision"
printf '%s\n' "$version_output"
printf 'effective config: %s\n' "$effective_config"
printf 'prt effective config: %s\n' "$prt_effective_config"
printf 'dependencies sha256: %s\n' "$dependency_digest"
printf 'yield machine hash: %s\n' "$machine_hash"
printf 'lua: %s\n' "$lua_version"
printf '%s\n' "$machine_version"
printf 'cartesi lua module: %s\n' "$cartesi_lua"
printf 'cartesi lua module sha256: %s\n' "$cartesi_lua_hash"
sha256sum foundry.toml soldeer.lock \
    "$prt_dir/foundry.toml" "$prt_dir/soldeer.lock"
git submodule status --recursive

(cd "$prt_dir" && forge test --force --threads 1 --color never \
    --match-path "test/gas/*" --ffi -vv)
"$script_dir/test-prt-leaf-gas.sh" --force --color never -vv
