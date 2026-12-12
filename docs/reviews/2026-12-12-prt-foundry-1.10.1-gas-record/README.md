# 2026-12-12 PRT gas record at Foundry 1.10.1

The pinned Forge release moved from 1.5.1 to 1.10.1 in cartesi/dave#318
("build: move the Foundry pin to 1.10.1", "build(gas): measure at Foundry
1.10.1, with test isolation off"), and forge-std from 1.9.6 to 1.17.0
("build: move forge-std to 1.17.0, from Soldeer's registry"). The
calibration runbook asks for a new accepted record at a version bump, with
the new release's hashes. This is that record.

No `Gas.sol` constant changes. Every allocation still equals its family's
maximum rounded recommendation, and every figure the witnesses log equals
the last one taken at Forge 1.5.1.

The table below differs from the 2026-10-11 record's, in the leaf family
and by a few units elsewhere. Those differences are older than the Forge
bump: the last 1.5.1 run has them too. Between the two records the
compiler moved to 0.8.38, the emulator and the step library to v0.23.0 and
v0.17.0, and the leaf witnesses from the consensus contracts' provider to
the reference provider, which spends its whole allowance at any input
size. None of those moved a constant, and this record does not derive
them again.

## Environment

- Candidate: the commit "docs(changelog): forge-std 1.17.0, the lint left
  out, the block number" (cartesi/dave#318), in a fresh clone, set up by
  `just setup` alone, with no tracked or untracked change before or after
  the run. Its tree (`git rev-parse <commit>^{tree}`) is
  `d70e861ac97cb07130d345249890758d635aa326`. The accepted run is at that
  commit; the commit after it, this record's, changes only documentation.
- Forge: the official 1.10.1 release (`forge --version`: commit 7c15a1dd,
  build profile `build`) from the development flake, which fetches the
  release archive. Archive `foundry_v1.10.1_darwin_arm64.tar.gz`, sha256
  `c9b7a341c64bc707d61b020f22370060640a904c6e84324881b3f9fb434b9f88`:
  computed from the fetched file, and equal to the digest GitHub's API
  lists for the asset. Forge binary sha256
  `87288f7ad8740e31eaeb4a9c5b1b6331da13d8fe23e10063f3f58c67899e40cf`:
  computed from the binary on `PATH`, and equal to the one inside the
  archive. Both are new; the 2026-10-11 record's are of 1.5.1.
- Effective config: solc 0.8.38, via-ir, optimizer 200 runs, Prague EVM,
  test isolation off. `foundry.toml` sha256
  `3c2688a90d0136f6caf3fcaba8316b6ce000aad613c27ae2ecb570d1323e007d`,
  `soldeer.lock` sha256
  `26bcc65cfbfe696000e1e590f821043f40a6aefdd12819469442a35261d977ef`.
- Dependencies sha256
  `185029ef4c572d90d9ba1e3074b7f4b799c7fe6f828bfc501af0d32987878246`, the
  pin of `script/measure-prt-gas.sh`, new with forge-std: OpenZeppelin
  contracts 5.5.0 and forge-std 1.17.0 from the registry, and
  solidity-step 0.17.0 at 78ebccd8 from its tag.
- Yield machine hash
  `0196c1b3866fa686317c0ab7aa6097b09cfdc1d04aa3892122125f7f73b48970`;
  cartesi-machine 0.23.0; Lua 5.4.7; native `cartesi` Lua module sha256
  `76300fb401a0cfeba72ac680763e74a0c9ce0b86d01a714004612b338a210010`.
- macOS 27.2.1 (Darwin 27.2.0), arm64.

## Envelope

- Tournament witnesses: two levels, root `log2step` 39 at height 55 and
  leaf `log2step` 0 at height 39, response budget 300, maximum allowance
  1,000,000, no commitment budget (`GasTestGeometry`). Each height is at
  least its canonical (`[38, 0]` / `[54, 38]`) one. Merkle proofs are full
  length for those heights.
- Leaf proofs: `Tournament.winLeafMatch -> CartesiStateTransition ->
  ReferenceProvider` on the yield machine, on proofs the emulator logs, in
  a two-level table of height one (`LeafGasGeometry`). The largest input
  is `LeafProofEnvelope.INPUT_BYTES`, 65,536 bytes, whose proof is 93,992
  bytes in 94,212 calldata bytes. The provider's call costs
  `LeafProofEnvelope.PROVIDER_GAS`, 2,081,000, whenever the proof carries
  an input. Classes as in the runbook: ordinary step, reset, revert, small,
  representative and maximum inputs, the out-of-range fixpoint.
- Tournament states: both winner orientations, nonzero positions, dangling
  re-pairing, and a survivor left dangling with no live match.
- Outside it, as in the 2026-10-11 record: a middle tournament, which only
  a table of three or more levels has, and any provider whose call costs
  more than the allowance.

## Measurements

Units are read from the production `PartialBondRefund` event at gas price
one; the margin is `max(10,000, ceil((units - Gas.TX) / 10))`, and the
recommendation rounds `units + margin` up to a thousand. Each allocation
is its family's maximum recommendation, so the headroom of the first row
of each family is rounding alone.

| Witness | Units | Margin | Reviewed | Recommendation | Headroom |
| --- | --- | --- | --- | --- | --- |
| **`ADVANCE_MATCH`** (124,000) | | | | | |
| advance match | 113,219 | 10,000 | 123,219 | 124,000 | 781 |
| advance match left | 93,055 | 10,000 | 103,055 | 104,000 | 20,945 |
| **`WIN_MATCH_BY_TIMEOUT`** (261,000) | | | | | |
| sealed leaf two wins timeout | 238,907 | 21,391 | 260,298 | 261,000 | 702 |
| sealed leaf one wins timeout | 238,774 | 21,378 | 260,152 | 261,000 | 848 |
| active two wins timeout | 235,751 | 21,076 | 256,827 | 257,000 | 4,173 |
| active one wins timeout | 235,618 | 21,062 | 256,680 | 257,000 | 4,320 |
| sealed leaf two wins timeout unpaired | 151,120 | 12,612 | 163,732 | 164,000 | 97,268 |
| **`ELIMINATE_MATCH_BY_TIMEOUT`** (144,000) | | | | | |
| active leaf timeout elimination leaves dangling | 132,908 | 10,791 | 143,699 | 144,000 | 301 |
| sealed leaf long deadline elimination leaves dangling | 132,547 | 10,755 | 143,302 | 144,000 | 698 |
| active advanced timeout elimination | 128,103 | 10,311 | 138,414 | 139,000 | 5,586 |
| sealed leaf long deadline elimination | 127,675 | 10,268 | 137,943 | 138,000 | 6,057 |
| **`SEAL_LEAF_MATCH`** (129,000) | | | | | |
| seal leaf match | 118,340 | 10,000 | 128,340 | 129,000 | 660 |
| seal leaf match left | 103,954 | 10,000 | 113,954 | 114,000 | 15,046 |
| **`SEAL_INNER_MATCH_AND_CREATE_INNER_TOURNAMENT`** (358,000) | | | | | |
| seal inner match | 326,938 | 30,194 | 357,132 | 358,000 | 868 |
| seal inner match left | 312,552 | 28,756 | 341,308 | 342,000 | 16,692 |
| **`WIN_INNER_TOURNAMENT`** (293,000) | | | | | |
| inner two wins | 268,512 | 24,352 | 292,864 | 293,000 | 136 |
| inner one wins | 268,283 | 24,329 | 292,612 | 293,000 | 388 |
| inner single-claim two wins | 265,704 | 24,071 | 289,775 | 290,000 | 3,225 |
| inner two wins unpaired | 177,975 | 15,298 | 193,273 | 194,000 | 99,727 |
| **`ELIMINATE_INNER_TOURNAMENT`** (161,000) | | | | | |
| inner elimination | 148,289 | 12,329 | 160,618 | 161,000 | 382 |
| inner single-claim elimination | 148,285 | 12,329 | 160,614 | 161,000 | 386 |
| inner no-winner elimination | 145,533 | 12,054 | 157,587 | 158,000 | 3,413 |
| **`WIN_LEAF_MATCH`** (5,536,000) | | | | | |
| maximum input two wins | 5,034,630 | 500,963 | 5,535,593 | 5,536,000 | 407 |
| maximum input one wins | 5,034,539 | 500,954 | 5,535,493 | 5,536,000 | 507 |
| representative input one wins | 4,030,416 | 400,542 | 4,430,958 | 4,431,000 | 1,105,042 |
| small input two wins | 3,972,856 | 394,786 | 4,367,642 | 4,368,000 | 1,168,358 |
| small input one wins | 3,972,765 | 394,777 | 4,367,542 | 4,368,000 | 1,168,458 |
| out of range input one wins | 955,234 | 93,024 | 1,048,258 | 1,049,000 | 4,487,742 |
| ordinary step two wins | 948,976 | 92,398 | 1,041,374 | 1,042,000 | 4,494,626 |
| ordinary step one wins | 948,885 | 92,389 | 1,041,274 | 1,042,000 | 4,494,726 |
| ordinary step two wins unpaired | 861,337 | 83,634 | 944,971 | 945,000 | 4,591,029 |
| revert two wins | 732,076 | 70,708 | 802,784 | 803,000 | 4,733,216 |
| revert one wins | 731,985 | 70,699 | 802,684 | 803,000 | 4,733,316 |
| reset two wins | 651,043 | 62,605 | 713,648 | 714,000 | 4,822,352 |
| reset one wins | 650,952 | 62,596 | 713,548 | 714,000 | 4,822,452 |

## What the two bumps moved

The report has 305 figures: the 270 lines the witnesses log, and the gas
Forge reports for each of the 35 test functions.

- The 270 logged figures (units, reviewed minimums, recommendations, the
  complete-call diagnostics, and the leaf witnesses' proof, calldata and
  transaction figures) are equal in four runs: at 1.5.1 on the branch
  before the Forge bump, at 1.10.1 on the same tree with isolation off, at
  1.10.1 after the bump, and at the candidate.
- The 35 test-function figures are equal across the Forge bump and lower
  at the candidate, by 4,449 to 7,489 each. They count the test's own
  code, forge-std's included, and two changes of test code moved them. A
  run with the harness change of this round and forge-std 1.9.6 has all
  305 figures of the run before it. One assertion of
  `test/gas/TournamentGas.t.sol` then asks the cheatcode for the block
  number, which adds 404 to 453 to three of them. forge-std 1.17.0 takes
  4,449 to 7,940 off each of the 35. No allocation reads them.
- With isolation on, which is 1.10.1's default, the 35 units do not move
  and the complete-call and transaction diagnostics do; the runbook
  (section 1) has the figures and why `isolate` stays off.

## Propagation

None: no constant changed.

- Terminal maxima, work reserves and join bonds are the 2026-10-11
  record's new values, and `RefundReserve.t.sol` still asserts them: leaf
  terminal 5,665,000, non-leaf 651,000; reserves 7,223,000 (height 54,
  non-leaf), 10,253,000 (38, leaf), 6,479,000 (48, non-leaf), 2,635,000
  (17, non-leaf) and 8,889,000 (27, leaf); bonds 0.36115 ether at the
  canonical root and 0.51265 ether at the canonical leaf.
- No economic policy constant changed.
- Compatibility (`just compatibility-hashes`, first 8 hex digits): the
  wire ABI and semantic storage layout of `Tournament` (`b7eb730a`,
  `c01aeacb`) and of `MultiLevelTournamentFactory` (`74ac8c3d`,
  `1a715ed0`) are the 2026-10-11 record's. Metadata-free bytecode:
  `Tournament` creation `7928182e` and runtime `16ac07db`, the factory
  creation `803d2c5f` and runtime `6d2a8f41`; neither bump moved them. The
  four metadata-included fingerprints moved twice in the pull request's
  last commits, with the two expressions the new formatter wraps and with
  forge-std's remapping, which carries its version.
- Addresses: every CREATE2 address moved with forge-std's remapping, the
  state transition's included, with no change to compiled code. The
  addresses to use are a release's assets.

## Network admission

The largest whole-transaction figure is the maximum-input two-wins Prague
estimate, 5,079,973 units (complete call 3,558,217 plus 1,521,756 of
intrinsic and calldata cost). The standard calldata price binds over the
EIP-7623 floor (3,772,890).

- Against Ethereum Mainnet's EIP-7825 cap of 16,777,216 units: 30.28%,
  leaving 11,697,243. The cap is the protocol constant and was not probed.
  `eth_config` (EIP-7910), asked of two providers, gave the fork active
  since `2026-01-07T01:01:11Z` as current and none as next.
- Against the block gas limit: Ethereum block 26,613,312, finalized, at
  `2026-12-12T09:39:35Z`, hash
  `0x1793ade49d5a6a35c0306dd533f80c0368a16eb44e522db08c259f96fa14e13f`,
  had a gas limit of 59,999,943 and used 28,837,823. Infura, Alchemy and
  PublicNode returned the same block. The witness uses 8.47% of that
  limit and leaves 54,919,970.
- A client that pads the estimate by half sends 7,619,959, below the cap;
  the runbook has the padding rule and where it stops fitting.

These are dated observations, not permanent limits. The estimate prices
the Prague EVM the project compiles for, not a later fork's gas schedule.

## Validation

In the fresh clone, at the candidate:

- `just doctor`: healthy, nothing missing, no warning.
- `just check`, exit 0: the format check, the license check, the check
  that no test code reads `block.number`, the Lua lint, the two
  build-tooling tests, 492 dispute tests, 43 state-transition tests, 2
  fuzz tests and the 35 gas witnesses; none failed or skipped.
  The dispute tests include the reserve checkpoint (`RefundReserve.t.sol`,
  11), the exact refund formula (`RefundFormula.t.sol`, 4, now read
  through `vm.lastFrameGas()`) and the callbacks and per-clone lock
  (`RefundCallbacks.t.sol`, 12).
- `just compatibility-hashes` and `git diff --check`, exit 0.
- Logs are kept outside the repository
  (zMisc/repo-shuffle-2026-12-03/session-1/evidence/forge-std-1.17.0-2026-12-12).

## Acceptance

Accepted: `just measure-gas` on the clean candidate (Environment) under
the release Forge, with no diagnostic override, exits 0 with no warning;
all 35 witnesses pass, and no allocation moves.
