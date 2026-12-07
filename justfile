BINDINGS_DIR := "./bindings-rs/src/contract"
BIND_STAMP := "./bindings-rs/src/.bind-stamp"
DEPLOYMENTS_DIR := "./deployments"

default: build

build: build-smart-contracts bind

# remove compiler output, generated bindings and deployment records
clean:
    forge clean
    rm -rf {{BINDINGS_DIR}} {{BIND_STAMP}} {{DEPLOYMENTS_DIR}}

build-smart-contracts:
    forge build

test-all: test-disputes test-stf test-stf-fuzzy

test-disputes:
    forge test --no-match-contract ".*FfiTest"

# validate every retained refund-gas witness against the configured allocations
test-gas:
    ../../script/machine-image-fingerprint.sh verify yield
    forge test --match-path "test/gas/*" --ffi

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
    ../../script/machine-image-fingerprint.sh verify yield
    forge test --match-contract ".*FfiTest" --no-match-path "test/gas/*" \
      --no-match-test ".*Fuzzy" --ffi

# the fuzz cases of the same suites
test-stf-fuzzy:
    ../../script/machine-image-fingerprint.sh verify yield
    forge test --match-contract ".*FfiTest" --no-match-path "test/gas/*" \
      --match-test ".*Fuzzy" --ffi

fmt:
    forge fmt

check-fmt:
    forge fmt --check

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
    ../../script/soldeer-prune.sh

# regenerate Rust bindings only when their inputs changed
bind:
    "{{ source_directory() / "../../script/contract-bindings.sh" }}" generate prt

bind-force: && bind
    rm -rf {{BINDINGS_DIR}} {{BIND_STAMP}}
