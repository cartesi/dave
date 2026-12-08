#!/usr/bin/env bash
# Diagnose a checkout without changing it. Each checker it calls exits 0 when
# healthy, 1 when an artifact is missing or stale (a fix applies), and 2 when
# it cannot decide; the doctor exits with the worst of those. Not set -e:
# every check runs. Only the forge pin comparison asks Just, which may be what
# is broken, and it falls back to a warning.
set -u

repo_root="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)" || exit 2
cd "$repo_root" || exit 2

if (($# != 0)); then
    printf 'usage: script/doctor.sh\n' >&2
    exit 2
fi

misses=0 warns=0 errors=0
ok() { printf '  ok      %s\n' "$1"; }
miss() {
    printf '  MISSING %s\n          fix: %s\n' "$1" "$2"
    misses=$((misses + 1))
}
warn() {
    printf '  warn    %s\n          %s\n' "$1" "$2"
    warns=$((warns + 1))
}
error() {
    printf '  ERROR   %s\n' "$1"
    errors=$((errors + 1))
}

# check LABEL FIX CHECKER...: report a checker's verdict, quoting the last
# line of its output as the diagnostic.
check() {
    local label=$1 fix=$2 output status
    shift 2
    output="$("$@" 2>&1)"
    status=$?
    output="${output%$'\n'}"
    output="${output##*$'\n'}"
    output="${output#error: }"
    case "$status" in
        0) ok "$label" ;;
        1) miss "${label}: ${output}" "$fix" ;;
        *) error "${label}: checker failed (${status}): ${output}" ;;
    esac
}

check_toolchain() {
    local tool pin local_forge emulator_pin local_emulator

    echo "toolchain (nix users: 'direnv allow' provides all of these)"
    for tool in git just forge lua luacheck jq cartesi-machine \
        cartesi-machine-stored-hash curl sha256sum; do
        if command -v "$tool" >/dev/null; then
            ok "$tool"
        else
            miss "$tool not on PATH" "install it (see README.md requirements)"
        fi
    done
    # Some proofs are built with the emulator's Lua module; without it a
    # suite fails inside a test, far from the cause.
    if command -v lua >/dev/null; then
        if lua -e 'require "cartesi"' >/dev/null 2>&1; then
            ok "lua loads the emulator's cartesi module"
        else
            miss "lua cannot load the emulator's cartesi module" \
                "install the emulator release so that its Lua module is on lua's package.cpath"
        fi
    fi
    # The suites replay what the installed emulator logs, and CI's release
    # is the one they are known to pass with.
    emulator_pin="$(sed -n '/^  version:/,/default:/s/^ *default: *//p' \
        .github/actions/cartesi-machine/action.yml 2>/dev/null)"
    local_emulator="$(cartesi-machine --version 2>/dev/null |
        sed -n '1s/^cartesi-machine //p')"
    if [[ -z "$emulator_pin" || -z "$local_emulator" ]]; then
        warn "cannot compare cartesi-machine with the CI pin" \
            "check cartesi-machine --version and .github/actions/cartesi-machine/action.yml"
    elif [[ "$local_emulator" == "$emulator_pin" ]]; then
        ok "cartesi-machine $local_emulator matches the CI pin"
    else
        warn "cartesi-machine $local_emulator != CI pin $emulator_pin" \
            "the suites are known to pass with the CI release; a failure here may be the emulator's"
    fi
    # Forge formatter heuristics drift across releases; a local/CI version
    # split fails CI fmt with no local reproduction.
    if command -v forge >/dev/null && command -v just >/dev/null; then
        pin="$(just --justfile justfile print-foundry-version 2>/dev/null)"
        local_forge="$(forge --version 2>/dev/null |
            sed -n 's/.*Version: \([0-9][0-9.]*\).*/\1/p' | head -n 1)"
        if [[ -z "$pin" || -z "$local_forge" ]]; then
            warn "cannot compare forge with the CI pin" \
                "check that just print-foundry-version and forge --version both print a version"
        elif [[ "$local_forge" == "$pin" ]]; then
            ok "forge $local_forge matches the CI pin"
        else
            warn "forge $local_forge != CI pin v$pin" \
                "formatter output will differ from CI; align the local forge and FOUNDRY_VERSION in the justfile"
        fi
    fi
    # Only Linux arm64 can miss it: the pinned Foundry cannot download it there.
    check "pinned solc within Foundry's reach" "just install-solc" \
        script/solc-linux-arm64.sh verify
}

check_contracts() {
    local targets target absent=""

    echo "contracts"
    targets="$(forge config --json 2>/dev/null | jq -r '
        .remappings[]? | sub("^[^=]+="; "") | select(startswith("dependencies/"))')"
    if [[ -z "$targets" ]]; then
        error "cannot read the dependency remappings from forge config"
    else
        while IFS= read -r target; do
            [[ -n "$(ls -A "$target" 2>/dev/null)" ]] || absent+=" ${target}"
        done <<<"$targets"
        if [[ -z "$absent" ]]; then
            ok "Soldeer dependencies"
        else
            miss "Soldeer dependencies are missing or empty:${absent}" "just install-deps"
        fi
    fi
}

check_programs() {
    local name

    echo "test machine image"
    for name in linux.bin rootfs.ext2; do
        check "test/programs/${name} matches its pin" "just programs::download-deps" \
            test/programs/script/download-deps.sh check "$name"
    done
    if [[ -d test/programs/yield/machine-image ]]; then
        ok "yield machine image"
    else
        miss "yield machine image is not built" "just programs::build-yield"
    fi
}

check_toolchain
check_contracts
check_programs

echo
status=0
((misses == 0)) || status=1
((errors == 0)) || status=2
verdicts=(healthy "setup required" "checker failure")
printf 'doctor: %s (%d missing, %d warning(s), %d checker error(s)). setup: README.md\n' \
    "${verdicts[status]}" "$misses" "$warns" "$errors"
exit "$status"
