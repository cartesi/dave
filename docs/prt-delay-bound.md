# PRT delay and work bounds

The derivation record behind the delay-bound invariants stated in
[`dispute-game.md`](dispute-game.md#delay-work-and-bracket-shape): the
population and clock accounting, the potential-function bound, worked
adversarial lower-bound traces, the finite-state exhaustive model, and
the two-level bound with the attack that meets it. The code and its property
tests remain the source of truth. The claim-status table in
dispute-game.md governs how far any expression here may be relied on;
this document exists so that the derivations can be checked, not so
that they can be cited as stronger claims than that table records.

Let `K` be the number of live commitments in one tournament. There are
`M = floor(K / 2)` live matches and `D` dangling commitments, with

```text
K = 2M + D
D in {0, 1}
```

During bisection, one of each match's two clocks runs; after leaf sealing both
run. A leaf tournament therefore has at least `M` running clocks. Stale clock
storage for commitments already eliminated is not part of `K`.

A sealed non-leaf match is the recursive exception: after the final response
discount, both parent clocks pause with snapshotted remainders `r1` and `r2`,
and the child tournament receives `max(r1, r2)` as its initial allowance. A
child deadline closes joining; child finish still depends on resolving its
matches and any deeper children. The recursive structural invariant is
therefore that every parent pair either has a clock running or has delegated
population reduction to a child tournament. At most one commitment per
tournament escapes pairing by waiting dangling. If `S` of the `M` parent
matches are sealed-inner, the parent-local count is
`runningClocks >= M - S`; each of those `S` exceptions has one linked child
carrying the bounded resolution obligation.

The executable
[`ConcurrentRecursivePopulation.t.sol`](../test/properties/ConcurrentRecursivePopulation.t.sol)
trace pins one production instance of this accounting: four parent commitments
form two sealed matches, the two linked children coexist with the same deadline,
and each child reduces four live commitments to one over two timeout waves before
propagation re-pairs the parent winners. The trace covers local timed matches
versus linked-child obligations at both even and odd parent populations. It is a
fixed balanced-arrival witness, not an asynchronous upper-bound model: parent
seals are immediate, allowances are equal, and cleanup occurs promptly at exact
deadlines.

On successful propagation, the returned child-winner clock replaces the
corresponding parent clock: its carried remainder after post-finish deduction,
refilled by up to `T + 2G` for building the child commitment, joining, and
propagating, and capped by the pair's `max(r1, r2)`. It is not added to the parent balance. The maximum is a shared pair envelope, not side-specific
carryover. If the child winner maps to the side with the smaller post-discount
snapshot, that side may return with more than its own `r_i`. The other parent is
eliminated, and the returned survivor still satisfies

```text
0 < returned <= max(r1, r2) <= r1 + r2
returned <= maxAllowance
```

The shared maximum is a worst-case envelope, not side-specific conservation. An
adversary controlling both sides can choose which Sybil survives. Against a
correct side, a child commitment is classified by its contested final state
rather than by claimer or root lineage, so a distinct child root may enter
either parent's final-state class. More exact lineage accounting would alter
individual schedules without excluding the preserved-clock delay strategy.
The fixed-budget, fixed-metric qualification and its non-claims are documented
in [`dimensioning.md`](dimensioning.md), "Base-layer censorship model".
Thus recursive propagation may transfer live clock mass within the sealed pair,
but does not create live pair-level clock mass. The eliminated side's historical
clock storage may remain. Pairing never grants time, and ordinary
same-tournament settlement forgives at most one `G` of the winner's own cost
without raising its stored balance.

That active-pair invariant, rather than the visual shape of the asynchronous
bracket, gives a structural population reduction. It does not say that one
clock allowance resolves a pair: the two clocks in one match can consume time
serially.

For one height-`H` match, let `B` be the sum of its two clock balances and `h`
the number of eligible responses still required. The potential

```text
potential = B + h * G
```

drops by `max(e, G)` on a successful response of elapsed duration `e`. Across
`q` responses,

```text
responseElapsed + B_after
    = B_before + sum(min(e_i, G))
    <= B_before + q * G
```

From any observation instant, a leaf match with current live balances `b1` and
`b2` and `h` eligible responses left has the safe local bound

```text
W_match <= b1 + b2 + h * G
```

to resolution with at most one survivor. For a non-leaf match, the same
expression bounds reaching local seal or timeout deletion, but excludes
resolution of any child created by sealing. Consequently, in a single-level
leaf tournament with per-clock bound `A`, every match present at instant `t`
resolves within the common bound `W = 2A + H * G`. If joining has closed and
permissionless cleanup is prompt, the structural population statement is

```text
K(t + W) <= ceil(K(t) / 2)
```

This treats transactions as available when needed; finite blockspace is a
separate source of wall-clock serialization. Iterating the structural statement
gives an all-at-once reservoir the coarse clock-delay upper bound

```text
(2A + H * G) * max(1, ceil(log2(P)))
```

for `P` commitments of one common height. This is deliberately conservative;
many timeout paths consume only one clock. It is also an upper-bound argument,
not a claim that half the population disappears after one allowance.

Production-path lower-bound traces
(`test/properties/LeafPopulationDelay.t.sol`) show why that distinction
matters. In the height-three fixture, let two equal clocks start with
allowance `A >= 2` and let `0 <= G < A`. The active side can respond at `A - 1`, retaining `G + 1`, then
make the other side consume its full allowance. The first match is deleted at
elapsed time `2A - 1`. If a third claim has waited dangling since the initial
block, re-pairing starts its untouched clock and its timeout becomes available
at `3A - 1`. These schedules are reachable for both `G = 0` and `G > 0`; the
discount is the only extra term in the exact clock-mass identity. They show
that both clocks of a pair and then a dangling claim can serialize in wall
time. They neither show that a responsive correct participant must follow the
schedule, disprove the coarser population-window upper bound, nor prove that
this is the globally optimal adversarial strategy.

A separate proof-inclusive finite-state model
(`test/fixtures/BoundedOneLevelDelayModel.sol`, run by
`test/properties/BoundedOneLevelDelay.t.sol`) exhausts every schedule in its
clock abstraction for `N = 1..6`, `A = 1..4`, `G = 0..2`, and `H = 1..3`
under prompt first-eligible-block timeout cleanup. It explores late joins,
responses, pre-timeout proofs, timeout and proof settlement, re-pairing, and
same-block ordering. For heights two and three, its finite maxima match

```text
N = 1: A
N >= 2: 2A - 1 + (H - 1)g
          + (ceil(N / 2) - 1) * (A + (H - 1)g + max(g - 1, 0))
where g = min(G, A - 1)
```

The last term appears because a win earns one `G`: an earlier pair can reach
its leaf and end with a proof inside one `G`, so its survivor re-pairs with a
full clock later than a timeout path would allow. The maximum witness for
`N = 3, A = 4, G = 2, H = 3` completes at relative block 20 through exactly
such a proof, and the same test file replays it against `Tournament`.

The pair count `ceil(N / 2)` is a fit to this box, not a law. It equals
`ceil(log2(N))` for every `N` from 2 to 6, and it cannot continue: the
halving statement above caps the windows after closure at `ceil(log2(N))`.
A lead, from a port of the model that is not kept in the repository: run
past the box, it finds the logarithm. At `A = 2`, `G = 0`, `H = 2` its
maxima for `N = 7..10` are 7, 8, 9, 9, where the pair count would give 9,
9, 11, 11: the same formula with `ceil(log2(N))` in place of the pair
count, plus a few blocks where a one-block clock left by a late join or by
a charged response staggers a re-pairing. Nothing here reproduces those
numbers; widening the fixture's packing is what would pin them.

Height one has a distinct leaf-race table. The model deliberately lets either
side be provable independently at each leaf, forgetting cross-match correctness
correlation, and it does not impose an honest-validator strategy. Its values are
therefore a conservative clock-only envelope for that finite box, not the
general adversarial theorem.

Progressively late joins have their initial clocks reduced by their lateness,
and ordinary re-pairing never refills a survivor; only a child return refills
its winner, by at most `T + 2G` and within the sealed pair's envelope. Still, the asynchronous
bracket can look like a list and a same-time dangling claim can retain a full
paused clock.
Only one unmatched commitment per tournament can wait without an opposing
running clock or delegated child. Full population-halving rounds require a
corresponding live claim reservoir, but that structural fact must not be
substituted for a finite wall-time proof. The timeout argument also depends on
charging each elapsed interval at most once: a paused bisection winner inherits
the responder's overdue interval, while a running leaf winner has already paid
for it through its live remainder. The win then forgives at most one `G` of it.

## Two-level bound

The canonical deployment has a root tournament and leaf children. This
section bounds the time from the root's start to its finish in the number
`N` of claim postings (paid joins, by anyone, in the root and in every child
together, the correct side's included), and gives the attack that comes
within a constant of the bound. Write `y = log2(N)`.

The conditions are the one-level bound's: permissionless cleanup is prompt
(every timeout, elimination and child propagation lands in its first eligible
block) and transaction capacity is available when needed. Under them the
bound holds for every schedule: late joins, staggered arrivals, any pairing
order, refills on child return.

### Per-match windows

Every clock in the root or in a child is at most `A`, the root allowance: a
late join starts with less, a child's allowance is its parent pair's
`max(r1, r2)`, and a returned winner is clamped to that envelope.

- A child match present at instant `t` resolves by `t + W1`, with
  `W1 = 2A + H1 * G`, the one-level window above. So a child that `s` claims
  join finishes within `W1 * ceil(log2(max(1, s)))` of its closure.
- A root match present at instant `t`, whose child `s` claims join, is
  deleted by `t + c0 + W1 * ceil(log2(max(1, s)))`, with `c0 = 2A + H0 * G`.
  If it is still bisecting with balances `b1` and `b2` and `h` responses
  left, the potential identity gives `e + r1 + r2 <= b1 + b2 + h * G` for
  the time `e` to its seal and the remainders `r1` and `r2` the seal leaves.
  Within that time it is either deleted by timeout, or sealed with its child
  closed, since the child's allowance is `max(r1, r2) <= r1 + r2`. If it is
  already sealed, its child closes within `A`. After closure the child takes
  its halving windows, and prompt propagation deletes the root match when
  the child finishes. So the root bisection and the child's joining window
  share one `c0`; they do not add up to `3A`.

### Upper bound

For every `N >= 2`, with `T` the root's finish measured from its start,

```text
T <= A + c0 * (2 ln 2) * y
       + W1 * ((ln 2) * (y - log2(y))^2 + 2y + 0.4)
```

The root closes at `A`. After that nothing joins it, so its live population
`K` only falls, and it holds `floor(K / 2)` matches at every instant, because
a winner that returns re-pairs inside the call that deletes its match. List
the root matches deleted after closure from the last one backwards: match `j`
is the `j`-th from last, of `P` in all. Let `tau_j` be its duration from
creation to deletion, `d_j` the gap between the deletion before it (closure,
for `j = P`) and its own, and `k_j` the live population just before its
deletion. `T - A` is the sum of the gaps.

1. Weights. Each deletion lowers `K` by at least one and `k_1 >= 2`, so
   `k_j >= j + 1`, and `c_j = floor(k_j / 2) >= floor((j + 1) / 2)` matches
   are live throughout gap `d_j`, with `c_j` not decreasing in `j`. A match
   live after deletion `r + 1` is one of the matches `1..r`, and a match's
   duration covers the time it is live, so for every `r`

   ```text
   tau_1 + ... + tau_r >= c_1 * d_1 + ... + c_r * d_r
   ```

   Summing by parts with the non-increasing weights `1 / c_j`:

   ```text
   T - A = sum d_j = sum (1 / c_j) * (c_j * d_j)
        <= sum (1 / c_j) * tau_j
        <= sum a_j * tau_j,        a_j = 1 / floor((j + 1) / 2)
   ```

   The last two matches to finish count in full, the two before them at half
   weight, the next two at a third. A long match delays the root only as far
   as few others are still running beside it, and that is all the
   asynchronous pairing buys.

2. Budget. Let `s_j` claims join match `j`'s child, and
   `rho_j = ceil(log2(max(1, s_j)))`. The root-match window gives
   `tau_j <= c0 + W1 * rho_j`, and `2^rho_j <= 2 * s_j + 1`. The root holds
   at least `P + 1` of the `N` postings, so the children hold at most
   `N - P - 1`, and

   ```text
   sum 2^rho_j <= 2 * (N - P - 1) + P < 2N
   ```

3. The `c0` term. `P <= N - 1`, and `a_1 + ... + a_(N-1) <= 2 ln(N)`. The
   sum is `2 * H_m` for `N = 2m + 1` and `2 * H_(m-1) + 1 / m` for `N = 2m`,
   with `H_m` the harmonic number. `H_m <= ln(2m + 1)` by induction from
   `ln(1 + x) >= 2x / (2 + x)`, and the same inequality covers the odd
   term.

4. The `W1` term. Maximizing `sum a_j * rho_j` over `rho_j >= 0` under the
   budget is a concave program in `x_j = 2^rho_j`. Its optimum is
   `x_j = max(1, a_j / lambda)`, which spends the budget on a prefix `1..K`
   of the weights, and Jensen's inequality on that prefix, with
   `A_K = a_1 + ... + a_K`, gives

   ```text
   sum a_j * rho_j <= A_K * log2(2N / A_K) + sum_(j <= K) a_j * log2(a_j)
   ```

   Write `t = A_K / 2` and `S_K = sum_(j <= K) a_j * ln(1 / a_j)`, so that
   the right side is `(2t * ln(N / t) - S_K) / ln 2`. With `gamma` Euler's
   constant, the estimates `H_m < ln(m + 1) + gamma` and
   `sum_(i <= m) ln(i) / i >= (ln(m + 1))^2 / 2 - ((ln 3)^2 - ln 2) / 2`
   give `S_K > (t - gamma)^2 - 0.577` for every `K`, even or odd. The
   tangent of `t * ln(t)` at `t = ln(N)` gives
   `2t * ln(t) >= 2t * ln(ln(N)) + 2t - 2 ln(N)`. What is left is a
   quadratic in `t`:

   ```text
   -t^2 + 2 * B * t + 2 ln(N) - gamma^2 + 0.577
   B = ln(N) - ln(ln(N)) - 1 + gamma,   0 < B < (ln 2) * (y - log2(y))
   ```

   Its maximum is `B^2 + 2 ln(N) + 0.244`, which divided by `ln 2` is below
   `(ln 2) * (y - log2(y))^2 + 2y + 0.4`.

The closed form is not tight for the program it bounds: over
`2 <= N <= 2^14` the program's exact optimum stays at least 0.98 rounds
below it (computed outside the repository; nothing here reproduces it).

The constant `ln 2` on the square is the proof's, not the game's. A second
argument, stepping through the root by quantiles, brings it to `1/2`. At an
instant with `M` live root matches, their children are disjoint, so fewer
than `eps * M` of them were joined by more than `N / (eps * M)` claims, and
the rest are deleted within `c0 + W1 * (1 + log2(N / (eps * M)))`. Each such
step cuts `K - 1` by the factor `(1 + eps) / 2`. Summing the steps with
`eps = 2 / y` gives, for `y >= 6` and `alpha = 1 - log2(1 + 2 / y)`,

```text
T <= A + c0 * (y / alpha + 1)
       + W1 * (y^2 / (2 * alpha) + y * log2(y) / alpha
               + (2 + 1 / alpha) * y + 1)
```

whose leading term is `W1 * y^2 / 2`. It is the smaller bound only for
populations far past any that bonds could fund; its use is that it meets the
attack below.

### The attack that meets it

Count rounds: a child that `s` claims join can be kept running for
`ceil(log2(s))` halving rounds of about one allowance each. The balanced
construction puts `sqrt(N)` claims in the root and `sqrt(N)` in each child,
for `(y / 2)^2` rounds. It is not the worst one, because it funds every
child alike while the early root waves have many matches running side by
side and the last waves have one.

The wave construction spends alike per wave instead. Join
`R = 2^(k - 1) + 1` root claims at once. The root then runs `k` waves of
`2^(k - 2), ..., 2, 1, 1` concurrent matches, each wave's survivors
re-pairing with each other and with the dangling claim. Give every wave the
same share `(N - R) / k` of the remaining postings, split evenly among its
matches: early children are small, and the last children hold about `N / k`
claims each. The rounds add up to

```text
k * log2((N - R) / k) - (k - 1) * (k - 2) / 2
```

and `k` near `y - log2(y)` gives `y^2 / 2 - y * log2(y)` plus a term linear
in `y`: twice the balanced construction's square term, and the leading term
of the second upper bound. Optimizing the split by wave, a child lasting one
round whatever joins it, reaches at least
`y^2 / 2 - y * log2(y) + 1.5 * y` rounds for every `N` from 16 to `2^13`
and at the powers of two checked up to `2^50` (also computed outside the
repository).

On the contract's clocks a wave costs about one allowance in the root, where
one Sybil of each pair spends its clock across its turns before the seal,
plus one leaf window of about `A + H1 * G` per child round. The stall drains
only the pair's shorter clock: the child takes the longer remainder as its
allowance and returns its winner with it, so the survivor enters the next
wave with about `A` again. That reading is an argument from the clock rules
above. No multi-wave attack is replayed against `Tournament`.

The clocks count blocks, so the minutes and days below are block counts at
12 seconds a block (a day is 7,200 blocks), and missed slots stretch them in
wall-clock time ([`dispute-game.md`](dispute-game.md#clock-model)). At the
canonical table on Ethereum (`A` = 10,220 minutes, `G` = 5, `H0 = 54`,
`H1 = 38`, so `c0` = 20,710 and `W1` = 20,630 minutes), with the attack
counted as one root stall and its child rounds per wave, at `A + H1 * G` per
round:

| Postings `N` | Upper bound | Attack rounds | Attack |
| --- | --- | --- | --- |
| `2^4` | 247 days | 9 | 65 days |
| `2^8` | 650 days | 31 | 224 days |
| `2^12` | 1,299 days | 66 | 477 days |
| `2^16` | 2,220 days | 116 | 839 days |
| `2^20` | 3,426 days | 180 | 1,301 days |

The factor between the two columns, about 2.6 to 4, has two sources. The
first proof's `ln 2` against the attack's `1/2` is about 1.3 on the square
term. The window `W1 = 2A + H1 * G` against the `A + H1 * G` an attacker
reaches per round is about 2: the one-level window charges both clocks of a
pair where the reachable schedules spend one. Closing the second is
one-level work: a sharper one-level window. It is not done, and nothing
schedules it. At the smallest populations the traces of the
next section are exact and the bound is loose.

`N` counts postings, not capital. A finished tournament pays its winner one
bond plus a tenth of what is left above it and burns the rest, so every
claim in a tournament of two or more leaves at least `0.45` of a bond
burned or paid out as refunds. Capital recycled through winners therefore
funds at most `20 / 9` of its face in such postings, which moves `y` by less
than `1.16`, as long as refunds repay gas and are not income. They
can be a little more: what a refund can pay above its recipient's cost
(prt-refund-accounting.md, "Economic interpretation") is well under that
`0.45` of a bond per claim, so it changes the constant and not the
conclusion. A child that
one claim joins returns the whole bond, and lasts only its closure, as an
empty one does. Different bond values per level move `y` by a constant too.

Three things stay outside the bound:

- Finite blockspace. Serializing the adversary's transactions, and the
  cleanup calls they force, is a separate wall-clock term.
- Late cleanup. A timeout or propagation that lands after its first
  eligible block adds its lateness, up to the point where the match or the
  child becomes eliminable.
- More levels. For `L` levels the balanced construction with `N^(1/L)`
  claims per reservoir gives `(log2(N) / L)^L` rounds. The two arguments
  above are expected to extend by induction to `(log2(N))^L / L!` for both
  the wave attack and the bound, a factor `L^L / L!` over the balanced
  shape. That induction is not written out or checked here: a lead, not a
  claim.

## Two-level small-population prices

The round counts above suppress a per-delegation floor that dominates at
small populations. When a parent match seals, its child receives the pair's
greater remainder `max(r1, r2)`, and the child is finished no earlier than
its closure, whoever joins it. Against a correct side that responds within
`G`, that floor is the correct side's own preserved remainder, about `A`,
whatever the Sybil spent, and the child-return refill restores it, so every
delegation the adversary forces costs about `A` of settlement. The root's
dangling slot holds a second Sybil's full paused clock for free. The traces in
`test/properties/DelayPerRootBond.t.sol` run a small two-level geometry;
the table extrapolates them to the canonical table at Ethereum budgets (`A`
about 51,100 blocks, `G = 25`, `T = 600`):

| Bonds | Settlement | Extra over the undisputed `A` |
| --- | --- | --- |
| none | `A` | 0 |
| one root bond | about `2A` | about `A`, 7.1 days |
| two root bonds | about `4A + 52G` | about `3A + 52G`, 21.5 days |
| one root bond joining `G + 1` blocks before closure | about `2A` | about `A` |
| one root and two leaf bonds in the correct side's child | about `3A` | about `2A` |

The test asserts the two-bond row's block exactly (`4A - 2` in its
geometry) and fixes the one-bond row through its closure assertions; the
last two rows are logged, not asserted. The `52G` term and the
canonical figures are the extrapolation's; no test here derives them.

Two root bonds, 0.72 ETH at the work price, therefore buy about 21.5 days of
extra settlement with no censorship and a fully responsive correct side.
Past these first delegations the bracket halving takes over and delay grows
with the square of the logarithm of the bonds ("Two-level bound"). Nothing
here exceeds the accepted per-epoch vandalism or the delay non-claim
(dispute-game.md, "Bonds and refunds" and the claim table in "Delay, work,
and bracket shape"); it prices them.

## Post-closure staggered release

The linear honest-work regime of dispute-game.md ("Delay, work, and bracket
shape") is bounded by settlement,
not by the join window. Sybil pairs that join inside the window can each burn
the elder's clock to `G + 1` one block before closure and let the newcomer's
clock run out at a chosen block after closure; the pair's timeout then
re-pairs the burned survivor with the dangling correct commitment inside the
same call, the survivor expires on its seal turn, and the correct side claims
and re-dangles for the next release. With `delta` the correct side's response
latency, about `(A + (h - 2)G) / ((h / 2) delta + G + 1)` claims meet it one
by one after closure, at two bonds each and with no clock cost to the correct
side (`test/properties/StaggeredReleaseWork.t.sol`). At the canonical
root height 54 that is about 988 matches at `delta = 1` and 75 at
`delta = G`, each 27 advances and one timeout claim, inside roughly one
allowance after closure. Settlement delay is unchanged by the count; what the
count sizes is a validator node's throughput and its RPC provider's
capacity, which a node dimensions for itself.
