# PRT refund gas calibration

This runbook defines the maintained procedure for measuring and changing the
gas-unit allocations in `prt/contracts/src/tournament/libs/Gas.sol`. The
procedure is deliberately manual: a reviewer defines the supported execution
envelope, retains the expensive reachable witnesses, and checks every
propagated accounting and deployment effect.

It covers successful dispute-game action subsidies on Ethereum. It does not
choose gas-price caps, validator incentives, or L2 fee policy. Those are
economic decisions described in
[`prt-refund-accounting.md`](../prt-refund-accounting.md). Join bonds derive
automatically from the reviewed gas table and the separately selected
work-price cap.

Historical measurements and accepted release evidence from the 2026-07 review
remain in the
[`GAS-CALIBRATION.md`](../reviews/2026-07-21-prt-dispute-game/GAS-CALIBRATION.md)
archive.

## Sources of truth

Paths in this table are relative to the repository root.

| Concern | Source |
| --- | --- |
| Production action allocations | `prt/contracts/src/tournament/libs/Gas.sol` |
| Price policy, role-specific terminal maxima, and bond formula | `prt/contracts/src/tournament/libs/Bond.sol` |
| Retained Tournament-only witnesses | `prt/contracts/test/gas/TournamentGas.t.sol` |
| Leaf-proof witnesses | `prt/contracts/test/gas/LeafProofGasFfi.t.sol` |
| Leaf-proof envelope and reference provider | `prt/contracts/test/fixtures/ReferenceProvider.sol` |
| Reserve algebra and population properties | `prt/contracts/test/accounting/RefundReserve.t.sol` |
| Exact refund formula and cap boundaries | `prt/contracts/test/accounting/RefundFormula.t.sol` |
| Callback and per-clone lock behavior | `prt/contracts/test/accounting/RefundCallbacks.t.sol` |
| Compiler, optimizer, and EVM settings | Both contracts projects' `foundry.toml` files |
| Solidity dependency revisions | Both contracts projects' `soldeer.lock` files |

The gas tests observe the production `PartialBondRefund` event; they do not add
instrumentation to `Tournament`. Formula and callback tests establish payment
semantics separately and are not substitutes for production gas witnesses.

A leaf proof is PRT's work plus one call to a data provider that PRT does not
own. The leaf-proof suite measures the first through the real Tournament and
Cartesi state transition, on proofs the emulator logs, and stands a reference
provider in for the second, whose call costs a stated allowance. The project
that owns a provider holds it to that allowance in its own tests
([Leaf proofs and the data provider](#leaf-proofs-and-the-data-provider)).

While the consensus contracts are in this repository, their earlier leaf
suite (`cartesi-rollups/contracts/test/gas/`), which runs the same witnesses
through the InputBox and `DaveConsensus`, also runs under `just test-prt-gas`
and `just measure-prt-gas`.

## What is measured

The `refundable` modifier snapshots `gasleft()` after dispatch, ABI decoding,
and lock acquisition, then samples it again before refund calculation and the
recipient callback. The refunded units add a fixed allowance and a per-byte
charge for the leaf proof to that delta:

```text
delta = gasBefore - gasAfter
calldata = Gas.CALLDATA_BYTE * meteredBytes   # proofs.length in winLeafMatch, else 0
units = Gas.TX + calldata + delta
```

A witness reads `units` from the production event at a gas price of one and
derives:

```text
margin = max(10,000, ceil((units - Gas.TX) / 10))
reviewedMinimum = units + margin
recommendation = roundUpTo1000(reviewedMinimum)
```

The production refund request is:

```text
effectivePrice = min(tx.gasprice, block.basefee + REFUND_PRIORITY_FEE_CAP)
requestedRefund = min(
    tournament balance before the callback,
    allocation * WORK_PRICE_CAP,
    units * effectivePrice
)
```

`Gas.TX` is a fixed policy allowance for work outside the snapshots. It is not
measured transaction-intrinsic gas. `Gas.CALLDATA_BYTE` prices each leaf-proof
byte at the EIP-2028 nonzero-byte rate, an upper bound under standard pricing;
it is what keeps the leaf proof, whose calldata grows with the input, inside
the subsidy. Only the proof is metered because the state transition fixes its
length; the rest of the calldata could be padded. A calldata-dominated
transaction priced by the EIP-7623 floor pays more per byte; the retained leaf
witnesses stay execution-dominated. The measurement excludes dispatch and
decoding before the snapshot, other calldata, exact
storage-refund reconciliation, and chain-specific fees. Proof forwarding,
copying, memory expansion, nested proof work, events, and production counter
writes after the snapshot remain in the measured delta.

Recipient behavior occurs after `gasAfter` and cannot change the request.
Complete-call gas printed by a witness is diagnostic only.

Do not replace this report with `forge snapshot`: that measures the test entry
point rather than the production refund seam. Do not measure under `forge
coverage`: instrumentation changes the quantity being calibrated and can make
the production cap bind before the event exposes the uncapped units.

## 1. Freeze the environment

Run from a clean repository root inside the repository development environment:

```bash
direnv exec . just measure-prt-gas
```

The recipe verifies the required Forge release; it does not install it. It
records:

- the Git revision and clean state;
- the exact Forge version;
- both projects' effective Solidity, optimizer, IR, and EVM settings;
- hashes of both projects' configuration, lockfiles, and installed
  dependencies;
- the yield-machine root, Lua version, Cartesi Machine version, and resolved
  native Cartesi Lua module; and
- recursive submodule revisions.

Also record the operating system and architecture. Use a fresh checkout or CI
job for an accepted run and restore dependencies from the lockfile.

The development shell may expose a development Forge build. Obtain the release
pinned by the measurement script, verify its archive and binary hashes
against the latest accepted calibration record, and prepend its directory
inside `direnv exec`:

```bash
direnv exec . bash -lc \
  'export PATH=/absolute/path/to/release-foundry:$PATH; just measure-prt-gas'
```

Prepending outside `direnv exec` is insufficient because the development
environment may replace `PATH`. A version bump requires a new accepted record,
including new release hashes; do not copy old hashes forward.

For exploratory work only:

```bash
ALLOW_DIAGNOSTIC_GAS_MEASUREMENT=1 \
  direnv exec . just measure-prt-gas
```

Never approve constants from a diagnostic report. Reproduce the result on the
exact clean candidate with the required release environment, or align the
repository, CI, and release toolchain pins in a separate reviewed change.

## 2. Define the supported envelope

Before choosing a ceiling, record:

1. tournament roles and maximum supported geometry for each witness;
2. every successful branch of the entry point that remains supported;
3. expensive storage states, including first writes, nonzero clears, winner
   orientation, dangling re-pairing, and nested calls;
4. maximum Merkle proof lengths;
5. state-transition and input proof classes, representations, and size bounds,
   and what the data provider's call may cost;
6. production counters and callback behavior included in deployed code; and
7. the target chain's active per-transaction gas-limit cap and observed block
   gas limit.

Gas witnesses inject the geometry they require. They must not import canonical
deployment constants merely for convenience. A geometry change matters when it
increases a supported proof or path, not merely because a default table changed.

Tournament timing and commitment-production measurement are separate from EVM
gas calibration. The former can change the supported proof envelope and trigger
this runbook, but it does not select a gas allocation.

Do not describe an allocation as a worst-case bound while accepted successful
inputs or proofs can grow outside the declared envelope. A bounded heuristic
subsidy is allowed, but its reference path and limitations must be explicit.

## 3. Retain expensive successful paths

The retained suite must cover at least:

| Allocation | Required witness shapes |
| --- | --- |
| `ADVANCE_MATCH` | Charged right advance with first counter and position writes; alternate orientation retained |
| `WIN_MATCH_BY_TIMEOUT` | Active and sealed-leaf phases; both winners; nonzero position; dangling re-pairing; a non-root winner left dangling with no live match |
| `ELIMINATE_MATCH_BY_TIMEOUT` | Active equality boundary and sealed-leaf longer-clock deadline; nonzero position; both classifier orderings; a non-root dangling claim left as the only survivor |
| `SEAL_LEAF_MATCH` | Charged nonzero-position seal with the maximum supported agree-state proof |
| `SEAL_INNER_MATCH_AND_CREATE_INNER_TOURNAMENT` | Charged nonzero-position seal with maximum proof and real child clone |
| `WIN_INNER_TOURNAMENT` | Both parent winners; resolved and single-claim children; final legal carryover block; dangling re-pairing; a winner left dangling |
| `ELIMINATE_INNER_TOURNAMENT` | Expired resolved winner, expired single claimant, and no-winner child |
| `WIN_LEAF_MATCH` reference subsidy | Full Tournament entry point through the production state transition and the reference provider; ordinary, reset, rejected-input revert, in-range inputs up to the envelope's largest, out-of-range fixpoint, both expensive winner orientations, nonzero position, dangling re-pairing, and a winner left dangling |

When a more expensive reachable shape appears, it becomes the selected maximum.
Keep cheaper alternate branches as regressions when their storage or control
flow differs.

## 4. Run and interpret

```bash
direnv exec . just measure-prt-gas
direnv exec . just test-prt-gas
```

The verbose report prints the measured units, reviewed minimum, rounded
recommendation, and diagnostic complete-call gas. The retained tests must prove:

- one refund event per successful action;
- fixtures whose balance and action caps do not hide measured work; and
- the complete reviewed margin for every retained branch.

The witnesses are one-sided: each asserts that its reviewed minimum fits the
configured allocation, so a failing witness is the signal to recalibrate. The
selection is the maximum rounded recommendation over the family's witnesses.
An allocation left above it after a change makes an action cheaper is safe
but raises join bonds; lower it when the bytecode is changing anyway.

### Check network admission headroom

The configured action allocation and the whole-transaction gas requirement are
different quantities. For the largest retained whole-transaction diagnostic:

1. compare it with the target chain's active per-transaction gas-limit cap;
2. compare it with the observed block gas limit;
3. record the absolute remaining per-transaction space and both percentages;
   and
4. leave an explicit operational buffer for estimation variance.

Query these limits for the target chain and active fork. Do not assume
Ethereum's values are permanent or that an L2 inherits them. A transaction can
be insufficiently refundable yet executable, or fully subsidized yet too large
for network admission; neither conclusion follows from the other.

As of the 2026-10-11 calibration, Ethereum Mainnet's
[EIP-7825](https://eips.ethereum.org/EIPS/eip-7825) transaction cap was
16,777,216 units and its observed block gas limit 60,000,000. The retained
5,076,415-unit maximum canonical-input diagnostic occupied 30.26% of the cap
and 8.46% of the block. Treat that as dated evidence, not a permanent
constant.

The node pads each estimate by half again, at least 650,000 units, and stops
the limit at the cap (`gas_limit_for` in
`cartesi-rollups/node/src/provider.rs`). A retained maximum above about
11.18M units (the cap over 1.5) therefore loses part of its headroom under
the cap.

## 5. Change an allocation

For one action family:

1. take the maximum rounded recommendation over retained witnesses;
2. update the corresponding `Gas.sol` constant;
3. rerun the report on the candidate;
4. recompute every legal terminal sequence and each role-specific maximum,
   and update the policy checkpoint in `RefundReserve.t.sol`;
5. recompute work reserves and join bonds for supported heights, and the
   node README's funding floor, which counts the bonds and the largest
   whole-transaction diagnostic; and
6. record the environment, measurements, derived values, tests, and
   deployment-artifact status.

Never select less than the maximum rounded recommendation.

Do not change `WORK_PRICE_CAP`, `REFUND_PRIORITY_FEE_CAP`, or
`PAYMENT_CALLBACK_GAS_LIMIT` merely because a witness changed. They are policy
parameters and require independent rationale.

## 6. Trace propagation

```text
action allocation
    -> action refund cap
    -> legal terminal sequence totals
    -> leaf and non-leaf terminal maxima
    -> height-dependent match reserve
    -> join bond
    -> creation/runtime bytecode and deployment addresses
```

`ADVANCE_MATCH` changes every positive-height reserve directly. A terminal
allocation changes the reserves for each role whose maximum it changes. Adding
a new action or legal sequence is structural: enumerate it in production and in
the independent accounting tests.

There is no separately maintained bond value. A constants-only change leaves
the ABI and storage layout unchanged but changes bytecode. Regenerate and
review deployment artifacts and every CREATE2-derived address before release.

## 7. Validate compatibility and behavior

Run at least:

```bash
direnv exec . just prt-contracts::check-fmt
direnv exec . just test-prt-gas
direnv exec . just prt-contracts::test-disputes
direnv exec . just rollups-contracts::test
direnv exec . just prt-contracts::compatibility-hashes
git diff --check
```

The report covers the wire ABI and fingerprints the semantic storage layout and
metadata-free creation and runtime bytecode. ABI drift is a compatibility issue
within a deployment generation. Storage drift tells white-box probes to move;
bytecode drift changes deployment identity and may change CREATE2-derived
addresses. These hashes expose impact rather than promising that internal
values remain equal, and they do not substitute for inspecting an unexpected
diff.

Do not modify the off-chain node in a gas-calibration commit. A proof-format or
geometry change that requires client coordination belongs in its own review
sequence.

## 8. Record a constant change

Record only when a `Gas.sol` constant changes. A run whose witnesses pass
needs no record. Record:

- candidate revision and clean state;
- toolchain, compiler settings, lockfile, dependencies, submodules, OS, and
  architecture;
- supported geometry and proof/input envelope;
- every retained measurement, margin, selected allocation, and deliberately
  retained headroom;
- old and new role-specific terminal maxima;
- work reserves and join bonds at supported heights;
- the active per-transaction and block gas limits, plus the maximum retained
  whole-transaction diagnostic and its headroom against both;
- whether economic policy constants changed;
- focused, dispute, and downstream test results;
- exact refund-formula and callback results;
- ABI compatibility plus storage and bytecode impact; and
- deployment-artifact regeneration status.

Create a new dated record. Do not rewrite an older one to make history
appear continuous.

## Recalibration triggers

Repeat the complete procedure after changes to:

- `Tournament`, `Match`, `MatchClocks`, `Clock`, `Gas`, `Bond`, or nested calls
  made by a refundable action;
- compiler, optimizer, EVM revision, Forge, or Solidity dependencies;
- production counters, callbacks, locks, or the refund modifier;
- supported geometry or Merkle proof lengths;
- state-transition implementation or accepted proof encoding;
- the leaf-proof envelope (the largest input or the provider allowance), or
  a deployment's provider measuring above the allowance;
- target-chain transaction or block gas limits and calldata repricing; or
- the set of supported successful branches.

A small diff is not an exemption: rerun `just test-prt-gas`. The one-sided
witnesses decide whether a constant must move.

## Leaf proofs and the data provider

`WIN_LEAF_MATCH` is configured as a provisional reference-path subsidy, not a
finite proof-class ceiling. It is selected for an envelope of two numbers,
which `LeafProofEnvelope` states
(`prt/contracts/test/fixtures/ReferenceProvider.sol`): the largest input
(`INPUT_BYTES`), and what the data provider's call may cost its caller at it
(`PROVIDER_GAS`). The selected witness runs `Tournament.winLeafMatch ->
CartesiStateTransition -> ReferenceProvider` on the proof the emulator logs
for an input of that size, and `ReferenceProvider` spends the allowance. This
is compatible with the refund's role as a bounded aid to altruistic
validation; it must be documented honestly.

`ReferenceProvider` stands for a provider's cost, not for its algorithm: it
keeps each input's hash and Merkle root, binds the input by the hash, answers
the root, and spends the allowance. Its own test holds its call's cost between
the allowance and the allowance plus 1,000 units, so a witness that passes
with it covers any provider whose call costs no more than the allowance.

The envelope was chosen for the Cartesi Rollups contracts: 65,536 bytes is
their input limit, and the allowance covers
`DaveConsensus.provideMerkleRootOfInput` at the largest input their InputBox
produces. The project that owns a provider keeps the test that holds it to
the envelope: its largest input is at most `INPUT_BYTES`, and
`LeafProofEnvelope.providerGas` at that input is at most `PROVIDER_GAS`. The
measurement must find the provider, and what it reads, untouched in the
transaction, as a leaf proof does: the function's NatSpec says how. When that
test fails, or the envelope has to grow, the allowance moves here first and
the witnesses run; an allocation moves only if one of them fails.

As of the 2026-12-04 restatement the envelope adds no headroom to the one the
allocation had. `DaveConsensus` measured 2,080,477 at 65,508 bytes against an
allowance of 2,081,000, and the maximum witness's reviewed minimum measured
5,535,593 against the allocation's 5,536,000. A compiler or dependency change
on either side can use up either margin. Treat these as dated evidence.

The retained matrix also covers ordinary uarch steps, resets, rejected-input
reverts, small and representative in-range inputs, the out-of-range fixpoint,
both expensive winner orientations, nonzero divergence, match deletion, and
dangling re-pairing. A witness whose proof opens an input measures PRT's work
at that input plus the whole allowance, whatever the input's size.

Before claiming a comprehensive ceiling, retain full-entry-point witnesses for:

- an ordinary uarch step;
- reset and revert boundaries;
- in-range input boundaries at small, representative, and maximum supported
  sizes;
- the out-of-range input fixpoint; and
- every supported halt and exception outcome.

Cover both winner orientations and material successful Tournament states:
no timeout, nonzero Match deletion, and dangling re-pairing. Leaf proofs reject
once either clock expires, so the timeout boundary belongs in semantic
rejection tests rather than a successful gas witness. An isolated transition
maximum is not necessarily the Tournament maximum.

The current evidence still does not enumerate every honest instruction/access
shape or retain a gas witness for every terminal halt or exception outcome.
`CartesiStateTransition` requires the canonical access-log buffer to be
consumed completely,
and the adapter retains a regression that rejects trailing proof bytes. An
input position with no input rejects any supplied input bytes, so the proof's
length is fixed. The remaining open proof and input classes prevent a universal
finite ceiling claim; explicit size bounds may be a prerequisite.

The Cartesi Rollups InputBox stores a hash, and the encoded input is
resubmitted during a dispute so the provider can authenticate and Merkleize it
before the state transition consumes its root and logical length. That work
is nearly all of the allowance. A pre-Merkleized InputBox would
move that work to input submission and remove it from the dispute path. Its
commitment must authenticate both the Merkle root and logical input length;
zero padding can otherwise give different logical inputs the same root.

If pre-Merkleization enters scope:

1. measure submission cost separately;
2. measure the provider's call again and restate the allowance rather than
   mixing representations;
3. rerun every `winLeafMatch` witness;
4. recompute terminal allocations, reserves, and bonds;
5. record proof length and byte composition, which the refund counts per
   byte; and
6. compare aggregate cost paid for every input with the rare-dispute saving.

That makes the InputBox change an explicit protocol tradeoff rather than an
undocumented response to one gas measurement.
