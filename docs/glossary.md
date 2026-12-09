# Glossary

Project vocabulary, roughly ordered from machine level up to protocol
level. Terms marked (code) appear verbatim in the contracts' identifiers.

## Machine

- big machine / barch: the full RV64GC Cartesi Machine implemented
  by the emulator. One big-machine instruction = one big cycle / mcycle.
- uarch, micro-architecture: the small RV64I machine that emulates one big
  instruction in Solidity-implementable steps.
- ustep: one uarch instruction; the atomic transition the on-chain
  referee verifies.
- ureset: resetting the uarch to its pristine state after it halts,
  committing the emulated big instruction. Counts as the last uarch slot
  of a big cycle.
- uarch span: the 2^20 leaf slots of one big cycle: usteps until uarch
  halt, padding, then the ureset.
- machine swapping: the technique of implementing only the uarch state
  transition on-chain while the big machine provides the real ISA.
- manual yield: the raw `iflags_Y` state. `RX_ACCEPTED` means the machine is
  awaiting the next input; `RX_REJECTED` is restored to its pre-input root at
  reset; exception and unexpected manual reasons are terminal.
- CMIO: the Cartesi Machine I/O mechanism used to feed inputs (advance)
  and read outputs.
- revert-root slot: dedicated machine memory slot
  holding the pre-input root hash. The send-CMIO primitive records it when
  delivering an input, and the uarch-reset primitive consumes it when a
  rejected input must be provably restored. Aliases the emulator's
  shadow-revert-root-hash slot.
- rejected-input substitution: the conditional root replacement performed
  inside uarch reset when the machine yielded RX_REJECTED.
- snapshot: an on-disk serialized machine.
- template machine: the genesis snapshot of an application, from which all
  epochs derive.

## Commitment

- meta-cycle (the adapter's `counter`): 92-bit position in an epoch's
  computation: (input index: 24 bits, big cycle: 48, ucycle: 20). See
  computation-hash.md.
- computation hash / commitment: Merkle root over the epoch's leaf
  sequence; what a validator stakes a bond on.
- leaf: machine root hash after one meta-cycle transition. After the uarch
  halts, the rest of its big cycle repeats the halted state; after the
  machine's last yield in an input window, or a terminal state, every idle
  big cycle repeats one churn-and-reset pattern (computation-hash.md, "The
  leaf sequence").
- implicit hash: the state before leaf 0; carried alongside the tree, not
  inside it.
- stride / log2step (configuration code): leaf granularity of a tournament
  level; a level-k leaf covers 2^log2step[k] usteps. The semantic tournament
  descriptor exposes the same quantity as `log2Stride`.
- height (code): tree height at a level; 2^height leaves per tree.
- input window: the 2^68 meta-cycles one input owns; window k starts where
  input k is fed.
- dense (leaf, span): a leaf-level span over executing big cycles, where
  every uarch step is a distinct leaf, so its build cost scales with
  executed usteps (the density label in measurements/constants.md).
- input-budget seam: the input budget's last cycle (mcycle == imcyclemax).
  An `RX_REJECTED` yield there still reverts at the closing reset, and an
  `RX_ACCEPTED` yield there still takes the next input, because the step
  reads only the pending yield. The emulator's collector and its CLI follow
  the step at both since v0.22 (computation-hash.md, "Authority and
  oracles").
- per-input compute contract: how many big cycles one input may run, a
  trusted-developer promise the clocks are priced against
  (dimensioning.md).
- epoch: the computation one root tournament arbitrates: at most 2^24
  inputs, each indexed within it (`inputIndexWithinEpoch` in
  `IDataProvider`), over the 92-bit counter span `CartesiStateTransition`
  accepts (`CounterOutsideEpoch` past it).

## Tournament (PRT)

- PRT: Permissionless Refereed Tournaments, the dispute algorithm the
  current contracts implement (asynchronous, multi-level variant; neither
  paper matches the code exactly).
- Dave: (a) this repo/system's name; (b) the successor algorithm (see the
  [Dave paper](papers/dave.pdf)) improving PRT liveness - not yet what the
  contracts implement.
- level: dispute granularity tier. Level 0 disputes the whole epoch at
  coarse stride; the final configured level disputes single usteps and its
  clones carry `kind == LEAF`.
- commitment (in a tournament): a joined claim, i.e. a Merkle root plus
  bond, paired into matches.
- dangling commitment: the commitment currently waiting for an opponent in
  a tournament's pairing pool.
- match: a two-commitment bisection duel over their first divergent leaf.
- bisection / advanceMatch: alternately splitting the disputed range in
  half until one leaf transition remains.
- seal: freezing a match at its divergent leaf: leaf matches start the
  proof race; inner matches spawn a child tournament one level deeper.
- nested leaves are novel: every interior leaf of a child tournament's
  commitment is computed for the first time when the dispute reaches
  its gap; no cache or seed can pre-exist it (computation-hash.md,
  "Nested leaves are novel" - the system's most-confused fact).
- un-disputable machine: an application whose reachable computation
  (under some input) the dispute protocol cannot serve within its
  clocks - the naive form loops forever, the subtle form concentrates
  maximally-long uarch instructions. Excluded by assumption: the app
  developer is trusted (dimensioning.md).
- chess clock: per-commitment time budget. Exactly one side runs during
  bisection; both run after leaf sealing; both pause while a sealed inner match
  delegates to its child; and a dangling commitment remains paused.
- clock deadline: the inclusive expiry boundary
  `current >= startInstant + allowance`. Progress that requires a live clock is
  too late at equality; timeout resolution becomes eligible there.
- censorship budget (`C`): one cumulative, non-rechargeable bound on delaying
  the correct participant across a root dispute and all linked descendants.
- responseBudget (G): the inclusion budget of one honest action. As a response
  discount it is non-bankable: applied after each successful bisection
  response, including sealing, it never increases the balance. A winning leaf
  proof or timeout claim earns the same discount on its live cost. A child return
  separately refills its winner by up to `T + 2G`, within the pair envelope.
- maxAllowance: root allowance and structural upper bound for clocks in
  parent-linked tournaments, derived as `C + 2G + (levels - 1) * (T + 2G)`:
  the censorship budget, the root join's inclusion, one inclusion in reserve
  for the action in flight, and one refill per inner level.
  Inner sealing delegates the pair's greater remainder as a shared child
  envelope; no response operation raises a clock toward this bound, and a
  child return refills its winner only within that envelope.
- commitmentBudget (T): time granted to build one inner tournament's
  commitment, the same at every inner level. It belongs with the tournament
  geometry, which is only valid for a `T` at least the one it was generated
  against; a parent refills the winner its child returns by up to `T + 2G`
  (build, join, propagation).
- win by timeout / eliminate by timeout: resolving a match when one (or
  both) clocks run out.
- elimination (garbage collection in the review records): permissionlessly
  removing timed-out matches (`eliminateMatchByTimeout`) and expired or
  no-winner children (`eliminateInnerTournament`), so protocol progress does
  not depend on their claimers. It does not guarantee recovery of every
  bond; a no-winner child has no winning-claimer payment or residual-burn
  path.
- arbitration result: the root tournament's final answer (winner
  commitment and final machine state hash).

## Consumers

- settlement, sentry, claim staging period, guardian, foreclosure: terms of
  the consensus contracts that create root tournaments and act on their
  results (`DaveConsensus`, in rollups-contracts), defined there. The
  documents here use them only to say what the tournament assumes or leaves
  to its consumer.
- sling node: the PRT validator node, a consumer that lives in the sequencer
  repository.
