# To-do

The one live list of agreed work. An item is one or two lines: the work, a
clause of why, and the living doc that owns its reasoning. A done item is
deleted; the commit that lands it updates the owner doc. Dated review records
carry no backlog (reviews/README.md).

## Before the audited release

- Confirm `[38, 0]` / `[54, 38]` at `T = 120` on validator-grade hardware
  (measured on one M5 Max laptop, v0.21.0; re-measure on v0.23, whose uarch
  changed), and re-measure the heaviest instruction's usteps while there;
  the per-input compute contract and the worst-case leaf proof plus fallback
  latency (CF-01, one shared `G` for both landings) follow from it. The
  record's generator is the sling node's measurement tool;
  `measure_constants/` is the second method.
  (measurements/constants.md, dimensioning.md)
- Re-derive the reference price on the sling node's Linux figures, which are
  not measured yet. On v0.23 its whole time per input is under the 36 ms
  threshold on macOS, so inputs alone no longer outrun the root join there,
  and the price follows from the next wall: the drain (up to 2^24 inputs'
  time, up to 4.4 days of a week at those figures) combined with other
  delays, or the snapshot disk.
  (dimensioning.md, One reference price)

## Upstream (Cartesi Machine, arm's length: nothing waits on it)

- Ask for a CLI that delivers to a halted template with an input yield
  pending, as the step does (observed on v0.23.0: the CLI does not deliver,
  and the state after differs). (computation-hash.md)
- Track upstream PR #390 (new pristine uarch hash and proof format) as its own
  coordinated generation. (build-system.md)

## Contracts and assurance

- Review the honest-survival argument (dimensioning.md, "Honest survival
  under the budgets") by someone other than its author, and decide whether
  the searches gate the external audit or are handed over as evidence. The
  second contracts audit re-derived the balance blind and extended the
  search to four levels; that is a second automated reading, not this
  review. (dispute-game.md)
- Re-check the pinned solc (0.8.38) against its bug list at the audit
  freeze; none was listed for it on 2026-11-10. (plans/audit-readiness.md)
- Prepare the external contracts audit: scope, trust boundaries, non-claims,
  the pre-audit items below, freeze and audit identity:
  [plans/audit-readiness.md](plans/audit-readiness.md).
  (AGENTS.md)
- Say that on-chain geometry validation is test-only.
  (prt-contract-testing.md)
- Write a deployment runbook: chains, parameters, broadcast, address
  verification against the release asset, post-deploy checks.
  (build-system.md, deployment generations)
- If a table with three or more levels leaves test-only use, retain an
  inner-elimination witness in a middle tournament: the non-root standing
  branch there is estimated at about 153,000 units, reviewing above
  `ELIMINATE_INNER_TOURNAMENT`.
  (reviews/2026-10-11-prt-events-gas-calibration)

## Tooling

- The toolchain is off the bare PATH (forge, the CLI and the pinned emulator
  come from the nix devshell): recipes that enter it, or a doctor check that
  names the fix. (build-system.md)

## Decisions

- The tournament events carry the match schedules, sealed divergences,
  descriptors, bonds and `StandingChanged` that consumers asked for, in
  cartesi/dave#287's generation (cartesi/dave#297). A later field is a wire
  break: it lands before the audit freeze or waits for the next generation.
  (dispute-game.md)
- The safety-gate branch stays tabled: the delay lives in DaveConsensus
  staging and sentries, and the branch is kept for its `ITask` genericity.
- Open: the external audit's scope, firm and date, and whether R19 gates it
  (plans/audit-readiness.md).
