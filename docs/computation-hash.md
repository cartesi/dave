# The computation hash

The computation hash (also called the commitment) is the object the whole
dispute protocol argues about. This document defines it: where a leaf sits,
which machine transition produces it, and why the micro-architecture
gymnastics exist. It is the definition a validator client has to reproduce
bit for bit; a client that builds anything else loses disputes it should
win. How a client builds and stores such a tree is the client's own
document.

> Verify claims against the code. Primary sources:
> `src/state-transition/CartesiStateTransition.sol`, solidity-step's
> generated `EmulatorConstants.sol` (under `dependencies/`, through the
> `step/` remapping), `src/arbitration-config/ArbitrationConstants.sol`, and
> the state-transition suites (`test/StateTransition.t.sol` and the
> `*Ffi.t.sol` files).

## Why micro-steps

The Cartesi Machine state-transition function has two layers: the big
machine (RV64GC, implemented in C++ in the emulator) and the
micro-architecture, or uarch (RV64I, small enough to implement in Solidity).
Each big-machine instruction is emulated by a bounded run of uarch
instructions ("machine swapping"). Disputes must bottom out in a single
transition that a contract can verify, so commitment leaves live at uarch
granularity: the on-chain referee only ever executes one uarch step (plus a
few auxiliary state mutations described below).

## The meta-cycle coordinate system

A position in an epoch's computation is a 92-bit integer called the
meta-cycle, carved into three fields. The field widths are the emulator's
rollup constants, which solidity-step generates into `EmulatorConstants`:

```
  bits 91..68            bits 67..20            bits 19..0
+---------------------+----------------------+---------------------+
| input index (24)    | big cycle (48)       | ucycle (20)         |
+---------------------+----------------------+---------------------+
  MAX_ADVANCE_STATES     MAX_MCYCLES_PER        MAX_UARCH_CYCLES
  PER_EPOCH = 24         ADVANCE_STATE = 48     PER_MCYCLE = 20
```

Each label is the constant `ROLLUP_LOG2_<label>`.

- An epoch processes at most 2^24 inputs.
- Each input is allotted at most 2^48 big-machine cycles.
- Each big cycle is emulated by at most 2^20 uarch cycles (including the
  reset; see below).

So input index = `meta >> 68`, big cycle = `(meta >> 20) & (2^48 - 1)`, and
ucycle = `meta & (2^20 - 1)`. A width is `k`, a span is `2^k`, and a mask is
`2^k - 1`; keep those concepts distinct when reading or changing coordinate
code, where they are easy to swap.

`CartesiStateTransition` accepts only counters inside this 92-bit epoch span.
It rejects a larger counter before parsing its proof or consulting the data
provider. The adapter also publishes two values of the machine generation it
verifies, both taken from solidity-step's `EmulatorConstants` rather than
pinned locally: `CM_MARCHID`, which step generates from the Cartesi Machine
release it targets, and `UARCH_PRISTINE_STATE_HASH`, the pristine uarch hash
that every uarch reset restores. `ICartesiStateTransition` declares both, so
a client binds them from the interface. They are there for a claimer to
compare with its own emulator before joining: a client built for another
machine generation builds another commitment.

## The leaf sequence

The commitment is a Merkle tree whose leaf at position `m` is the machine
root hash after applying transition `m`. The state before leaf 0 is not in
the tree; it rides along as the commitment's implicit hash and is what
parties implicitly agree on at the start.

Transition `m` is one of three shapes, selected by where `m` falls:

1. Input boundary (`ucycle == 0` and `big cycle == 0`): if the epoch has an
   input at this index, the transition atomically performs:
   - feed the input via a CMIO response, passing the current root as its
     revert root (the send primitive records it in the shadow slot),
   - execute one uarch step.
   If there is no input (the data provider returns a zero root for the
   index), it is just the uarch step, and the proof carries no input bytes.
2. Big-step boundary (`(m + 1)` is a multiple of 2^20): one uarch step plus a
   uarch reset. The step is normally a halted no-op; an unhalted machine whose
   uarch counter is already maximal instead reports cycle overflow and is also
   unchanged. The reset itself substitutes the recorded revert root if the big
   machine yielded rejecting the input (see below).
3. Anywhere else: a single uarch step.

On-chain, `CartesiStateTransition` selects these three shapes explicitly. An
input boundary optionally calls `SendCmioResponse` and then `UArchStep`; a
big-step boundary calls `UArchStep` and then `UArchReset`; every other position
calls only `UArchStep`. Each branch requires the access-log proof buffer to be
consumed completely before returning its root, and an input boundary with no
input rejects any input bytes. Given a data provider that binds the input
bytes, as `IDataProvider` requires, a valid proof therefore has exactly one
length (the leaf refund meters it). The adapter uses the counter only to
select the shape and the input index, so a counter error that keeps the shape
is invisible to it; the composition is pinned at the shape boundaries instead
(`test/TournamentStateTransitionExtremesFfi.t.sol`). Under any in-table
geometry an input-window opening is a leaf child's position zero, since every
leaf tile divides `2^68`, so the agree state at an opening is always the
child's `initialHash`.

Inside one big cycle, the uarch typically halts long before spending its
2^20 budget. The remaining slots are padded by repeating the halted state
hash, so every big cycle contributes exactly 2^20 leaves. After the machine
yields for the last time in an input window (or halts), the remaining big
cycles idle - but only their boundaries repeat the final state. The yield
and halt flags gate the big machine, not the uarch: stepping the uarch of an
idle machine churns the emulated interpreter's own bookkeeping (it checks
the flags and declines to execute, a few dozen usteps) until the uarch
halts, and the closing ureset restores the base hash exactly. Every idle big
cycle therefore contributes one identical churn-and-reset leaf pattern; at
strides of a big cycle or coarser this collapses to a repeated constant,
while uarch-stride commitments carry the pattern itself. Padding is what
makes the tree geometry fixed while real computation lengths vary.

All of this assumes the deployed step's pristine uarch at every big-cycle
boundary. The closing reset rewrites the uarch region to it, so only the
template can break the assumption, and the template is the trusted app
developer's (dimensioning.md). Every practical builder relies on it twice:
it runs the big machine for whole cycles without stepping the uarch, and it
lets one idle span stand for every later one. A template with custom uarch
code is outside the model: on such a case of the emulator's v0.22 release
corpus, `uarch-near-limit-tail`, Solidity and a client gave different roots,
and since v0.23 the emulator's uarch collector and its CLI refuse a uarch
that is not pristine. A template is a big-cycle boundary, so a client is
expected to refuse one whose uarch state does not hash to
`UARCH_PRISTINE_STATE_HASH` before it joins anything.

### Toy picture

Scaled-down epoch: 2 inputs per epoch, 2 big cycles per input, 4 uarch
slots per big cycle (production: 2^24, 2^48, 2^20).

```
meta-cycle  0   1   2   3   4   5   6   7   8   9  10  11  12  13  14  15
          | u   u   u   uR| u   u   u   uR| u   u   u   uR| u   u   u   uR|
          +---- big 0 ----+---- big 1 ----+---- big 0 ----+---- big 1 ----+
          +------- input window 0 --------+------- input window 1 --------+
            ^                           ^   ^                           ^
            add-input 0 + revert root   |   add-input 1 + revert root   |
                         reset substitutes on reject   reset substitutes on reject
```

`u` = uarch step, `uR` = final uarch step + uarch reset. The final step is
normally halted; uarch-cycle overflow is also a valid identity step.

## Checkpoint and revert

Rollups semantics require rejected inputs to leave no trace: the machine
state must roll back to what it was before the input was fed. Off-chain
that is easy (reload a snapshot). On-chain it must be provable, which is
the trick:

- The emulator reserves a dedicated memory slot for the pre-input root hash
  (its `AR_SHADOW_REVERT_ROOT_HASH_START`, which step generates as
  `EmulatorConstants.REVERT_ROOT_HASH_ADDRESS`).
- At each input boundary, `send_cmio_response` receives the current root as
  an argument and records it in that slot as part of the same logged
  operation that delivers the input. There is no separate checkpoint write
  or proof.
- When the machine yields with reason REJECTED - and only then - the
  uarch reset reads the recorded hash and replaces the entire machine root
  with it. State restored, provably, inside the reset log. An EXCEPTION or
  unexpected manual yield keeps its terminal state; halt and mcycle overflow
  with no manual yield pending are terminal as well. Sending a later advance
  response to any of those states is a provable no-op, so every
  window-opening transition remains defined. The step reads only the pending
  yield, never the halt flag or the input budget: an RX_ACCEPTED yield on the
  budget's last cycle (mcycle == imcyclemax), or on a template preset halted,
  is not terminal - the next advance response is delivered - and an
  RX_REJECTED one still reverts. Delivery renews the budget unless it is
  saturated at 2^64 - 1, where the fed machine is an overflow fixed point.

The logged reset returns the canonical substituted root but leaves a
physical emulator with only its uarch reset, so a client that keeps running
that emulator has to reload the pre-input state itself.

The Solidity side reads the slot address from step's generated
`EmulatorConstants.sol`, and `EmulatorConstantsFfiTest` holds it, with every
other generated constant, to the installed emulator.

## Tournament levels and strides

Nobody can build (or store) 2^92 leaves. The dispute is split into levels;
`src/arbitration-config/ArbitrationConstants.sol` holds the deployed table,
two levels. `script/DevnetGeometryDeployment.s.sol` deploys a three-level
test table, small enough for a consumer's tests to play out:

```
two levels (canonical)
level  log2step  height   leaf =                       tree covers
0      38        54       one hash per 2^38 usteps     whole epoch (2^92)
1      0         38       one hash per ustep           one level-0 stride

three levels (devnet test table)
level  log2step  height   leaf =                       tree covers
0      44        48       one hash per 2^44 usteps     whole epoch (2^92)
1      27        17       one hash per 2^27 usteps     one level-0 stride
2      0         27       one hash per ustep           one level-1 stride
```

Invariants: `log2step[i] == log2step[i+1] + height[i+1]`, and
`log2step[0] + height[0] == 92`. A level's tree refines exactly one leaf
stride of its parent. Only the leaf level (stride 0) reaches individual
uarch steps, where the on-chain state transition can verify one transition.

A level of stride `2^k` samples the end of each stride: leaf `q` of a tree
that starts at meta-cycle `S` is the root after transition
`S + (q + 1) * 2^k - 1`. A child starts at the first meta-cycle of its
parent's divergent stride (`Commitment.toCycle`), its implicit hash is the
state before that meta-cycle, and its last leaf is the parent's divergent
leaf.

## Nested leaves are novel

A level-(i+1) tree refines one leaf stride of its parent: its leaves
sample the INTERIOR of that gap, at points the parent never touched.
The gap's initial state is shared but is not a leaf - it is the
implicit hash, the agreed state the match sealed on. The final leaf
is shared (the parent's next sample; joining proves consistency with
it). Every interior leaf is novel: never computed before, and not
precomputable, because the adversary picks which of the parent's
gaps gets disputed and the gap count makes precomputation
meaningless. Level 0 is the only level whose leaves can pre-exist, and
only because a client that follows the inputs can compute them while the
machine runs anyway, priced by the root slowdown budget.

Consequently a nested join costs, irreducibly, one full replay of the
gap computing every leaf at the child stride - in any client
architecture. A client can choose what it keeps of that build and what it
recomputes on deeper descents; that is a disk-against-recompute trade below
the root, never a cheaper root.

This is the most-confused fact in the system, its designers included.
The trap's mechanism: every path
anyone ever observes is cheap - level 0 answers from what was computed
while the inputs ran, repeated queries answer from a cache, test workloads
are benign - so intuition generalizes "roots come cheap" downward and "we
have these leaves already" sideways. Both generalizations are wrong: the
precomputed leaves exist only at level 0, and a cache only ever holds
leaves of divergences already visited (a restart-resume aid, never a
dimensioning input). The path that sizes the system - a cold build over an
adversary-chosen gap - is the one path that never occurs unless
deliberately constructed. When pricing dispute costs, always price
the cold path; dimensioning.md says which case (worst or average) each
dimension takes and why.

## Authority and oracles

Solidity (`CartesiStateTransition` over solidity-step) is the authority for
one transition. Every validator client computes the same leaf sequence by
its own means, and a divergence between a client and the contract means a
correct participant loses a dispute it should have won. A divergence between
any two implementations is settled by proving the transition through
Solidity. Agreement alone is not evidence: at an input-budget seam a client
and an earlier release CLI once agreed and were both wrong.

This repository does not check any client. Its own suites check the adapter
against the emulator: `test/step/cli_proofs.lua` asks the release CLI for
the transition at a position of the yield image's epoch, and
`test/step/constructed_proofs.lua` builds small hand-made machines with the
emulator's Lua module where the CLI cannot. The emulator is therefore the
oracle of these tests, not an independent implementation of the contract's
rule, and where the release CLI disagrees with the step it cannot be asked.
The step wins, and the case is a hand-built vector instead of a CLI answer
(observed on v0.23.0):

- A uarch at its last cycle with the halt flag clear: the CLI refuses the
  machine, where the step defines an identity step.
- The first position of an input on a machine that has halted or thrown: the
  CLI logs no delivery of the input, where the adapter requires one. The
  states before and after agree, so the commitment does; the proof does not.
- A template preset halted with an RX_ACCEPTED yield pending: the CLI does
  not deliver the input, where the step does, and the state after differs
  (todo.md, Upstream). The step's state is the one a tournament enforces,
  so a commitment has to hold it at that leaf: a client that takes the
  state from the CLI's run there commits to a leaf no proof wins.

Since v0.22 the emulator's collector and its CLI follow the step at both
input-budget seams, and an oversized input is a no-op on both sides. Since
v0.23 they refuse a uarch that is not pristine, and a uarch that halts on
the step reaching `UARCH_CYCLE_MAX` reports the halt (the step changed with
them).
