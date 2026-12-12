# Build system

How the pieces are built and wired, and why. The entry point is the root
`justfile` (`just --list`); the test machine image and the geometry benchmark
are its modules (`just programs::<recipe>`, `just geometry::<recipe>`).

## The pieces

1. Contracts: one Foundry project at the repository root (`src/`, `script/`,
   `test/`, `foundry.toml`, `soldeer.lock`). The next section says why it is
   at the root.
2. Dependencies, through Soldeer (`just install-deps`): forge-std and
   OpenZeppelin from the registry, and solidity-step, the generated on-chain
   uarch state transition, as a git dependency pinned to its release tag
   (the lock records the commit). `src/` and the tests reach it through the
   `step/` remapping. Soldeer keeps an old version's directory after a bump,
   so `install-deps` then deletes every dependency the lock does not name
   (`script/soldeer-prune.sh`, offline): a leftover is no compiler input,
   but it would enter the gas measurement's dependency digest.
3. The compiler. Foundry downloads the solc that `foundry.toml` pins at the
   first build. That holds on Linux arm64 from the pinned Foundry on
   (observed at 1.10.1 in a bare ubuntu:24.04 container, where it installed
   Solidity's official 0.8.38 build; 1.5.1 failed there with "version not
   found in artifacts for this platform").
4. The Cartesi Machine emulator, as an installed release: its
   `cartesi-machine` and `cartesi-machine-stored-hash` executables and its
   `cartesi` Lua module. It is a test
   tool only. The state-transition suites and the leaf-proof gas witnesses
   replay proofs the emulator logs (`test/step/`), so nothing here builds or
   links it, and no production source depends on it. CI installs the release
   package named in `.github/actions/cartesi-machine`; the doctor warns when
   the local release differs from that one.
5. The yield machine image (`test/programs`, `just programs::build-yield`):
   built with the `cartesi-machine` CLI from a downloaded kernel and rootfs,
   each pinned by SHA-256. It is the one image the suites run.
6. The geometry benchmark (`script/measure_constants/`, the `geometry`
   module): an emulator-level harness for exploring tournament tables. It is
   not part of `setup` or `check`.

Just is the public dependency graph: a recipe stays inline when it is a
command or a short pipeline. Logic that branches, loops, retries or
checksums goes to a script under `script/`, where it can be tested
(`script/tests/`) and run without Just. The scripts download every pinned
artifact through `script/fetch.sh`, which keeps a destination that already
has the pin and otherwise fetches to a temporary path beside it, verifies
the SHA-256, and renames it into place (CI's machine-package action installs
its own release package).

## Why the project is at the root

Consumers take this repository as a Soldeer git dependency, pinned to a
release tag. Two observations at the pinned Foundry (`FOUNDRY_VERSION` in the
justfile; made at 1.5.1 and again at 1.10.1) decide the layout:

- Soldeer clones a git dependency's repository root, and `forge soldeer
  install` has no option that names a project in a subdirectory.
- With `recursive_deps = true`, Soldeer installs a dependency's own
  dependencies only when it finds a `foundry.toml` at that root. PRT needs
  solidity-step and OpenZeppelin, so the consumer would otherwise have to
  restate them, at versions that could drift from the ones PRT was measured
  with.

This repository also keeps no git submodule. Soldeer documents that a
recursive install initializes a dependency's submodules, so one here would
be cloned by every consumer (its documented behavior, not exercised here).

What a consumer writes, for reference (the names after `dependencies/`
follow the version string it chooses):

```toml
[soldeer]
recursive_deps = true

[dependencies]
cartesi-prt-contracts = { version = "<v>", git = "https://github.com/cartesi/dave.git", tag = "<tag>" }
```

A consumer with `auto_detect_remappings = false` also writes PRT's own
import prefixes, since Foundry does not read a dependency's remappings
then: `prt-contracts/` to the installed copy's `src/`, and the `step/` and
OpenZeppelin prefixes of this project's `foundry.toml` to the directories
under the installed copy's `dependencies/`. One that imports
`test/fixtures/` also needs the `forge-std-1.17.0/` prefix
`TournamentInspector.sol` imports, to a forge-std of that version.

To compile PRT's contracts under the profile they were released with, a
consumer runs the scripts from the installed copy
(`forge script --root dependencies/cartesi-prt-contracts-<v> ...`).
Compiling PRT's sources under the consumer's own profile gives other
bytecode and other addresses. Both scripts write each address as
`deployments/<chain-id>/<contract>.txt` inside the installed copy, and beside
it a `<contract>.json` with the address and the contract name, deprecated
and kept for clients that still read it (`script/BaseDeploymentScript.sol`):

- `DeploymentScript` deploys the canonical table: the state transition,
  `Tournament`, `CanonicalTournamentParametersProvider` and the factory.
  With `--chain-id` alone and no RPC it computes a chain's four addresses.
- `DevnetGeometryDeploymentScript` (`runThreeLevel`) deploys the three-level
  test table, and only on a devnet. It writes the same names with
  `TableTournamentParametersProvider` in place of the canonical provider.
  On the devnet's chain id `MultiLevelTournamentFactory.txt` therefore
  holds the factory of whichever script ran last, and the other script's
  provider file stays beside it.

`--root` alone does not make the bytecode a release's. A compiler option on
the command line or in the environment overrides the profile and moves all
four addresses with exit 0 (observed with `--evm-version cancun`,
`FOUNDRY_EVM_VERSION=cancun` and `--optimizer-runs 201`). Foundry writes
the compiler input that the metadata hash covers, so a computed address is
known to be a release's only at the Foundry pinned here (`FOUNDRY_VERSION`).
One other version has been tried: when the pin moved from 1.5.1 to 1.10.1,
the two compiled one tree to the same bytecode and computed the same
addresses, in place and from a consumer's installed copy.
"Deployment generations" says what follows for a live network.

## Doctor

`just doctor` (`script/doctor.sh`) diagnoses a checkout without changing it:
the tools on `PATH`, that `lua` loads the emulator's module, the emulator
and Forge releases against CI's pins, the installed dependencies, the
kernel and rootfs pins, and that the yield image is built.
The checkers it calls share one exit contract: `0` means healthy, `1` means
a missing or stale setup artifact was diagnosed, and `2` means the checker
could not decide. The doctor prints each missing artifact with the
command that fixes it, reports a checker that could not decide as an error,
and exits with the worst verdict. It calls the checkers directly rather than through Just,
so it stays usable when Just itself is the suspected failure; only the Forge
pin comparison asks Just, and it degrades to a warning.

The yield image has no staleness check, and the doctor only looks for its
directory. In the step suites that use it, each test takes both of its sides
from the one image, the proof the emulator logs and the states it is checked
against, so an image from another build changes which machine they run on,
not whether the adapter agrees with the emulator. The gas witnesses measure
proofs taken from the image, so theirs is a statement about the image at
hand; the measurement that sets a constant (`script/measure-prt-gas.sh`)
pins the image's root, because an accepted calibration is a statement about
one exact image. What could make the image stale is narrow: its kernel and
rootfs are pinned and the doctor checks them, and `just setup` and
`just programs::build-yield` rebuild it from nothing. Rebuild it after an
emulator bump or an edit to its build script.

## Deployment generations

The public function, event, and error ABI and the ERC-1167 clone-argument
encoding are stable within one deployment generation. An intentional wire
break starts a new generation: a fresh Tournament implementation and
`MultiLevelTournamentFactory`, released under a new tag and named in the
changelog. Existing clones remain bound to their old implementation. No live
dispute or persisted event stream may cross this boundary, so nothing here
carries a dual decoder.

rollups-contracts pins a release of this repository, and a validator client
pins a rollups-contracts release, so a wire or semantic change reaches each
when its pin moves; `AGENTS.md` ("Consumers") says what they are owed, and
its guardrails say why storage layout and bytecode are not part of the wire
contract.

Every address is CREATE2 over initcode that
includes the compiler's metadata hash, so any byte change in a deployed
contract's sources, a comment included, moves its address and every address
built from it; the release's deployment-address assets are regenerated with
it. The metadata also lists every remapping of the project, whether the
contract uses it or not, and Soldeer's remappings carry the version, so a
new version of any dependency moves every address: forge-std, which only
the tests and the scripts import, did when it moved to 1.17.0. A
redeployment that breaks no wire format, such as a provider registered at
a new block time, is not a new generation, and moves the factory's address
all the same.

Deploying PRT on a live network is this repository's act: from a checkout
of the release, through the per-chain wrappers of `script/deploy.sh`, with
no compiler option. A consumer is expected to bind to that deployment, and
so relies on it having happened, rather than broadcast PRT from its own
build. The reason is the paragraph above read from the consumer's side: a
build that drifted (an option, an environment variable, another toolchain)
computes four other addresses, and broadcasting it deploys a second PRT
there without an error. A consumer that only computes the addresses can
check itself, since code at a CREATE2 address means that exact initcode was
deployed: either its build agrees with what is on the chain, or it finds no
code. What it cannot check is that those bytes are a release's. This
reopens if a consumer must deploy PRT on a chain this repository does not
serve: it then needs the published addresses to compare with before it
broadcasts.

`script/deploy.sh` makes that link before anything is sent. A broadcast on
any chain but the devnet's needs `PRT_RELEASE_ADDRESSES`: the `deployments`
directory of the release's deployment-addresses asset, extracted outside
the checkout. The script first runs the operator's own command with nothing
sent, so that the build writes its addresses under the very arguments and
environment of the broadcast, and it broadcasts only if each address is the
release's. An equal address is the same initcode, so nothing else is
compared: a `FOUNDRY_*` variable, a compiler option, an edited source or
another toolchain is refused through what it does to the bytes, and one
that leaves them alone is not refused. Observed at the pinned Foundry
against a local node answering as Sepolia: `FOUNDRY_OPTIMIZER_RUNS=201` and
`--evm-version cancun` each stop with no transaction sent, and the default
build deploys the four contracts. A simulation and a devnet broadcast pass
through as before.

`--resume` is refused on the same chains. Forge then sends the transactions
an earlier run saved and does not run the script again, so the comparison
would pass on this build while another's bytes were sent. Observed on the
same local node with the refusal taken out: a drifted build's broadcast
was interrupted after its first transaction, and `--resume` from the
default build then passed the comparison and deployed the drifted build's
other three contracts. A second `--broadcast` does a resumption's work
through the comparison, because the deployment script deploys only where
an address has no code (`_create2` in `script/BaseDeploymentScript.sol`).
Over a run that did not finish, Forge refuses a plain one and names
`--resume` or `--start-fresh`; with `--start-fresh` it sets the saved run
aside and runs the script again. After an interrupted run that sent the
three contracts still missing, and after a complete one a plain
`--broadcast` sent nothing. The price is verification on an explorer after
the fact, which Forge offers through `--resume`: `--verify` goes with the
broadcast that sends the contracts, and a later one is
`forge verify-contract` for each address.

What the comparison does not guard. It catches our own mistake with a
build and nothing adversarial: the reference is whatever the operator
points at, so it is a release's only if it came from the release's assets
(the script refuses the checkout's own `deployments`, which a build always
agrees with). A `forge script` run by hand, and a consumer's run from its
installed copy, do not pass through it. And it says nothing after the
fact: `runbooks/release.md` gives the order a release and its broadcast
follow and ends at reading the chain for code, and the checks that compare
that code with the release are still owed (todo.md).

## A change that crosses the pin

A change that needs a consumer to change with it cannot land as one change:
the consumers are other repositories, behind their pins. It lands here
first, then in rollups-contracts, then in a validator client, and two steps
let the next repository start before the one above it has released:

- Before any tag, a consumer can pin this repository by git revision: the
  `[dependencies]` line of "Why the project is at the root" with
  `rev = "<commit>"` in place of the tag (observed to install, build and
  deploy at the pinned Foundry, with a local clone as the git source). This
  is how a change is tried against the consensus contracts while it is
  still a pull request here. The repository merges by rebase, which
  rewrites the commit, so a revision pin is for a draft and not for a
  consumer's release.
- Once the change has merged, a pre-release tag here is what a consumer
  pins to release on it. The workflow runs on every `v*` tag and, after
  the test job and the deployment simulation pass, uploads the archives to
  the GitHub release of that tag. It does not create the release: one must
  exist for the tag by then, as a draft (`runbooks/release.md` has the
  order, from the signed tag to the broadcast).

The price is the order itself. A change that crosses the contracts and a
validator client is a pull request in each of three repositories, with a
tag here and a rollups-contracts release before the client can compile
against it.

What a consumer does on its side is the consumer's to say. The sling node's
steps for running against a rollups-contracts tree that no release carries
are in the sequencer repository (`sling/docs/test-harness.md`, "Against
unreleased contracts").

## Emulator and step versions

solidity-step is generated from one emulator release, and the two must
describe the same machine. The pins that name a machine generation here:

- the step dependency in `foundry.toml` and `soldeer.lock`, and the
  versioned directory name in the remappings;
- CI's emulator package and its digest
  (`.github/actions/cartesi-machine`); the doctor reads its version;
- the kernel and rootfs pins (`test/programs/script/download-deps.sh`),
  which an emulator bump need not move, but which feed the image root the
  gas measurement pins;
- the `CM_MARCHID` literal in `test/StateTransition.t.sol`;
- the yield image's root hash and the dependency digest in
  `script/measure-prt-gas.sh`; and
- the emulator version the geometry benchmark requires
  (`script/measure_constants/measure.lua`).

Search for the current version rather than treating this list as
exhaustive. `EmulatorConstantsFfiTest` holds every generated constant of the
installed step to the installed emulator, so a pair that does not describe
the same machine fails by name before any proof is replayed.

Development may pin unreleased upstream commits; a release pins a tagged
solidity-step. Upstream is at arm's length: nothing here waits for an
upstream release, and the asks stand in [todo.md](todo.md). The emulator's
pull request 390 (cartesi/machine-emulator)
changes the pristine uarch hash and the proof format, so every machine state
hash moves: adopting it is not a pin bump but a new deployment generation,
which every consumer crosses together with its emulator.

## Nix devshell note

The `cartesi-dev` flake devshell (outside this repository) provides every
tool, the emulator release included. Without it, install the tools the
doctor lists. Two things to know either way:

- The doctor compares the local Forge with `FOUNDRY_VERSION` in the
  justfile because formatter heuristics drift across Forge releases
  (observed: 1.5.1 and 1.10.1 wrap a chain of calls differently, and each
  rejects the other's output). When local `check` and CI disagree about
  formatting, align the two versions instead of hand-formatting around
  either. CI's setup reads the pin through `just print-foundry-version`.
- The tests call `lua`, and the emulator's module is built for Lua 5.4. A
  system where `lua` is another version (Debian and Ubuntu prefer 5.1 once
  both are installed) fails inside a test, far from the cause; the doctor
  checks that `lua` loads the module.

## Tooling traps

Collected from real incidents in this tree:

- Pipelines swallow exit codes: `forge test ... | grep ... | head` reports
  the last command's status, not Forge's. Use `just logged <file> <cmd...>`.
- `cartesi-machine --store=DIR` does not create DIR's parent directory.
- macOS ships bash 3.2, where `set -u` fails on an empty array; the scripts
  under `script/` run there.
- `forge script` resolves a script path against the working directory, not
  `--root`. Name the script's contract instead, as `script/deploy.sh` does.

## Validation

`just check` is the pre-commit gate and the whole of it: the Solidity format
check, the license header check (every tracked Solidity file carries the
plain `Apache-2.0` SPDX identifier, which the compiler copies into the
contract metadata), the check that no test code reads `block.number` or
`block.timestamp` (prt-contract-testing.md, "Block numbers in test code"),
luacheck over the proof wrappers and the benchmark's script, the build
tooling's own tests, and every suite (disputes, state transition and its
fuzz cases, gas witnesses). The state-transition and gas suites need the
emulator and the yield image, which `just setup` prepares.
Run `just doctor` before debugging a mysterious failure, especially in a
fresh worktree.

## CI

The workflow (`.github/workflows/build.yml`) has one test job,
`prt-contracts`, which installs the tools and the emulator release and runs
`just setup` and then `just check`, the local gate, so the two cannot
drift. `release-contracts` builds `src/` alone and simulates the deployment
on every registered public chain (not the devnet), through the same
per-chain scripts an operator runs, so those scripts stay the only chain
lists; it runs on every workflow run (pull requests, pushes to `main` and
`next/*`, and tags), which lets a change's addresses be compared before a
release.
A last job, `required`, needs those two and fails unless each succeeded. It
is the one check the rule for `main` names (as of 2026-12), so a job added
or renamed here needs no change to the repository's settings: a job a merge
should wait for goes in its `needs`. It runs always, because a job whose
dependency failed is skipped, and GitHub counts a skipped required job as
passed.
On a tag, `publish-contracts` uploads its three archives to the release,
a draft at that point (`runbooks/release.md`):
the contract artifacts, the deployment addresses for Ethereum and Sepolia,
and those for the experimental chains.

Actions are pinned by digest. When renaming a just recipe, grep the
workflow and the two actions first; CI calls recipes by name. Acquisition
belongs in an action or a Just recipe, not in shell copied into the
workflow.
