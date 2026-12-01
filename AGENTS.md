# Dave - agent context

Dave is Cartesi's permissionless, interactive fraud-proof system, currently
implemented on top of the Permissionless Refereed Tournaments (PRT) algorithm.
This repository holds the on-chain dispute contracts, two off-chain clients
(the Rust validator node and the Lua test client), the Cartesi Machine
integration, and the test infrastructure that ties them together.

> The code is the source of truth. The papers, the comments, and these docs
> have drifted before and will drift again. Where they disagree, trust the
> code, and prefer verifying a claim over relying on any document's specifics.

## Instruction scope

- This root file applies to the whole repository.
- Before editing, look for a nested `AGENTS.md` on the path to the target. Root
  and nested instructions accumulate; the nearest file wins only when rules
  conflict.
- Keep nested files for real trust, semantic, or tooling boundaries. They should
  route agents to sources of truth and local gates rather than duplicate a
  subsystem specification.
- `CLAUDE.md` files are compatibility shims that import the adjacent
  `AGENTS.md`. Do not maintain a second set of instructions in them.

The current nested boundaries are `prt/contracts/AGENTS.md`,
`cartesi-rollups/contracts/AGENTS.md`, and `machine/AGENTS.md`.

## Repository map

```
prt/contracts/       Solidity dispute contracts - SECURITY-CRITICAL trust
                     boundary. Deep context in prt/contracts/AGENTS.md.
prt/client-lua/      PRT Lua client: e2e sybil actor and executable oracle
                     for commitment construction.
test/e2e/            Lua-orchestrated end-to-end tests. Spawns the real Rust
                     node plus dishonest sybils against anvil.
docs/papers/         The original PRT and Dave papers. Dave's successor
                     tournament algorithm is not implemented here; the current
                     clock design adopts its base-layer censorship model.
cartesi-rollups/
  contracts/         Rollups consensus contracts (DaveConsensus, app
                     factory) - SECURITY-CRITICAL trust boundary. Deep
                     context in cartesi-rollups/contracts/AGENTS.md.
  node/              The rollups node, a single crate: worker modules
                     synchronize through the database and storage transaction
                     boundary; the dispute engine lives in the
                     engine/hero/tournament modules, and the shared
                     primitives (merkle, kms) are folded-in
                     modules, not separate crates.
machine/             Cartesi Machine: emulator + solidity-step submodules and
                     the Rust bindings that link against the emulator. A
                     cross-implementation seam; see machine/AGENTS.md.
test/programs/       Machine images used by tests (echo, yield, opt-in
                     honeypot) and the stress image for measurements.
docs/                The knowledge base. Start at docs/README.md.
```

## What matters where

- `prt/contracts/` is on-chain and trust-bearing. Result-selection defects can
  become consensus failures; clock and accounting defects can break liveness or
  resource bounds. Treat every change as security-sensitive and read
  `prt/contracts/AGENTS.md` first.
- The node (`cartesi-rollups/node/`) is the honest
  validator's sword. A node bug does not break the protocol, but it can
  forfeit a dispute the honest party should have won: wrong commitments or
  missed deadlines lose tournaments. Treat commitment construction and proof
  generation as correctness-critical, not just liveness-critical.
- The Lua client's commitment construction (`prt/client-lua/computation/`) and
  the Solidity state-transition tests double as cross-implementation oracles
  for the Rust code; keep them in agreement. The Lua player is an e2e sybil
  actor, which needs to agree with the node only well enough to steer e2e
  disputes.

## Where knowledge lives

- `docs/dispute-game.md` - the implemented tournament, clocks, recursive
  resolution, refunds, and explicit non-claims.
- `docs/computation-hash.md` - how commitments are built: the meta-cycle
  coordinate system, uarch spans, checkpoints, and revert. Read this before
  touching anything under `cartesi-rollups/node/src/engine/` or
  `cartesi-rollups/node/src/storage/rollups_machine.rs`.
- `docs/dimensioning.md` - the trust model (who may be adversarial) and
  the worst-vs-average dimensioning rule with its reasoning. Read before
  touching clocks, spans, timeouts, or tournament constants.
- `docs/epoch-lifecycle.md` - inputs, epochs, sealing, disputes, settlement.
- `docs/detection.md` - what a detector outside the node must see when the
  tournament's assumptions fail: what the chain alone can say, conditions,
  deadlines, who knows the true state, and the sentry rule.
- `docs/node-architecture.md` - the Rust node's workers, database boundary,
  dispute engine, and known technical debts.
- `docs/test-harness.md` - how the Lua e2e orchestration works and how to add
  scenarios.
- `docs/glossary.md` - the project vocabulary (ustep, ureset, barch,
  meta-cycle, dangling commitment, and the span-vs-mask naming trap).
- `docs/build-system.md` - how setup and builds work, the open bindings
  question, and the resolved emulator-provider policy with its reasons.
- `docs/prt-refund-accounting.md` - the work-reserve and terminal-conservation
  argument.
- `docs/prt-contract-testing.md` - Foundry test ownership and evidence rules.
- `docs/runbooks/` - maintained operational procedures.
- `docs/todo.md` - the one live to-do list; each item points at the doc that
  owns its reasoning.
- `docs/reviews/` - frozen internal review evidence, not current specifications
  or third-party assurance reports.

## Build and test

Requires: git, just, GNU make, foundry, a C++ toolchain, Lua 5.4, Rust, and
the Cartesi Machine. Docker is needed only for `just test-kms` and the
honeypot image. See the root `README.md` and `docs/build-system.md`.

```bash
just doctor           # diagnose build/check readiness
just doctor-all       # include machine images, devnet, and E2E state
just setup            # one-time: submodules, machine provider, contract deps
just build            # contracts + bindings + rust workspace
just check            # THE pre-commit gate: fmt, lints, clippy, unit tests
just test-rust-workspace       # rust unit tests
just test-node-harness         # node tests against anvil; not in check
just test-engine-machine       # node engine on real machines; not in check
just test-smart-contracts      # forge test suites (consensus + prt)
just e2e-smoke                 # e2e: the scenario list CI runs
just e2e echo simple           # e2e: one scenario, here the honest echo node
```

When a build or check fails mysteriously, run `just doctor` before debugging.
For E2E failures use `just doctor-e2e`, or `just doctor-all` for both scopes.
Every diagnosed problem prints its fixing command.

For long commands, prefer `just logged <file> <cmd...>`: it writes the
full output to the file and reports the TRUE exit code. Piping through
`tail`/`grep`/`head` reports the last pipe stage's status and has
laundered real failures into green output more than once.

At the end of a work session, run `just worktrees-sweep` (and
`just rollups-tests::sweep` after reading e2e results): session worktrees
accumulate regenerable bulk - build caches and e2e state - that outlives
their sessions by months. `just worktrees-report` shows the damage.

The Rust workspace does not build with plain `cargo` from a fresh clone: the
Solidity bindings are generated (not committed), so run `just bind` (or any
just cargo recipe) at least once. Any set `LIBCARTESI_PATH` selects an external
Cartesi Machine library (the nix devshell exports one), and the path must be
absolute. Its C API header comes from `INCLUDECARTESI_PATH`, which must also be
absolute when set, or the conventional sibling include directory otherwise.
With `LIBCARTESI_PATH` unset, run `just machine::setup` before Cargo: it
prepares the pinned release sources and incrementally builds the
`machine/emulator` submodule. The sys crate build script is network-free.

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

- Rust is formatted with `cargo fmt` (`just check-fmt-rust-workspace`).
- Solidity is formatted with `forge fmt` (run `just check-fmt` inside the
  contracts directory you touched).
- Match the surrounding code's style and idiom; this is a multi-author
  codebase with history.

## Change discipline

- Inspect the current branch, merge base, worktree status, and relevant history
  before assuming a release line or campaign state. Do not encode volatile
  branch status in this file.
- Keep security-sensitive changes small and reviewable. Separate contract,
  client, deployment, and generated-artifact changes when they have different
  compatibility or validation boundaries.
- Changes to commitment geometry, proof formats, state-transition semantics, or
  deployed interfaces require coordinated cross-implementation validation.
- Treat dated plans and reviews as provenance. Confirm their conclusions
  against current code and living documentation before acting on them.
- Do not write this repository's commit hashes in tracked files; only the
  frozen records under `docs/reviews/` keep the ones they were written with.
  The repository merges by rebase, which rewrites every hash, so one written
  on a branch names nothing on main. Name the change and cite its pull
  request; a record that needs an exact state gives the tree hash
  (`git rev-parse <commit>^{tree}`).
