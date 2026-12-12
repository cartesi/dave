# Dave - agent context

Dave is Cartesi's permissionless, interactive fraud-proof system. This
repository holds its implemented dispute game: the Solidity contracts of
Permissionless Refereed Tournaments (PRT), their Foundry tests, the deployment
scripts, and the documents that state what the contracts define and what they
assume of the parties around them.

The contracts are a security-critical trust boundary. They select the
canonical computation result and enforce the clocks, accounting, and recursive
dispute rules that make participation possible. A result-selection defect can
become a consensus failure; a clock or accounting defect can break liveness or
resource bounds. Treat every change under `src/` as security-sensitive.

> The code is the source of truth. The papers, the comments, and these docs
> have drifted before and will drift again. Where they disagree, trust the
> code, and prefer verifying a claim over relying on any document's specifics.
> Dated plans and review records are context to verify, never evidence that a
> mechanism is correct.

This is the repository's only `AGENTS.md`. `CLAUDE.md` is a compatibility shim
that imports it; do not maintain a second set of instructions there.

## Repository map

```
src/                 The dispute contracts.
test/                Foundry suites. test/step/ holds the Lua wrappers that
                     ask the emulator for proofs; test/programs/ builds the
                     yield machine image those proofs come from.
script/              Deployment scripts and per-chain wrappers, the doctor,
                     the gas measurement, and the build tooling with its
                     tests. script/measure_constants/ is the emulator-level
                     benchmark for exploring tournament geometry; it is not
                     part of setup or check.
docs/                The knowledge base. Start at docs/README.md.
docs/papers/         The original PRT and Dave papers: background, not the
                     contract specification. Dave's successor tournament
                     algorithm is not implemented here; the current clock
                     design adopts its base-layer censorship model.
```

## Consumers

Nothing in this repository creates a tournament for an application or plays
one. The consensus contracts that do the first (`DaveConsensus`) live in
rollups-contracts, which pins a release of this repository. The validator
clients that do the second (the sling node, in the sequencer repository) pin
a rollups-contracts release and reach this repository's release through it.

- Their move to the next release is where their agreement is tested: they run
  their own suites against it. This repository cannot check them. Do not claim
  a consumer's agreement from this repository's tests.
- What this repository owes them is a `CHANGELOG.md` that says what moved: a
  state-transition rule, the commitment geometry, a proof format, an
  interface, an event, a bond, a deployed address.
- A change that needs them to change with it lands here first, and reaches
  them through a revision pin while it is a draft and a pre-release tag once
  it has merged. `docs/build-system.md` ("A change that crosses the pin")
  gives the order and what it costs.
- Three files of `test/fixtures/` are owed to them as an interface is,
  because the consensus contracts' tests import them (as of 2026-12):
  `ReferenceProvider.sol` for `LeafProofEnvelope`, whose input size the
  security statement cites (`docs/dispute-game.md`) and whose gas allowance
  the calibration runbook holds a data provider to,
  `TableTournamentParametersProvider.sol`, and `TournamentInspector.sol`. A
  change to one is a changelog entry, and whatever a release ships keeps
  `test/fixtures/`.
- The deployment scripts are owed the same way, because consumers run them
  from the installed copy (as of 2026-12: the consensus contracts' Makefile,
  to compute a live network's factory address and to deploy both devnets,
  and the SDK image of prototyp3-dev/cartesapp): the script names
  `DeploymentScript` and `DevnetGeometryDeploymentScript`, the latter's
  entry point `runThreeLevel()`, and the files they write,
  `deployments/<chain-id>/<Contract>.txt` with the deprecated `.json` beside
  it. A rename of any of these is a changelog entry.
- The documents here state what the contracts define and what they assume of
  a correct participant and of the application. How a client meets those
  assumptions is the client's document. A document here does not depend on a
  consumer's document.

## Read before editing

Every production behavior change requires `docs/dispute-game.md`. Read the
specialized living documents in addition, not instead:

| Work | Required context |
| --- | --- |
| Any dispute-game behavior, timeouts included | [`docs/dispute-game.md`](docs/dispute-game.md) |
| Clocks, allowances, geometry, or level constants | [`docs/dispute-game.md`](docs/dispute-game.md) and [`docs/dimensioning.md`](docs/dimensioning.md) |
| Delay-bound arguments or population accounting | [`docs/prt-delay-bound.md`](docs/prt-delay-bound.md) (derivations; the claim table stays in dispute-game.md) |
| Bonds, refunds, terminal payments, or burns | [`docs/prt-refund-accounting.md`](docs/prt-refund-accounting.md) |
| Gas allocation changes | [`docs/runbooks/prt-refund-gas-calibration.md`](docs/runbooks/prt-refund-gas-calibration.md) |
| Foundry tests or fixtures | [`docs/prt-contract-testing.md`](docs/prt-contract-testing.md) |
| Commitment coordinates or machine spans | [`docs/computation-hash.md`](docs/computation-hash.md) |
| Setup, dependencies, CI, emulator or step versions | [`docs/build-system.md`](docs/build-system.md) |
| A release, or a broadcast on a live network | [`docs/runbooks/release.md`](docs/runbooks/release.md) |
| Historical findings or refactor rationale | [`docs/reviews/`](docs/reviews/README.md) (frozen internal records, not specifications or third-party assurance) |

`docs/glossary.md` holds the vocabulary, and `docs/todo.md` is the one live
to-do list; each item points at the document that owns its reasoning.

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

Ethereum, as Mainnet and Sepolia, is the supported timing and fee
environment. The six other registered public chains remain experimental until
their `block.number`, fee, and upgrade assumptions are validated.

Instruction semantics are owned by solidity-step, a pinned dependency. The
adapter (`src/state-transition/`) and its composition with `Tournament` are
here, and the emulator is the oracle for that seam: the suites replay the
proofs it logs through the adapter, and `EmulatorConstantsFfiTest` holds the
step's generated constants to the installed emulator. The exception is where
the emulator's CLI cannot be asked, an input's first position on a machine
that has already ended among them: there `test/step/constructed_proofs.lua`
says which logs the position takes, the emulator's module is the oracle only
for what each log holds, and the tests hold the adapter to its own rule
(`docs/prt-contract-testing.md`, "State-transition boundary"). A step or
emulator bump moves several pins together; `docs/build-system.md` lists them.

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
  `ICartesiStateTransition` declares what a client reads of the adapter: the
  two getters that identify the machine it verifies, and its errors.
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
  the same budgets, and the root allowance holds the censorship budget, two
  response budgets (the root join and the in-flight reserve), and one refill
  per inner level (`ClockBudgets.maxAllowance`).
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
  [`docs/dispute-game.md`](docs/dispute-game.md) ("Why the handover stays");
  it is reasoning to re-run, not a ruling.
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
  implementation and factory, regenerated deployment artifacts, a changelog
  entry a consumer can act on, and a clean live-dispute boundary. Consensus
  deployments, bindings, and clients follow when they move their pin.
- Storage layout and raw Match and Clock encodings are implementation details
  in the current non-upgradeable design. White-box test probes must follow
  intentional changes; do not preserve slots solely for those probes.
- Use braces for every Solidity control-flow body, including a single
  statement.
- Run `just compatibility-hashes` before and after production changes and
  inspect every unexpected difference. The ABI hash reports wire
  compatibility; storage and bytecode hashes report implementation and
  deployment impact, not a requirement that internal hashes remain equal.
- A Clock change needs one-clock arithmetic tests, the full MatchClocks shape
  and orientation matrix, and public Tournament composition.
- A Match change needs white-box representation tests, an independent
  sparse-tree or parity oracle, malformed-input tests, and public lifecycle
  composition.
- Behavioral tests must inject the geometry they require. Production constants
  belong only in conformance tests.
- A gas-affecting change must rerun `just test-gas`. The witnesses are
  one-sided; when one fails, move the constant through the calibration
  runbook. Never calibrate under coverage.
- Geometry changes must validate the complete table. Every commitment producer
  is a consumer behind a pin, so a production switch is a release with its
  changelog entry; do not hide one in a test fixture or a deployment-only
  commit.
- Time-source or chain-registration changes must state the exact EVM coordinate
  and fee assumptions. An average interval is a deployment assumption, not a
  protocol guarantee.
- State-transition changes must keep the emulator as the oracle for the
  adapter and define halt, exception, reset, and padding behavior before
  contracts rely on them. Where the tests pin the adapter's own rule because
  the CLI logs otherwise, a disagreement is a question for the emulator's
  maintainers (`docs/todo.md`, "Upstream"), not a reason to change the
  adapter to match the CLI: what the adapter accepts is the proof format a
  client has to produce.
- Production bytecode changes change deployment identity and require regenerated
  deployment artifacts and CREATE2-derived addresses before release.

The `contract-change-gate` skill is the mechanical checklist around these.

## Build and test

Requires git, just, Foundry, jq, curl, sha256sum, Lua 5.4 with luacheck, and
an installed Cartesi Machine emulator (the `cartesi-machine` and
`cartesi-machine-stored-hash` executables and its `cartesi` Lua module). See `README.md` and `docs/build-system.md`.

```bash
just doctor           # diagnose readiness; a missing piece prints its fix
just setup            # dependencies and the yield image
just check            # THE pre-commit gate, and what CI runs
just test-disputes    # every suite that needs no emulator
just test-stf         # replay emulator proofs through the adapter
just test-stf-fuzzy   # the fuzz cases of the same suites
just test-gas         # refund-gas witnesses against the allocations
just compatibility-hashes
```

When a build or test fails mysteriously, run `just doctor` before debugging.

`test-stf`, `test-stf-fuzzy`, and `test-gas` need FFI, the emulator, and the
yield machine image (`just programs::build-yield`, part of `just setup`).
`just test-all` runs the four suites; `just check` adds formatting, the
license header check, the check on how test code reads the block number,
the Lua lint, and the build-tooling tests.

For long commands, prefer `just logged <file> <cmd...>`: it writes the full
output to the file and reports the TRUE exit code. Piping through
`tail`/`grep`/`head` reports the last pipe stage's status and has laundered
real failures into green output more than once.

The gas-calibration gate for moving a constant is `just measure-gas` under the
pinned release environment described by the calibration runbook. It runs the
Tournament-only matrix and the leaf-proof matrix. A leaf proof is measured
with a reference data provider whose call costs a stated allowance
(`test/fixtures/ReferenceProvider.sol`); the provider a deployment uses is
held to that allowance by the project that owns it.

The ordinary fuzz count is pinned in `foundry.toml`. Record seeds and overrides
for deeper campaigns. There is no coverage recipe: the build `forge coverage`
needs does not compile here (`docs/prt-contract-testing.md`, "Coverage
discipline").

## Explicit non-claims

Do not claim more than the maintained evidence establishes:

- the two-level delay bound (`docs/prt-delay-bound.md`) holds only under
  prompt cleanup and available transaction capacity, and there is no general
  recursive adversarial-arrival liveness proof;
- the exact `floor(K / 2)` running-clock invariant is single-level; sealed
  inner matches pause both parent clocks and delegate their obligation;
- a well-formed table does not prove that clients build the same commitments;
- non-Ethereum time and fee conformance is not established;
- the leaf-proof refund is not a universal proof-class gas ceiling; and
- archived review findings and test counts describe their recorded revision,
  not every future change.

## Conventions

Comments and prose:

- Do not use unicode inside comment phrases and prose. Plain ASCII.
- Keep comments concise. Avoid redundant and excessive inline commentary.
- Comment the non-obvious, not the self-evident. Do not restate what the code
  already expresses. Explain the why, edge cases, invariants, and subtle
  behaviors that cannot be inferred from reading the code alone.

These apply to documentation files as well. When writing docs, prefer stating
invariants and reasons (stable) over restating code structure (volatile), and
mark uncertain claims as leads to verify rather than facts.

Code:

- Solidity is formatted with `forge fmt` (`just check-fmt`); when it disagrees
  with CI, align the local Foundry with the pinned release rather than
  hand-formatting.
- The Lua wrappers are linted with luacheck (`just lint-lua`).
- Match the surrounding code's style and idiom; this is a multi-author
  codebase with history.

## Change discipline

- Inspect the current branch, merge base, worktree status, and relevant history
  before assuming a release line or campaign state. Do not encode volatile
  branch status in this file.
- Keep security-sensitive changes small and reviewable. Separate contract,
  deployment, and generated-artifact changes when they have different
  compatibility or validation boundaries.
- Changes to commitment geometry, proof formats, state-transition semantics, or
  deployed interfaces reach consumers through their pin on a release. Say what
  moved in `CHANGELOG.md`; see "Consumers".
- Treat dated plans and reviews as provenance. Confirm their conclusions
  against current code and living documentation before acting on them.
- Do not write this repository's commit hashes in tracked files; only the
  frozen records under `docs/reviews/` keep the ones they were written with.
  The repository merges by rebase, which rewrites every hash, so one written
  on a branch names nothing on main. Name the change and cite its pull
  request; a record that needs an exact state gives the tree hash
  (`git rev-parse <commit>^{tree}`).
