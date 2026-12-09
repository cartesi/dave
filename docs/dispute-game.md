# PRT dispute game

This document describes the dispute game implemented by this repository's
Solidity contracts (`src/`). It covers tournament structure, lifecycle, clocks,
recursive disputes, and economics. The code remains the source of truth; this
document states the protocol invariants and assumptions that code changes must
preserve.

The implementation of the Cartesi state-transition function is outside this
document. At the leaf level, the dispute game treats that function as the
authority that maps an agreed pre-state and proof to the next state.

The completed 2026-07 internal review, including resolved findings and deferred
leads, is preserved in
[`REVIEW.md`](reviews/2026-07-21-prt-dispute-game/REVIEW.md). That archive is
historical evidence, not an active backlog or a substitute for this description
of implemented behavior.

## Security statement and assumptions

The dispute game is intended to make the correct computation result win while
limiting the delay and cost an adversary can impose. Those properties are
conditional, not absolute.

Safety requires:

- At least one participant joins the correct commitment when a dispute exists.
- A correct participant lands each required transaction within the latency
  bounds the clock budgets assume: the root join within `G` of the root's
  start, each child join within `T + G` of the seal that created the child,
  every other action within `G` of becoming due, and a leaf proof together
  with its fallback timeout claim within `G` of the seal, with the
  adversary's cumulative censorship of those transactions at most `C` across
  the root and its descendants. Each bound is strict: a landing exactly at
  its bound is late. Under those bounds its clocks never expire
  (dimensioning.md, "Honest survival under the budgets"). Read inclusively,
  a one-level table has no slack (a join and a response at exactly `G` lose
  by one block), while two levels keep a margin of `G`.
- The participant can obtain the inputs, machine states, and proofs needed to
  act, and every proof it may need fits one transaction. A sealed leaf that
  nobody proves is decided by the clocks, and a Sybil that joined the child
  first holds the longer one, so an inadmissible proof is a safety failure,
  not a gas matter. The only proof whose size an adversary controls embeds a
  whole input. The leaf-proof envelope assumes inputs of at most 64 KiB
  (`LeafProofEnvelope.INPUT_BYTES`, `test/fixtures/ReferenceProvider.sol`).
  The project that owns the provider is expected to admit no larger input
  and to keep the test that fails if its inputs outgrow the envelope
  (runbooks/prt-refund-gas-calibration.md, "Leaf proofs and the data
  provider"). The consensus contracts state theirs in rollups-contracts
  (`docs/dave-consensus.md`, "What else a change must keep true").
- Commitment hashes and Merkle proofs have their assumed collision and
  preimage resistance.
- The configured state-transition contract and data provider implement the
  intended computation and input history.
- Tournament parameters describe one consistent decomposition of that
  computation.

Liveness and bounded delay additionally require:

- The adversary's cumulative censorship of the correct participant does not
  exceed the one global budget `C` across one root dispute and all of its linked
  descendants; that budget does not reset per transaction, match, or level.
- The application is disputable within the clock dimensioning assumptions in
  [`dimensioning.md`](dimensioning.md).
- The chain time source advances according to the assumptions used to convert
  wall-clock durations into protocol durations.
- At least one externally motivated actor submits required progress and cleanup
  transactions. The protocol does not promise an endogenous validator profit.

Every timer uses an inclusive expiry boundary. A join at the tournament
deadline fails, although existing matches may continue resolving after closure.
A response or seal at the responder's deadline fails, and a leaf proof at either
leaf-clock deadline fails; the selected timeout verb becomes eligible at that
clock boundary. A child winner is no longer usable at its carryover deadline,
when child elimination becomes eligible. A configured duration must therefore
strictly exceed the aggregate block delay before a required progress action. If
a policy input such as `C` or `T` is specified as an inclusive wall-clock
maximum, deployment conversion must add the necessary boundary slack.

A timeout can make an incorrect commitment survive if the correct participant
does not act within those assumptions. Timeout victory is part of the protocol,
not evidence that the surviving computation was executed correctly.

## Relationship to the papers

The [original PRT paper](papers/prt.pdf) is an architectural ancestor, not a
specification of these contracts. The [Dave paper](papers/dave.pdf) describes
a successor liveness design that these contracts do not implement. These
contracts do adopt its base-layer threat model: censorship can be split and
reordered, but its duration is one cumulative, non-rechargeable budget.
Importing that adversary model does not
import Dave's tournament algorithm or delay bound.

| Subject | Original PRT paper | Current contracts |
| --- | --- | --- |
| Participant organization | Teams and tournament bracket | One asynchronous pool with a dangling commitment |
| Pairing | Bracket-oriented | Commitments pair as they arrive and winners re-enter |
| Dispute depth | Paper construction | Recursive, configurable tournament levels |
| Per-match timing | High-level chess-clock model | Stored per-commitment clocks with explicit timeout entry points |
| Economics | Conceptual permissionless incentives | On-chain bonds, partial refund caps, capped winner payment, and residual burn |
| Child disputes | Paper construction | Parent-sealed match creates and links a child tournament |
| Dave liveness improvement | Not applicable | Not implemented |

The paper remains useful for motivation. Claims about callable functions,
pairing order, clock boundaries, bonds, or recursive state must be checked
against the contracts and this document.

## Tournament roles and configuration

Every tournament is an ERC-1167 clone of the same `Tournament` implementation.
Immutable arguments determine its role:

- A root tournament has `level == 0`. It has no contested parent states and its
  result is consumed by rollups consensus.
- An inner tournament has `level > 0`. It inherits two contested commitments
  and final states from a parent match.
- A leaf tournament carries `kind == LEAF`. Its sealed matches are resolved
  with the state-transition contract.
- A non-leaf tournament carries `kind == NON_LEAF`. Its sealed matches create
  child tournaments.

The factory derives that kind from its configured parameter row before
creating a clone. Each clone therefore carries the two facts its behavior
needs: its root-based `level` and its leaf/non-leaf `kind`. The total level
count remains configuration knowledge; it is not repeated in every deployed
tournament or semantic descriptor.

The factory exposes that configuration through `tournamentLevelCount()` and
`tournamentParameters(level)`. A parameter row deliberately repeats the same
`levels` value returned by the count view: both are projections of the
factory's one trusted parameters provider, not independently stored facts.
Supported deployments require that provider to return one stable, coherent
table for the factory's lifetime. Inner-tournament creation reads the selected
row through the same factory view before baking its local geometry and kind
into the new clone.

This factory-wide introspection is for consumers that need prospective
geometry. The acting clients do not copy the total count into every recursive
tournament. They discover children from events and use each child's immutable
descriptor when that child exists. The creation events carry that descriptor
and the join bond derived from it. The factory projects the descriptor from
the clone arguments it encodes and publishes a root's in `TournamentCreated`;
`instantiateInner` returns a child's, which the parent publishes in
`NewInnerTournament`. Both events therefore equal the clone's
`tournamentDescriptor()` and `bondValue()` without a call into the clone.

The canonical provider configures the table in `ArbitrationConstants`: the
two-level `log2step = [38, 0]`, `height = [54, 38]`. The devnet deployment
(`script/DevnetGeometryDeployment.s.sol`), which consumers build their
devnets with, serves the three-level test table `log2step = [44, 27, 0]`,
`height = [48, 17, 27]` instead. Generic and historical Solidity tests inject
their own geometry. A client is expected to compile in no table either, and
to discover, validate, and pin whatever table the factory serves.
The factory selects the immutable tournament kind from
the configured row; runtime leaf behavior does not infer the kind again from
the stride or height.

A test-only table validator
([`TournamentParameterTableValidator.sol`](../test/fixtures/TournamentParameterTableValidator.sol))
makes the shape and budget rules executable: the rows declare one level
count and tile the expected coordinate width down to a zero leaf stride,
every row serves the same response and commitment budgets (each parent
refills a returning winner from its own row), and the root allowance holds
at least the root join, the in-flight reserve, and one refill per inner
level. It accepts a zero response budget. This is deployment evidence, not
runtime validation. In particular, a well-formed Solidity table does not
prove that an off-chain client constructs the same commitments; that
evidence is each client's and is kept with the client.

The generic recursion path is also exercised with a strict test-owned
four-level table
([`FourLevelRecursiveLifecycle.t.sol`](../test/properties/FourLevelRecursiveLifecycle.t.sol)),
`log2step = [3, 2, 1, 0]` and `height = [1, 1, 1, 1]`. That production factory-and-clone trace creates three
nested children, resolves the leaf, and propagates one winner through every
parent. It protects level-independent plumbing; it is not evidence that every
possible table is safe or that the test state sequence is a valid machine
execution.

The factory permits anyone to instantiate root or inner clones. An inner clone
created directly through the factory is an orphan: it is not authoritative for
any parent. A parent accepts only a child recorded in its own
`matchIdFromInnerTournaments` mapping when that parent sealed a match.

`instantiateInner` validates none of its arguments (a level outside the
table reverts only because the canonical provider's lookup does), so an
orphan may look like anything within the table. Level zero gives a root-kind clone with a nonzero nested dispute
and no `TournamentCreated`. An allowance no parent would pass gives a clone
that never closes, and a bond joined there is never recovered; combined with
the factory's nonce-derived addresses, a reorg can put such a clone at an
address a client read earlier. None of this reaches a correct client, which
follows tournaments only from the consensus's `EpochSealed` through each
parent's `NewInnerTournament` and joins only what it has read after
finality. Bounding the
level and the allowance in the factory would remove the two shapes for a
client that does otherwise. That was weighed on 2026-11-10
([second contracts audit](reviews/2026-11-10-contracts-audit/REVIEW.md),
N-03) and left out as machinery for a case the consumers do not have; it is
worth a second look if a third-party client ever joins by address.

Factory construction rejects a no-code tournament implementation, parameters
provider, or state-transition dependency so those wiring errors fail before a
clone is instantiated. The per-tournament `IDataProvider` remains a protocol
dependency rather than a generic code-presence check: test state transitions
may legitimately ignore it, while production correctness depends on its
semantics rather than code length alone.

## Commitment lifecycle

### Join and asynchronous pairing

A participant joins by posting at least `bondValue()` to one tournament and
supplying a commitment root, its final state, and the proof binding that final
state to the last commitment leaf. An inner tournament accepts only one of the
two final states contested by its parent.

There is one dangling slot per tournament:

- If no commitment is dangling, the new commitment waits there.
- If one is dangling, the new commitment pairs with it and creates a match.

The older dangling commitment is `commitmentOne`; the newcomer is
`commitmentTwo`. Pairing does not change either clock balance. It starts the
older commitment's clock and leaves the newcomer paused, so time already lost
by a late join is never restored merely because that commitment finds an
opponent. The same rule applies when a surviving winner re-enters pairing.

Important invariants:

- There is at most one dangling commitment.
- Every live joined commitment is either dangling or belongs to one live match.
- `matchCount` equals the number of live matches.
- A commitment root can be joined only once in one tournament instance.

### Bisection

Each match compares two commitment trees. One clock runs while that participant
must reveal the next children. A valid `advanceMatch` moves the shared
first-divergence frontier one tree level, then switches the turn. A height-`H`
match has exactly `H` eligible responses: `H - 1` advances and one final leaf or
inner seal. If both child subtrees differ, bisection selects the left child,
preserving the first-divergence rule. Each `MatchAdvanced` event publishes the
post-advance segment start position and height, so a finished match's
bisection trajectory survives match deletion in the event history.
`LeafMatchSealed` likewise records the agree state, the divergent position,
and both claimed final states, which `sealedMatch` stops reporting once the
match is deleted.

The stored reveal is deliberately staggered. At the start of a turn, the
waiting commitment's children are already cached. The current revealer opens
its parent to choose the divergent branch, then also opens its selected child.
The selected child from each commitment becomes the next divergence frontier:
the waiting child becomes the next `otherParent`, while the revealer's
grandchildren become the next cached pair. Roles then swap. Conceptually, the
two-tree search descends one level per advance even though each commitment
supplies two adjacent tree openings on its alternating turns.

Commitment one reveals first, and each advance swaps the revealer. The final
response therefore reveals commitment one's subtree and checks its agree-state
proof against commitment one when `H` is odd; it uses commitment two when `H`
is even. This turn derivation, rather than an independent parity convention, is
what justifies the odd/even proof selection.

If the first divergent leaf is `p` and the match still has height `h`, its
running position is the `h`-bit-aligned prefix
`floor(p / 2^h) * 2^h`. Interior right descents add an aligned power of two, so
the position remains even before sealing. Only a final right-leaf seal adds one;
the sealed position's low bit therefore records whether the divergence was in
the left or right leaf. Together with the final revealer, that bit determines
which contested state belongs to each original commitment.

Let a response begin with clock balance `b`, arrive after elapsed time `e`, and
have configured response budget `G` (the `responseBudget` field). The
response is accepted only while `e < b`, and pauses the responder with

```text
b' = b - max(e - G, 0)
```

Thus a valid response discounts at most `G` of that action's elapsed time but
never increases the balance or revives an expired clock. A win (a leaf proof or
a winning timeout claim) is an honest action too and earns the same discount:
the winner is charged its live cost, the time it ran plus any deferred charge,
beyond one `G`. Joining, pairing, eliminating both sides, child propagation,
and bond recovery earn no discount. The one other time grant is the child
return: a parent refills the winner its child returns by up to `T + 2G`
(`commitmentBudget` plus two `responseBudget`s) for building the child's
commitment, joining, and propagating back, within the sealed pair's envelope (see the delay invariants
below).

Important invariants:

- Exactly one clock runs during active bisection.
- Match height decreases by exactly one per valid advance.
- The running leaf position remains inside the commitment tree.
- Child ordering and odd/even height parity preserve commitment-one and
  commitment-two attribution.
- A match cannot advance after it becomes sealable or sealed.

The bisection of one match is logarithmic in that commitment tree's leaf count.
The total delay imposed by many adversarial claims also depends on the number of
tournament levels and repeated winner pairing; it must not be summarized as one
flat `O(log N)` bound.

### Delay, work, and bracket shape

The delay-bound invariants are stated here; their derivations, worked
adversarial traces, and the finite-state model are recorded in
[`prt-delay-bound.md`](prt-delay-bound.md).

- With `K` live commitments in one tournament there are
  `M = floor(K / 2)` live matches and at most one dangling commitment
  (`K = 2M + D`, `D in {0, 1}`). A leaf tournament has at least `M`
  running clocks; stale clock storage for eliminated commitments is not
  part of `K`.
- Every parent pair either has a clock running or has delegated
  population reduction to a linked child tournament. If `S` of the `M`
  parent matches are sealed-inner, the parent-local count is
  `runningClocks >= M - S`, and each of those `S` exceptions has one
  linked child carrying the bounded resolution obligation.
- Recursive propagation may transfer live clock mass within the sealed
  pair but never creates it: the returned child winner replaces the
  selected parent clock with its carried remainder (after post-finish
  deduction) refilled by up to `T + 2G`, capped by the pair envelope,
  `returned = min(carried + T + 2G, max(r1, r2))`, so
  `0 < returned <= max(r1, r2) <= r1 + r2` and
  `returned <= maxAllowance`. The formula holds for every input: a carried
  remainder above the envelope is unreachable (the child's allowance is the
  envelope, and no clock in a child exceeds its allowance, refills from deeper
  returns included) and would clamp to it rather than revert, since a revert
  would block the winner's propagation until the child became eliminable,
  eliminating the correct side with its opponent.
  The refill pays back the build, the join, and
  the propagation, so the number of delegations a correct commitment faces
  does not drain its clock as long as each takes at most `T + G` to join and
  `G` to propagate. The shared maximum is a worst-case pair
  envelope, not side-specific conservation. Pairing never grants time, and
  ordinary same-tournament settlement forgives at most one `G` of the
  winner's own cost without raising its stored balance.
- From any observation instant, a match with live balances `b1` and `b2`
  and `h` eligible responses left reaches resolution (leaf) or local
  seal or timeout deletion (non-leaf) within
  `W_match <= b1 + b2 + h * G`. In a single-level leaf tournament with
  per-clock bound `A`, every match present at instant `t` resolves
  within `W = 2A + H * G`; if joining has closed and permissionless
  cleanup is prompt, `K(t + W) <= ceil(K(t) / 2)`, and iterating gives
  the deliberately conservative bound
  `(2A + H * G) * max(1, ceil(log2(P)))` for `P` commitments of one
  common height. Both statements treat transaction capacity as available
  when needed; finite blockspace is a separate source of wall-clock
  serialization.
- At two levels, a root match whose child `s` claims join is deleted within
  `c0 + W1 * ceil(log2(max(1, s)))` of any instant it is live. `W1` is the
  leaf window, and `c0 = 2A + H0 * G` covers the root bisection and the
  child's joining window together. With `N >= 2` claim postings in the root
  and all its children, and `y = log2(N)`, the root finishes within
  `A + c0 * (2 ln 2) * y + W1 * ((ln 2) * (y - log2(y))^2 + 2y + 0.4)` of
  its start, under the same conditions and for every arrival schedule. An
  attack that funds the later root waves more heavily reaches about
  `y^2 / 2` rounds, twice the balanced construction, and a second argument
  puts the bound's leading constant at the same `1/2`.
- The timeout argument charges each elapsed interval at most once: a
  paused bisection winner inherits the responder's overdue interval,
  while a running leaf winner has already paid for it through its live
  remainder. The win then forgives at most one `G` of that cost.

The executable
[`ConcurrentRecursivePopulation.t.sol`](../test/properties/ConcurrentRecursivePopulation.t.sol)
trace pins one production instance of the recursive accounting: four
parent commitments form two sealed matches, the two linked children
coexist with the same deadline, and each child reduces four live
commitments to one over two timeout waves before propagation re-pairs
the parent winners. It is a fixed balanced-arrival witness, not an
asynchronous upper-bound model. A separate proof-inclusive finite-state
model
([`BoundedOneLevelDelay.t.sol`](../test/properties/BoundedOneLevelDelay.t.sol))
exhausts every schedule in its clock abstraction for a finite box; its
formulas and caveats are recorded in
[`prt-delay-bound.md`](prt-delay-bound.md).

The status of the delay claims is:

| Claim | Scope | Status |
| --- | --- | --- |
| At least `floor(K / 2)` clocks run | Single-level leaf tournament | Exact structural lower bound |
| `K(t + W) <= ceil(K(t) / 2)` | Joining closed, prompt cleanup, available transaction capacity | Conditional single-level bound |
| Root finish within order `W * (log2(N))^2` of its start | Two levels, any arrival schedule, prompt cleanup, available transaction capacity | Conditional two-level bound |
| About `(log2(N))^2 / 2` rounds by funding late root waves | Two-level claim-reservoir construction, counted in rounds | Attack construction, not replayed on chain |
| Balanced `(log2(N) / L)^L` shape | Multi-level claim-reservoir construction | Asymptotic attack construction, not the worst at two levels |
| Delay under finite blockspace or late cleanup, and at more than two levels | Arbitrary recursive arrivals | Open non-claim |

Clock-induced delay and transaction work are different properties. A skewed
arrival schedule can force a correct survivor through a number of matches
linear in the claims, with work proportional to the claims times the
commitment height, but only in a bounded regime. The regime is bounded by
settlement, not by the join window: Sybil pairs formed inside the window can
burn their clocks together and release their survivors one at a time after
closure, and a Sybil-versus-Sybil timeout re-pairs its survivor with the
dangling correct commitment inside the same call. With `A` the allowance,
`h` the height, `G` the response budget and `delta` the survivor's response
latency, about `(A + (h - 2)G) / ((h / 2) delta + G + 1)` claims can meet
the survivor one by one, at two bonds per claim met; on the canonical root
that is about 988 sequential matches at one-block responses and 75 at
`delta = G`, inside roughly one allowance after closure
(prt-delay-bound.md, "Post-closure staggered release"). Beyond that count,
claims add matches logarithmically, so for many claims the work grows like
the delay. Clock conservation prevents
arbitrary refill (a child return refills at most `T + 2G`, within its pair's
envelope), but does not shrink the bounded regime's work. Finite blockspace
can turn that transaction workload into additional wall-clock delay. Bond
dimensioning and operational capacity must cover this resource attack
separately from the chess-clock bound.

### Sealing

At height one, the match identifies the agreed pre-state and the two contested
post-states.

Either seal verifies the agreed-state proof against the final revealer's
commitment.

For a leaf tournament:

- The active side's seal is the final eligible response and applies one
  response discount.
- Both clocks are made running.
- Anyone may submit the state-transition proof.

For a non-leaf tournament:

- The active side's seal is the final eligible response; after its discount,
  both clocks are paused.
- The greater remaining duration becomes the child tournament's initial
  allowance.
- A child tournament is created and linked to the sealed parent match.

After sealing, the current `Match.State` storage slots change meaning:
`otherParent` holds the agree state, `leftNode` holds commitment one's final
state, and `rightNode` holds commitment two's final state. Code must check the
match phase before interpreting those fields. The implementation derives
the uninitialized, bisecting, ready-to-seal, and sealed phases from these
fields; it stores no phase. External readers use the phase-specific views
`bisectingMatch`, `readyToSealMatch`, and `sealedMatch`, each of which
reports the phase it found and fills its struct only in that phase. Sealed
final states are in canonical commitment order (one, then two), whoever
revealed last and whichever branch diverged.

### Resolution and winner re-entry

A leaf proof is available only while neither clock has expired. `winLeafMatch`
checks that timeout status before invoking the state-transition contract. A
successful proof pauses the proven side, charging its leaf-race time beyond one
`G`, then returns it to asynchronous pairing. Once either clock expires, proof resolution
reverts with `CannotAdvanceTimedOutClock`; callers must use the timeout verb
selected by the shared classifier.

This makes proof, single-winner timeout, and double elimination disjoint at one
observation instant. Objective state-transition correctness remains subordinate
to clock viability: a correct commitment that misses its clock can lose by
timeout. The strict verb partition also avoids doing an expensive proof after
the match has already become timeout-resolvable.

Accepted limitation (CF-01 in the
[2026-09-29 clock refill review](reviews/2026-09-29-prt-clock-refill/REVIEW.md)):
a leaf proof in flight when the opponent's shorter leaf clock expires reverts,
and the survivor needs a separate timeout claim. With `d1` the proof's latency
from the seal and `d2` the claim's latency after it, the survivor is charged
`max(0, d1 + d2 - G)` and must outlive `d1 + d2`. The adversary chooses how
often this happens, for a leaf bond or more each, but not the latencies. Each
occurrence can cost up to one `G` of `C` even when both actions land within
their own `G`: the review's trace lost a match at `C = 0` with every inclusion
inside its bound. It costs nothing only if the proof and its fallback claim
together land within one `G` of the seal: the two landings share one
inclusion budget, they do not get one each. The 2026-10-13 campaign's
honest-survival search found that margin to be the binding one of the budget
argument rather than a side case: a Sybil that joins a leaf child one block
before closure, with a clock of one, and seals in the block it is paired
forces the handover at any proof latency of one block or more. The
survival argument's strategy avoids the cost by planning: when the
opponent's leaf clock cannot outlive the proof's latency, claim the timeout
at the opponent's deadline instead of sending the proof
(reviews/2026-10-13-prt-cyber-verification/FINDINGS.md, L-11). A client has
to plan that choice to avoid the cost.

Why the handover stays. This is a judgment made on 2026-11-10 with the
[second contracts audit](reviews/2026-11-10-contracts-audit/REVIEW.md) (N-01)
in hand: an argument to re-run when a premise moves, not a rule. That audit
executed the limitation at the deployed two-level formula with `C = 0`: two
occurrences, every landing inside its own `G`, and the root reported a wrong
winner. It also showed that occurrences repeat after closure. A Sybil that
joins a leaf tournament in its last `G - 1` blocks holds a clock that
in-time responses never reduce; it can be parked as the paused side of
another Sybil's match and released against the correct commitment by the
leaf proof that ends that match. The first occurrence in a leaf tournament
costs one leaf bond, each further one about three (the parked Sybil, its
holder and the holder's partner). Planning the claim saves the proof's
wasted latency, but the claim cannot land before the opponent's deadline
and is charged from the seal, `r + d2 - G` for an opponent clock `r`, so the
cost is zero exactly under the joint bound.

The argument weighs three things:

- The correct side loses only lateness. An occurrence charges at most the
  amount by which the proof and the claim together overrun one `G`, never
  more than `G - 2` blocks, and nothing when they fit. That is the one delay
  ledger of dimensioning.md: a proof that late would draw the same blocks
  from `C` with no Sybil involved. The sling node's design, as it stood
  when it left this repository (2026-12), put its two landings at about 20
  to 22 of Ethereum's 25 blocks (one poll, preparation dimensioned to half
  of `G`, inclusion): an estimate, not a measurement.
- The adversary pays bonds for every one of those blocks. Draining a week
  of `C` takes about 2,200 occurrences at the maximum overrun: about 6,600
  leaf bonds, 3,400 ETH, at three bonds each, and no less than 1,100 ETH if
  a single bond bought each occurrence. Smaller overruns raise the price in
  proportion, and bonds do not shrink where gas is cheap. By the reference
  price rule of dimensioning.md that is a door, not a wall.
- A guard would change the trust boundary to close it. Three were
  considered. Accepting a leaf proof while the proven side's own clock is
  live removes the handover in a few lines, with the same winner and the
  same charge, but gives up the partition in which one classification
  enables exactly one verb at any block; the views, the model-based tests
  and this document lean on that partition. Making the leaf an ordinary
  turn, where the seal switches the clock and only the side to move may
  refute the other's leaf, removes the two-clock race altogether, at the
  price of the sealed-leaf events, every client's planner and a fresh
  review of the phase. Charging the claim from the opponent's deadline keeps the
  partition and still wastes the reverted proof.

What would reopen it: a deployment with real value whose `C` is hours
rather than days; measurements showing a client's proof and claim together
approach `G`; a way to stage occurrences for less than a bond each (a
sub-`G` clock without a late join, or parking without a holder); a
reference price that rises to the handover's, which would leave the
handover the cheapest loss the model accepts; or a redesign of the leaf
phase for another reason, where the single-turn leaf is the form that has
no handover. On the devnet kind (`C = 0`) the trace needs the correct side
nearly `G` late twice in a row, which a local chain does not produce.

A non-leaf match resolves when its linked child finishes:

- If the child has a winner within its carryover window, that winner propagates
  to the parent, carrying its adjusted remaining clock.
- If the child has no usable winner and is eliminable, both parent commitments
  are eliminated.

A timeout resolution has one of three effects:

- Commitment one survives after any phase-dependent deferred charge is
  subtracted.
- Commitment two survives after any phase-dependent deferred charge is
  subtracted.
- Neither has enough time to survive, so both are eliminated.

The charge depends on the legal match phase. During active bisection the
prospective winner is paused, so the expired responder's overdue duration is a
deferred interval in which timeout cleanup could itself have been censored. The
paused winner survives only when its stored remainder is strictly greater than
that charge; equality eliminates both commitments. During a sealed leaf both
clocks are already running, so the survivor's live remainder has paid for the
elapsed interval and the deferred charge is zero. Survival is decided on this
full cost; the survivor's stored clock is then charged only the cost beyond one
`G`, since the claim is an honest action. When the allowances differ,
the shorter clock's deadline begins a single-winner window that lasts through
the block before the longer clock's deadline; at the longer deadline both are
eliminated.

| Phase | No expired clock | Exactly one expired | Both expired |
| --- | --- | --- | --- |
| Active bisection | `NONE` | Paused opponent wins iff its remainder is greater than responder overdue; otherwise eliminate both | Not reachable in a legal pair |
| Sealed leaf | `NONE` | Running survivor wins with zero deferred charge | Eliminate both |
| Sealed inner | `NONE` | Not reachable; both clocks are paused | Not reachable |

The contract cannot identify why cleanup was delayed. Under the threat model, a
responsive correct participant and sufficient transaction capacity make the
permissionless timeout transaction available as soon as it becomes valid. The
model charges any further inclusion delay against `C`; in a real deployment the
same interval may instead arise from ordinary congestion. A
Sybil-versus-Sybil match may remain overdue by choice, but that does not
establish a delay bound for a correct participant.

The two mutating timeout paths and the `classifyMatchTimeout` observer derive
from the same pure four-way classification. The observer reports a nonexistent
or deleted match as absent with outcome `NONE`. It does not validate the
Merkle children needed to settle a winner.

The contract also publishes the first inclusive block at which an unchanged
match reaches the `ELIMINATE_BOTH` arm, and the deadlines that open the
timeout windows before it. `MatchCreated` and every `MatchAdvanced` carry the
current `eliminableAt` and the running responder's deadline;
`LeafMatchSealed` replaces the bisection schedule with the sealed-leaf
schedule, both deadlines and `eliminableAt`. Delegation to an inner
tournament and match deletion cancel the local schedule. For one running and
one paused clock, the boundary is the responder's deadline plus the paused
allowance. For a sealed leaf, it is the later of the two deadlines. A clock's
deadline is the first instant at which its live remainder is zero, the value
`commitmentStanding` reports. Every published instant is a block at which
the timeout classification of the unchanged match changes arm. A later
transition always supersedes the earlier event value. Clients must fold to
the current match state before comparing the schedule with a block number;
filtering historical schedule events directly is incorrect.

The survivor re-enters the same dangling/pairing mechanism. This repeated
pairing is why total delay and total refunds are global properties rather than
properties of one match. Pairing makes the waiting commitment `commitmentOne`,
so only a survivor paired within its own winning call is `commitmentTwo`, and
the gap `eliminableAt - responderDeadline` in that `MatchCreated` is its
post-win allowance. A survivor left dangling becomes `commitmentOne` of its
next match, where the gap is the newcomer's allowance.

## Tournament completion and result

A tournament closes when its global allowance reaches its deadline. It is
finished when it is closed and has no live matches.

If one commitment remains dangling, it is the tournament winner. The root result
includes that commitment and its final state. An inner result additionally maps
the winning inner commitment back to one of the two parent commitments and
carries the winner's remaining carryover allowance, already deducted by the
time elapsed since the child finished.

Root consumers read the result through `tournamentStanding()`: `ROOT_WINNER`
carries the candidate and its final state, and `ROOT_FAILED` marks a finished
root without a winner. Observers of an inner tournament read `INNER_WINNER`
from the same view, which carries the winning candidate, its claimed final
state, the mapped parent commitment, and the first inclusive instant at which
the winner becomes eliminable. That instant is reported only while the winner
stands; once expired the field returns to canonical zero, and the instant
remains recomputable as the finish instant plus the winner's frozen clock
allowance. Parents read one typed `innerResult()` from their
recorded child instead: `WINNER` maps the inner winner back to a contested
parent commitment and carries its remaining carryover allowance as a typed
duration, while `ELIMINABLE` covers both a no-winner child and an expired
winner. Propagation requires `WINNER` and elimination requires `ELIMINABLE`,
so the parent verbs partition exactly.

A child cannot see whether its parent consumed its result. After
propagation it keeps reporting `INNER_WINNER` until the carryover instant
and `INNER_ELIMINABLE_WINNER_EXPIRED` afterwards, while both parent verbs
revert with `MatchDoesNotExist` because the parent's match is gone. A
client decides what remains to do from the parent's match, not from the
child's standing alone.

`commitmentStanding(root)` projects one commitment's raw join record and
clock snapshot: claimed final state, claimer, and either the paused clock's
frozen reserve or the running clock's fixed inclusive deadline. Eliminated
commitments keep their last written clock; liveness stays topological.
Elimination deletes the claimer, as terminal recovery does, so a joined
commitment with a zero claimer is either eliminated or recovered; the
standing views and the match topology tell them apart.

The standing also reports `finishedAt`, the block-number instant when the
tournament became safe to decide: the later of its closure deadline and its
last match deletion. It is canonically zero for `MATCHES_ACTIVE` and
`AWAITING_CLOSURE`, and remains fixed at the exact finish instant for every
terminal standing.

Every join and every match deletion emits `StandingChanged` after its last
effect on these fields: the live match count, the dangling commitment, and,
with no live matches, the finish instant and, for an inner tournament with a
winner, the mapped parent commitment and the instant the winner becomes
eliminable. The instants are prospective: unless a join intervenes, the
views report the tournament finished from `resultAt` and the winner
eliminable from `winnerExpiresAt`. With no live matches only a join can
change any of these fields, and a join emits again, so the latest event per
tournament is the standing a client can schedule against. The number of
these events is the sum of the join and deletion counters. Because anyone
can create a tournament through the factory, a client trusts this event only
from tournaments it reached through the consensus and the parents'
`NewInnerTournament`. A tournament nobody joined emits no `StandingChanged`.
Its standing follows from the descriptor that `TournamentCreated` or
`NewInnerTournament` carries: from the closure instant
`startInstant + allowance`, such a root is finished without a winner and such
a child can be eliminated by its parent.

If no commitment remains, the tournament has finished without a winner. A
root in that state reports `ROOT_FAILED` and carries no result. A consumer is
expected to take none from it; what it does instead is the consumer's
concern (the consensus contracts' statement: rollups-contracts,
`docs/dave-consensus.md`, "What settlement rests on"). A parent may
eventually eliminate a no-winner child.

## Clock model

The current `Time` library uses `block.number` as its instant. Deployment code
converts configured wall-clock durations to block counts using a registered
average block time, the interval of whatever `block.number` counts on that
chain. Therefore a wall-clock statement is only valid when the chain's
`block.number` semantics and the registered conversion agree. On Ethereum a
missed slot adds no block, so missed slots stretch every budget in wall-clock
time and a halt of block production freezes every clock. Registration is
not support. Ethereum Mainnet and Sepolia are the supported deployment
targets: on both, `block.number` counts the chain's own blocks at 12 s slots
and no parent chain charges a data fee, and Sepolia differs by a testnet's
eight-hour censorship budget. The six other registered public chains are
experimental, for the reasons listed below, and the remaining entry is the
local devnet. Refunds price `gasleft` deltas, so on an L2
the parent-chain data fee is not refunded. Deployed budgets are block counts
in an immutable provider: a change to Ethereum's own slot time would scale
every wall-clock budget by the same factor with no on-chain or node signal,
halving `C`, `G` and `T` at six-second slots, so such a change is a trigger
for a redeployment: a provider registered at the new block time, and with
it a new factory address (build-system.md, "Deployment generations").

- OP Mainnet and OP Sepolia register their 2 s L2 block, and Base and Base
  Sepolia their 200 ms one, which `block.number` counts, so the conversion is
  exact while that block time holds. Deployed budgets are block counts, so a
  network upgrade that shortens the block time shortens every wall-clock
  budget already deployed. Base's Denim upgrade did, from 2 s to 200 ms
  (mainnet on 2026-11-05): a table deployed there under the 2 s registration
  runs a 30 s `G` and a 12 minute `T` until it is redeployed. Finality
  against `T`, fee conformance and sequencer censorship are not validated. A
  sequencer that censors and leaves only forced inclusion, hours per
  transaction, consumes `C` at that rate: on the canonical root-to-leaf path
  of 50 honest actions, a correct commitment lands about 14 actions on OP
  Mainnet and 7 on Arbitrum One before `C` is spent, and the eight-hour
  testnets cannot land the root join (reviews/2026-10-13-prt-cyber-verification/FINDINGS.md,
  L-16; the forced-inclusion delays are leads to verify). A forced action
  also earns no refund at all: a deposit transaction's gas price is zero,
  and the refund is priced at `tx.gasprice`, while its sender pays Ethereum
  gas for the call, its data and the L2 gas it buys
  (reviews/2026-11-10-contracts-audit, N-08; read from the OP Stack
  specification and op-geth, not executed).
- Arbitrum One and Arbitrum Sepolia register 12 s: their `NUMBER` opcode
  returns an estimate of the parent chain's block number (Ethereum's or
  Sepolia's), so their deployment arguments, and therefore their addresses,
  equal Ethereum's and Sepolia's. That number moves in sequencer-synced steps
  that `G` must absorb, and the sequencer can hold it back and let it jump; a
  jump charges running clocks like censorship, drawing on `C` (Arbitrum's
  documented behavior, leads to verify). Promotion needs time-conformance
  evidence (TEST-TIME-001) and a client that supports it.

See historical findings PRT-001 and TEST-TIME-001 in the
[`REVIEW.md`](reviews/2026-07-21-prt-dispute-game/REVIEW.md).

Each commitment clock stores an allowance and a start instant:

- `allowance == 0` is the uninitialized mapping value.
- `allowance > 0` and `startInstant == 0` means paused.
- `allowance > 0` and `startInstant > 0` means running.
- Expiry is derived when elapsed running time reaches the stored allowance.

Initialization and running are structural storage states, not topology or
viability checks. Eliminated commitments retain historical initialized clocks,
and an expired clock may remain structurally running even after match deletion.

For a running clock at instant `now`:

```text
remaining = max(allowance - (now - startInstant), 0)
overdue = max((now - startInstant) - allowance, 0)
```

At exact equality the clock is expired and overdue is zero. A paused initialized
clock retains its stored allowance and does not consume time.

No clock can run out before its tournament stops accepting joins. For every live
commitment, the remaining allowance plus the instant it was last paused, or
its run start while running, is at least the tournament's closure: the join
stores exactly the time left until closure, a response charges at most the
time it ran, and a child return stays within an envelope that satisfies the
same bound. So no clock expires before its tournament closes, no timeout
verb is enabled while joins are still accepted, and a child, whose
allowance is its parent pair's larger remainder, never closes before its
parent.

| Live phase | Clock shape | Permitted next transition |
| --- | --- | --- |
| Dangling commitment | One paused clock | Pair with the next eligible commitment |
| Bisecting | Exactly one running, one paused | Advance or phase-aware timeout |
| Ready to seal | Exactly one running, one paused | Leaf or inner seal, or phase-aware timeout |
| Sealed leaf | Both running from the same instant | Proof while status is `NONE`, otherwise the selected timeout verb |
| Sealed inner | Both paused with one linked child | Child propagation or child elimination |
| Deleted match | No live match; historical clocks may remain initialized | None |

Required clock invariants:

- Bisection has exactly one running clock.
- A sealed leaf has two running clocks with the same start instant.
- A sealed inner match has two paused clocks.
- A dangling commitment and a surviving winner are paused.
- A pause charges the time the clock ran plus any deferred charge; a
  response or a win forgives at most one `G` of that cost. No other pause
  forgives time, and none raises a clock above its stored balance.
- Timeout accounting subtracts one elapsed interval from a correct
  commitment's clock at most once.
- A running timeout winner is assigned no deferred charge because its live
  remainder already reflects elapsed time. A paused timeout winner carries
  the expired responder's overdue duration as its deferred charge.
- A winner survives only if it outlives its full cost. Its stored clock is then
  charged the cost beyond one `G`, never raised above its prior stored
  balance.
- Pairing never grants time; a winner that re-enters pairing in its own
  tournament, after a proof or a timeout, gets nothing beyond the win's
  discount.
- Recursive child return may increase the selected side only within the shared
  sealed-pair envelope, by at most `T + 2G` over the carried remainder; it
  remains bounded by `max(r1, r2)` and by the pair's
  post-discount live clock mass.
- A response discount applies only before the responder's original deadline
  and never increases its starting balance.
- Parent carryover cannot create an initialized paused clock with zero time.

The principal time intervals are accounted for as follows:

| Interval | Clock accounting |
| --- | --- |
| Tournament creation to join | Deducted during initialization; for an inner join, refunded by the refill when the child returns the winner |
| Active turn to successful response | Charged to the responder except for at most `G` |
| Responder deadline to active-match cleanup | Deferred to the paused survivor; survival uses the full interval, and the win forgives at most `G` of it |
| Leaf seal to proof or timeout | Reflected in both live remainders; the win forgives at most `G` of the winner's |
| Parent seal through child resolution | Parent clocks pause; the child owns the shared bounded obligation |
| Child finish to parent propagation | Deducted from the carried remainder, then refunded by the refill (up to `T + 2G` for the whole delegation) |
| Dangling wait | Clock remains paused; closure stops new joins, but existing matches and children may delay finish; one slot bounds only the unpaired population |

The canonical parameters provider rejects `maxAllowance == 0` at deployment:
a root with zero allowance would be closed at its creation instant, so
every join would fail with `TournamentIsClosed` before clock
initialization. A zero response budget remains valid and simply applies
no discount. A generic parameters provider is not validated on every factory
read; supported deployments must validate its complete table before use and
must treat it as stable for the lifetime of its factory.

The allowance is derived, never configured directly (derivation in
[`dimensioning.md`](dimensioning.md)):

```text
maxAllowance = C + 2G + (levels - 1) * (T + 2G)
```

Every honest action gets one inclusion `G`, joining a child also gets the
build `T`, and one inclusion is held in reserve for the action in flight: a
response is accepted only while its latency fits the balance and is
discounted only after acceptance, so the balance must hold that latency on
top of the join's lateness, and at the root nothing else does (F-01 in
reviews/2026-10-13-prt-cyber-verification/FINDINGS.md). `ClockBudgets` computes the
allowance, with `responseBudget = G` and
`commitmentBudget = T`, from wall-clock inputs: the deployment's block time and
censorship budget `C`, `G = 5 minutes`, and `T`, which belongs with the
tournament geometry, since a generated geometry is only valid for a `T` at
least the one it was generated against. `ArbitrationConstants.COMMITMENT_BUDGET`
is 120 minutes, double the 60 at which the recorded measurement derives the
canonical two-level table (dimensioning.md says where the table came from).
The devnet deployment keeps a three-level test table, with
clocks of its own stated in blocks, 25 to land an action and 150 to build
(`DevnetGeometryDeployment`). A devnet has no block time of its own, so the
registry models devnets at 1 s: the canonical table deployed there keeps
every other chain's wall-clock budgets when it mines a block per second.
The root allowance holds the
root join's inclusion, the in-flight reserve, and one delegation per inner
level on a correct commitment's active path; each child return refunds its
delegation. On Ethereum mainnet the canonical table gives one week plus 140
minutes. The
`script/measure_constants/` emulator benchmark here, and the sling node's
level-constants generator, show how root slowdown
and the commitment budget determine tournament strides and heights. On Ethereum `G`
is 25 blocks. One root-to-leaf descent with one match at each level spans 92
tree heights and can earn at most 7 hours 45 minutes of discounts, one at each
successful response plus one for the leaf match's win.
Repeated matches receive their own bounded response discounts.

`Clock.pauseAfterResponseAt()` implements the non-bankable response formula.
`Clock.pauseWinnerAt()` charges a winner its live elapsed time plus a
caller-supplied deferred charge, less one response budget, and pauses it. Single-clock operations
that observe elapsed time take an explicit instant, and `MatchClocks` owns the
legal bisection, leaf-race, and inner-seal phase transitions plus the shared
timeout classification. PRT-002 records the original sealed-leaf restoration
defect, PRT-004 the capability-view correction, PRT-009 the former bankable
pairing grant, and PRT-010 the historical proof/timeout overlap. The later
cumulative-censorship correction is recorded in the review archive's
[dated erratum](reviews/2026-07-21-prt-dispute-game/REVIEW.md#erratum-2026-07-23---sealed-leaf-censorship-amplification).
The pre-correction design history and compatibility fence are preserved in
[`CLOCK-DESIGN.md`](reviews/2026-07-21-prt-dispute-game/CLOCK-DESIGN.md);
neither archive file is the current clock specification.

## Bonds and refunds

Joining posts at least one bond to one tournament instance. A participant
following a recursive dispute may have a separate bond locked at each active
level. Any excess join value enters the same pooled balance as the bonds.

Each progress function uses a fixed `gasAllocation`. After the action body, the
`refundable` modifier computes:

```text
units = Gas.TX + Gas.CALLDATA_BYTE * meteredBytes + gasBefore - gasAfter
effectivePrice = min(tx.gasprice, block.basefee + Bond.REFUND_PRIORITY_FEE_CAP)
requestedRefund = min(
    tournament balance before the callback,
    gasAllocation * Bond.WORK_PRICE_CAP,
    units * effectivePrice
)
```

It then attempts to transfer `requestedRefund` to the caller. The balance term,
the action-allocation term, and the measured-work term are independent caps.
`meteredBytes` is `winLeafMatch`'s proof length and zero for every other
action. The state transition fixes that length: it consumes the access logs
exactly, the provider authenticates an input's bytes, and a position with no
input must carry none. Bytes a caller appends to the calldata therefore earn
nothing; metering `msg.data.length` instead would let any caller, a Sybil
included, pad each refund up to its cap.

This is a bounded partial refund, not a guarantee of full transaction cost or
profit. The units are gross EVM work plus a fixed overhead plus the leaf proof
at 16 units per byte (the EIP-2028 nonzero-byte rate), not exact receipt gas;
other calldata, EIP-7623 floor pricing, storage-refund credits, and
chain-specific data or security fees are outside the promise. Proof forwarding
and copying after the snapshot remain inside the measured delta. Priority fee
above 10 gwei is also excluded. The action cap is the action allocation times
50 gwei. When real work exceeds that allocation, its effective reimbursed price
ceiling is below 50 gwei.

Exact reimbursement is not a correctness assumption or an endogenous validator
incentive. Seven action allocations have retained measured ceilings;
`WIN_LEAF_MATCH` uses a documented provisional subsidy selected from the
largest leaf-proof witness: the production Tournament and state transition
on a proof the emulator logs, with a reference data provider whose call costs
a stated allowance
([`prt-refund-gas-calibration.md`](runbooks/prt-refund-gas-calibration.md),
"Leaf proofs and the data provider"). That witness covers the envelope it
declares, the largest input and the provider allowance, but it is not a
universal proof-class or whole-transaction ceiling: future state-transition
proof shapes remain outside the claim, and a deployment's own provider is
held to the allowance by the project that owns it. Broader
proof-class calibration is optional. PRT-003 records the review decision and
known limitations;
[`prt-refund-accounting.md`](prt-refund-accounting.md) derives the living
reserve and conservation boundary.

The 2026-10-11 events calibration measured a 5,076,415-unit
whole-transaction diagnostic for its maximum-input witness, which ran
through the consensus contracts' provider (replaced here since by the
reference provider): 30.26% of Ethereum's 16,777,216-unit per-transaction
cap and 8.46% of the 60,000,000 block gas limit observed that day. This
established material admission headroom for that witness, not a permanent
limit over future forks,
proof encodings, or state-transition behavior. The
[`events gas calibration`](reviews/2026-10-11-prt-events-gas-calibration/)
records the comparison, and the runbook requires it to be repeated.

The refund callback occurs after `gasAfter` is sampled, so accepting, rejecting,
or reentrant recipient behavior cannot change the requested value.
`PartialBondRefund.value` records that request whether or not the transfer
succeeds; `success` records whether a nonzero recipient call succeeded, or is
`true` when a zero request skipped the call. Recipient code receives at most
50,000 gas, and its return data is not copied. A zero refund skips recipient
execution and reports success. A failed nonzero callback
transfers nothing and does not revert the completed action; the requested value
stays in the pooled balance and is not reserved for a later retry by that caller.

When a tournament finishes with a winner, `tryRecoveringBond` attempts to pay
the address that first joined the winning commitment one bond plus a tenth of
the balance above it, rounded toward the burn; a balance at or below one bond
is paid whole. The tenth is a defender's bounty funded entirely by forfeited
adversarial reserves: in undisputed operation the balance is exactly one bond
and the bounty is zero. The configured refund caps reserve one minimum join
bond, so an accepting winner recovers at least its bond under the configured
reserve invariant. A height-`h` match has at most `h - 1` advances, and `J`
unique paid joins create at most `J - 1` matches. Before terminal recovery,
the balance is therefore at least one minimum join bond. Only after a nonzero
winner payment succeeds does the contract send the entire post-payment balance
to the zero address. That residual may be zero when every possible match
consumes its complete configured reserve. If the balance is zero, recovery
skips the recipient call and completes defensively. Nothing invokes recovery
automatically; it is an explicit, permissionless call, and no tournament
progress path depends on it.

A commitment root can be joined only once, so copying the correct root first
intentionally claims that capped recipient slot; all progress and defense
operations remain permissionless. Eliminated claimers lose their terminal
payment claim. `Bond` derives the minimum join bond from the configured
match-work reserve: the manual gas table and the leaf or non-leaf role determine
the terminal maximum, tournament height determines the advance count, and the
work-price cap converts that allocation to Wei. Eliminating timed-out matches
(`eliminateMatchByTimeout`) and expired or no-winner children
(`eliminateInnerTournament`) advances matches and parent tournaments, but
does not imply that every child balance is settled. A
no-winner child has neither a winning-claimer payment nor this residual-burn
path, so its balance remains locked absent another mechanism.

Successful recovery deletes the winning claimer, and later calls return `true`
as no-ops. This also means ETH forcibly sent after recovery remains stranded;
the burn rule covers the balance present during successful recovery. If a
nonzero recipient payment is rejected, recovery returns `false`, burns nothing,
and preserves both the claimer and the full balance for retry. This idempotence
and retry behavior are required because recovery is permissionless. Parent
propagation deliberately does not settle the child balance: no terminal
payment rides a tournament progress path, and the one value call on such a
path is the bounded refund to the caller after every effect, so a winning
claimer's callback cannot interfere with progress. A consumer that reads the
result must keep the same rule: no bond recovery on the path that consumes
it (the consensus contracts' statement: rollups-contracts,
`docs/dave-consensus.md`, "What settlement rests on").

Terminal recipient code has the same 50,000-gas execution ceiling and no
return-data copy. An EOA, delegated EOA, or smart-wallet receive path that
cannot complete within the ceiling cannot receive through this interface.
Fixed call overhead is outside the recipient ceiling, and EIP-150 may reduce
forwarded gas in an under-gassed outer call.

Bonds are intended to provide Sybil resistance, not an endogenous validator
incentive. The model assumes validators defend applications they value. A full
residual sweep would conflict with that model: an attacker could claim the
deterministic correct root first, fund incorrect claims, let a correct validator
perform permissionless defense, and recover the losers' residual pool through
the winning claimer slot. The capped payment and the nine-tenths residual burn
preserve that marginal cost: an attacker in the claimer slot recovers its own
bond plus at most a tenth of the reserves it forfeited, so at least nine tenths
of every recycled campaign's residual is destroyed after legitimate partial
refunds. The contract cannot identify an honest address; it can identify only
the winning commitment and its first claimer.

There is no additional Sybil stake. For a tournament with an accepting winner,
the aggregate losing reserves are either paid as bounded subsidies for
successful dispute work or remain for terminal burning. If an honest validator
performs the work, the attacker's pooled reserve funds that caller. If an
attacker collects a refund itself, the successful action still consumes
Ethereum execution and blockspace. This is not a receipt-exact or identity-level
attacker-cost theorem: refunds go to immediate `msg.sender`, the top-level gas
payer may differ, and the gross measurement can differ from receipt gas.

Under this rule, small repeated vandalism remains possible by design. For
example, two incorrect claims can make one opponent active while the other
waits dangling, serializing the active pair and then a replacement match.
Repeating the construction in sequential epochs creates linear cumulative
disruption for linear forfeited reserves and transaction work. On the
canonical two-level table that example costs two root bonds and buys about
three more allowances of settlement, about three weeks on top of the one
undisputed, with no censorship: each delegation the correct side is forced through holds a
child open for the correct side's own preserved remainder, and the refill
keeps that floor constant (prt-delay-bound.md, "Two-level small-population
prices"). The structural population-window argument applies within one
tournament after joining closes; it is neither exponential deterrence across
games whose clocks reset nor a bound on transaction work.

Required economic invariants:

- A caller cannot withdraw more than the configured refund cap for one action.
- `J` unique paid joins create at most `J - 1` matches, and each match consumes
  at most its configured work reserve.
- Before successful winner recovery, configured refund caps preserve one
  minimum join bond.
- With exact-value joins and an accepting winner, aggregate losing reserves
  are paid for successful dispute work, paid as the winner's one-tenth
  terminal bounty, or burned; the burn keeps at least nine tenths of the
  terminal residual. No positive residual burn is guaranteed when successful
  progress consumes the reserves first.
- Aggregate refunds, terminal payout, and residual burn conserve the actual
  tournament balance and cannot pay or burn the same value twice.
- Failed refund transfers do not corrupt tournament state. A failed terminal
  payout does not delete the claimer or burn any of the retryable balance.
- Recipient execution is bounded and return data cannot create an unbounded
  settlement or action-refund tail.
- Reentrant receivers cannot enter another state-changing operation on the same
  tournament.
- The documented incentive model includes every fee it claims to cover.

## Permissionless cleanup and access

Progress, timeout resolution, child propagation and elimination, and bond
recovery are permissionless entry points. Correctness must not depend on the
original claimer being the caller. Claimer identity controls only the capped
terminal-payment recipient; the residual always goes to the fixed burn sink.

The same openness lets an adversary who orders transactions land an identical
copy of every honest action first. Protocol state is unaffected, and the
copy's refund comes from the pool, but the honest copy reverts at the honest
party's expense, up to the EIP-7623 floor of a maximum-input leaf proof
(about 3.76M gas), with no extra bond for the adversary. The copy still
makes the move, so this is a slow drain on the honest signer, not a loss of
defense; a client can send through a revert-protecting endpoint on L1 as
cost protection (reviews/2026-10-13-prt-cyber-verification/FINDINGS.md, L-06).

Each tournament clone uses its own transient reentrancy lock around
state-changing calls, external ETH transfers, and child interactions. A nested
state-changing call to the same clone reverts with `ReentrancyDetected`. A
payment callback may enter and mutate a different clone whose independent lock
is free, provided the nested work fits the callback gas ceiling. The lock does
not globally serialize tournament instances. Cross-instance child calls remain
trust boundaries and must consume only children linked by the parent.

## Executable specification priorities

The prose invariants that most need an executable form are these;
[`prt-contract-testing.md`](prt-contract-testing.md) says which suites hold
each and what is missing:

- Stateful tournament accounting and legal lifecycle phases.
- Clock conservation, non-amplification of cumulative censorship, and
  timeout-outcome partitioning.
- Exhaustive bisection parity and divergence attribution.
- Parent-child winner and clock carryover.
- Parameter-table shape and recursion beyond the canonical level count.
- Aggregate bond and refund accounting.
- Deployment time-source conformance.

`BoundedOneLevelDelay.t.sol` exhausts the single-level schedules in its
box, and the two-level honest-survival search of the 2026-10-13 campaign
(`test/properties/HonestSurvivalInvariant.t.sol`) composes the clock
rules into the safety claim: with budgets one inclusion below the formula, an
eager correct participant whose actions land within the bounds in the
security statement and whose cumulative censorship is at most `C` is never
eliminated, and a finished root carries its final state, in both
orientations and at `C` of 0, 2 and 5; removing the child-return refill makes
the search fail, as it must. Its argument is in dimensioning.md ("Honest
survival under the budgets"). It is evidence for two levels in a small box,
not a theorem. The second contracts audit (2026-11-10) extended the search
to one to four levels (`MultiLevelHonestSurvival.t.sol`) and added a second
adversary at two and three levels (`DefendedWalk.t.sol`); both are seeded
searches in small boxes. Delay at two levels now has a proof under prompt
cleanup and available transaction capacity (prt-delay-bound.md, "Two-level
bound"). What remains: honest survival as a theorem instead of a search,
delay under finite blockspace and late cleanup, and a recursive argument
that holds for every level count. The finite searches discover and retain
clock schedules; they must not be presented as that general theorem.

A validator node's behavior at the sealed-leaf timeout boundaries is tested
with the node.
