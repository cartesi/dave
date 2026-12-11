#!/usr/bin/env bash
set -euo pipefail

script_dir="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
fixture="$(mktemp -d "${TMPDIR:-/tmp}/dave-deploy-test.XXXXXX")"
trap 'rm -rf -- "$fixture"' EXIT

fail() {
    echo "deploy test: $*" >&2
    exit 1
}

# A repository of its own: the script under test, and a forge that compiles
# nothing. It logs each call and writes the address files the deployment
# script would, with another address when the build is not the default one.
readonly repo="${fixture}/repo" bin="${fixture}/bin"
mkdir -p "${repo}/script" "$bin"
cp "${script_dir}/../deploy.sh" "${repo}/script/"
readonly deploy="${repo}/script/deploy.sh"

cat >"${bin}/forge" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$FORGE_LOG"
# As forge does, refuse --verify and --start-fresh in a run that sends
# nothing.
case " $* " in
    *" --verify "* | *" --start-fresh "*)
        case " $* " in *" --broadcast "*) ;; *) exit 2 ;; esac
        ;;
esac
address=0xAAaa000000000000000000000000000000000001
[ "${FOUNDRY_OPTIMIZER_RUNS:-200}" = 200 ] ||
    address=0xBBbb000000000000000000000000000000000002
chain_id=
previous=
for arg in "$@"; do
    [ "$previous" != --chain-id ] || chain_id=$arg
    [ "$arg" != --optimizer-runs ] ||
        address=0xBBbb000000000000000000000000000000000002
    previous=$arg
done
[ -n "$chain_id" ] || exit 0
mkdir -p "deployments/${chain_id}"
printf '%s' "$address" >"deployments/${chain_id}/MultiLevelTournamentFactory.txt"
printf '%s' "$address" >"deployments/${chain_id}/Tournament.txt"
[ -z "${STAND_IN_EXTRA:-}" ] ||
    printf '%s' "$address" >"deployments/${chain_id}/Extra.txt"
EOF
chmod +x "${bin}/forge"
export PATH="${bin}:${PATH}" FORGE_LOG="${fixture}/forge.log"
unset PRT_RELEASE_ADDRESSES
while IFS= read -r name; do unset "$name"; done \
    < <(env | sed -n -e 's/^\(FOUNDRY_[A-Za-z0-9_]*\)=.*/\1/p' \
        -e 's/^\(DAPP_[A-Za-z0-9_]*\)=.*/\1/p')

# The release's addresses, as its asset holds them: the default build's, in
# the other letter case, since the comparison is of addresses and not of text.
readonly release="${fixture}/release/deployments"
mkdir -p "${release}/1"
printf '%s' 0xaaaa000000000000000000000000000000000001 \
    >"${release}/1/MultiLevelTournamentFactory.txt"
printf '%s' 0xaaaa000000000000000000000000000000000001 \
    >"${release}/1/Tournament.txt"

calls() { wc -l <"$FORGE_LOG" | tr -d ' '; }
sent() { grep -c -e '--broadcast' -e '--resume' "$FORGE_LOG" || true; }
fresh() {
    : >"$FORGE_LOG"
    rm -rf "${repo}/deployments"
}

# A simulation is passed through, drifted or not, with no reference.
fresh
FOUNDRY_OPTIMIZER_RUNS=201 "$deploy" --chain-id 1 >/dev/null 2>&1 ||
    fail "refused a simulation"
[ "$(cat "$FORGE_LOG")" = "script DeploymentScript --chain-id 1" ] ||
    fail "changed a simulation's arguments"

# So is a broadcast on the devnet.
fresh
"$deploy" --chain-id 31337 --broadcast >/dev/null 2>&1 ||
    fail "refused a broadcast on the devnet"
[ "$(sent)" = 1 ] || fail "did not broadcast on the devnet"

# A live broadcast with nothing to compare with sends nothing.
fresh
if "$deploy" --chain-id 1 --broadcast >/dev/null 2>&1; then
    fail "broadcast without the release's addresses"
fi
[ "$(calls)" = 0 ] || fail "ran forge without the release's addresses"

# Nor does one that does not name its chain, or names one the release lacks.
export PRT_RELEASE_ADDRESSES="$release"
fresh
if "$deploy" --broadcast >/dev/null 2>&1; then
    fail "broadcast without a chain id"
fi
if "$deploy" --chain-id 10 --broadcast >/dev/null 2>&1; then
    fail "broadcast on a chain the release has no addresses for"
fi
[ "$(calls)" = 0 ] || fail "ran forge for a chain it cannot compare"

# The release's build: the addresses are computed with nothing sent, and
# then the broadcast runs with the arguments as given.
fresh
"$deploy" --chain-id 1 --skip-simulation --broadcast >/dev/null 2>&1 ||
    fail "refused the release's build"
expected="script DeploymentScript --chain-id 1 --skip-simulation
script DeploymentScript --chain-id 1 --skip-simulation --broadcast"
[ "$(cat "$FORGE_LOG")" = "$expected" ] ||
    fail "the release's build did not run as a computation and a broadcast"

# --verify stays out of the computation and reaches the broadcast.
fresh
"$deploy" --chain-id 1 --verify --broadcast >/dev/null 2>&1 ||
    fail "refused the release's build with --verify"
expected="script DeploymentScript --chain-id 1
script DeploymentScript --chain-id 1 --verify --broadcast"
[ "$(cat "$FORGE_LOG")" = "$expected" ] ||
    fail "did not keep --verify for the broadcast alone"

# So does --start-fresh, which forge asks for over a run that did not finish.
fresh
"$deploy" --chain-id 1 --broadcast --start-fresh >/dev/null 2>&1 ||
    fail "refused the release's build with --start-fresh"
expected="script DeploymentScript --chain-id 1
script DeploymentScript --chain-id 1 --broadcast --start-fresh"
[ "$(cat "$FORGE_LOG")" = "$expected" ] ||
    fail "did not keep --start-fresh for the broadcast alone"

# A variable left in the environment moves the addresses: nothing is sent,
# and the refusal names the variables forge reads, DAPP_* among them.
fresh
if FOUNDRY_OPTIMIZER_RUNS=201 DAPP_EVM_VERSION=cancun "$deploy" --chain-id 1 \
    --broadcast >/dev/null 2>"${fixture}/stderr"; then
    fail "broadcast a build drifted by the environment"
fi
[ "$(sent)" = 0 ] || fail "sent a build drifted by the environment"
grep -q 'FOUNDRY_OPTIMIZER_RUNS DAPP_EVM_VERSION\|DAPP_EVM_VERSION FOUNDRY_OPTIMIZER_RUNS' \
    "${fixture}/stderr" || fail "did not name the variables forge reads"

# So does a compiler option on the command line, which the computation sees
# because it runs with the same arguments.
fresh
if "$deploy" --chain-id 1 --optimizer-runs 201 --broadcast >/dev/null 2>&1; then
    fail "broadcast a build drifted by the command line"
fi
[ "$(sent)" = 0 ] || fail "sent a build drifted by the command line"

# A build that deploys a contract the release does not is not the release's,
# whatever the addresses of the others.
fresh
if STAND_IN_EXTRA=1 "$deploy" --chain-id 1 --broadcast >/dev/null 2>&1; then
    fail "broadcast a contract the release does not name"
fi
[ "$(sent)" = 0 ] || fail "sent a contract the release does not name"

# --resume would send what an earlier run saved, which a comparison of this
# build does not see: it is refused before forge runs, beside --broadcast as
# well, and the refusal says what to run. The devnet keeps it.
fresh
if "$deploy" --chain-id 1 --resume >/dev/null 2>"${fixture}/stderr"; then
    fail "resumed on a live chain"
fi
grep -q -- 'run again with --broadcast --start-fresh' "${fixture}/stderr" ||
    fail "did not say what to run in place of --resume"
if "$deploy" --chain-id 1 --resume --broadcast --verify >/dev/null 2>&1; then
    fail "resumed on a live chain beside --broadcast"
fi
[ "$(calls)" = 0 ] || fail "ran forge for --resume on a live chain"
"$deploy" --chain-id 31337 --resume >/dev/null 2>&1 ||
    fail "refused --resume on the devnet"
[ "$(cat "$FORGE_LOG")" = "script DeploymentScript --chain-id 31337 --resume" ] ||
    fail "changed the arguments of --resume on the devnet"

# A stale record of an earlier run is not this build's address.
fresh
mkdir -p "${repo}/deployments/1"
cp "${release}/1/"*.txt "${repo}/deployments/1/"
printf '%s' 0x00 >"${repo}/deployments/1/Extra.txt"
"$deploy" --chain-id 1 --broadcast >/dev/null 2>&1 ||
    fail "compared with a record of an earlier run"

# The checkout's own output is not a reference.
fresh
"$deploy" --chain-id 1 >/dev/null 2>&1
if PRT_RELEASE_ADDRESSES="${repo}/deployments" "$deploy" --chain-id 1 --broadcast \
    >/dev/null 2>&1; then
    fail "compared this build with itself"
fi

echo "deploy tests passed"
