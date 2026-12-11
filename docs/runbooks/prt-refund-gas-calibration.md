# PRT refund gas calibration

This runbook defines the maintained procedure for measuring and changing the
gas-unit allocations in `src/tournament/libs/Gas.sol`. The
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
| Production action allocations | `src/tournament/libs/Gas.sol` |
| Price policy, role-specific terminal maxima, and bond formula | `src/tournament/libs/Bond.sol` |
| Retained Tournament-only witnesses | `test/gas/TournamentGas.t.sol` |
| Leaf-proof witnesses | `test/gas/LeafProofGasFfi.t.sol` |
| Leaf-proof envelope and reference provider | `test/fixtures/ReferenceProvider.sol` |
| Reserve algebra and population properties | `test/accounting/RefundReserve.t.sol` |
| Exact refund formula and cap boundaries | `test/accounting/RefundFormula.t.sol` |
| Callback and per-clone lock behavior | `test/accounting/RefundCallbacks.t.sol` |
| Compiler, optimizer, and EVM settings | `foundry.toml` |
| Solidity dependency revisions | `soldeer.lock` |

The gas tests observe the production `PartialBondRefund` event; they do not add
instrumentation to `Tournament`. Formula and callback tests establish payment
semantics separately and are not substitutes for production gas witnesses.

A leaf proof is PRT's work plus one call to a data provider that PRT does not
own. The leaf-proof suite measures the first through the real Tournament and
Cartesi state transition, on proofs the emulator logs, and stands a reference
provider in for the second, whose call costs a stated allowance. The project
that owns a provider holds it to that allowance in its own tests
([Leaf proofs and the data provider](#leaf-proofs-and-the-data-provider)).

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

Run from a clean repository root, in a shell that provides the tools the
doctor lists (`docs/build-system.md`):

```bash
just measure-gas
```

The script (`script/measure-prt-gas.sh`) pins its environment and refuses to
run against anything else, unless `ALLOW_DIAGNOSTIC_GAS_MEASUREMENT=1`:

- no `FOUNDRY_*` override in the environment;
- a clean worktree;
- the exact Forge release, which it verifies and does not install;
- the effective Solidity, optimizer, IR, and EVM settings, and test
  isolation off (below);
- a digest of the installed dependencies, solidity-step among them
  (`just install-deps` restores them from the lockfile); and
- the yield image's root.

It prints those values with the Git revision, the Lua version, the Cartesi
Machine version, the resolved native `cartesi` Lua module and its hash, and
the hashes of `foundry.toml` and `soldeer.lock`, then runs `test/gas`
single-threaded with a forced rebuild.

Also record the operating system and architecture. Use a fresh checkout for
an accepted run.

A development shell may expose a development Forge build. Obtain the release
the script pins, verify its archive and binary hashes against the latest
accepted calibration record (under `docs/reviews/`), and put its directory
first on `PATH`. An environment manager that rewrites `PATH` on entry
(direnv does) undoes a prepend made before it, so prepend inside it:

```bash
direnv exec . bash -lc \
  'export PATH=/absolute/path/to/release-foundry:$PATH; just measure-gas'
```

A version bump requires a new accepted record, including new release hashes;
do not copy old hashes forward.

Test isolation (`isolate` in `foundry.toml`) stays off. With it on, Forge
runs each call a test makes as a transaction, and the gas a witness reads
around its measured call then includes that transaction's intrinsic cost.
The measured units do not move, since the contract reports them in its
event, but the complete-call diagnostic does, and the transaction estimate
built on it counts the intrinsic cost twice. Observed at the move from
Foundry 1.5.1 to 1.10.1, whose default is on: with isolation off every
figure of the report was equal at the two releases; with it on the 35
units were equal and each complete-call figure was larger: for the 13 leaf
witnesses by exactly the legacy calldata intrinsic they print, for the
other 22, which print none, by 21,432 to 50,528 units.

For exploratory work only:

```bash
ALLOW_DIAGNOSTIC_GAS_MEASUREMENT=1 just measure-gas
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

One shape is outside the retained suite because no supported table reaches
it: an inner elimination in a middle tournament, non-root and non-leaf,
which a table of three or more levels has. Its non-root standing branch was
estimated, not measured, at about 153,000 units at the 2026-10-11
calibration, inside `ELIMINATE_INNER_TOURNAMENT` but beyond its reviewed
margin. Retain a witness for it before such a table leaves test-only use.

When a more expensive reachable shape appears, it becomes the selected maximum.
Keep cheaper alternate branches as regressions when their storage or control
flow differs.

## 4. Run and interpret

```bash
just measure-gas
```

The verbose report prints the measured units, reviewed minimum, rounded
recommendation, and diagnostic complete-call gas. The leaf witnesses add the
proof's size and hash, the input size, the provider allowance, the calldata
byte composition, and a "Prague transaction estimate", the
whole-transaction figure the admission-headroom check below uses. The
retained tests must prove:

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
16,777,216 units and its observed block gas limit 60,000,000. That
calibration's maximum-input witness, which ran through the consensus
contracts' provider (replaced here since by `ReferenceProvider`), gave a
5,076,415-unit diagnostic: 30.26% of the cap and 8.46% of the block. Treat
that as dated evidence, not a permanent constant, and restate it from the
current witnesses' estimate in the next record.

A client that pads its gas estimates narrows this further. The sling
validator node, as of its 3.0.0-beta.1 release, pads each estimate by half
again, at least 650,000 units, and stops the limit at the cap, so a retained
maximum above about 11.18M units (the cap over 1.5) would lose part of its
headroom there. The rule is the node's: read it in the sequencer
repository (`sling/node/src/provider.rs`, `gas_limit_for`) before relying
on the figure.

## 5. Change an allocation

For one action family:

1. take the maximum rounded recommendation over retained witnesses;
2. update the corresponding `Gas.sol` constant;
3. rerun the report on the candidate;
4. recompute every legal terminal sequence and each role-specific maximum,
   and update the policy checkpoint in `RefundReserve.t.sol`;
5. recompute work reserves and join bonds for supported heights, and state
   them in the changelog with the largest whole-transaction diagnostic: a
   validator's funding floor is derived from both; and
6. record the environment, measurements, derived values, tests, and
   the deployment addresses that moved.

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
the ABI and storage layout unchanged but changes bytecode. Every CREATE2-derived
address moves with it: the release job simulates the deployments and
uploads the addresses, so compare its archive with the previous release's
before releasing.

## 7. Validate compatibility and behavior

Run at least:

```bash
just check-fmt
just test-gas
just test-disputes
just compatibility-hashes
git diff --check
```

The report covers the wire ABI and fingerprints the semantic storage layout and
metadata-free creation and runtime bytecode. ABI drift is a compatibility issue
within a deployment generation. Storage drift tells white-box probes to move;
bytecode drift changes deployment identity and may change CREATE2-derived
addresses. These hashes expose impact rather than promising that internal
values remain equal, and they do not substitute for inspecting an unexpected
diff.

A gas-calibration change moves allocations and nothing else. A proof-format
or geometry change, which every client must follow, belongs in its own change
and its own release.

## 8. Record a constant change

Record only when a `Gas.sol` constant changes. A run whose witnesses pass
needs no record. Record:

- candidate revision and clean state;
- toolchain, compiler settings, lockfile, dependencies, OS, and
  architecture;
- supported geometry and proof/input envelope;
- every retained measurement, margin, selected allocation, and deliberately
  retained headroom;
- old and new role-specific terminal maxima;
- work reserves and join bonds at supported heights;
- the active per-transaction and block gas limits, plus the maximum retained
  whole-transaction diagnostic and its headroom against both;
- whether economic policy constants changed;
- gas, dispute, and state-transition test results;
- exact refund-formula and callback results;
- ABI compatibility plus storage and bytecode impact; and
- the deployment addresses that moved.

Create a new dated record under `docs/reviews/`. Do not rewrite an older one to make history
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

A small diff is not an exemption: rerun `just test-gas`. The one-sided
witnesses decide whether a constant must move.

## Leaf proofs and the data provider

`WIN_LEAF_MATCH` is configured as a provisional reference-path subsidy, not a
finite proof-class ceiling. It is selected for an envelope of two numbers,
which `LeafProofEnvelope` states
(`test/fixtures/ReferenceProvider.sol`): the largest input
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

The envelope was chosen for the Cartesi Rollups contracts as they stood when
the consensus contracts left this repository (2026-12): their InputBox
admitted inputs of at most 65,536 bytes, and the allowance was set just
above what `DaveConsensus.provideMerkleRootOfInput` cost at the largest of
them. Whether a provider still fits is its owner's to state and to test.
The project that owns a provider keeps the test that holds it to the
envelope: its largest input is at most `INPUT_BYTES`, and
`LeafProofEnvelope.providerGas` at that input is at most `PROVIDER_GAS`. For
the consensus contracts that test is in rollups-contracts
(`test/consensus/dave/DaveConsensusProviderGas.t.sol`; the statement is in
`docs/dave-consensus.md`, "What else a change must keep true"). The
measurement must find the provider, and what it reads, untouched in the
transaction, as a leaf proof does: the function's NatSpec says how. When that
test fails, or the envelope has to grow, the allowance moves here first and
the witnesses run; an allocation moves only if one of them fails.

As of the restatement of `Gas.WIN_LEAF_MATCH` in the changelog (2026-12-04,
no constant moved) the envelope adds no headroom to the one the
allocation had. The allowance of 2,081,000 sits a few hundred units above
the provider call it was set from; that margin is measured in
rollups-contracts by the test named above, and is theirs to report. The
maximum witness's reviewed minimum measured 5,535,593 against the
allocation's 5,536,000. A compiler or dependency change on either side can
use up either margin. Treat these as dated evidence.

The `WIN_LEAF_MATCH` row of the table in section 3 lists what the retained
matrix covers. A witness whose proof opens an input measures PRT's work at
that input plus the whole allowance, whatever the input's size. Leaf proofs
reject once either clock expires, so the timeout boundary belongs in
semantic rejection tests rather than a successful gas witness, and an
isolated transition maximum is not necessarily the Tournament maximum.

One class is not retained: a gas witness for each terminal halt and
exception outcome. With that missing, and with no enumeration of every
honest instruction and access shape, there is no comprehensive ceiling to
claim.

`CartesiStateTransition` requires the canonical access-log buffer to be
consumed completely, and the adapter retains a regression that rejects
trailing proof bytes. An
input position with no input rejects any supplied input bytes, so the proof's
length is fixed. The remaining open proof and input classes prevent a universal
finite ceiling claim; explicit size bounds may be a prerequisite.

As of 2026-12 the Cartesi Rollups InputBox stores a hash, and the encoded
input is resubmitted during a dispute so the provider can authenticate and
Merkleize it before the state transition consumes its root and logical
length. That work is nearly all of the allowance. A pre-Merkleized InputBox
would move it to input submission and remove it from the dispute path; its
commitment would have to authenticate both the Merkle root and the logical
input length, since zero padding can otherwise give different logical
inputs the same root. Whether that trade is worth it, the cost paid on every
input against a saving in rare disputes, is for the project that owns the
InputBox to weigh. Here it would mean a restated allowance and a rerun of
every `winLeafMatch` witness, as above, and then the choice of lowering
`WIN_LEAF_MATCH`, and the reserves and bonds with it.
