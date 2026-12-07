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
3. The compiler. Foundry downloads the pinned solc itself except on Linux
   arm64: the pinned Foundry takes that platform's builds from a community
   list frozen at solc 0.8.30, and fails with "version not found in
   artifacts for this platform". There `just install-solc` (part of
   `just setup` and of CI's tool setup) places Solidity's official build, by
   its pinned SHA-256, where Foundry looks for installed compilers, and
   `just doctor` reports a miss. On every platform the recipe fails when the
   compiler pin and the script's disagree, so a compiler bump cannot leave
   Linux arm64 as the only place to notice. It goes away with a Foundry
   whose installer reads the official Linux arm64 list.
4. The Cartesi Machine emulator, as an installed release: its
   `cartesi-machine` executable and its `cartesi` Lua module. It is a test
   tool only. The state-transition suites and the leaf-proof gas witnesses
   replay proofs the emulator logs (`test/step/`), so nothing here builds or
   links it, and no production source depends on it. CI installs the release
   package named in `.github/actions/cartesi-machine`; the doctor warns when
   the local release differs from that one.
5. The yield machine image (`test/programs`, `just programs::build-yield`):
   built with the `cartesi-machine` CLI from a downloaded kernel and rootfs,
   each pinned by SHA-256. It is the one image the suites run.
6. The geometry benchmark (`measure_constants/`, the `geometry` module): an
   emulator-level harness for exploring tournament tables. It is not part of
   `setup` or `check`.

Just is the public dependency graph: a recipe stays inline when it is a
command or a short pipeline, and moves to a script under `script/` when it
branches, loops, retries or checksums. The scripts download every pinned
artifact through `script/fetch.sh`, which keeps a destination that already
has the pin and otherwise fetches to a temporary path beside it, verifies
the SHA-256, and renames it into place (CI's machine-package action installs
its own release package).

## Why the project is at the root

Consumers take this repository as a Soldeer git dependency, pinned to a
release tag. Two observations at the pinned Foundry (1.5.1) decide the
layout:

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
under the installed copy's `dependencies/`.

To deploy PRT's contracts with the compiler settings they were released
with, a consumer runs the scripts from the installed copy
(`forge script --root dependencies/cartesi-prt-contracts-<v> ...`). The
creation bytecode is then the release's, byte for byte, which is what makes
a CREATE2 address computed there equal the published one. Compiling PRT's
sources under the consumer's own profile gives other bytecode and other
addresses.

## Doctor and the image receipt

`just doctor` (`script/doctor.sh`) diagnoses a checkout without changing it:
the tools on `PATH`, that `lua` loads the emulator's module, the emulator
and Forge releases against CI's pins, the compiler on Linux arm64, the
installed dependencies, the kernel and rootfs pins, and the yield image.
The checkers it calls share one exit contract: `0` means healthy, `1` means
a missing or stale setup artifact was diagnosed, and `2` means the checker
could not decide. The doctor reports each verdict with its fix and exits
with the worst one. It calls the checkers directly rather than through Just,
so it stays usable when Just itself is the suspected failure; only the Forge
pin comparison asks Just, and it degrades to a warning.

The yield image carries a receipt (`script/machine-image-fingerprint.sh`):
a digest of the inputs that produced it (the producer script, the emulator's
version and executable, the kernel and the rootfs) and its stored machine
root. `just test-gas` and the doctor verify it, so an image built by another
emulator, or copied and damaged, is reported as stale with the command that
rebuilds it. The receipt records inputs rather than pinning one root hash on
purpose: a pinned root would refuse an image built by a new emulator
release, which is how a new release is tried. The one place that does pin
the root is the gas measurement (`script/measure-prt-gas.sh`), because an
accepted calibration is a statement about one exact image.

## Deployment generations

The public function, event, and error ABI and the ERC-1167 clone-argument
encoding are stable within one deployment generation. An intentional wire
break starts a new generation: a fresh Tournament implementation and
`MultiLevelTournamentFactory`, released under a new tag and named in the
changelog. Existing clones remain bound to their old implementation. No live
dispute or persisted event stream may cross this boundary, so nothing here
carries a dual decoder.

The consensus contracts and the validator clients live in other
repositories and pin a release of this one. A wire or semantic change here
reaches them when they move that pin, and that move is their gate: they run
their own suites against the new release. This repository cannot check them,
and its tests are no evidence of their agreement. What it owes them is a
changelog that says what moved: ABI, events, proof format, geometry, bonds
and addresses.

Storage layout is internal while the contracts have no upgrade or state
migration path and no supported raw-storage client. Test-only probes follow
intentional layout changes. Storage and bytecode hashes
(`just compatibility-hashes`) report implementation and deployment impact
rather than promising equality. Every address is CREATE2 over initcode that
includes the compiler's metadata hash, so any byte change in a deployed
contract's sources, a comment included, moves its address and every address
built from it; the release's deployment-address assets are regenerated with
it.

## Emulator and step versions

solidity-step is generated from one emulator release, and the two must
describe the same machine. The pins that name a machine generation here:

- the step dependency in `foundry.toml` and `soldeer.lock`, and the
  versioned directory name in the remappings;
- CI's emulator package and its digest
  (`.github/actions/cartesi-machine`), which the doctor reads;
- the kernel and rootfs pins (`test/programs/script/download-deps.sh`);
- the `CM_MARCHID` literal in `test/StateTransition.t.sol`;
- the yield image's root hash and the dependency digest in
  `script/measure-prt-gas.sh`; and
- the emulator version the geometry benchmark requires
  (`measure_constants/measure.lua`).

Search for the current version rather than treating this list as
exhaustive. `EmulatorConstantsFfiTest` holds every generated constant of the
installed step to the installed emulator, so a pair that does not describe
the same machine fails by name before any proof is replayed.

Development may pin unreleased upstream commits; a release pins a tagged
solidity-step. Upstream is at arm's length: nothing here waits for an
upstream release, and the asks stand in [todo.md](todo.md). Upstream PR #390
changes the pristine uarch hash and the proof format, so every machine state
hash moves: adopting it is not a pin bump but a new deployment generation,
which every consumer crosses together with its emulator.

## Nix devshell note

The `cartesi-dev` flake devshell (outside this repository) provides every
tool, the emulator release included. Without it, install the tools the
doctor lists. Two things to know either way:

- The doctor compares the local Forge with `FOUNDRY_VERSION` in the
  justfile because formatter heuristics drift across Forge releases
  (observed: 1.4.3 and 1.5.1-dev disagree about an 80-column function
  header in `Match.sol`). When local `check` and CI disagree about
  formatting, align the two versions instead of hand-formatting around
  either. CI's setup reads the pin through `just print-foundry-version`.
- The tests call `lua`, and the emulator's module is built for Lua 5.4. A
  system where `lua` is another version (Debian and Ubuntu prefer 5.1 once
  both are installed) fails inside a test, far from the cause; the doctor
  checks that `lua` loads the module.

## Shell and tooling traps

Collected from real incidents; agents especially, read before debugging the
environment:

- `direnv exec` resolves its command argument itself: a nonexistent path
  reports "not found on PATH" even when given absolutely. Check that the
  file exists before suspecting the environment.
- Pipelines swallow exit codes: `forge test ... | grep ... | head` reports
  the last command's status, not Forge's. Use `just logged <file> <cmd...>`,
  which writes the full output to the file and reports the true exit code.
- `cartesi-machine --store=DIR` does not create DIR's parent directory.
- Background shells inherit the foreground shell's current directory; cd
  explicitly in anything that may run from elsewhere.
- Piped `tail` buffers until process exit; do not wait on it for live
  progress.
- macOS ships bash 3.2, where `set -u` fails on an empty array.
- `forge script` resolves a script path against the working directory, not
  `--root`. Name the script's contract instead, as `script/deploy.sh` does.

## Validation

`just check` is the pre-commit gate and the whole of it: the Solidity format
check, luacheck over the proof wrappers and the benchmark's script, the
build tooling's own tests, and every suite (disputes, state transition,
structured fuzz, gas witnesses). The state-transition and gas suites need
the emulator and the yield image, which `just setup` prepares. Every failed
doctor check prints the command that fixes it; run `just doctor` before
debugging a mysterious failure, especially in a fresh worktree.

## CI

The workflow (`.github/workflows/build.yml`) has one test job,
`prt-contracts`, which installs the tools and the emulator release and runs
`just setup` and then `just check`, the local gate, so the two cannot
drift. `release-contracts` builds `src/` alone and simulates the deployment
on every registered chain, through the same per-chain scripts an operator
runs, so those scripts stay the only chain lists; it runs on every push and
pull request, which lets a change's addresses be compared before a release.
On a tag, `publish-contracts` uploads its three archives to the release:
the contract artifacts, the deployment addresses for Ethereum and Sepolia,
and those for the experimental chains.

Actions are pinned by digest. When renaming a just recipe, grep the
workflow and the two actions first; CI calls recipes by name. Acquisition
belongs in an action or a Just recipe, not in shell copied into the
workflow.
