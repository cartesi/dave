# PRT contracts - agent guidance

This directory is the security-critical Solidity boundary for Permissionless
Refereed Tournaments. It selects the canonical computation result and enforces
the clocks, accounting, and recursive dispute rules that make participation
possible.

These instructions extend the root `AGENTS.md`. The code is the source of
truth. Treat comments, papers, dated plans, and review records as context to
verify, never as evidence that a mechanism is correct.

## Read before editing

Every production behavior change requires `docs/dispute-game.md`. Read the
specialized living documents in addition, not instead:

| Work | Required context |
| --- | --- |
| Any dispute-game behavior | [`docs/dispute-game.md`](../../docs/dispute-game.md) |
| Clocks, timeouts, allowances, geometry, or level constants | [`docs/dispute-game.md`](../../docs/dispute-game.md) and [`docs/dimensioning.md`](../../docs/dimensioning.md) |
| Delay-bound arguments or population accounting | [`docs/prt-delay-bound.md`](../../docs/prt-delay-bound.md) (derivations; claim table stays in dispute-game.md) |
| Timeout behavior or client-parity evidence | [`docs/dispute-game.md`](../../docs/dispute-game.md) and [`docs/test-harness.md`](../../docs/test-harness.md) |
| Bonds, refunds, terminal payments, or burns | [`docs/prt-refund-accounting.md`](../../docs/prt-refund-accounting.md) |
| Gas allocation changes | [`docs/runbooks/prt-refund-gas-calibration.md`](../../docs/runbooks/prt-refund-gas-calibration.md) |
| Foundry tests or fixtures | [`docs/prt-contract-testing.md`](../../docs/prt-contract-testing.md) |
| Commitment coordinates or machine spans | [`docs/computation-hash.md`](../../docs/computation-hash.md) |
| Historical findings or refactor rationale | [`docs/reviews/2026-07-21-prt-dispute-game/`](../../docs/reviews/2026-07-21-prt-dispute-game/) |

The PRT and Dave papers are background, not specifications for these contracts.

## Trust boundary and assumptions

Distinguish the property affected by a change:

- Result-selection safety assumes at least one correct commitment joins, its
  participant can act within the clock and censorship bounds, and the
  configured hashes, provider, and state transition are correct. The
  censorship budget is global and non-rechargeable across one root dispute and
  its linked descendants, not fresh per action, match, or level.
- Liveness depends on clock conservation, legal progress, cleanup, chain-time
  semantics, and the participant not being censored past its allowance.
- Resource resistance depends on population reduction, work reserves, bounded
  refunds, and callback isolation. A posted bond is not by itself a proof of a
  delay or cost bound.

Ethereum is the supported timing and fee environment. Other registered chains
remain experimental until their `block.number`, fee, and upgrade assumptions
are validated.

Instruction semantics are owned by `machine/step`. The Solidity adapters and
their composition with `Tournament` remain in this directory; changes across
that seam require the Solidity, machine, and client implementations to agree.

## Source map

- `src/tournament/Tournament.sol` composes joins, pairing, bisection, sealing,
  recursive children, proofs, timeouts, refunds, and recovery.
- `src/tournament/libs/Match.sol` owns Match existence, phase, bisection, and
  sealed-divergence encoding.
- `src/tournament/libs/Clock.sol` owns one-clock arithmetic and storage
  transitions.
- `src/tournament/libs/MatchClocks.sol` owns legal two-clock transitions,
  response discounts, phase-aware timeout classification, and deferred charges.
- `src/tournament/libs/Time.sol` owns the block-number coordinate and inclusive
  expiry arithmetic; `Clock` uses its zero instant as the paused sentinel.
- `src/tournament/libs/Gas.sol` contains reviewed action allocations.
- `src/tournament/libs/Bond.sol` derives refund caps, terminal work, and join
  bonds from those allocations and fee policy.
- `src/tournament/factories/MultiLevelTournamentFactory.sol` creates root and
  inner ERC-1167 clones.
- `src/arbitration-config/` owns the checked-in canonical parameter table and
  provider.
- `src/state-transition/` adapts leaf proof verification.
- `src/ITournament.sol` defines the external behavior and compatibility
  surface, including the caller-facing clock and timeout contract.
- Provider and factory interfaces define their external compatibility surfaces.
- `script/Deployment.s.sol` converts deployment policy into chain-specific
  parameters.

Every tournament level uses the same `Tournament` implementation. The clone's
root-based `level` distinguishes root from inner behavior, while its explicit
`kind` distinguishes leaf from non-leaf behavior. The factory derives that
kind from the configured parameter table; there are no production
Top/Middle/Bottom contracts.

## Invariants to protect

- Match existence comes from initialized mapped state, not from a hash sentinel.
  Uninitialized and deleted matches must fail before phase-specific decoding.
- Match phase is derived from the existing representation. Intentional raw
  representation changes require matching white-box probes and independent
  semantic tests.
- A sealed Match stores commitment one's final state in `leftNode` and
  commitment two's final state in `rightNode`. White-box probes must establish
  the phase before interpreting those overloaded fields.
- Active bisection has exactly one running clock. A sealed leaf has two clocks
  running from one instant. A sealed inner match has two paused clocks while its
  linked child resolves.
- Pairing never grants time, and survivor re-entry grants nothing beyond the
  win discount below. Each successful advance or final seal applies the
  response discount exactly once and cannot revive an expired clock.
- Inner sealing delegates `max(r1, r2)` as one shared pair envelope. A returned
  child winner may exceed the selected side's snapshotted remainder, but cannot
  exceed the sealed pair maximum or its post-discount live pair mass. Its
  refill over the carried remainder is at most `commitmentBudget + 2 *
  responseBudget`, which pays back the build, the join, and the propagation;
  without it, repeated delegations drain a correct commitment. Every row serves
  the same budgets, and the root allowance holds the root join's inclusion plus
  one refill per inner level (`ClockBudgets`).
- One shared timeout classification drives the capability view and both
  timeout mutations. Leaf proofs are valid only while that classification is
  `NONE`; once a timeout begins, callers must use the selected timeout verb.
- A running timeout winner carries no deferred charge because its live
  remainder already reflects elapsed time. A paused winner may carry a
  deferred charge for the expired responder's overdue interval. Never charge
  one censorship interval twice.
- Survival is decided on a winner's full cost (time run plus deferred charge).
  A win, leaf proof or timeout claim, is an honest action: the stored clock is
  charged only the cost beyond one `responseBudget` and never rises above its
  prior stored balance. Eliminating both sides earns nothing.
- A parent consumes only a child it recorded from its own sealed match.
  Permissionless orphan child creation does not establish parent legitimacy.
- Objective proof correctness does not erase a missed deadline. A leaf proof
  and timeout cleanup must never be simultaneously valid. The proof-to-timeout
  handover this partition creates is an accepted, priced limitation. Before
  changing the leaf verbs, read the argument and what would reopen it in
  [`docs/dispute-game.md`](../../docs/dispute-game.md) ("Why the handover
  stays"); it is reasoning to re-run, not a ruling.
- Each paid join contributes one height-derived match work reserve. Progress
  refunds are bounded subsidies; terminal recovery pays one bond plus a tenth
  of the residual above it and burns the rest only after successful payment.
  No tournament progress path invokes recovery; consumers must not either.
- Refund and winner callbacks are bounded, copy no return data, and cannot make
  completed progress depend on recipient acceptance. A failed terminal payment
  preserves the full state for retry.

## Change guardrails

- Treat function, event, error, and clone-argument encodings as one deployment
  generation's wire contract. An intentional break requires a fresh Tournament
  implementation, factory, dependent Dave deployment, matching bindings,
  clients, and artifacts, and a clean live-dispute boundary.
- Storage layout and raw Match and Clock encodings are implementation details
  in the current non-upgradeable design. White-box test probes must follow
  intentional changes; do not preserve slots solely for those probes.
- Use braces for every Solidity control-flow body, including a single
  statement.
- Run `just prt-contracts::compatibility-hashes` before and after production
  changes and inspect every unexpected difference. The ABI hash reports wire
  compatibility; storage and bytecode hashes report implementation and
  deployment impact, not a requirement that internal hashes remain equal.
- A Clock change needs one-clock arithmetic tests, the full MatchClocks shape
  and orientation matrix, and public Tournament composition.
- A Match change needs white-box representation tests, an independent
  sparse-tree or parity oracle, malformed-input tests, and public lifecycle
  composition.
- Behavioral tests must inject the geometry they require. Production constants
  belong only in conformance tests.
- A gas-affecting change must rerun `just test-prt-gas`. The witnesses are
  one-sided; when one fails, move the constant through the calibration
  runbook. Never calibrate under coverage.
- Geometry changes must validate the complete table and coordinate every
  commitment producer and consumer. Do not hide a production switch in a test
  fixture or deployment-only commit.
- Time-source or chain-registration changes must state the exact EVM coordinate
  and fee assumptions. An average interval is a deployment assumption, not a
  protocol guarantee.
- State-transition changes must retain cross-implementation proof vectors and
  define halt, exception, reset, and padding behavior before contracts rely on
  them.
- Production bytecode changes change deployment identity and require regenerated
  deployment artifacts and CREATE2-derived addresses before release.

## Build and test

Run from the repository root unless a focused command says otherwise:

```bash
just prt-contracts::check-fmt
just prt-contracts::test-disputes
just test-prt-gas
just prt-contracts::coverage
just rollups-contracts::test
```

State-transition tests and the leaf-proof gas witnesses require FFI, the
emulator (its `cartesi-machine` executable and its `cartesi` Lua module) and
the yield machine image (`just programs::build-programs`):

```bash
just prt-contracts::test-stf
just prt-contracts::test-stf-fuzzy
just prt-contracts::test-gas
```

Use `just prt-contracts::test-all` for the combined contract gate. Use
`just logged <file> <command...>` for long runs so a display pipeline cannot
hide the real exit code.

The gas-calibration gate for moving a constant is `just measure-prt-gas` under
the pinned release environment described by the calibration runbook. It runs
the Tournament-only matrix and the leaf-proof matrix. A leaf proof is measured
with a reference data provider whose call costs a stated allowance
(`test/fixtures/ReferenceProvider.sol`); the provider a deployment uses is
held to that allowance by the project that owns it.

The ordinary fuzz count is pinned in `foundry.toml`. Record seeds and overrides
for deeper campaigns. Coverage excludes suites whose semantics or measured gas
would be changed by instrumentation; its optimized-IR branch map is
investigative, not a correctness claim.

## Explicit non-claims

Do not claim more than the maintained evidence establishes:

- the two-level delay bound (docs/prt-delay-bound.md) holds only under
  prompt cleanup and available transaction capacity, and there is no general
  recursive adversarial-arrival liveness proof;
- the exact `floor(K / 2)` running-clock invariant is single-level; sealed
  inner matches pause both parent clocks and delegate their obligation;
- a well-formed table does not prove that clients build the same commitments;
- non-Ethereum time and fee conformance is not established;
- the leaf-proof refund is not a universal proof-class gas ceiling; and
- archived review findings and test counts describe their recorded revision,
  not every future change.
