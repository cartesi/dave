# Changelog

## Unreleased

This repository now holds the PRT dispute contracts alone. The consensus
contracts (`DaveConsensus`, `DaveAppFactory`) and the validator node left it,
with their tests and documents. Each is released from its own repository:
rollups-contracts pins a release of this one, and the node pins a
rollups-contracts release. Their changes since v3.0.0-beta.1 are not listed
here.

### Contracts

- Every deterministic address of a PRT deployment moves, with no change to
  compiled code. solidity-step is now a Soldeer git dependency at its release
  tag, the commit the submodule pinned, where it was a path outside the
  Foundry project. The compiler records the remappings in each contract's
  metadata, and the metadata's hash ends the creation bytecode an address is
  derived from, so the new `step/` remapping moves every contract. So does
  the license header, now the plain `SPDX-License-Identifier: Apache-2.0`
  in every Solidity file: 21 of the 23 under `src/` carried a
  `(see LICENSE)` suffix that named no SPDX license, the compiler copies
  the identifier into the metadata, and every contract compiles at least one
  of the 21. Two reworded comments (`Gas.sol`, `ArbitrationConstants.sol`)
  and the interface of the next entry move the contracts that compile them
  for the same reason, and so do two expressions wrapped as the formatter
  of Foundry 1.10.1 wraps them (`ClockBudgets.sol`, `Tournament.sol`). The
  remappings name forge-std by its version too, though only the tests and
  the scripts import it, so its move to 1.17.0 moves every contract too.
  Without the metadata hash, the creation bytecode of all sixteen contracts
  and libraries under `src/` is what it was. The addresses to use are in
  this release's deployment-address assets.
- `ICartesiStateTransition` (`src/state-transition/`) declares what
  `CartesiStateTransition` exposes besides `transitionState`: the getters
  `CM_MARCHID` and `UARCH_PRISTINE_STATE_HASH`, and the errors
  `CounterOutsideEpoch`, `InvalidAccessLogProofLength` and
  `InputBytesWithoutInput`. The contract implements it, and its ABI and its
  code are what they were, so a client that declared these by hand can bind
  the interface instead. It carries no version getter.
- The Foundry project is at the repository root (`src/`, `script/`, `test/`,
  `foundry.toml`), where it was under `prt/contracts/`. Another Foundry
  project can take this repository as a Soldeer git dependency pinned to a
  release tag, and `recursive_deps = true` then installs solidity-step and
  OpenZeppelin at the versions these contracts are tested with.
  `docs/build-system.md` shows what a consumer writes and how it computes a
  release's addresses. The move changes no bytecode.
- On a live network these contracts are deployed from a release of this
  repository, and a consumer is expected to bind to that deployment rather
  than broadcast them from its own build, as the consensus contracts'
  deployment did while it lived here. A compiler option on the command line
  or in the environment moves every address without an error, so a
  broadcast from a drifted build deploys a second set of contracts.
  `script/deploy.sh` and its per-chain wrappers therefore refuse to
  broadcast on any chain but the devnet's unless the addresses the build
  computes are a release's: set `PRT_RELEASE_ADDRESSES` to the `deployments`
  directory of the release's deployment-addresses asset. They refuse
  `--resume` there, which would send what an earlier run saved: a second
  `--broadcast` sends only what is missing, with `--start-fresh` when the
  earlier run did not finish. A simulation needs nothing new.
  `docs/build-system.md` ("Deployment generations") has the reasoning, what
  the comparison does not guard, and what a consumer can check by itself.
- `Gas.WIN_LEAF_MATCH` keeps its value, 5,536,000, and is now stated as the
  tournament's own leaf-proof work plus an allowance for the data provider's
  call: 2,081,000 gas at an input of 65,536 bytes (`LeafProofEnvelope` in
  `test/fixtures/ReferenceProvider.sol`). The witnesses here measure with a
  reference provider whose call costs that allowance; whoever owns a real
  provider holds it to the two numbers in its own tests.
- Base and Base Sepolia (chains 8453 and 84532) are registered at 200 ms
  blocks instead of 2 s, their block time since Base's Denim upgrade
  (mainnet on 2026-11-05). `block.number` counts those blocks, so a table
  deployed there from an earlier release runs every clock at a tenth of its
  wall time, 30 seconds to land an action and 12 minutes to build a
  commitment, and has to be redeployed from this release. The parameters
  provider, and every contract deployed from it, moves address on those two
  chains. Both stay experimental.
- Chain 13370 (Cannon's) is no longer registered: nothing deploys there.
- The devnet (chain 31337) is modeled at 1 s blocks instead of 12 s. A
  devnet has no block time of its own, and local chains mine about a block
  per second or on demand. The canonical table deployed there now gives an
  action 300 blocks to land and a leaf commitment 7,200 blocks to be built,
  under a maximum allowance of 8,400 blocks: at a block per second, the
  wall-clock budgets of every other chain. The old 600 blocks were 10
  minutes there, for a build that takes tens. Its parameters provider, and
  every contract deployed from it, moves address. The three-level test table
  (`script/DevnetGeometryDeployment.s.sol`) keeps its 25 and 150 blocks.

### Release assets

- The assets are `cartesi-prt-contracts-<version>-artifacts.tar.gz` (the
  compiler output of `src/`), `-deployment-addresses.tar.gz` (Ethereum and
  Sepolia) and `-deployment-addresses-experimental.tar.gz` (the other
  registered chains). They were named `cartesi-rollups-prt-<version>-...`,
  the first one `-contract-artifacts`, and held the consensus contracts as
  well. Inside the first archive the compiler output is now the top-level
  `out/`, where it was `prt/contracts/out/`; the two address archives keep
  their top-level `deployments/`.
- No devnet state (the `-anvil-` asset) and no node binary is published from
  this repository.

### For developers

- The state-transition suites and the leaf-proof gas witnesses take their
  proofs from the Cartesi Machine emulator alone: its CLI
  (`--log-state-transition`) where the CLI can run the case, its Lua module
  where it cannot (`test/step/`). The Lua client that built them is deleted.
  `EmulatorConstantsFfiTest` holds every constant solidity-step generates to
  the installed emulator.
- An installed emulator release is a requirement, in place of the emulator
  submodule, the Rust toolchain and the machine bindings. `just setup` and
  then `just check` is the whole local gate, and CI's test job runs those
  two recipes.
- Foundry is pinned at 1.10.1, where it was 1.5.1 (`FOUNDRY_VERSION` in the
  justfile). The tool moves no contract by itself: the two releases
  compiled one tree to the same bytecode and computed the same addresses,
  in place and from a consumer's installed copy. Its formatter wraps a
  chain of calls differently and each release rejects the other's output,
  so `just check-fmt` needs the pinned one; nine files were wrapped again,
  two of them under `src/` (see Contracts). `soldeer.lock` carries the
  `version = 2` line that 1.10.1 writes and 1.5.1 reads. Forge installs
  the compiler on Linux arm64 by itself now, so
  `script/solc-linux-arm64.sh` and `just install-solc` are deleted.
  `foundry.toml` sets `isolate = false`, the default before Foundry 1.8:
  the gas witnesses' transaction estimate assumes it, the gas measurement
  refuses any other setting, and every figure of its report is what it
  was at 1.5.1.
- forge-std is 1.17.0, where it was 1.9.6, from Soldeer's registry as
  before; the registry held nothing newer when the pin moved (2026-12).
  The import prefix is `forge-std-1.17.0/`, and a project that imports
  `test/fixtures/` maps it to a forge-std of that version
  (`docs/build-system.md`). The new version name moves every address (see
  Contracts). The refund formula's test reads `vm.lastFrameGas()`, where
  `vm.lastCallGas()` is deprecated.
- A whole-project build prints ten lint warnings, all under `src/`, each
  read and none a defect; `docs/todo.md` says what is owed for them.
  `require-revert-in-loop` is excluded in `foundry.toml`: no loop under
  `src/` reaches a `require`, and the lint named the library functions the
  tests call in loops. Test code asks `vm.getBlockNumber()` for the block
  number and `vm.getBlockTimestamp()` for the timestamp, and `just check`
  refuses a read of `block.number` or `block.timestamp` under `test/`,
  because optimized test code may read either on the other side of a
  `vm.roll` or a `vm.warp` (`docs/prt-contract-testing.md`, "Block numbers
  in test code").
- `BaseDeploymentScript` only writes address files now. Its
  `_importDeployments` and `_loadDeployment` left with their one caller, the
  consensus contracts' deployment script; a script that needs these addresses
  reads `deployments/<chain-id>/<contract>.txt` with its own code.
- The recipes are the root justfile's. Every `prt-contracts::` module
  recipe is a root recipe of the same name (`just test-disputes`,
  `test-stf`, `install-deps`, `compatibility-hashes` and the rest), but for
  `build-smart-contracts`, folded into `build`, `bind` and `bind-force`,
  gone with the crate below, and `coverage`, removed because the build it
  needs does not compile at solc 0.8.38. The root's `test-prt-gas` and
  `measure-prt-gas` are `test-gas` and `measure-gas`, and `test-all` now
  runs the gas witnesses with the other three suites.
- The Rust bindings crate of these contracts (`cartesi-prt-contracts`,
  `prt/contracts/bindings-rs`) is deleted. Its one user in this repository
  was the node.
- The three-level devnet script is `script/DevnetGeometryDeployment.s.sol`,
  where it was under `prt/contracts/test/devnet/`, and the geometry
  benchmark is `script/measure_constants/`, where it was
  `prt/measure_constants/`.
- The node's documents and the echo and stress machine images left this
  repository with the node. The end-to-end tests, the Lua client they ran
  the node against and the honeypot image they used are deleted, and no
  repository carries them: the node is tested end to end where it lives
  (the sequencer repository, `sling/e2e`). The documents that stay state
  what the contracts define and what they assume of a participant;
  `AGENTS.md` says how a change here reaches a consumer.

## v3.0.0-beta.1

A new deployment generation: every contract is recompiled, the state
transition moves to Cartesi Machine v0.23 and the rollups contracts to
cartesi-rollups-contracts 3.0.0-beta.1, moving deterministic deployment
addresses and every machine hash.

### Contracts

- Compile Dave's own contracts (`prt/contracts` and
  `cartesi-rollups/contracts`) with solc 0.8.38 instead of 0.8.30, which was
  inside the range of a Yul optimizer bug fixed in 0.8.38. No source
  changes; all their bytecode, and so every deterministic address, moves.
  The rollups contracts are deployed as their own release builds them, at
  0.8.30.
- `CartesiStateTransition` qualifies Cartesi Machine v0.23 through
  solidity-step v0.17: `CM_MARCHID()` is 23 and every uarch reset restores
  v0.23's pristine uarch hash. The step reports a halt before a cycle
  overflow and refuses a TLB write outside the shadow TLB. Every machine
  state hash moves, so templates must be rebuilt with the v0.23 tools.
- The rollups contracts are those of cartesi-rollups-contracts
  3.0.0-beta.1. Dave's last releases stayed on 3.0.0-alpha.10 and its
  addresses; this one does not. All of them are new deployments at new
  addresses, `InputBox` and `ApplicationFactory` included: an application
  created by this release's `DaveAppFactory` takes its inputs from the new
  `InputBox`.
- `DaveAppFactory` deploys the application at an address the application
  factory reserves for it (`newReservedApplication`), so nobody else can
  occupy a predicted application address. `newDaveApp` and
  `calculateDaveAppAddress` keep their signatures, event and errors, and
  give other addresses than before for the same arguments. `newDaveApp`
  stays permissionless: anyone who knows the arguments can create the pair,
  which starts epoch 0's dispute, so a validator has to be ready from that
  block. A private salt protects only until the deployment is broadcast: a
  copy of its calldata that lands first deploys the same pair, and the
  original `newDaveApp` then reverts with empty data. The calculator does
  not validate its arguments: where `newDaveApp` would refuse them, nothing
  can be deployed at the addresses it returns.

### Node

- This node refuses an application deployed with the previous generation:
  the startup check of the deployed state transition against the linked
  machine exits 30, which no restart clears. Such an application keeps the
  node release that matches it.
- Links Cartesi Machine v0.23, which refuses machines stored by v0.22: a
  node built against v0.22 cannot start against these contracts, v0.22
  templates do not load, and a data directory built by an earlier node is
  refused (new store format and commitment semantics).
- The runner's time per input falls from about 150 ms to 15 to 18 ms
  accepted and about 23 ms rejected on the echo image (macOS): v0.23 no longer
  reads a fresh clone's hash-tree cache one page at a time, and after an
  accepted input the machine stays on the directory it wrote instead of
  moving to a fresh clone.
- A first start rebuilds the seed image's hash tree from its contents
  (about 0.4 s on macOS for the 543 MB echo test image: 0.12 s to inspect
  it, 0.28 s on the clone it seeds) instead of believing the tree stored
  with it, so a corrupt or forged image is refused by its root.
- A leaf build takes an input delivered with the machine's cycle counter
  saturated, which only a template can preset, where it used to stop the
  node.
- The least gas headroom over an estimate rises from 150,000 to 650,000.
  Under Glamsterdam's state-gas pricing (EIP-8037, live on Sepolia) a join
  that pairs on inclusion needs 489,365 more than its estimate, so the old
  floor ran it out of gas. Fees paid do not change, but each pending
  transaction reserves up to 500,000 more gas at its max fee; see the
  README's funding floor.
- An exit-40 error now ends with the README's procedure, a fresh data
  directory beside the old one, instead of telling the operator to wipe.
- A same-nonce replacement that an Erigon pool refuses ("could not replace
  existing tx") takes the max-tip retry, as under geth's wording.
- Refuse at startup an application whose consensus serves another
  application.
- Read each level of the dispute tree with one multi-address `eth_getLogs`
  per 100 tournaments instead of one request per tournament.
- `--polling-interval` accepts 1 to 60 seconds, and any other value is a
  usage error (exit 2): at 0 the workers never waited, and a very large
  value left the node up and silent.
- The ERROR for a step planned without landing names the verdict `Outbid`,
  formerly `Underpriced`, when a pending transaction at that nonce outbids
  the node's send: a wait behind that transaction, not a fee to raise. The
  relay runbook lists the verdicts.
- A sentry node casts its claim as soon as it has computed the sealed epoch,
  beside the dispute, where it used to wait for the root's winner. Each
  sentry so leaves a sign of life on chain soon after the seal, and a dead
  node whose join is not the one on chain is noticed while it can still be
  repaired. The claim follows the dispute's move in the batch, so that move
  never depends on it. A move that comes due while a claim from an earlier
  tick is still pending waits for the claim's inclusion, and the claim is
  sent again behind it, a copy that reverts once the first lands, as with a
  pending refund. The claim is planned from each tick's reads alone, so one
  a reorg dropped is cast again and a slot rotated to the signer votes on
  the next tick. No claim is cast under foreclosure, and the ERROR for a
  claim that does not land names the missing vote, not a dispute clock.

### For developers

- No one recipe rebuilds every machine image v0.23 refuses:
  `just programs::build-programs` covers echo and yield only. The stress
  image the measurement recipes read has `just programs::build-stress`, and
  the opt-in honeypot image `just programs::build-honeypot`, which needs
  docker.
- Rebuild the devnet bundle with `just rollups-contracts::build-devnet` after
  the contract changes, and the test machine images with
  `just programs::build-programs`: v0.23 does not load v0.22 images.
- On Linux arm64 the pinned Foundry cannot download solc 0.8.38. `just setup`
  now installs Solidity's official build where Foundry finds it
  (`just install-solc`), and `just doctor` reports a miss.

## v3.0.0-alpha.7

A new deployment generation: the consensus and application-factory bytecode
changes, moving deterministic deployment addresses. This node requires a
DaveConsensus that caps each epoch at the Machine's input span; earlier
uncapped deployments are unsupported: the node stalls at the first seal
past the span.

### Contracts

- DaveConsensus seals at most 2^24 pending inputs, retaining excess inputs
  for later epochs. Only processed, accepted inputs become finalized.
- DaveAppFactory binds application addresses to the full consensus settings,
  so other settings cannot occupy a predicted application address. Anyone can
  still occupy one through the shared ApplicationFactory, which makes
  `newDaveApp` revert: do not send value to a predicted address before
  `DaveAppCreated`.

### Node

- Once the dispute has a result, skip sentry claims, staging and acceptance
  while foreclosure is visible. Dispute moves and bond recovery continue;
  exit 30 only after recovery completes and foreclosure is finalized.
  A restart resumes the same work.
- Page when an input makes the application terminal, after its batch commits,
  while continuing to defend the true state.
- Split full pending epochs at the input span, check every later seal against
  those boundaries, and stall at the first seal past the span.
- Check a candidate against the already-read standing before waiting under
  active matches; a contradiction discards and refolds the event cache.

### For developers

- Rebuild the devnet bundle with `just rollups-contracts::build-devnet` after
  the contract changes.
- Fetch pinned just assets directly and verify their checksums instead of
  relying on release-list discovery.

## v3.0.0-alpha.6

A new deployment generation (cartesi/dave#287). Nodes from earlier releases
cannot read these contracts, this node cannot start against earlier ones, and
every address moves. Nothing is deployed on mainnet yet, so no migration is
needed.

### Contracts

- Clock refill: a winner returning from a child tournament is refilled by up
  to `T + 2G` (commitment budget plus two inclusions), within the sealed
  pair's envelope `max(r1, r2)`, so repeated Sybil delegations cannot drain a
  correct commitment's clock. A leaf proof or a timeout win earns one
  inclusion `G`. The root allowance is `C + 2G + (L - 1)(T + 2G)`.
- In-flight reserve: the root allowance holds one more inclusion, because a
  response is accepted only while its latency fits the balance and the root
  join's lateness is deducted with no discount; at one level `C + G` lost
  the correct commitment at zero censorship (F-01,
  docs/reviews/2026-10-13-prt-cyber-verification). The canonical mainnet
  allowance is one week plus 140 minutes. `ClockBudgets` changes, so the
  provider's initcode and every address built from it move.
- Refunds count the leaf proof's bytes at 16 units per byte. Only the proof
  is metered: the state transition fixes its length, and it now rejects input
  bytes at a position with no input (`InputBytesWithoutInput`). Every
  allocation was recalibrated; `WIN_LEAF_MATCH` is 5,536,000.
- Interface changes: `TournamentArguments` (the clone arguments) and
  `TournamentParameters` gain `commitmentBudget`, so `tournamentParameters()`
  returns six fields; `CanonicalTournamentParametersProvider`'s constructor
  takes `(blockMilliseconds, censorshipSeconds, inclusionSeconds)`, derives
  the budgets (`ClockBudgets`) and can revert with `BlockTimeCannotBeZero`;
  `CartesiStateTransition` gains one error and the
  `UARCH_PRISTINE_STATE_HASH()` getter. Tournament's function ABI is
  unchanged; its events change as below.
- Tournament and factory events gain fields, so every changed event has a
  new topic0. `MatchCreated` and `MatchAdvanced` add the responder's
  deadline, and `MatchAdvanced` the pair and the post-advance height;
  `LeafMatchSealed` adds the pair, the sealed divergence and both deadlines;
  `NewInnerTournament` adds the pair, the contested final states, and the
  child's descriptor and bond; `TournamentCreated` adds the descriptor and
  bond. The new `StandingChanged` follows every join and match deletion
  with the live match count, the dangling commitment and, once no match is
  live, the finish instant and an inner winner's parent commitment and
  expiry.
- `IMultiLevelTournamentFactory.instantiateInner` also returns the child's
  descriptor, which the parent publishes; existing selectors and ERC-165
  ids are unchanged. The rollups contracts import these interfaces, so their
  bytecode metadata changes too, and every CREATE2 address built from these
  sources moves: `CartesiStateTransition`, `Tournament`, the factory,
  `DaveAppFactory`, and the applications and consensuses it creates.
- The canonical table is two levels: `log2step = [38, 0]`,
  `height = [54, 38]`, with a 120-minute commitment budget. Existing
  applications keep the table of the factory that deployed them:
  `DaveConsensus` binds its tournament factory immutably. Off-chain
  claimers now build the root commitment at one leaf per 2^38 meta-cycles
  (an emulator mcycle computation-hash period of 2^18, 2^30 leaves per
  input window, root height 54), so a claimer pinned to the three-level
  root (2^44, height 48) cannot join applications from the new factory.
- An epoch now settles no sooner than about one week and 140 minutes after it
  seals on mainnet (one week and 60 minutes before), and about 10 hours 20
  minutes on testnets, plus the claim staging period unless every sentry
  agrees.
- Join bonds at the 50 gwei work-price cap, canonical table: root (height
  54) 0.36115 ETH, leaf (38) 0.51265 ETH.
- `CartesiStateTransition` qualifies Cartesi Machine v0.22 through
  solidity-step v0.16: `CM_MARCHID()` is 22, now imported from step instead
  of a local literal, and every uarch reset restores v0.22's pristine uarch
  hash. Every machine state hash moves, so templates must be rebuilt with the
  v0.22 tools.

### Chains

- Supported: Ethereum mainnet and Sepolia, in the `deployment-addresses`
  asset.
- Experimental, in the `deployment-addresses-experimental` asset:
  - OP Mainnet, Base and their Sepolia testnets: the node runs there but is
    not validated, and refunds leave out the L1 data fee.
  - Arbitrum One and Arbitrum Sepolia, registered at the parent chain's
    12 s block time (their addresses equal Ethereum's and Sepolia's). The
    node does not support them and stops at startup: contracts there measure
    clocks in the parent chain's block numbers, while logs use Arbitrum's.

### Addresses

The CREATE2 addresses the deploy scripts produce, as in the
`deployment-addresses` asset. These moved:

| Contract | Ethereum mainnet | Sepolia |
| --- | --- | --- |
| `CanonicalTournamentParametersProvider` | `0xF536648a9cc6c20c4824dDf653C03145A2A31DD9` | `0x008C22Ba3Fb5CBAb17A78188EC3251e31Df5e719` |
| `MultiLevelTournamentFactory` | `0xeF9028820bA365Cd0368ACe2681BfdD78815C000` | `0x66f3d801Aa9b047113fc9Ca09Fe9Efd9A338F397` |
| `DaveAppFactory` | `0x37238515E8161486C53741abe615EF1452309128` | `0xBD2a661328595113669a6b4c235126eec8c06A15` |
| `CartesiStateTransition` | `0x81d9bD8A7EdAC76B7A5b6635076944924883383a` | same |
| `Tournament` | `0x070d2c95Da45F665D383C3757476A76a5b0Be237` | same |

The rollups contracts (cartesi-rollups-contracts 3.0.0-alpha.10) keep their
v3.0.0-alpha.5 addresses on both chains, `InputBox` at
`0xEbE9f4Dfc04ae10bBeE663859c3dc5A23f94eA3C` among them.

### Node

- Links Cartesi Machine v0.22, which refuses machines stored by v0.21: a
  node built against v0.21 cannot start against these contracts, and v0.21
  templates and data directories do not load.
- Start from a fresh data directory: the schema changed (tournament events are
  no longer stored; the chain id is pinned), and the directory holds a
  `node.lock` that refuses a second process. The store carries a format stamp,
  so a directory an earlier release built exits 40. A stopped directory may
  now be moved or copied: snapshot paths derive from their state hashes. A
  fresh directory seeded from the template replays every input since the
  application's deployment; one seeded from the state the current sealed epoch
  starts from executes from that epoch on and never touches an earlier one, so
  bonds its signer holds there are the operator's to recover. See the README's
  operator notes for both and for a side-by-side upgrade.
- Changing the signer no longer needs a fresh directory: the node recovers
  its current signer's bonds, and a previous signer's stay recoverable by
  anyone through `tryRecoveringBond`, which pays the recorded claimer. The
  node does not revisit a completed epoch for them.
- A first start checks the seed image (the template, or the last settled
  state at the finalized head) against the chain, and every start checks the
  directory's pins and each endpoint's chain id, before writing anything; an
  endpoint on another chain exits 30, and one that does not answer, the
  submit endpoint included, exits 1. A seeded directory never reads
  `--template-path` again.
- A first start also refuses a seed image whose files the node maps for
  writing lack the owner write bit (exit 30): it would seed and then fail
  every batch. Make such an image writable (`chmod -R u+w`).
- Startup warns when no separate submit endpoint is set off anvil, and a send
  the submit endpoint does not answer is a WARN that pages after 5 minutes,
  not an ERROR on every send. The README lists what a submit relay must do,
  answering `eth_chainId` included, and docs/runbooks/submit-relay.md
  qualifies one; none has passed yet.
- The exit status says why the node stopped: 0 a requested stop, 1 any other
  error, 2 a usage error, 30 terminal (an operator must act), 40 a data
  directory to rebuild, 101 a panic. Under systemd, set
  `RestartPreventExitStatus=2 30 40`. See the README's operator notes.
- One paging rule: a failure that would cost a dispute logs WARN while it
  lasts and ERROR once it has lasted 5 minutes, the response window, so an
  ERROR asks an operator to act.
- An obligation the local commitment already missed (joins closed before it
  joined, its clock expired, its match or its match's child is eliminable)
  logs an ERROR every tick, and a loss names its case: elimination, another
  class's child win, or another commitment's root win, whose ERROR says
  whether its final state is this node's. Once a state this node did not
  compute settles, the node stops with exit 30 at the next epoch.
- A sentry also claims its own computed state after another commitment wins
  the root, as the dissent a guardian reads; staging and acceptance still
  follow only its own win.
- The runner refuses a batch or an epoch roll with less than 1 GiB free on
  the data directory's filesystem, where a full disk would kill it mid-batch
  with nothing logged.
- Every AWS KMS call is bounded like an RPC attempt (20 s), so a KMS endpoint
  that never answers fails the tick instead of parking it.
- Once caught up, the node logs an ERROR when the read endpoint's latest
  block is 5 minutes old or more: such a provider answers consistently with
  an old head while dispute clocks run.
- The first log line names the release tag the binary was built from (or
  says it is an unreleased build), the linked Cartesi Machine and its
  `MARCHID`, and startup logs whether the signer is a sentry of the
  consensus. The configuration it runs with is now one log line, not a
  record split over several.
- Startup also requires the deployed state transition's
  `UARCH_PRISTINE_STATE_HASH()`, the linked emulator's pristine uarch hash and
  the template's uarch state hash to be equal, beside the `CM_MARCHID` check,
  and names the pair that disagrees.
- Ingestion starts at the application's (or its consensus's) deployment,
  checks the chain's input and sealed-epoch totals at the finalized head, and
  refuses an incomplete response there before committing (catch-up chunks are
  checked for contiguity only; see the README's operator notes).
- `--long-block-range-error-codes` is removed: any failed `eth_getLogs` over
  more than one block is split, and a failure at one block fails the tick.
  Passing the flag is now a startup error; its environment variable is
  ignored.
- `--auth-private-key` is removed: any local user can read a process's
  arguments. The `pk` signer takes its key from
  `CARTESI_SLING_AUTH_PRIVATE_KEY` or `--auth-private-key-file`, and
  passing the old flag is a usage error. See the README's Run section.
- `--blockchain-http-endpoint` and `--blockchain-id` are required; they
  defaulted to anvil's `http://127.0.0.1:8545` and 31337.
- `aws-kms` no longer defaults `--aws-region` to `us-east-1` or builds
  `https://kms.<region>.amazonaws.com`: the AWS SDK resolves the region and
  endpoint (profile, instance metadata, FIPS, other partitions), and the
  two flags only override it. They no longer read `AWS_REGION` and
  `AWS_ENDPOINT_URL` themselves; the SDK still does. A start where no region
  resolves fails, naming `--aws-region`.
- Bond recovery keeps its dispute tree across ticks instead of re-walking it,
  so its scan no longer grows with the dispute's age.
- Gas limits come from estimates (half again, at least 150,000, clamped at the
  EIP-7825 cap); a call that already reverts is not sent; an underpriced
  replacement is retried once. The node logs an error when the batch needs
  more than the signer holds; see the README's funding floor.
- A terminal application's epoch is defended and then held, never staged,
  instead of crashing every node.
- SIGTERM stops the node like Ctrl-C; a second signal exits at once.
- SQLite commits sync fully, and release builds keep overflow checks.
- Logged RPC errors no longer quote the endpoint URL, which often carries an
  API key.
- The RPC client keeps reqwest's defaults apart from a 20 s timeout, HTTP/2
  keep-alive PINGs and a 60 s idle timeout. A rate-limited request is resent
  at most twice, never waiting over 5 s, and never for Infura's result-count
  rejection, which the log fetch splits instead.

### For developers

- Renamed or removed recipes: `measure-constants` is
  `measure-level-constants`; `prt-contracts::measure-gas` and
  `rollups-contracts::measure-prt-leaf-gas` are `just measure-prt-gas`; the
  `clean-*` recipes are `programs::clean PROGRAM`, one `clean` per contracts
  project and the root `clean`; the e2e entry points are `just e2e`,
  `just e2e-smoke` and `just e2e-logs`.
- Also removed: the Docker dev environment and its recipes (`setup-docker`,
  `prepare-docker-context`, `run-dockered`, `exec-dockered`),
  `update-submodules`, `check-rust-workspace`, `test-prt-timeout-boundaries`,
  the per-scenario `test-rollups-*` recipes (use `just e2e`) and the
  per-module `doctor` recipes (use `just doctor`).
- The honeypot image is an opt-in build from a pinned ref:
  `programs::build-honeypot-snapshot` is `programs::build-honeypot`. Docker is
  needed only for `just test-kms` and the honeypot image.
- Each worktree's devnet needs one rebuild:
  `just rollups-contracts::build-devnet`.
- `build-devnet` now deploys a three-level test table through a test-only
  provider (`TableTournamentParametersProvider`), the one CI and local tests
  run; `DEVNET_GEOMETRY=canonical` deploys the production contracts and
  geometry, as the release's `-anvil-` asset does. That asset's clocks assume
  12 s blocks and no censorship slack: an epoch settles no sooner than 700
  blocks (140 minutes) after it seals, and a leaf join gets 600 blocks to
  build its commitment. A dense two-level leaf takes tens of minutes to
  build, so on a devnet that mines faster an honest node can run out of
  clock.
- The measurement tool is the node crate's example, `cargo run --example
  measure`, which the `just measure*` recipes run; release builds no longer
  compile it.
- `just test-node-harness` runs the anvil harness and the other anvil tests
  in parallel.
- `just test-lua-client` also checks the Lua client's event layouts against
  the compiled `ITournament` ABI, so it now needs `forge`, `jq` and the PRT
  contract dependencies (`just prt-contracts::install-deps`).
