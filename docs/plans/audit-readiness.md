# External contracts audit: readiness

Status: open; linked from [`docs/todo.md`](../todo.md). No audit firm, date,
scope or target commit is recorded anywhere yet. When the audit is
scheduled, the decisions below move into todo.md and the living docs, and
this file is deleted.

## Candidate scope

- `src/`: `Tournament` and its libraries,
  `MultiLevelTournamentFactory`, `CanonicalTournamentParametersProvider`,
  `ClockBudgets`, `ArbitrationConstants`, and `CartesiStateTransition`.
- The deployment scripts: `script/Deployment.s.sol` and
  `BaseDeploymentScript.sol`, with `deploy.sh`, `deploy-mainnets.sh`,
  `deploy-testnets.sh` and `deploy-experimental.sh`.
- `LeafProofEnvelope` in `test/fixtures/ReferenceProvider.sol`, though it
  sits under `test/`: its two constants are the input size the security
  statement assumes (dispute-game.md, "Security statement and assumptions")
  and the provider gas `Gas.WIN_LEAF_MATCH` is stated against. No contract
  under `src/` imports it; the refund constant and that assumption are only
  as good as the two numbers.
- solidity-step (the generated Solidity uarch, v0.17, a Soldeer
  dependency), and the consumer that instantiates these tournaments
  (`DaveConsensus` and `DaveAppFactory`, in rollups-contracts): open, see
  "Open questions".

Out of scope: everything else under `test/`, including the test-only
`TableTournamentParametersProvider` and `TournamentParameterTableValidator`;
and `script/DevnetGeometryDeployment.s.sol`, a devnet-only script behind a
`NotADevnet` guard.

## Trust boundaries to hand the auditor

- The dispute adversary is permissionless and fully malicious
  (dimensioning.md, "The trust boundary").
- The application developer is trusted to keep input-reachable behavior
  disputable, and authors the template machine (dimensioning.md,
  "Per-input compute contract").
- The deployer's parameter table is trusted configuration. Production
  validates nothing on chain beyond code presence
  (`MultiLevelTournamentFactory`'s constructor) and a nonzero allowance and
  block time (the canonical provider and `ClockBudgets`); a provider's
  table must be validated before use and stay stable for its factory's
  lifetime (dispute-game.md, "Tournament roles and configuration" and
  "Clock model"). The whole-table validator lives in `test/fixtures/`.
  Its canonical test, `testCurrentCanonicalTableIsValid`
  (`test/config/TournamentParameterTableValidator.t.sol`), validates the
  canonical provider's own rows at Ethereum's 12 s blocks, with one week of
  censorship and with none, where the root allowance must hold exactly the
  pending delegations, so its refill check runs with the real `T`;
  `testCanonicalProviderRowsAndTiling`
  (`test/config/CanonicalTournamentGeometry.t.sol`) compares the provider
  with `ClockBudgets` itself. What a wrong table costs: a root allowance short
  by one refill is a fixed loss of `T + 2G` (tolerance falls from `C` to
  `C - (T + 2G)`), decisive only near `C = 0`; one short by the in-flight
  inclusion is a fixed loss of `G`, which at one level was the whole margin
  (F-01 in reviews/2026-10-13-prt-cyber-verification/FINDINGS.md); an
  accumulating drain needs per-row or understated budgets.
- The base layer may censor the honest party for at most `C` in total per
  root dispute; chain support is stated in AGENTS.md, "Trust boundary and
  assumptions".
- solidity-step and the emulator agree on the uarch transition.
  `CartesiStateTransition` takes `CM_MARCHID` and
  `UARCH_PRISTINE_STATE_HASH` from solidity-step, and
  `EmulatorConstantsFfiTest` holds both, with the rest of step's generated
  constants, to the installed emulator's. A lead: a step change that keeps
  both values while changing other semantics, as between two release
  candidates of one emulator version, would pass that check. A release pins
  a tagged step (build-system.md, "Emulator and step versions").
- The data provider answers each input's Merkle root correctly. For
  Cartesi Rollups that is `DaveConsensus` over the `InputBox`, and the
  statement of it is the consensus contracts'.
- What happens to a result the tournament cannot settle or got wrong is the
  consumer's: for Cartesi Rollups, the staging period and the guardian's
  foreclosure, stated with `DaveConsensus`.

## Explicit non-claims to hand the auditor

AGENTS.md, "Explicit non-claims", is the list. Two more belong with it:

- The accepted CF-01 leaf handover limitation (dispute-game.md, "Resolution
  and winner re-entry"): the proof and its fallback claim share one `G`,
  which the 2026-10-13 campaign found to be the budget argument's binding
  margin. "Why the handover stays", in the same section, gives the argument
  for keeping it and what would reopen it; hand that over, not the word
  "accepted".
- The root allowance holds no term for building the level-0 commitment: the
  consumer is assumed to have it ready when the root starts, whatever its
  input load (dimensioning.md, "Aggregate throughput, the second per-app
  contract").

Honest survival under `C`, and a correct winner if the root finishes, have
a balance argument and seeded searches at one to four levels as evidence
(dimensioning.md, "Honest survival under the budgets"), not a theorem.

## Pre-audit items

Each is a script, test, CI or docs change; all can land before the freeze.

1. The honest-survival searches
   (`test/properties/HonestSurvivalInvariant.t.sol`,
   `MultiLevelHonestSurvival.t.sol`, `DefendedWalk.t.sol`) are in the
   tree, and the one finding they produced (F-01, the one-level in-flight
   reserve) was fixed in `ClockBudgets`. The argument still awaits a
   reviewer other than its author, and whether that review gates the
   audit's start is open (todo.md).
2. The deployment path, and what its runbook lacks. `script/deploy.sh` runs the
   one Forge script, and before a broadcast off the devnet it compares the
   addresses the build computes with a release's (build-system.md,
   "Deployment generations", which also says what that does not guard);
   every address is CREATE2 with a zero salt over the full
   initcode (`_create2` in `script/BaseDeploymentScript.sol`); a consumer's
   deployment finds the factory by name in the deployment records; release
   CI only simulates deployment and publishes the addresses as release
   assets, one for Ethereum and Sepolia and one for the experimental chains
   (the `release-contracts` job of `.github/workflows/build.yml`).
   `docs/runbooks/release.md` gives the order of a release and of its
   broadcast, and stops at reading each address for code. Write the rest:
   chains, parameters, and post-deploy checks that read the deployment
   itself (each address's code against the release asset, the factory's
   rows against the chain's registration, and the adapter's `CM_MARCHID`
   and `UARCH_PRISTINE_STATE_HASH` against the emulator release the
   changelog names). A client is expected to refuse a deployment whose
   values differ from its own; that is the client's check, not evidence
   here. Two lines
   the 2026-10-13 campaign added (FINDINGS.md, L-08 and L-15): addresses
   are not chain-bound, so any registered chain's provider and factory, the
   devnet's `C = 0` set included, can be replayed at its published address
   on another chain, and only the per-chain release asset authenticates a
   factory, so verify the provider's budgets against the chain's
   registration, not only the address; and nothing checks
   `deployments/<chain id>` for a file an earlier run left: the script
   writes the names it deploys and leaves the rest, and whoever copies the
   directory takes all of it (the campaign showed it through a function that
   imported another project's files, removed since with its one caller), so
   deploy from a clean checkout. A third, measured 2026-12: a
   compiler option on the command line or in the environment moves every
   address with exit 0 (build-system.md, "Why the project is at the root"),
   so the runbook deploys with none and checks the addresses before it
   broadcasts.
3. The pinned compiler against its bug list. The pin is solc 0.8.38, moved
   from 0.8.30 with the second contracts audit (N-02): 0.8.30 was inside
   the range of a Yul optimizer bug (stale knowledge-base bookkeeping,
   announced 2026-10-22, fixed in 0.8.38) that applies to any optimized
   via-IR code and cannot be excluded by reading the source. The list named
   no bug for 0.8.38 on 2026-11-10. Re-run the check at the freeze: fetch
   `docs/bugs_by_version.json` from ethereum/solidity and, for each entry
   that names the pinned version, either show its conditions are absent
   from the compiled-in sources (ours, solidity-step's and OpenZeppelin's) or
   pin a fixed compiler.

## Freeze and audit identity

Every address is CREATE2 over initcode that includes Forge's metadata hash,
so any byte change in a deployed contract's sources, a comment included,
moves its address and every address built from it (build-system.md,
"Deployment generations"). The audited commit must therefore be identifiable
against the released one:

- `just compatibility-hashes` fingerprints only `Tournament` and
  `MultiLevelTournamentFactory`: wire
  ABI, storage layout, and creation and runtime bytecode with and without
  metadata. Extend it to `CanonicalTournamentParametersProvider` (a table
  change moves it) and `CartesiStateTransition` (every step bump moves it,
  and the emulator's pull request 390 will).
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

1. The canonical table confirmed on validator-grade hardware (todo.md),
   before the freeze: a replacement table moves the provider's bytecode and
   CREATE2 addresses, which the freeze forbids.
2. The pre-audit items.
3. Freeze: record the identity above, and tag a pre-release so integrators
   can bump against the frozen ABI while the audit runs.
4. The audit, on that exact commit.
5. Audit fixes only, as above.
6. Tag the audited release, naming the generation, addresses, geometry and
   bonds in the release notes.

An event or interface addition is a wire break: it lands before the freeze
or waits for the next generation (todo.md, "Decisions").

## Open questions

- Scope: this repository only, or also `DaveConsensus` and `DaveAppFactory`
  in rollups-contracts; the deployment scripts; and solidity-step, in scope
  or trusted as upstream with `CartesiStateTransition` as the seam.
- The firm and the date.
- Whether the honest-survival review gates the audit's start or the
  searches are handed to the auditors with the scope.
