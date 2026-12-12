# PRT contract testing

This document describes how the Foundry dispute-game tests divide
responsibility and how new tests should be designed. Tests of a validator
node or of a consensus contract against these contracts live with those
consumers, not here.

Exact campaign counts, hashes, mutation experiments, and release results are
historical evidence in the dated records under [`reviews/`](reviews/README.md);
the first is the 2026-07-21
[`TEST-REPORT.md`](reviews/2026-07-21-prt-dispute-game/TEST-REPORT.md).

## Commands

Run from the repository root:

```bash
just test-disputes
just test-gas
```

The state-transition suites and the leaf-proof gas witnesses require FFI, the
emulator (its `cartesi-machine` executable and its `cartesi` Lua module) and
the yield machine image (`just programs::build-yield`):

```bash
just test-stf
just test-stf-fuzzy
```

`just test-gas` runs the Tournament-only witnesses and the leaf-proof
witnesses. `just test-disputes` runs the Tournament-only ones too, and the
reference provider's own test, since none of them is an `*FfiTest`; only the
leaf-proof witnesses need `test-gas`. `just test-all` combines the dispute, state-transition and gas
gates, and `just check`, which CI runs, adds formatting, the license header
check, the check on how test code reads the block number, the Lua lint and
the build tooling's own tests.
The witnesses are one-sided: a pass means
every allocation still covers its witnesses. Moving a constant has stricter
toolchain and clean-tree requirements; follow
[`prt-refund-gas-calibration.md`](runbooks/prt-refund-gas-calibration.md). The dispute gate
excludes the `*FfiTest` contracts deliberately.

So `just test-disputes` alone does not gate a change to the adapter or to
the refund. Without the emulator the suites hold the adapter's routing and
the refund's algebra, and none of their tests replays a machine's proof:
what the adapter hands the step, and what a proof's calldata costs, are
held by the FFI recipes alone. Two one-line defects planted to check it
(2026-12) passed every dispute test. The state the adapter records for a
rejected input's rollback, swapped for another root, failed only in
`test-stf` and the leaf-proof gas witnesses; the refund's calldata term,
counted twice, failed only in those witnesses. A change to either runs
`just test-all`.

## Directory ownership

| Location | Responsibility |
| --- | --- |
| `test/*.t.sol` | Focused library tests and public `Tournament` composition |
| `test/accounting/` | Reserve algebra, exact refund formula, and callback behavior |
| `test/characterization/` | Frozen historical three-level behavior |
| `test/config/` | Canonical and generic parameter-table validation; factory wiring and clone identity |
| `test/devnet/` | The test of `script/DevnetGeometryDeployment.s.sol`, the devnet-only deployment of the three-level test table, which a consumer runs to build its devnet |
| `test/fixtures/` | Injected geometry, small trees, independent models, and test-only transitions |
| `test/gas/` | Retained production refund witnesses |
| `test/properties/` | Match parity, lifecycle, recursion, population, delay, and event-view agreement properties |
| `test/step/` and FFI suites | Proof generators on the emulator's CLI and Lua module, and the suites that replay their proofs |

The leaf-proof gas fixture (`test/gas/LeafTournamentGasFixture.sol`) composes
the PRT Tournament and the Cartesi state transition with proofs the emulator
logs and with `ReferenceProvider` (`test/fixtures/`), a data provider whose
call costs the allowance the leaf allocation was selected for. Its height-one,
position-one commitments are coordinate coherent and inject only the geometry
needed by the measured entry point. The provider a deployment uses is held to
that allowance by the project that owns it
([`prt-refund-gas-calibration.md`](runbooks/prt-refund-gas-calibration.md)).

Characterization is a historical behavior fossil, not the preferred semantic
oracle.
New behavior tests should use the smallest injected geometry that exposes the
property under review.

## Test layers

Each layer has one job:

| Layer | What it establishes | What it does not establish |
| --- | --- | --- |
| Deterministic regressions | Exact boundaries, selectors, rollback, precedence, and lifecycle traces | Exhaustive arrival schedules |
| Fuzz properties | Arithmetic partitions, symmetry, geometry, caps, and bounded input domains | Completeness outside the generator |
| Stateful invariants | Legal and rejected operation sequences against an independent ghost model | Recursive adversarial scheduling unless modeled explicitly |
| Finite exhaustive models | Every state in a stated small domain | An unbounded theorem |
| Characterization | Historical observable behavior | The desired semantics of new code |
| Compatibility and impact checks | Wire ABI and clone encoding; storage and bytecode drift | Correctness, or a promise that internal layout and deployment identity remain unchanged |
| Gas witnesses | Production refund-seam work for a declared execution envelope | Receipt gas or unbounded proof classes |

Do not use a higher test count as a substitute for independent oracles and
failure-sensitive assertions.

## Clock ownership

The tests mirror the production abstraction:

- `Clock` owns one-clock representation, arithmetic, and storage transitions.
- `MatchClocks` owns policy involving two clocks.
- `Match` owns commitment existence and structural phase.
- `Tournament` proves that those local responsibilities compose correctly.

One-clock properties should cover elapsed time, remaining time, overdue time,
strict deadlines, charging, replacement, and zero-sentinel rejection at an
explicit observation instant.

Pair-clock tests should cover every supported local shape: uninitialized, two
paused, exactly one running, and two running. Each transition needs both
orientations and a rejection matrix. The shared timeout classifier must remain
exhaustive and disjoint, with equality assigned explicitly. Its independent
oracle must distinguish a paused winner's deferred overdue charge from a running
winner's zero deferred charge. Winner tests must show that survival is decided
on the full cost while the stored clock forgives at most one response budget
of it (`min(cost, G)`). Tournament tests own the strict verb partition:
a leaf proof is valid only under `NONE`, single-winner statuses select timeout
victory, and `ELIMINATE_BOTH` selects elimination. Response-budget tests must
prove that a successful response discounts elapsed time once without increasing
the prior balance; pairing must not grant time, and same-tournament survivor
re-entry must not raise the stored balance or forgive more than one response
budget. Recursive integration separately owns the shared pair envelope:
a child return may exceed the selected side's snapshotted remainder, but not
`max(r1, r2)` or the post-discount live pair mass, and it owns the refill
property: a commitment joining each child within `T + G` and propagating
within `G` returns with its pre-seal clock, delegation after delegation, from
either side of the pair envelope. Before every successful child return, the
recursive suites also assert that the carried allowance already lies within
the envelope: the return clamps to it, which would otherwise mask a child
that added time.

Tournament integration owns the structural distinctions that pair clocks alone
cannot infer, including ready-to-bisect versus sealed-inner states when both
clocks are paused.

The living clock evidence map is:

| Concern | Primary evidence |
| --- | --- |
| One-clock arithmetic, strict deadlines, and zero sentinel | `test/Clock.t.sol` |
| Legal pair shapes, timeout partition, equality, and orientation symmetry | `test/MatchClocks.t.sol` |
| Public proof, timeout, pairing, and rollback composition | `test/Tournament.t.sol` |
| Independent one-level topology and clock ghost state | `test/properties/TournamentLifecycleInvariant.t.sol` |
| Reachable lower bounds and exhaustive small one-level schedules | `test/properties/LeafPopulationDelay.t.sol` and `test/properties/BoundedOneLevelDelay.t.sol` |
| Shared child envelopes, propagation, concurrent children, and generic depth | `test/properties/RecursiveTournamentLifecycle.t.sol`, `ConcurrentRecursivePopulation.t.sol`, and `FourLevelRecursiveLifecycle.t.sol` |
| Block conversion of the response and allowance budgets on every registered chain | `test/Deployment.t.sol` (Ethereum and the devnet), `test/DeploymentChainBudgets.t.sol` (the 2 s and 200 ms chains, and a slot-time halving) |
| Published schedules and standing against the views, the classifier, and the mutators | `test/properties/EventViewAgreement.t.sol`, `StandingExactness.t.sol`, `RecursiveTournamentLifecycle.t.sol` (parent verbs at the child's published standing), the schedule tests in `test/MatchClocks.t.sol`, and the deadline tests in `test/Clock.t.sol` |
| Composed honest survival under `C`, both orientations, formula budgets | `test/properties/HonestSurvivalInvariant.t.sol`, `HonestSurvivalSchedule.t.sol`; one to four levels in `MultiLevelHonestSurvival.t.sol`; a second adversary at two and three levels in `DefendedWalk.t.sol` |
| Strict against inclusive latencies at the formula | `test/properties/InclusiveLatencyBoundary.t.sol` |
| The priced leaf proof-to-timeout handover, and a sealed leaf race decided by the clocks | `test/properties/LeafHandover.t.sol`, `LeafRaceFastForward.t.sol` |
| Legality, observer views, clock effects, child linkage, and root finality against a model at two and three levels | `test/properties/AdversarialWalk.t.sol` |
| The predecessor state and counter Tournament hands the adapter, every descent and every epoch boundary | `test/properties/AdapterComposition.t.sol` (independent coordinate model), `test/TournamentStateTransitionExtremesFfi.t.sol` (real adapter and proofs at the extremes) |
| The one-level in-flight reserve (finding F-01 in reviews/2026-10-13-prt-cyber-verification/FINDINGS.md) | `test/config/RootAllowanceReserve.t.sol`, `test/config/ClockBudgets.t.sol` |

Within `RecursiveTournamentLifecycle.t.sol`,
`testChildWinnerSelectsParentSideByFinalStateNotByRoot` pins final-state
classification, while `testChildReturnUsesSharedParentPairEnvelope` pins the
asymmetric clock return. Together they establish the mechanics behind the
simplification; they do not identify an optimal attacker schedule or prove a
general recursive delay bound.

The one-level invariant establishes the exact parity-aware relation
`runningClocks >= floor(K / 2)` for leaf tournaments. It is not a recursive
clock theorem: sealed inner parents pause both clocks and delegate the
obligation to a linked child. The two-level honest-survival invariant
(`test/properties/HonestSurvivalInvariant.t.sol`) combines an identified correct
commitment, an eager correct strategy derived from production state, an
adversarial scheduler with Sybils in both final-state classes, and one shared
censorship ledger `C`, at budgets one inclusion below the formula, in both
orientations; its mutation control is the child-return refill. It is
evidence for two levels in a small box; the general recursive result remains
open (dimensioning.md, "Honest survival under the budgets").

`MultiLevelHonestSurvival.t.sol` generalizes that handler to one to four
levels, one schedule per fuzz run. Its controls replay recorded schedules
that survive at the last allowance the closed form allows and lose one
inclusion further down. `AdversarialWalk.t.sol` walks two- and three-level
clone trees with any caller trying any verb at boundary instants, and
compares legality, the observer views, clock effects, and child linkage with
a model written from the code; `DefendedWalk.t.sol` adds one defended claim
to that walk. The walk's model reads raw clocks and topology from production
storage, so it is a consistency oracle, not an independent specification:
its sensitivity rests on the mutation run recorded in the 2026-11-10 review,
which should be repeated when the model or the walked code changes
materially. All three remain seeded searches in small boxes.

Events and views take each published instant, descriptor, and bond from the
same helpers, so a check that an event equals its view cannot see a wrong
helper. The tests that derive those values independently are the oracle and
must survive any refactor of the helpers or the events: the timeout
classifier at every schedule boundary, `remainingAt` against
`Clock.deadline`, `StandingExactness`'s absolute instants, the observer's
descriptor fields and bond, and the mutator drives at the published instants.
In `EventViewAgreement.t.sol`, `_assertMoveOnlyBeforeDeadline` makes each
advance, leaf seal, and leaf proof land one block before its published
deadline and fail at it. In `RecursiveTournamentLifecycle.t.sol`,
`_assertParentVerbsAtChildStanding` drives the parent's `winInnerTournament`
and `eliminateInnerTournament` around the child's published `resultAt` and
`winnerExpiresAt`.

## Match ownership

Match tests deliberately triangulate four independent concerns:

1. raw characterization records the historical tuple and sealed encoding while
   pinning the externally observable events and errors;
2. an independent sparse-Merkle model owns divergence, parity, agree-proof
   ownership, and fixed-side winner attribution;
3. focused validation tests own malformed children, proof failures, and phase
   guards; and
4. Tournament integration owns clocks, deletion, re-pairing, recursion, and
   terminal outcomes.

The sparse-tree oracle must derive turn ownership independently. Copying the
production parity table into the test would create correlated evidence rather
than an oracle. Exercise both commitment orders, valid zero-valued payloads,
leftmost divergence, every small-tree position, and the supported large-height
boundaries.

## Configuration independence

Behavioral tests inject the geometry they require. Imports of production
`ArbitrationConstants` belong in canonical conformance tests, not in generic
Clock, Match, Tournament, or accounting properties.

The suite uses one-, two-, and four-level fixtures to exercise generic
structure. The historical three-level suites
(`test/characterization/HistoricalThreeLevel*.t.sol`) use a frozen
test-owned provider, `test/fixtures/HistoricalThreeLevelGeometry.sol`. None of these fixtures proves that an off-chain
client uses a selected deployment table; that is a client's own test, against
the release it pins.

## Oracle independence

Prefer evidence that does not replay production storage or branch tables:

- the Match oracle constructs its own sparse trees and tracks the revealer by
  alternation;
- the lifecycle ghost model tracks population, topology, coordinates, clocks,
  claimers, and counters independently;
- finite schedulers use their own packed state and enumerate a declared domain;
  and
- refund and reserve properties derive the algebra from joins, matches, caps,
  and balances instead of comparing two production getters.

Settlement stubs select a claimed leaf outcome. They are not oracles for the
real machine transition. Coordinate-coherent fixtures prove that tournament
spans and contested states line up, not that either computation is correct.

## State-transition boundary

The state-transition suites separate cheap routing evidence from semantic
oracles. Solidity-only tests exercise input and ordinary-step dispatch across
the full 24-bit input, 48-bit mcycle, and 20-bit ucycle fields. Structured FFI
fuzzing adds canonical closing proofs and all four transition shapes, logged
by the v0.23 emulator's CLI and replayed through `CartesiStateTransition`.

The deterministic FFI matrix pins boundary-adjacent counters at the first and
last uarch spans, input-window transitions, and the epoch tail. A tiny RV64
guest reaches zero and nonzero halt, TX exception, unexpected manual yield,
and mcycle overflow.
Opening vectors cover both halt values and every terminal class; representative
closing vectors establish reset without rejected-input substitution. Separate
vectors own rejected-input restoration and uarch-cycle overflow. Pending-yield
vectors own a manual yield that outranks halt and the input budget: an
RX_ACCEPTED opening on the budget's last cycle (also at the maximum mcycle) or
on a preset halted machine takes the input, unlike the idle opening, and an
RX_REJECTED closing on the budget's last cycle still restores the revert root.
Combined
witness mutations cover exact DA header and payload boundaries, the CMIO-step
and step-reset seams, before-root and provider-root binding, one representative
byte in each composed primitive, and replay across adjacent transition shapes.

Those vectors come from the emulator, with no second implementation of the
epoch rules between it and the adapter. `test/step/cli_proofs.lua` asks its
CLI (`cartesi-machine --log-state-transition`) for the transition at a
position of an epoch on the yield image, and holds no rule of its own: the
CLI decides which logs the position takes, and the script packs them. The
one rule the suite owns is in `test/step/StepProofs.sol`, which splits the
adapter's counter into the CLI's position (input, mcycle, ucycle).

`test/step/constructed_proofs.lua` covers machines the CLI cannot build,
since each needs a register set and the CLI has no option for that: the
terminal guests, the yields on the input budget's last cycle, the halted
machine with a pending yield, and the uarch at its last cycle without a
halt. It logs them with the emulator's Lua module. For these the script
itself says which logs a position takes (an opening is the delivery and a
step, a closing a step and the reset); the module is the oracle for what
each log holds and for the state after. Given a stored copy of the machine,
the CLI logs seven of the fifteen byte for byte (the terminal closings and
the accepted openings on the budget's last cycle). The other eight it
cannot give: at an input opening on a terminal machine it logs no delivery,
which the adapter requires; a halted machine with an accepted yield pending
it does not deliver to, and the step does; it refuses a uarch that is not
reset; and it runs an epoch whole, so the budget cannot be shrunk between a
delivery and the rejection. For those eight the vector states the rule the
adapter is held to, on the module's primitives, and the CLI is not their
oracle. At one of them, the halted machine with an accepted yield pending,
the state after differs too and not only the proof: the adapter's state is
the one a tournament enforces, and a commitment has to hold it
(computation-hash.md, "Authority and oracles").

`EmulatorConstantsFfiTest` holds every generated constant of the pinned step
library to the installed emulator, so a pair of versions that do not
describe the same machine fails by name.

A nonempty DA payload paired with the provider's zero out-of-range root is
rejected (`StateTransition.t.sol`): a position with no input carries no input
bytes, which fixes the proof's length for the leaf refund.
One composition test (`test/TournamentStateTransitionFfi.t.sol`) carries a
canonical input-opening vector through the real leaf Tournament and `CartesiStateTransition` with a standalone
`IDataProvider`. This pins the generic dispute seam without a consensus
contract and without another expected-root implementation.
It submits the same proof for the losing side first and names the refusal,
`WrongFinalState` with the state the adapter computed and the one that side
committed to: the bytes that win for one commitment are refused for the
other.
`test/TournamentStateTransitionExtremesFfi.t.sol` extends that seam to the capacity extremes: the epoch's
last counter, the opening of the last input slot with and without an input, a
position-zero divergence on the plain-step branch, a child's last position,
and a rejected-input closing, on both leaf heights and both orientations,
asserting the counter by exact calldata and the branch by the provider call.

Neither suite holds which leaf of a commitment is which machine state to
the emulator. Their commitments are built by the tests, with the
emulator's states at the leaves a dispute opens, and the counter a leaf
maps to is checked against the coordinate model of
`test/properties/AdapterComposition.t.sol`. The CLI computes computation
hashes itself, so it could be that oracle; a to-do item (todo.md,
"Contracts and assurance").

Two limits of the evidence that a wrong leaf proof is refused, each a
to-do item (todo.md, "Contracts and assurance"):

- The mutation, truncation and replay tests on emulator proofs
  (`test/StateTransitionFfi.t.sol`) and the cross-branch probe of
  `test/TournamentStateTransitionExtremesFfi.t.sol` expect a revert without
  naming it; one, the corrupted input payload, names the test provider's
  `InputMismatch`. They hold that the adapter refuses, not why: a revert
  for another reason (a panic, a harness fault) would pass. Naming the
  errors needs each case's error established first. The adapter's own three
  are declared in `ICartesiStateTransition` and a test names them through
  it (`test/StateTransition.t.sol` does), since an inherited error cannot
  be named through the contract. Most of the others are revert strings of
  the pinned step library, so pinning them ties these suites to its wording
  at every bump.
- `WrongNodesForStep` is asserted only in
  `test/characterization/HistoricalThreeLevelLeaf.t.sol`, with the state
  transition mocked, and goes if that suite is retired.

This is bounded cross-implementation evidence for the v0.23 adapter. It is not
an exhaustive enumeration of every RV64 instruction, access-log shape, proof
byte, or gas envelope; those lower-level instruction and log semantics remain
owned by solidity-step and the emulator.

## Fuzz and stateful reproducibility

The ordinary Foundry fuzz budget is pinned in `foundry.toml`. A deeper campaign
must record its run count, depth where applicable, and seed. Do not describe a
fuzz campaign as exhaustive unless its generator enumerates the entire stated
domain.

Stateful handlers must account for reverts and discarded inputs. A green
invariant with most operations rejected is weak evidence; retain counters or
companion traces that prove the intended operations executed.

## Block numbers in test code

Test code asks the cheatcode for the block number (`vm.getBlockNumber()`):
the tests, the invariant handlers, and the harness clock (`rollTo` and
`rollBy` in `test/fixtures/TournamentDriver.sol`). The compiler takes
`block.number` for constant within a call, so optimized test code may read
it at another point than the source does: above a roll, or past one. Both
were observed here (2026-12, solc 0.8.38 through the IR): a roll by
`block.number + n` directly inside a loop went to the same block every
time, and a `uint64 t0 = uint64(block.number)` taken before a roll held
the number after it. Neither fails a test by itself: the test runs another
schedule than the one written and may still pass. Foundry's lint reports
some of these reads and not others, so `just check` refuses every read of
`block.number` in code under `test/` (`just check-test-block-number`). A
`//` comment may still name it; a block comment may not.

The timestamp is the same. In a probe, `block.timestamp` was reused across
`vm.warp` both ways, as the number is across `vm.roll`. The contracts read
no timestamp, so one test reads it, to show that wall time moves nothing.
It asks `vm.getBlockTimestamp()`, and the same check refuses
`block.timestamp`.

## Coverage discipline

There is no coverage recipe. `forge coverage` needs `--ir-minimum` here, and
at solc 0.8.38 that build stops on a stack-too-deep error in the test sources
(observed 2026-12 at Foundry 1.5.1: in
`test/accounting/ProductionReserveTwoLevel.t.sol`, and again elsewhere with
that file left out of the build; at 1.10.1 the build stops on the same
first error). The recipe this repository had could only
fail, so it was removed. A build that compiles would bring one back: a later
compiler or Foundry, or a coverage mode that does not need the IR pipeline.

A coverage run, by a recipe or by hand, leaves out what instrumentation
falsifies. Instrumentation changes gas, so it cannot run the retained gas
witnesses or the exact refund-formula measurements faithfully (`*GasTest`,
`RefundFormulaTest`). FFI and state-transition tests have separate execution
requirements (`*FfiTest`, `StateTransitionTest`), and the slow stateful
executors (`TournamentLifecycle*InvariantTest`) are owned by the ordinary
dispute gate; deterministic companion traces map their principal production
paths.

Branch totals under IR-minimum mappings are directional and can disagree with
demonstrably executing tests. Use uncovered lines and functions as
investigation leads, not as a correctness score.

## Compatibility and impact checks

Within one deployment generation, the supported wire surface includes the
Tournament function, event, and error ABI plus the immutable clone-argument
encoding. An intentional wire-format break starts a new generation: deploy a
fresh Tournament implementation and factory, release them under a new tag,
and name the break in the changelog. The consensus contracts pin a release
of this repository and validator clients pin a release of the consensus
contracts, so each crosses to the new generation when its pin moves, and no
live dispute or persisted event stream crosses with them.

Storage layout and raw Match and Clock encoding are internal in the current
non-upgradeable design. There is no supported state migration or raw-storage
client. Solidity tests reach raw Match, Clock, and topology state through the
white-box probe in `test/fixtures/TournamentInspector.sol`. Its slot
constants must follow intentional layout changes; they do not turn the
current layout into a compatibility promise. Clone-argument decoding and the
independently derived closure and finish predicates remain useful oracles
rather than echoes of the observer views.

Run:

```bash
just compatibility-hashes
```

The report separates wire compatibility from implementation and deployment
impact. An ABI difference changes the supported wire surface. A storage-layout
difference means white-box probes must be reviewed. A bytecode difference
changes deployment identity and may change CREATE2-derived addresses. Inspect
every unexpected difference rather than updating a recorded value
mechanically, but do not require internal hashes to remain equal. Metadata-free
hashes also say nothing about the EIP-170 runtime-size ceiling, and no
recipe checks it: run `forge build --sizes src` on a release-facing
contract change. `Tournament` is the one to watch.

## When to add tests

Add a test when it:

- protects a production change;
- reproduces a concrete finding;
- validates a new supported geometry, proof, or fee envelope; or
- attacks an explicitly scoped open question.

Name a test for what it establishes. A `testRefuted...` test keeps a refuted
attack attempt as a negative oracle. A `testTrace...` test pins a reachable,
priced schedule, a lower-bound trace, rather than a property. A
`testRegression...` test reproduces a fixed finding. A `testSample...` test
runs a fixed set of seeds of a fuzz or stateful property and asserts that
the operations it is meant to exercise executed, so a green property is not
vacuous. A `testControl...` test is a control for a neighboring property or
trace. Most show that the property can fail, by replaying a recorded
schedule one step past the boundary it claims; some are positive controls,
showing that the same schedule survives on the other side. A behavior
change that moves the schedule needs a new recording. Review
campaigns place their tests by the ownership table above, not in a directory
of their own; the 2026-10-13 campaign's tests are listed in
reviews/2026-10-13-prt-cyber-verification/REVIEW.md and the 2026-11-10
campaign's in reviews/2026-11-10-contracts-audit/REVIEW.md (both records
write their paths under the `prt/contracts/` prefix the tests had then).

Do not add fixed lifecycle traces or fuzz volume solely to improve headline
counts. Current non-claims include a general recursive adversarial-arrival
proof, a validator client's agreement with any geometry, exhaustive
state-transition instruction and access-log coverage, a universal leaf-proof
gas ceiling, and semantic meaning for IR branch percentages.
