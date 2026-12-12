# To-do

The one live list of agreed work. An item is one or two lines: the work, a
clause of why, and the living doc that owns its reasoning. A done item is
deleted; the commit that lands it updates the owner doc. Dated review records
carry no backlog (reviews/README.md).

## Before the audited release

- Confirm `[38, 0]` / `[54, 38]` at `T = 120` on validator-grade hardware
  (measured on one M5 Max laptop, v0.21.0; re-measure on v0.23, whose uarch
  changed), and re-measure the heaviest instruction's usteps while there;
  the per-input compute contract and the worst-case leaf proof plus fallback
  latency (CF-01, one shared `G` for both landings) follow from it. The
  Cartesi Machine's maintainers calculated the table; the node's measurement
  tool, whose run is the record, and `script/measure_constants/` are two
  checks of it.
  (measurements/constants.md, dimensioning.md)
- Re-derive the reference price on the sling node's Linux figures, which are
  not measured yet. On v0.23 its whole time per input is under the 36 ms
  threshold on macOS, so inputs alone no longer outrun the root join there,
  and the price follows from the next wall: the drain (up to 2^24 inputs'
  time, up to 4.4 days of a week at those figures) combined with other
  delays, or the snapshot disk. What it can move here is `C`, and with it
  the root allowance. The handover is weighed against this price too
  (dispute-game.md, "Why the handover stays"): a price that rises to the
  handover's leaves the handover the cheapest loss. A lead: at 10 gwei the
  top of the stated range, 1,300 ETH, already passes the handover's floor
  of 1,100 ETH, though not the 3,400 ETH of three bonds an occurrence. A
  lead against it: the floor prices every occurrence at one leaf bond,
  which is the first occurrence of a leaf tournament, and a fresh leaf
  tournament also costs the root bond of the match above it, which would
  put the floor near 1,900 ETH.
  (dimensioning.md, "One delay ledger, one reference price")

## Upstream (Cartesi Machine, arm's length: nothing waits on it)

- Ask whether the CLI should log an input's delivery at the input's first
  position on a machine that has already ended (halt, exception, unexpected
  yield, mcycle overflow), as the adapter requires (observed on v0.23.0: it
  logs the step alone; the states agree, the proof bytes do not, and the
  adapter refuses the CLI's). The suites construct those five proofs for
  now. (prt-contract-testing.md, "State-transition boundary")
- Ask for a CLI that delivers to a halted template with an input yield
  pending, as the step does (observed on v0.23.0: the CLI does not deliver,
  and the state after differs), so that the CLI can be the oracle for that
  proof, which the suites construct for now. Until then a commitment
  follows the step at that leaf, not the CLI (computation-hash.md,
  "Authority and oracles").
  (prt-contract-testing.md, "State-transition boundary")
- Track the emulator's pull request 390 (cartesi/machine-emulator: a new
  pristine uarch hash and proof format) as its own coordinated generation.
  (build-system.md, "Emulator and step versions")

## Contracts and assurance

- Review the honest-survival argument (dimensioning.md, "Honest survival
  under the budgets") by someone other than its author, and decide whether
  the searches gate the external audit or are handed over as evidence. The
  second contracts audit re-derived the balance blind and extended the
  search to four levels; that is a second automated reading, not this
  review.
- Re-check the pinned solc (0.8.38) against its bug list at the audit
  freeze; none was listed for it on 2026-11-10. (plans/audit-readiness.md)
- Prepare the external contracts audit: scope, trust boundaries, non-claims,
  the plan's pre-audit items, freeze and audit identity.
  ([plans/audit-readiness.md](plans/audit-readiness.md))
- Finish the deployment runbook. `runbooks/release.md` has the order of a
  release and of its broadcast, and its one check of the chain is that each
  address has code. Still owed: the chains and their parameters, and
  post-deploy checks that compare what is deployed with the release. A
  consumer is expected to bind to the code at the addresses its own build
  computes and not to deploy PRT, so the comparison `script/deploy.sh` makes
  before a broadcast and those checks are the only link from the bytes on a
  chain to a release. (build-system.md, "Deployment generations";
  plans/audit-readiness.md, pre-audit item 2)
- If a table with three or more levels leaves test-only use, retain an
  inner-elimination witness in a middle tournament.
  (runbooks/prt-refund-gas-calibration.md, section 3)
- Hold which leaf of a commitment is which machine state to the emulator.
  The counter a leaf maps to is checked against the coordinate model of
  `test/properties/AdapterComposition.t.sol`, and the commitments of the
  suites on emulator proofs are built by the tests: the leaves a dispute
  opens hold the emulator's states and the rest is filler. The emulator's
  CLI computes a computation hash itself (`--mcycle-computation-hash`,
  `--uarch-cycle-computation-hash`): build a leaf tournament's commitment
  from it, seal it against one that differs at a single leaf, and win with
  the CLI's proof for that position. What is missing is independence, not
  sensitivity: a counter moved by one already fails the model. To find out
  first: whether the CLI gives the leaves and siblings a seal needs, or the
  root alone. (prt-contract-testing.md, "State-transition boundary")
- Name the error in the mutation, truncation and replay tests on emulator
  proofs, which expect any revert. The adapter's own errors can be named
  through `ICartesiStateTransition`; for the others it takes a decision
  first, since most are revert strings of the pinned step library.
  (same section)
- Assert `WrongNodesForStep` in a current suite, on an injected geometry:
  one test. Only the historical three-level characterization holds it
  today, with the state transition mocked. (same section)
- State in one place what the creator of a root tournament must guarantee.
  Today it is spread over dispute-game.md and the interfaces: a provider
  that is binding, answers zero past the end and admits no input over the
  envelope's size; a result taken only from a root winner; no bond recovery
  on the consuming path. Two requirements are written nowhere here, a lead
  to confirm while writing: that the initial hash is the agreed machine
  state before the epoch, and that the provider's answers do not change
  during a tournament's life. The consumer's documents left with the
  consumer, and they state its side, not this requirement.
  (dispute-game.md, "Security statement and assumptions")

## Build tooling

- Weigh the dependency digest in `script/measure-prt-gas.sh`, and
  `script/soldeer-prune.sh`, which exists to keep that digest stable,
  against what `soldeer.lock` already holds. `forge soldeer install`
  restores an edited dependency to the locked bytes (observed 2026-12 at
  Foundry 1.5.1 and 1.10.1, on a registry dependency and on the git one),
  and the measurement already refuses a dirty tree and records the lock's
  hash, so a measurement that installs first may need neither. What the
  digest catches today is a dependency edited by hand after the last
  install, and it is one more value to recompute when a dependency moves.
  (runbooks/prt-refund-gas-calibration.md, section 1)
- Give each of the ten lint warnings a whole-project build prints at
  Foundry 1.10.1 its reason on the line (`forge-lint: disable-next-line`),
  with the next change that moves PRT's addresses anyway: a comment under
  `src/` moves them. A reason on the line keeps the lint watching new
  code, where excluding the lint in `foundry.toml` would not. All ten are
  in `src/`, read in 2026-12, none a defect: five reentrancy warnings in
  `Tournament.sol` (the burn of `tryRecoveringBond`, the three events
  emitted after a payment or after a child's creation, and the lock's own
  release after `instantiateInner`), the casts of `Time.currentTime` and
  `Commitment.getRoot`, and the three locals `_emitStandingChanged` leaves
  at zero. The five rest on every state-changing function taking the
  clone's lock (dispute-game.md, "Permissionless cleanup and access";
  `_gatedCalls` in `test/accounting/RefundCallbacks.t.sol` lists those
  functions by hand), and the zeros are the event's documented values
  (`ITournament.sol`, `StandingChanged`). Why neither cast can truncate is
  written nowhere yet: write it there.
- Clear the eleven compiler warnings a build prints, all in test files:
  `at` as an identifier in three places, a keyword in a later compiler
  (`HonestSurvivalInvariant.t.sol`, `StaggeredReleaseWork.t.sol`); seven
  helpers whose mutability can be restricted; and the `selfdestruct` that
  `TerminalRecovery.t.sol` forces a payment with, which stays. Eight of
  them show only since forge-std moved to 1.17.0: the old one's own
  warnings reached the compiler's limit of 256, past which it prints none.
- Test isolation is off in `foundry.toml`, against Foundry's default.
  Turning it on means the leaf witnesses stop adding the intrinsic cost to
  their transaction estimate, and the complete-call line of the gas report
  changes meaning. (runbooks/prt-refund-gas-calibration.md, section 1)

## Decisions

- The tournament events carry the match schedules, sealed divergences,
  descriptors, bonds and `StandingChanged` that consumers asked for, in
  cartesi/dave#287's generation (cartesi/dave#297). A later field is a wire
  break: it lands before the audit freeze or waits for the next generation.
  (build-system.md, "Deployment generations")
- The safety-gate branch (`feature/safety-gate`) stays tabled. PRT puts no
  delay between a root's result and its use; a consumer that wants one
  provides it, and the consensus contracts state theirs (rollups-contracts,
  `docs/dave-consensus.md`, "What settlement rests on"). The branch is kept
  for its `ITask` genericity.
- Open: the external audit's scope, firm and date, and whether the
  honest-survival review gates it (plans/audit-readiness.md).
