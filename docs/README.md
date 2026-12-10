# PRT knowledge base

Prose documentation for things the code cannot say on its own: protocol
invariants, the assumptions the contracts make of the parties around them,
and design rationale. Code-level detail belongs in code comments;
agent-facing directives belong in [`AGENTS.md`](../AGENTS.md). The code is
the source of truth, and these files state invariants and reasons, not
restatements of code structure.

What these documents state, and what they leave out. They state what the
contracts define (the game, the commitment, the clocks, the bonds) and what
the contracts require of the parties around them: an honest participant, the
application, and the consensus contract that creates a root tournament. They
do not say how a validator client or a consensus contract meets those
requirements; that is documented with the consumer, and a document here does
not depend on one there. The reason is who can falsify what: a document
lives with the code that can make it false, and nothing in this repository
can make a statement about a client true, or notice when it stops being
true. Where an argument here needs a fact about a client, it states the
requirement, and gives a measured figure as dated evidence that names what
measured it. What would reopen this: a client or a consensus contract coming
back to this repository, where its tests could hold such a statement; or a
requirement that cannot be stated without describing one client's design,
which would mean the contracts assume that client and should say so.

Reading order for newcomers:

1. [glossary.md](glossary.md) - the vocabulary (ustep, meta-cycle,
   dangling commitment, ...).
2. [dispute-game.md](dispute-game.md) - the implemented tournament: its
   lifecycle, clocks, recursive disputes, economics, and where it differs
   from the papers.
3. [computation-hash.md](computation-hash.md) - what a commitment is: the
   coordinate, the transition behind each leaf, and the levels.
4. [dimensioning.md](dimensioning.md) - the trust model and the
   worst-against-average rule; the reasoning behind every clock, span, and
   constant.
5. [build-system.md](build-system.md) - how the pieces are built and wired,
   what a consumer writes to depend on a release, and the version pins.

The contracts in depth:

- [prt-delay-bound.md](prt-delay-bound.md) - the derivations behind
  dispute-game.md's delay claims: traces, the finite-state model, the
  two-level bound and the attack that meets it.
- [prt-refund-accounting.md](prt-refund-accounting.md) - the work reserve,
  population, terminal payment, and conservation argument.
- [prt-contract-testing.md](prt-contract-testing.md) - which suite owns
  what, configuration independence, oracle design, and coverage discipline.
- [runbooks/prt-refund-gas-calibration.md](runbooks/prt-refund-gas-calibration.md)
  - the procedure for measuring action allocations and tracing their effect
  into bonds and addresses.
- [runbooks/release.md](runbooks/release.md) - the order of a release and
  of the live deployment after it: the signed tag, a draft release, CI's
  archives, publication, the broadcast, the check of the chain.
- [measurements/constants.md](measurements/constants.md) - a dated run of
  the node's measurement tool, which the deployed table is consistent with.
  It is not where the table came from.
- The [PRT paper](papers/prt.pdf) and the [Dave paper](papers/dave.pdf).
  Neither matches the implemented variant exactly; see
  [dispute-game.md](dispute-game.md#relationship-to-the-papers).

Internal reviews live under [reviews/](reviews/README.md). They are frozen
records of their date: they preserve findings and evidence, name paths as
they were then, and are neither current specifications nor third-party
assurance.

To-do: [todo.md](todo.md) is the one live list of agreed work; each item
names the living document that owns its reasoning, and a done item is
deleted. A campaign too large for a few lines may open a plan under
[plans/](plans/), linked from todo.md; when it ends, its lasting invariants
move into the living documents and the plan is deleted. The one active plan
is [audit-readiness.md](plans/audit-readiness.md).

Maintenance: when a change makes one of these files wrong, fixing the file
is part of the change. If a document keeps drifting, that is a sign its
content should move closer to the code (comments, asserts, or tests) or be
deleted.
