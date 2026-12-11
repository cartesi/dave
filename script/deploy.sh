#!/usr/bin/env bash
# Run the deployment script. A simulation is passed through as it is.
#
# A broadcast anywhere but on the devnet is refused unless this build
# computes the addresses of a release. Every address is CREATE2 over the full
# initcode, so equal addresses mean the bytes about to be sent are the
# release's. A build that drifted (a FOUNDRY_* variable, a compiler option,
# a changed source, another toolchain) computes other addresses and would
# deploy a second PRT without an error (docs/build-system.md, "Deployment
# generations").
#
#   PRT_RELEASE_ADDRESSES  the deployments directory of the release's
#                          deployment-addresses asset, extracted outside
#                          this checkout
#
# --resume is refused there as well. Forge then sends the transactions an
# earlier run saved and does not run the script again, so this build's
# addresses would say nothing about the bytes sent. A second --broadcast does
# that work through the comparison: the script deploys only where an address
# has no code (script/BaseDeploymentScript.sol), so it sends what is missing.
# Over a run that did not finish, forge takes it only with --start-fresh.
#
# The comparison catches our own mistake with a build and nothing else, and
# a `forge script` run by hand does not pass through it.

set -euo pipefail

cd "${BASH_SOURCE%/*}/.."

# The chain the registry models as a devnet (script/Deployment.s.sol). No
# release publishes its addresses: it is where a build is tried.
readonly DEVNET_CHAIN_ID=31337

# The first line is the error; any others are hints, printed as given.
fail() {
    printf 'error: %s\n' "$1" >&2
    shift
    [ "$#" = 0 ] || printf '%s\n' "$@" >&2
    exit 1
}

# The arguments without --broadcast are the same run with nothing sent;
# --verify and --start-fresh go with it, since forge takes them only beside
# --broadcast.
sends=0
resumes=0
chain_id=
value_is_chain=0
unsent=()
for arg in "$@"; do
    if [ "$value_is_chain" = 1 ]; then
        chain_id=$arg
        value_is_chain=0
    fi
    case "$arg" in
        --broadcast)
            sends=1
            continue
            ;;
        --resume)
            resumes=1
            continue
            ;;
        --verify | --start-fresh) continue ;;
        --chain-id | --chain) value_is_chain=1 ;;
        --chain-id=* | --chain=*) chain_id=${arg#*=} ;;
    esac
    unsent+=("$arg")
done

if [ "$sends$resumes" = 00 ] || [ "$chain_id" = "$DEVNET_CHAIN_ID" ]; then
    exec forge script DeploymentScript "$@"
fi

case "$chain_id" in
    '' | *[!0-9]*)
        fail 'a broadcast names its chain by number: --chain-id <id>'
        ;;
esac

if [ "$resumes" = 1 ]; then
    fail "--resume is refused on chain $chain_id: forge would send what an earlier run saved" \
        'hint: run again with --broadcast --start-fresh in its place. The script' \
        'deploys only where an address has no code, so it sends what is missing'
fi

reference=${PRT_RELEASE_ADDRESSES:-}
if [ -z "$reference" ]; then
    fail "a broadcast on chain $chain_id needs the release's addresses to compare with" \
        'hint: download the deployment-addresses asset of the release (the' \
        'experimental one for an experimental chain), extract it outside this' \
        'checkout, and set PRT_RELEASE_ADDRESSES to its deployments directory'
fi
[ -d "$reference/$chain_id" ] ||
    fail "$reference has no addresses for chain $chain_id"
own=$(cd deployments 2>/dev/null && pwd -P || true)
if [ "$(cd "$reference" && pwd -P)" = "$own" ]; then
    fail "PRT_RELEASE_ADDRESSES is this checkout's own output: a build" \
        'compared with itself always agrees'
fi

names() {
    (cd "$1" 2>/dev/null && for file in *.txt; do
        [ -e "$file" ] && printf '%s\n' "${file%.txt}"
    done) || true
}

rm -rf "deployments/$chain_id"
printf '%s\n' \
    "deploy.sh: computing this build's addresses for chain $chain_id; nothing is sent" >&2
forge script DeploymentScript "${unsent[@]}"

computed="deployments/$chain_id"
expected_names=$(names "$reference/$chain_id")
[ -n "$expected_names" ] ||
    fail "$reference has no addresses for chain $chain_id"
differs=0
if [ "$expected_names" != "$(names "$computed")" ]; then
    printf 'this build and the release do not name the same contracts\n' >&2
    differs=1
fi
for name in $expected_names; do
    expected=$(tr 'A-F' 'a-f' <"$reference/$chain_id/$name.txt")
    actual=
    [ ! -f "$computed/$name.txt" ] ||
        actual=$(tr 'A-F' 'a-f' <"$computed/$name.txt")
    if [ "$expected" != "$actual" ]; then
        printf '%s: this build %s, the release %s\n' \
            "$name" "${actual:-none}" "$expected" >&2
        differs=1
    fi
done

if [ "$differs" = 1 ]; then
    # Forge reads its settings from DAPP_* variables as well.
    overrides=$(env | sed -n \
        -e 's/^\(FOUNDRY_[A-Za-z0-9_]*\)=.*/\1/p' \
        -e 's/^\(DAPP_[A-Za-z0-9_]*\)=.*/\1/p' | tr '\n' ' ')
    [ -z "$overrides" ] ||
        printf 'hint: set in the environment: %s\n' "$overrides" >&2
    # Forge's records of a broadcast are untracked and change no build.
    changes=$(git status --porcelain -- . ':(exclude)broadcast' 2>/dev/null || true)
    [ -z "$changes" ] ||
        printf 'hint: the tree has uncommitted changes\n' >&2
    fail "this build is not the release's on chain $chain_id; nothing was sent" \
        'hint: other causes are a compiler option on the command line, a' \
        "Foundry other than the release's, and a checkout that is not its tag"
fi

printf '%s\n' \
    "deploy.sh: this build computes the release's addresses for chain $chain_id" >&2
exec forge script DeploymentScript "$@"
