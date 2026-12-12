---
name: contract-change-gate
description: Pre- and post-change gate for production Solidity changes. Use before editing any contract file under src/, and again before declaring the change done.
---

# Contract change gate

The authoritative context is the root `AGENTS.md`: its reading table,
invariants, and guardrails. This skill is the mechanical checklist wrapped
around them.

Before editing:

1. Read the `AGENTS.md` reading-table rows for your change type, and the
   docs they name.
2. Run `just compatibility-hashes` and save the output.

After editing, before declaring done:

1. Re-run `just compatibility-hashes` and inspect EVERY difference against
   the change's intent. Hashes are comparison aids, not approval to update a
   snapshot mechanically.
2. Run the gate, `just check`: it is what CI runs. The focused suites
   `AGENTS.md` lists are for iterating, not for declaring done.
3. Match the change to its required extra evidence (from `AGENTS.md`):
   Clock changes need the one-clock tests, the MatchClocks matrix, and
   Tournament composition; Match changes need white-box representation tests
   and an independent oracle; gas-affecting changes need the
   gas-calibration skill; geometry changes need the whole-table validator.
4. If the ABI, events, errors, or clone-argument encoding changed, stop and
   confirm the task explicitly authorizes a new deployment generation; the
   release job's deployment-address archive then shows which addresses
   moved. If storage or raw Match or Clock
   encodings changed, inspect the impact and update white-box probes without
   treating the old representation as a wire-compatibility promise.
5. Consumers are not checked here. The consensus contracts pin a release of
   this repository, the validator clients pin a release of the consensus
   contracts, and each one's move to the next is where its agreement is
   tested. A change to a state-transition rule,
   the commitment geometry, a proof format, an interface or a deployed
   address goes in `CHANGELOG.md`, so that move is an informed one. Do not
   claim a consumer's agreement from this repository's tests.
