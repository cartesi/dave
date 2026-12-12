# Emulator constants benchmark

This is the process by which tournament constants are measured, written down
as a program. From the leaf up, the harness times the emulator taking a state
hash at each stride of a level, sets the level's height from how many hashes
fit in the commitment budget, and adds a level above while those hashes slow
the machine by more than the root is allowed; the root takes the span that
remains. It is kept beside the table it explains
(`src/arbitration-config/ArbitrationConstants.sol`): running it shows how
such numbers are measured better than prose does.

It is not where the deployed table came from. As of 2026-12 the table's
provenance is this: the Cartesi Machine's maintainers calculated it, and two
measurement tools gave figures consistent with it. This harness is one. The
other is the sling node's tool, which prices the leaf on the node's own bulk
collection path and lives in the sequencer repository (`sling/justfile`,
recipe `measure-level-constants`). Neither is the table's source, and
neither ranks behind the other: they are two checks of one table. This
repository holds no record of the calculation, and of the two checks only a
run of the node's tool is recorded (`docs/measurements/constants.md`). Run
this harness as one of the checks when changing the deployed geometry.

Its recipes are the root justfile's `geometry` module. No CI job and no
`check` recipe runs it, so it is only known to work as of its last run:
2026-12-08, on emulator v0.23.0 (the fixture check on every workload, and one
five-second sample of `nop`).

The harness uses the checksum-pinned `test/programs/linux.bin` and
`rootfs.ext2`. For every selected workload it starts stress-ng, waits until its
worker exists, and reaches a manual-yield readiness marker. It releases that
marker, runs a fixed untimed warmup, and stores the active machine used by every
timed phase. Linux boot, process startup, and the warmup are therefore excluded
from the timings. Stress-ng deliberately has no guest timeout: every host-side
sample is bounded, and an indefinitely live guest keeps later replayed phases
on the same workload. The temporary fixtures are removed after each workload
and are not part of the persistent test-program lifecycle.

The curated workloads exercise different instruction and memory behavior:

```text
nop crypt heapsort tsearch memthrash matrix-3d tree tlb-shootdown malloc randlist
```

List them or cheaply validate their active, warmed state without running the
multi-minute benchmark:

```bash
just geometry::list-workloads
just geometry::check-fixtures             # all workloads
just geometry::check-fixtures nop malloc  # selected workloads
```

Benchmark runs require an explicit selection:

```bash
just geometry::benchmark nop
just geometry::benchmark crypt heapsort
just geometry::benchmark all
```

The default sample is 120 seconds per timed phase, the commitment budget is
30 minutes, and the accepted root slowdown is 10. Override them explicitly
when studying another policy:

```bash
DAVE_SAMPLE_SECONDS=300 \
DAVE_COMMITMENT_BUDGET_MINUTES=60 \
DAVE_ROOT_SLOWDOWN=5 \
just geometry::benchmark matrix-3d
```

Results are evidence, not deployable constants by themselves. Record the
workload selection, emulator version, hardware, timing policy, and complete
output whenever a result informs `ArbitrationConstants`.
