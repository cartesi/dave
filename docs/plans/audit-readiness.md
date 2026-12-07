# External contracts audit: readiness

Status: open, written 2026-10-02 as a brief for a follow-up; linked from
[`docs/todo.md`](../todo.md). No audit firm, date, scope or target commit is
recorded anywhere yet. When the audit is scheduled, the decisions below move
into todo.md and the living docs, and this file is deleted. Line numbers are
at the commit that added this file; re-check them.

## Candidate scope

- `src/`: `Tournament` and its libraries,
  `MultiLevelTournamentFactory`, `CanonicalTournamentParametersProvider`,
  `ClockBudgets`, `ArbitrationConstants`, and `CartesiStateTransition`.
- The deployment scripts: `script/Deployment.s.sol` and
  `BaseDeploymentScript.sol`, with `deploy.sh`, `deploy-mainnets.sh`,
  `deploy-testnets.sh` and `deploy-experimental.sh`.
- solidity-step (the generated Solidity uarch, v0.17, a Soldeer dependency):
  in scope, or trusted as upstream with `CartesiStateTransition` as the seam
  (an open question).
- `DaveConsensus` and `DaveAppFactory`, the consumer that instantiates
  these tournaments: they live in rollups-contracts, and whether one audit
  covers both repositories is an open question below.

Out of scope: everything under `test/`, including the test-only
`TableTournamentParametersProvider` and `TournamentParameterTableValidator`;
`script/DevnetGeometryDeployment.s.sol` (a devnet-only script
behind a `NotADevnet` guard);
and the off-chain clients.

## Trust boundaries to hand the auditor

- The dispute adversary is permissionless and fully malicious
  (dimensioning.md, "The trust boundary").
- The application developer is trusted to keep input-reachable behavior
  disputable, and authors the template machine (dimensioning.md; the
  per-input compute contract).
- The deployer's parameter table is trusted: production validates nothing
  on chain beyond code presence and a nonzero allowance and block time
  (below), and a provider's table must be validated before use and stay
  stable for its factory's lifetime (dispute-game.md:608-610).
- The base layer may censor the honest party for at most `C` in total per
  root dispute; chain support is stated in AGENTS.md, "Trust boundary and
  assumptions".
- solidity-step and the emulator agree on the uarch transition;
  `CM_MARCHID` names the release they agree on (computation-hash.md).
- The data provider answers each input's Merkle root correctly. For
  Cartesi Rollups that is `DaveConsensus` over the `InputBox`, and the
  statement of it is the consensus contracts'.
- What happens to a result the tournament cannot settle or got wrong is the
  consumer's: for Cartesi Rollups, the staging period and the guardian's
  foreclosure, stated with `DaveConsensus`.

## Explicit non-claims to hand the auditor

From AGENTS.md ("Explicit non-claims") and dispute-game.md:

- No general recursive liveness proof: neither termination nor a delay
  bound. Honest survival under `C`, and a correct winner if the root
  finishes, have a balance argument and a two-level search as evidence
  (dimensioning.md, "Honest survival under the budgets";
  reviews/2026-10-13-prt-cyber-verification), not a theorem.
- The accepted CF-01 leaf handover limitation (dispute-game.md, "Resolution
  and winner re-entry"): the proof and its fallback claim share one `G`,
  which the campaign found to be the budget argument's binding margin.
- A well-formed table does not prove that clients build the same
  commitments.
- Non-Ethereum time and fee conformance is not established.
- The leaf-proof refund is not a universal proof-class gas ceiling.
- Nothing bounds the delay a backlog past the input span adds to later
  inputs; the aggregate-throughput assumption remains separate
  (dimensioning.md).

## Pre-audit items

Each is a script, test, CI or docs change except where noted; all can land
before the freeze.

1. R19, the honest-survival model: landed as
   `test/properties/HonestSurvivalInvariant.t.sol` with its argument
   in dimensioning.md. The campaign's one finding (F-01, the one-level
   in-flight reserve) was a bytecode change to `ClockBudgets`, made before
   the freeze. The second contracts audit extended the search to one to
   four levels (`MultiLevelHonestSurvival.t.sol`, `DefendedWalk.t.sol`);
   the argument still awaits a reviewer other than its author (todo.md).
2. Contract code shaped for tests. `_getClockModel(Seconds commitmentBudget)`
   in `script/Deployment.s.sol:232` takes a parameter only the
   devnet script varies (`script/DevnetGeometryDeployment.s.sol:63`);
   production passes `ArbitrationConstants.COMMITMENT_BUDGET` (:214-216).
   Declare that script out of scope. The parameter stays: the devnet's
   three-level test table runs with its own commitment budget.
3. Geometry validation is test-only. `MultiLevelTournamentFactory`'s
   constructor checks only that its dependencies have code
   (`src/tournament/factories/MultiLevelTournamentFactory.sol:36-46`); the
   canonical provider rejects only a zero root allowance or block time. The
   whole-table validator lives in `test/fixtures/`. Its canonical test,
   `testCurrentCanonicalTableIsValid`
   (`test/config/TournamentParameterTableValidator.t.sol`), validates the
   canonical provider's own rows at Ethereum's 12 s blocks, with one week of
   censorship and with none, where the root allowance must hold exactly the
   pending delegations, so its refill check runs with the real `T`;
   `testCanonicalProviderRowsAndTiling` compares the provider with
   `ClockBudgets` itself. State the table as trusted configuration. A root
   allowance short by one refill is a fixed loss of `T + 2G` (tolerance
   falls from `C` to `C - (T + 2G)`), decisive only near `C = 0`; a root
   allowance short by the in-flight inclusion is a fixed loss of `G`, which
   at one level was the whole margin (F-01); an accumulating drain needs
   per-row or understated budgets.
4. The deployment path, and a runbook it lacks. `script/deploy.sh` runs the
   one Forge script; every address is CREATE2 with a zero salt over the full
   initcode (`_create2` in `script/BaseDeploymentScript.sol`); a consumer's
   deployment finds the factory by name in the deployment records; release
   CI only simulates deployment and publishes the addresses as release
   assets, one for Ethereum and Sepolia and one for the experimental chains
   (the `release-contracts` job of `.github/workflows/build.yml`). `docs/runbooks/` holds only the
   gas runbook. Write a deployment runbook: chains, parameters, broadcast,
   address verification against the release asset, post-deploy checks (a
   node started against the deployment checks geometry, `CM_MARCHID`, and
   that `UARCH_PRISTINE_STATE_HASH` equals its emulator's pristine uarch hash
   and its template's uarch state hash). Two lines the campaign added
   (reviews/2026-10-13, L-08 and L-15): addresses are not chain-bound, so
   any registered chain's provider and factory, the devnet's `C = 0` set
   included, can be replayed at its published address on another chain, and
   only the per-chain release asset authenticates a factory, so verify the
   provider's budgets against the chain's registration, not only the
   address; and the deployments import fails closed on a planted duplicate
   name but silently imports stale extra names, so deploy from a clean
   checkout.
5. `CM_MARCHID`. `CartesiStateTransition` imports it from solidity-step
   (v0.17), as it does `UARCH_PRISTINE_STATE_HASH`, and
   `EmulatorConstantsFfiTest` holds both, with the rest of step's generated
   constants, to the installed emulator's. The sling node refuses a
   deployment whose values differ from its library's. One case would still start silently (a
   lead): a step change that keeps both values while changing other
   semantics, as between two release candidates of one emulator version.
6. The leaf-proof gas witnesses in CI: done. `Gas.WIN_LEAF_MATCH =
   5,536,000` (`src/tournament/libs/Gas.sol`), the largest
   allocation, is witnessed only by the FFI tests in
   `test/gas/LeafProofGasFfi.t.sol` (the maximum input
   measured 5,034,630 with the provider allowance), which
   `just test-disputes` excludes. The calldata refund calibration
   (cartesi/dave#287) and the events calibration (cartesi/dave#297) accepted
   them by manual runs; CI now runs them with the rest of `just check`, so a
   change that pushes a leaf proof past its allocation fails CI.
7. The pinned compiler against its bug list. The pin is solc 0.8.38, moved
   from 0.8.30 with the second contracts audit (N-02): 0.8.30 was inside
   the range of a Yul optimizer bug (stale knowledge-base bookkeeping,
   announced 2026-10-22, fixed in 0.8.38) that applies to any optimized
   via-IR code and cannot be excluded by reading the source. The list named
   no bug for 0.8.38 on 2026-11-10. Re-run the check at the freeze: fetch
   `docs/bugs_by_version.json` from ethereum/solidity and, for each entry
   that names the pinned version, either show its conditions are absent
   from the compiled-in sources (ours, solidity-step's and OpenZeppelin's) or
   pin a fixed compiler.

The refill review's release-evidence item ("Remaining assurance work", 3) is
covered elsewhere: the gas calibration by the events calibration
(reviews/2026-10-11-prt-events-gas-calibration), which supersedes the
calldata refund calibration
(reviews/2026-10-02-prt-calldata-refund-calibration), active real-machine
tall-leaf differentials by the leaf builder's active-big-cycle differential
(cartesi/dave#287), dense height-38 performance by the node's measurements
and the leaf rate in measurements/constants.md, with the validator-grade
hardware confirmation in todo.md. The end-to-end evidence is the node's and
lives with it.

## Freeze and audit identity

Every address is CREATE2 over initcode that includes Forge's metadata hash,
so any byte change in a deployed contract's sources, a comment included,
moves its address and every address built from it (build-system.md,
"Deployment generations"). The audited commit must therefore be identifiable
against the released one:

- `just compatibility-hashes` fingerprints only `Tournament` and
  `MultiLevelTournamentFactory`: wire
  ABI, storage layout, and creation and runtime bytecode with and without
  metadata. Extend it to `CanonicalTournamentParametersProvider` (the
  canonical switch changed it) and `CartesiStateTransition` (the v0.22 and
  v0.23 step bumps changed it, and upstream PR #390 will).
- Record its output and a clean `just measure-gas` at the audit commit
  and again at the release commit. Equal metadata-free fingerprints show
  that a later change was source-only.
- After the freeze, `src/` takes only audit fixes, each through the
  contract-change gate and recalibrated if it moves gas. Keep comment-only
  edits out; if one is unavoidable, show the metadata-free fingerprints are
  equal.

Terms: a wire break (the Tournament ABI or the clone arguments) starts a new
generation; any other bytecode change makes a new deployment bundle with new
addresses (build-system.md).

## Ordering

1. cartesi/dave#287, merged: the node debts and R10, and the docs. Its
   calldata refund change set the allocations, and their calibration was
   accepted under release Forge; the contracts' later code changes, the
   child-return clamp on the `winInnerTournament` path and the narrowing of
   the calldata meter to the leaf proof, stayed within them. The event
   extension (cartesi/dave#297) moved every allocation to its measured
   maximum; the gas witnesses pass. The deployment script registers the
   Arbitrum entries at the parent chain's 12 s, so their addresses now
   equal Ethereum's and Sepolia's.
2. The canonical two-level switch: done, `[38, 0]` / `[54, 38]` at
   `T = 120`, ahead of the release candidate, which is therefore two-level.
   It changed only the provider: the `Tournament` and factory fingerprints
   held, the provider's initcode and the addresses built from it moved, and
   it moved no gas; the reserve checkpoint pins its bonds.
3. A release candidate for the staging pipeline and testnet: done,
   v3.0.0-alpha.6, which also moves to Cartesi Machine v0.22. It is a new
   generation: #287's child-return refill changed the
   `TournamentParameters` row and the clone arguments, so this node cannot
   start against earlier contracts, and #287's node fixes (the
   terminal-application hold, seam 2, input-index continuity) reach
   integrators only with it. The candidate is their main path, not an extra.
4. R19: landed with the campaign (item 1), awaiting its reviewer.
5. The canonical table confirmed on validator-grade hardware (todo.md),
   before the freeze: a replacement table moves the provider's bytecode and
   CREATE2 addresses, which the freeze forbids.
6. The remaining pre-audit items.
7. Freeze: record the identity above, and tag a pre-release so integrators
   can bump against the frozen ABI while the audit runs.
8. The audit, on that exact commit.
9. Audit fixes only, as above.
10. Tag the audited release, naming the generation, addresses, geometry and
    bonds in the release notes.

The tournament events gained the fields consumers asked for (match
schedules, sealed divergences, descriptors, bonds and `StandingChanged`) in
cartesi/dave#287's generation (cartesi/dave#297). A later field addition is
a wire break: it lands before the freeze or waits for the next generation
(upstream PR #390 already forces one).

## Open questions

- Scope: this repository only, or also `DaveConsensus` and `DaveAppFactory`
  in rollups-contracts; the deployment scripts; and solidity-step with
  `CartesiStateTransition`.
- The firm and the date.
- Whether R19 gates the audit's start or is handed to the auditors with the
  scope.
- Whether the deployer's table is formally inside the trust boundary.
