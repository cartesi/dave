# Rollups node architecture

The rollups node (`cartesi-rollups/node/`) is the single-crate implementation
produced by the node rewrite. This document records how it currently works and,
just as importantly, an honest inventory of its remaining debts. Completed
campaign history belongs in Git and dated review evidence, not in the active
plans directory.

The core architecture is deliberate: a central SQLite database with independent
worker threads that communicate and synchronize through its transaction
boundary. The per-epoch side databases retired during the rewrite.

## Process layout

`cartesi-sling-node` (binary) runs three workers on one tokio
runtime (`lib.rs run()`), each owning its own SQLite connection:

- blockchain-reader (async task): chain logs -> db (inputs, epochs,
  last processed block)
- machine-runner (spawn_blocking, the blocking lane): db inputs ->
  machine execution -> db (window roots, snapshots, settlement info)
- epoch-manager (async task): db + chain -> settle txs and dispute
  reactions

Before opening or initializing the database, startup resolves the tournament
factory from Dave consensus, reads its whole level table
(`tournamentLevelCount()` and every `tournamentParameters(level)` row) and its
configured state transition. The node compiles in no tournament geometry: it
accepts any table that passes `engine::TournamentGeometry`'s validator (the
root spans the 92-bit machine coordinate, each level tiles one leaf of its
parent, the leaf level steps single transitions, and the root stride lies
between one big cycle and one input window). It does not judge whether a table
can be built in time and does not pin or check `T`: sizing the leaf to `T` is
the operator's and the geometry's concern. It refuses to start unless
`CartesiStateTransition.CM_MARCHID()` equals the `CM_MARCHID` exported by the
linked Cartesi Machine library and `UARCH_PRISTINE_STATE_HASH()` equals the
library's pristine uarch hash (computation-hash.md says how it is read). It
then probes the data directory, creating nothing. Unless the probe finds it
seeded, it inspects the `--template-path` image (one private load: its root
hash; its hash function, which must be Keccak-256; its uarch state's hash,
which must be that pristine uarch hash; the owner write bit on every file a
runner batch maps for writing, since seeding clones the image keeping file
modes; and whether it is paused at a manual accepted yield), and the root hash
alone decides which epoch the image starts. The consensus's initial hash makes
it the template, starting epoch 0 with no further read. Otherwise it must be
the state the current sealed epoch k starts from,
`getLastFinalizedMachineMerkleRoot(app)` beside `getCurrentSealedEpoch()`,
both read by number at a finalized head sampled just before, and it starts
epoch k. Only that last settled state is accepted: an older one would need a
log search, and an image stays current for at least a root allowance. Any
other image is refused with exit 30, naming `snapshots/0x<hash>`, where every
node working on epoch k keeps the state to take (one that does not load at
all, a missing or truncated file, is an ordinary error instead: exit 1, which
a supervisor retries); a state settled after the
sampled head is refused until its settlement finalizes, since the
finalized-only reader could not execute its epoch anyway. The root hash is
the contents': the node discards the image's stored hash tree, which a load
would otherwise believe for every page it marks clean, and rebuilds it,
once to inspect the image and once on the clone it seeds, so a corrupt or
forged image has another root and is refused like any other. That holds for
the image as it was read: the seeded copy still shares the image's read-only
files by hard link where the filesystem makes them, so an image modified in
place afterwards changes the node's files with it (node README).
A matching image paused elsewhere is still refused:
the engine starts every epoch from a state awaiting input, so the node could
not defend any of its epochs (for a settled state this cannot happen, since
staging requires the same yield). Only then does it take the data-directory
lock and open the directory, which decides again whether it is seeded. A
seeded directory is compared with its `sling_config` pins (app, chain,
consensus, the deployment's initial hash, emulator and table) before anything
is written. The pin holds the deployment's initial hash whatever image seeded
the directory, so a restart compares pins and never reads `--template-path` or
the moving last settled state, and a moved image or one an emulator upgrade
can no longer load does not stop it. A mismatch names the flag to fix
(`--app-address`, `--blockchain-id`), calls the directory another deployment's
or an old one (the initial hash), or asks for a rebuild (consensus, emulator,
table). A new directory is seeded in one transaction: the initial watermark,
the seed epoch's start boundary, the completion cursor at that epoch and the
pins. So a deployment or flag these checks reject cannot create or alter local
state. The runner samples each window at the pinned root stride. Other
operator mistakes (an unknown chain id, an unreadable or invalid key, an
endpoint on another chain, an address that is not a Dave application) are
errors that name their flag too, and add no key material; no error quotes an
endpoint's URL (RPC client, flag parsing). An unknown chain id and an endpoint
on another chain are terminal (exit 30). Before any read above, startup asks
each endpoint its chain, once, and one that does not answer fails the start
(exit 1, which the supervisor retries): the workers build their clients
without asking again. The initial hash comes from epoch 0's `EpochSealed` in
the consensus's deployment block, which the consensus records as
`block.number`: where that is not the log block coordinate (Arbitrum reports
the parent chain's), the node cannot locate genesis and fails at startup
(exit 1, which a supervisor retries). Table stability is a trust assumption
of the parameters provider, so before planning any action the Hero checks
the descriptor of every tournament on its own path against the pinned row
for its level: a mismatch is an invariant violation and panics. It also
checks the root tournament's initial hash against the node's epoch-start
snapshot: a mismatch means the chain settled a state this node did not
compute, and the node stops (exit 30). Cleanup of other branches takes no
local commitment and skips the table check.

Shutdown is a `ShutdownSignal` (`src/sync.rs`): async workers race it
in a biased select against their tick sleep; the blocking worker
sleeps through its condvar half. Worker errors do NOT travel through
the signal - they return through JoinHandles. run() races a stop
signal (SIGINT or SIGTERM) against every handle, turns the first exit
into a shutdown request, then awaits EVERY remaining handle (dropping
one would detach its task mid-drain). A stop signal during that drain
exits at once, which is as crash-safe as SIGKILL. A worker returning
before shutdown was requested counts as failure even on Ok: silence is
not success.
Panics surface as JoinErrors and are treated like errors. How a worker
fails is the failure policy below.

A stop request stops each worker at its next safe point. The reader drops
its tick in flight, whose one write, the chunk's commit, follows every await.
The runner stops before its next input or epoch roll and drops an unfinished
batch, which a restart replays as after a crash. The manager finishes its
tick, so an action whose preparation completed still goes out with the tick's
recoveries, but the Hero's machine work stops early: positioning before its
next crossed input, and a stride-0 build at least `c + 8 = 28` high (the leaf
level of a two-level table) before its next bottom-stratum span. Finished
spans stay in the quartet cache, and the restarted node's build resumes after
them. Everything else runs to completion: one input's replay, a recompute
below that height, the leaf and middle builds of the three-level table
(seconds to minutes, unmeasured), and the tick's RPC calls (the recovery scan,
estimation, submission). So a stop can drop a due action's preparation, which
the restarted node prepares again after its Hero refolds the live tournaments'
logs.

A restart cannot change what the node does. Every chain-visible action and
every durable write is a function of finalized chain state, latest-head views
and the store; state held only in the process gates logging, paging and read
cost, or is rebuilt by refolding finalized blocks. The harness restart tests
check this around acceptance and in mid-dispute (`harness/tests.rs`).

## Failure policy

The Rust node is the only honest dispute client; the Lua player is an e2e
adversary. Every honest node runs this code on the same chain, so whatever
chain data deterministically stops one node stops all of them at the same
block, and the adversary picks the block. That makes two rules protocol
safety, not hygiene:

- P1. If an adversary can make the honest node halt or stall
  deterministically, N honest nodes protect like zero. No check may reject
  a state or event sequence the contracts can produce, or an input the
  trusted application can process. This generalizes the tournament fold's
  rule (Chain ingestion stance, below): the fold rejects only an event it
  cannot apply without guessing, a sequence the contracts cannot emit, so its
  rejections fire only on RPC faults, reorged tails and node bugs. On a path
  the clocks depend on there is no safe way to fail, since holding a dispute
  step is the stall. Holding is safe only off the clock path: a won root whose
  final state cannot settle is held with an error log (epoch-lifecycle.md,
  the terminal application). For the same reason no operator flag chooses
  the read block, disables a check, or bounds execution below the deployed
  budget: each would reject what the contracts or the application can
  produce, so such a need is a code change.
- P2. Spend distrust where a lie would be silent, not where it would fail
  loudly. Log content and completeness are trusted RPC properties: the node
  checks what the provider returns only as far as it needs to apply it
  without guessing, and does not diagnose whose fault a refusal is.
  Re-proving contract rules on the dispute path buys little against
  commission: a fabricated value yields an action the contract rejects,
  which the lane skips at estimation with a warning, and an error once the
  same call has been planned for G. It does nothing against omission or a
  lying read: a missing log or a false standing can make the node wait
  instead of act, and nothing reverts. So the node witnesses an omission
  where it would be silent and cost a dispute, against a value the chain
  exposes through a read it already trusts, and nowhere else. A dropped
  `EpochSealed` would have the node sit out that epoch's dispute, since the
  next seal comes only at the epoch's acceptance: ingestion's totals must
  equal the chain's input count and sealed epoch at the finalized head. A
  dropped pairing would leave the Hero waiting as a candidate while its
  clock runs: before that wait it compares its candidate with the standing
  it already read. A dropped input is loud in a sealed epoch, which comes up
  short at its seal, but the reader splits full pending epochs by count
  before their seals arrive (epoch-lifecycle.md), where a gap would shift
  the split and settle a wrong commitment unseen. So each `InputAdded` must
  carry the next index, which also refuses a gap before the commit, where a
  retry heals it. Any other omission that folds and contradicts no read the
  node needs anyway goes undetected, and pinned reads are taken as true.
- When the two conflict, split the check: keep a panic only for what
  corruption alone can reach, and move what chain data can reach off the
  clock path. The terminal-application fix (cartesi/dave#287) did this after
  a terminal application panicked every node at the roll, which would have
  let a fabricated claim win uncontested.

Inside the trust model below, chain data reaches no panic on the dispute path.
Once a wrong epoch has settled, the Hero stops the node (exit 30) on a root
that starts from a state it did not compute, an already-defeated protocol; it
reaches that root only after the settled epoch's refunds and sentry vote.
Chain-reported coordinates reach the engine only through validators that
accept everything the contracts produce. The observer checks each match
against its tournament's descriptor (height, position, alignment, cycle); a
bisecting match must stand above height 1, since advancing opens the children
of the node below the contested one; and a delegated child must sit one
level below its parent, on one of the parent's leaves. Context assembly then
requires every level's stride and height to match the pinned table, which
tiles the machine coordinate, so a child's span is one parent leaf and its
base is aligned to it; `LevelCoords` asserts that alignment, and the table
check must stay while the argument leans on it. Nothing checks that the
root's base cycle is 0; the trusted factory sets it. The observer's standing
decoder likewise fronts its own
`expect` on parent-match data. The engine's asserts behind them
(`LevelCoords`, `Quartet`, the ruler) are tripwires for node bugs,
so a prune must keep these validators or first turn the asserts they front
into errors. The settle asserts compare the local result with one block's
views after the node's own win (epoch-lifecycle.md, settlement invariant), so
they too fire only on a node bug or corrupt local state.

DaveConsensus seals at most 2^24 inputs per epoch, leaving excess inputs
pending for later epochs. This protects the node's coordinate limit without
depending on the cost of an input flood. No input overruns its window:
delivery sets the step's per-input budget of 2^48 - 1 big cycles, so an input
that exhausts it leaves the app at an overflow fixed point, which the node
defends, and the engine's window tripwire (`engine/ruler.rs`) fires only on an
emulator or engine defect. P1 also holds only inside the trust model, and a
broken trusted assumption may stop every node at once: finalized and complete
RPC data, and a stable parameters provider (the Hero panics on a level that
left the pinned table). One failed standing read or finalized fold fails the
Hero's whole tick, and a failed refund scan holds the epoch's completion; an
audit of the node's panics and retry loops found no data the contracts can
produce that fails any of them deterministically.

Workers retry a failed tick with a warning that carries the whole error chain:
a transient provider or storage error costs one polling interval. The node
has one paging rule (`escalation.rs`): a failure that would cost a dispute if
it persisted logs WARN while it lasts and ERROR once it has lasted G, the
5-minute response window every action is budgeted to land in. Past G a due
response draws on C, and a transient blip never pages. The rule covers the
reader's and the runner's ticks, the manager's tick and its dispute,
settlement and refund planning, a sealed epoch the runner has not finished,
and each call the manager plans: planning reads latest and drops a call once
it lands, so a call planned for G has not landed (its estimate fails, with
the reason in the error; the submit endpoint does not answer; a relay
holds or dropped it; it is outbid; or it mines without effect). A sentry
claim pages with its own cost, the missing vote: no dispute clock waits on
it. G is
hardcoded, since the node knows no block time to convert the table's budgets;
revisit it if a deployment's G departs from 5 minutes. A read endpoint that
stops following the chain fails nothing (it answers consistently with its old
head), so the reader also logs ERROR on
every tick whose latest block is older than G (not on anvil's chain, which
mines only with a transaction); a stalled provider is outside the trust
model, so it is reported, not worked around. A chain that stops producing
blocks pages the same way but costs no clock on Ethereum, where
`block.number` stops with it. While latest is fresh, it also logs ERROR when
the finalized block is more than an hour old: ingestion, joins, refunds and
completion wait for finality, which the node cannot work around either,
while a joined match's responses and its settlement read latest and go on
(dimensioning.md, one delay ledger). An ingestion check
that keeps failing means the provider keeps
omitting logs (point the node at a complete one), or a stored chunk lacks
one: its error names both remedies. That is the one stall a retry never heals:
a log missing from the tail of a catch-up chunk (rebuild the data directory).
A tournament event that does
not fold onto the reader's finalized prefix, or a read on the Hero's path
that contradicts it, drops the prefix, and the next tick refolds from the
root's creation block as a restart would. Asserts are for
states reachable only through a node bug, corrupt local state, a broken
trusted assumption, or an already-defeated protocol; there, stopping loudly
is the alarm. A panic stops every worker, refunds included (`lib.rs`,
`worker_failure`), and a restart re-plans the same step.

The exit status tells a supervisor which of these happened (`fatal.rs`), with
the numbers of the sequencer's contract: 0 a requested stop, 1 any other
error (restart with backoff), 2 a usage error, 30 terminal (a flag, the
seed image, the deployment or the settled chain disagrees with the node, or
finalized foreclosure leaves no defense or recovery to do: do not restart,
an operator must act), 40 rebuild the data directory (its store
format, commitment semantics, emulator, consensus or geometry is another). A panic
exits 101: restart with backoff and page, since a restart cannot make an
invariant violation worse and may clear a nondeterministic one while a clock
runs. The sequencer aborts on its panics instead, because its diagnosed
faults cannot heal. Every exit but a usage error (exit 2, which clap prints
to stderr) logs its cause at ERROR, panics included (a panic hook), and a failure during a signal-requested drain still fails the
exit status.

Log levels carry that split. ERROR means an operator must act: a lost or
winnerless dispute (a loss names its case: elimination, another class's child
win, a root won with this node's final state, or a divergence), an obligation
the local commitment already missed (joins closed before it joined, its clock
expired, its match or its match's child is eliminable), a won epoch that
cannot settle, an input that makes the application terminal (paged after its
batch commits), a submission the endpoint rejected (one it did not answer is
WARN until its call pages), a batch the signer cannot cover, a failure or a
planned call that persists past G (the paging rule above), a
worker exit, or a contract answer the node does not know (an unknown bond
disposition holds the epoch, and with it the next one). WARN
means the node carries on: the next tick retries, an action is skipped or
falls back, or best-effort work failed. INFO is protocol progress. Every
line's target is its module path, so `RUST_LOG` narrows the output to one
subsystem (`RUST_LOG=cartesi_sling_node::hero=debug`). Structured fields
are declined for lack of a consumer: the level and the target suffice.

## Storage

Everything lives under `--data-dir`:

```
data_dir/
  node.lock           held by the one node process using the directory
  db.sqlite3          main database (WAL mode, busy_timeout 10s)
  snapshots/0x<hash>/ machine snapshots, named by machine root hash
                      (the runner's boundaries and the disputes'); the
                      database stores hashes, never paths, so a stopped
                      node's directory may move
```

The storage module follows the sequencer's shape: `open.rs` owns connections
(WAL, `synchronous=FULL`, busy timeout) and the `read`/`write` closure
helpers (Deferred vs
Immediate); writer roles live in per-role files - `ingest.rs`
(blockchain-reader), `advance.rs` (machine-runner), `dispute.rs` (player), and
`completion.rs` (epoch-manager) - `snapshots.rs` is the boundary store
(naming, publication, clone checkout and collection of stored machines; the
engine loads the paths it answers), and `queries.rs` is the role-free read
surface. Every public operation is one
transaction closure. One node process owns a data directory: startup takes
an exclusive lock on its `node.lock` before the first write and refuses a
directory another process holds, or one whose filesystem cannot lock; SQLite
coordinates the worker threads. The lock does not cover the signer, which
must be exclusive on its own (transaction submission, below).

Committed snapshots are immutable and load with explicit `SHARING_NONE`,
which gives them private file-backed mappings and OS copy-on-write behavior.
The advance path checks out one unique clone and opens only that clone with
`SHARING_ALL`. Within a batch it owns at most one closed, immutable transient
rollback checkpoint plus one mutable working clone. An accepted input closes
the working clone, clones it into the next checkpoint and reopens it, so the
machine stays on the directory it wrote; a rejected input discards the
poisoned clone and checks out a fresh clone of the current checkpoint.

The emulator's rule for a directory a machine changes in place separates
valid from durable: once that machine is destroyed, readers on the same
host see a stored machine again, and only a sync after that makes it
survive a stop of the system; otherwise it is discarded. The node needs
both kinds. The working clone an accepted input closes is volatile: never
synced, cloned as it is into the rollback checkpoint, and reopened. The
checkpoint is volatile too, and gone with the batch or at the next start's
sweep unless the batch publishes it. Reopening or loading a closed directory
is sound on any filesystem: destroying a machine leaves its whole state in
the page cache, and a sync writes nothing of its own. Cloning it is sound
where the filesystem clones changes not yet written to disk. XFS guarantees
that: a reflink first writes the source's dirty pages back, and a failed
writeback fails the clone. Without reflinks the emulator copies, which reads
through the cache. APFS includes them today, on no documented promise, one
more reason it is for development only. Every clone's contents rest on that
alone. Publication reloads a checkpoint and checks its root, and so does a
rejected input before it reverts to it, but a root taken on a load checks the
stored hash tree and dirty marks, not the data under pages the tree marks
clean: it catches a torn or stale tree, not a stale page under a current one.
Since the machine stays on its own directory, what a batch publishes is a
clone, where it used to be a directory the machine itself wrote. An option
left for later: after the last accepted input before a publication, in a
runner batch or a crossing, the machine is not used again, so the rotation
could keep the directory it wrote as the checkpoint, with no clone and no
reopen; a batch ending on an accepted input would then publish what the
machine wrote, and clones would serve only as rollback checkpoints. It is
not taken because on XFS the reflink guarantees the clone, so it would guard
a case outside the supported filesystem, and it saves one clone and one
reopen per batch, nothing per input, for a last-input flag and a branch in
the rotation. A supported filesystem that does not guarantee a clone of a
closed, unsynced directory, or a measured need for the published directory
to be independent of cloning, reopens it. A destroy
that fails (the emulator could not save its pending dirty-page marks, which
only a bug of its own causes) leaves files not to be trusted: the working
clone is discarded with the batch, and a restart replays from the last
snapshot. A snapshot is durable, one per gap. The machine wrapper carries
the two as types (`Volatile`, `Durable`): a shared open takes ownership of
a volatile directory and only a checked close gives it back, so on the typed
path nothing can clone, load or sync a directory a machine still maps, a
durable snapshot cannot be opened shared, and a volatile directory that is
not persisted removes itself. The wrapper's raw-path functions stay public,
and a second handle can be made for a directory by trusting its path.

While an epoch is open, a tail shorter than `--snapshot-gap-inputs` remains
unexecuted until a full batch is available. Once the epoch is sealed, the
runner executes and publishes its final shorter batch before rolling the
epoch. Only the batch's final canonical boundary becomes durable: the runner
closes it, verifies that its root matches the content-addressed key, syncs the
stored machine, renames it without replacement, and then registers the
boundary together with every window root in one database transaction. A crash
can therefore orphan a durable directory but cannot leave a row pointing at
an undurable machine; it may replay at most one full batch. Dispute
positioning is the other publisher: it crosses whole windows from the nearest
boundary on the same clone chain and publishes only the disputed input's
boundary, which every later action of that dispute resumes from.

Every input, accepted or rejected, pays a fixed overhead on top of the
application's work: the close, clone and `SHARING_ALL` reopen of the
rotation, and the removal of the checkpoint or clone it retires. A rejected
input also loads its checkpoint privately and checks its root hash before
the rotation closes that machine and clones the checkpoint again. On
emulator v0.23 the echo image's whole time per input is 15 to 18 ms accepted
and about 23 ms rejected on macOS (measurements/measurements.md), most of it the
rotation's four steps at 3 to 5 ms each. An accepted input leaves the
machine on the directory it wrote, whose pages are in the page cache. An
input that follows a rejection runs on a fresh clone, a new inode with
nothing cached, and pays about 8 ms for the first touch of its pages (a warm
input runs in about 2 ms); a stream that alternates the two takes 20 to
21 ms. On v0.22.0 the reload alone took about 130 ms: it walked the clone's
50 MB page hash-tree cache (`hash_tree.phtc`) one dependent page at a time,
a layout v0.23 changed. The overhead still caps the runner, near 44 inputs
per second there on its slowest stream whatever the application does, and a
crossing costs it once per crossed input. That is why the gap stays a fixed
input count. A policy that keeps a bounded number
of boundaries and widens their spacing as the epoch grows (the emulator's
prt recipe keeps eight) spaces them about n/K inputs apart for an n the
adversary chooses, so a crossing's overhead grows with the input count even
when every input is fast; the recipe affords it because its checkpoints are
in-memory forks. Spacing by accumulated work alone fails the same way. The
gap bounds both clock-path costs it touches, the first crossing below a
window root and the open tail a seal leaves for the root join, by gap - 1
inputs of overhead plus work; disk is bounded by the runner's throughput,
and on XFS the link limit never binds (at a low gap that bound is the
cheapest wall: dimensioning.md, per-input contract).

A boundary row names a present directory whose machine hashes to the row.
Filesystem-first publication and GC after commit establish that, and no
supported operation removes a directory a row names. Anything else is local
damage (external mutation, a storage failure or a node bug): the node
reports it and never heals it, and the remedy is to rebuild the data
directory. Where the damage would be silent, a check stops the node: the
runner's cursor and every boundary that dispute positioning loads are
verified against their rows' roots, and a mismatch panics, since computing on
would start from a wrong state. Positioning cannot skip a torn boundary either: the
crossing would re-adopt the torn directory by its name, and a dispute ruler
cannot replay from an earlier boundary instead, since it feeds only the window
it was positioned at, whose stored boundary is its revert checkpoint. A
vanished directory is loud by itself: the load or clone that reaches it fails
with the emulator's error naming the path, which takes the ordinary error path
and pages after G like any failure that persists. No check runs ahead of
that use, and positioning does not fall back to an earlier boundary.

Publication adopts an existing content-addressed directory without rehashing
it. Every directory this process published was root-verified and synced
before its rename, so a crash-orphaned one is a complete, verified machine;
the lock excludes another node process, and every load verifies the root
against its row (the runner and dispute positioning stop).
External mutation of the store is unsupported, like manual database mutation.

Schema initialization owns one create-only `storage/sql/schema.sql`; there are
no migrations. On an empty database, startup applies that file once and
atomically stamps two hand-bumped versions from `storage/sql/schema.rs`: the
store format (`STORE_FORMAT`, the layout of the data directory) and the
commitment semantics (`COMMITMENT_SEMANTICS`, leaf values and transition
shapes). On later launches it executes no DDL: both must match the running
binary, or startup refuses the data directory with exit status 40. A test pins
the schema file's hash, so every edit of it decides whether to bump the store
format; manual database mutation remains unsupported rather than continuously
audited.

The epoch-completion cursor is not bound to a signer: recovery pays the
configured signer's bonds, and a previous signer's bonds stay recoverable by
anyone. A data directory of another store format or commitment semantics is
rebuilt from the chain and a seed image, never migrated.

Main schema (`storage/sql/schema.sql`):

- `node_metadata(store_format, commitment_semantics)` - the store's identity
- `epochs(epoch_number, input_index_boundary, root_tournament, block_created_number)`
- `inputs(epoch_number, input_index_in_epoch, input)`
- `latest_processed(block)` - singleton; last finalized block ingested
- `epoch_completion` - singleton; next unfinished epoch, from the seed epoch
- `settlement_info(epoch_number, computation_hash, final_state, data block and
  sibling blobs for iflags_Y, HTIF tohost, and the TX buffer)` - the TX data
  block is the outputs Merkle root
- `epoch_snapshot_info(epoch_number, input_number, state_hash)` - which
  machine sits before each stored input; the seed image is its epoch's start

Every table belongs to one of four mutation classes - append-only
log, write-once cell, monotonic watermark, prunable derived store - and its
writer keeps the class (in `storage/`, except the engine config's
insert-only writer in `engine/config.rs`): the logs check their sequence and
return typed errors; settlements and boundaries are written once by
construction, each coordinate by the one writer that reaches it, so a second
write is local damage and fails as a constraint error; the quartet cache,
which the runner and the Hero both fill, compares a rewrite with its row and
panics on a disagreement, a cross-check of two of the node's own
computations; the identity rows (`node_metadata` and the
engine config) are written once at seeding and checked at startup, which
refuses a mismatch with exit status 30 or 40; the watermark only rises; only
collection removes rows.
GC releases boundary rows and, in the same transaction, finds the states no
remaining row names; their directories are removed only AFTER that
transaction commits: a crash may orphan a directory, never dangle a row. An
orphan that no later identical publication re-adopts stays until the data
directory is rebuilt.

The manager drops an epoch's Hero before recording completion. The runner
collects released snapshots and dispute rows while planning its next batch,
including idle polls. It collects only epochs below both the completion cursor
and its newest machine epoch. Neither chain progress nor manager catch-up can
delete the runner's newest durable boundary.

Directory removal is not serialized with publication, and need not be: with
one process, a crossing never adopts a directory GC is removing. A Hero exists
only for the completion cursor's epoch `e`, after the runner rolled it, and is
dropped before the cursor advances, so crossings publish states of `e` only.
Meanwhile GC deletes only epochs below both cursors, keeping every row of `e`
and of every later epoch.
Equal machine states occur only on contiguous runs of boundaries: a rejected
input restores its pre-input root, a terminal machine is a fixed point, the
delivery at the budget edge or to a halted machine changes the state once and
leaves it terminal, and mcycle otherwise grows. So a run from `e` to a swept
row passes through a kept start. Revisit this if GC may ever sweep rows
of a live epoch, or a second publisher thread appears.

The runner loads the epoch's final boundary, its root verified against the
row, and captures all three settlement leaves from that root. The node does
not check their Merkle openings itself: DaveConsensus validates the proof at
staging, and
`NodeProofs.t.sol` checks the node's proofs with the contract's library in
CI. Capture does not judge the
machine state: a terminal app's epoch is still recorded and defended. Only
staging asks whether the state settles (a nonzero `iflags_Y` and a manual
`RX_ACCEPTED` HTIF reason, ignoring the response-length field), and holds the
epoch when it does not (epoch-lifecycle.md). Finishing an epoch changes no
machine state, so the next epoch starts from the same snapshot: its `(e+1, 0)`
row and the settlement row commit in one SQLite transaction, which first
re-checks that the cursor still ends the sealed epoch at the row the proof
was captured from.

One schema note to know about:

- The dispute tables (`sling_config`, `sling_nodes`) live in the main
  database. The quartet cache is restartable state, and `Hero` opens its own
  connections to the same file, two held plus one per positioned ruler
  (shared file, disjoint tables, private connections). Dispute positioning
  publishes boundaries into the shared content-addressed store.
  Hero construction materializes nothing: `DisputeSource::on_store` reads the
  input count, the window-root quartet rows prepaid by the machine runner, and
  the final boundary hash. Below window granularity, disputes replay the
  machine like any nested level; leaf runs are not persisted. Completed-epoch
  collection deletes released `sling_nodes` rows, window roots included.

## RPC client

Every RPC client (`provider.rs`, `create_client`) keeps reqwest's defaults:
HTTP/2 where TLS negotiates it, which every hosted provider does, and
HTTP/1.1 on plain http. Four settings are the node's own. A 20 s timeout
bounds each attempt, connect through body. A 30 s HTTP/2 keep-alive PING
with a 10 s timeout is the only thing that evicts a silently dead shared
connection, since a request timeout does not. A 60 s idle timeout closes
pooled connections before nginx's or geth's server-side idle close.

The retry layer resends a rate-limited request at most twice, a second
apart, which clears a per-second cap that rejects part of a tick's
concurrent reads. It never resends a timeout or a connection error. It
also skips two resends: a wait the server asks for beyond 5 s, which the
next tick serves instead, and Infura's result-count rejection, which reuses
its rate-limit code (-32005) but clears only by splitting the range. The
skipped wait is the hint the layer itself sleeps on, so no resend waits
longer than 5 s. alloy drops a `Retry-After` header that comes with a
JSON-RPC error body, so such a 429 is resent at the one-second backoff. The
tick is the retry for everything else. A layer strips the endpoint's URL,
which often carries an API key, from every transport error before any
caller logs it.

The submit endpoint shares this configuration on purpose: resending the same
raw transaction on a rate limit is idempotent, and the 20 s timeout only
bounds a hang, while a shorter one would make a slow relay fail every send.

The node takes one read endpoint and does not fail over between providers.
Transport redundancy is generic and belongs in a proxy in front of it (node
README), which the node sees as it sees any load-balanced provider; what
only the node can do with an endpoint (split ranges, order logs, pin hashes,
classify pool verdicts) stays here. alloy's fallback layer does not fit: it
ranks transports by success rate and latency, never by head freshness, so it
keeps a lagging upstream that still answers, and with several active
transports it sends every read to each of them.

## Chain ingestion stance

Epoch and input ingestion consumes logs only up to the chain's finalized block
(`BlockNumberOrTag::Finalized`). Finality is trusted and those rows are never
rolled back. Any failed `eth_getLogs` over more than one block is split in two
and retried: range, result-count and response-size caps and timeouts clear by
narrowing, and providers' codes for them vary and overlap with rate limits. A
single block's logs are bounded by its gas, so a failure there fails the tick;
a persistent error therefore costs about log2(range) + 1 sequential queries,
never the whole range tree. Decoded logs are sorted into
chain order (block, transaction and log index) before use: a response's order
is not guaranteed, and a reordered one would fail the index checks below on
every retry. A successful response is otherwise trusted to contain every
matching log in its requested range; the node does not cross-check it against a second
provider. Input and epoch logs are the exception P2 makes: each `InputAdded`
must carry the next expected index, a sealed epoch must end at its upper
bound, and the totals below witness a dropped seal.

A tick that finds new finalized blocks also reads, by number at the finalized
head `F`, the InputBox's input count for the application and the consensus's
current sealed epoch. When the stored totals already equal them, the tick
moves the watermark to `F` with no `eth_getLogs`, however far behind it is;
otherwise it skips the query whose total already matches, and the chunk that
reaches `F` must end at exactly those totals. A mismatch fails the tick before
anything is stored, and the next tick retries. Only `F`'s state is read, since
an earlier block's would need an archive node, so a chunk that ends before `F`
during catch-up is checked by contiguity alone: a log missing from its tail
surfaces only later, at the next log of its kind or at `F`, and then stops
ingestion until the data directory is rebuilt. Until `F` reaches genesis (a
node started before its deployment finalized), the consensus has no code to
answer the totals, and ingestion waits without error. Genesis is the earlier
of the two deployment blocks, so the wait covers a consensus deployed no
later than its application, as the factory deploys both in one transaction. A
consensus deployed in a later block still has no code at an `F` between the
two: those ticks fail on the sealed-epoch read and are retried like any
failed read, and ingestion goes on once the consensus's block is finalized.

Ingestion starts at genesis, the earlier of the application's and the
consensus's recorded deployment blocks, so a new application on a long-lived
InputBox skips the InputBox's history. That is sound because the InputBox
refuses inputs for an address without code, the consensus seals epoch 0 in
its constructor, and the application binds its consensus only at
construction or within its deployment block; were it false, the first input
index or epoch number would not be 0 and ingestion would refuse it. Genesis
is read at latest, where a reorg before a new directory's first start may
still move the deployment, so startup samples the finalized head before it
reads the deployment blocks and seeds the watermark at the lower of genesis
minus one and that sample. A deployment finalized at the sample cannot move,
and one that was not can reorg only into blocks above it, so epoch 0's seal
stays above the watermark; with no application or consensus log before the
deployment, a lower start only adds empty blocks to the first log query. The
initial hash is read at the consensus's deployment block (Process layout).
Both are `block.number` values, read as RPC block numbers, which is why the
node fails at startup on Arbitrum. Ingestion starts at genesis whatever the
seed: a directory seeded at epoch k still stores every earlier epoch and
input, since the node numbers inputs from the application's first, and
never executes them.

Ingestion commits at most 10,000 finalized blocks at a time, with their
watermark, so catch-up holds one chunk's inputs in memory and a restart
resumes from the last chunk. The bound is in blocks, not bytes: an adversary
paying for full blocks of inputs can still fill a chunk. Each chunk end is a
tail the totals cannot check, so during catch-up a provider that drops a
chunk's last input hits the stall above. While catching up, the epoch manager
may take a settled historical epoch for the current one until its successor's
seal arrives in a later chunk; the actions it plans for it revert at
estimation and are skipped with warnings.

The deadline-sensitive tournament reader holds one recursive, event-derived
`Dispute` through finalized `F`, in memory only. Each tick extends every
tournament's local event stream through `F`, one level of the tree at a time:
the tournaments of a level share one multi-address `eth_getLogs` per 100
addresses, and each tournament applies the events it emitted one at a time in
log order. A log is checked only for the block number and log index that
order needs (P2).
Only then does the tick replace the Solid value. The fold does not
re-prove what the contracts guarantee, so it cannot stall on a sequence they
can emit: it rejects only an event it cannot apply without guessing (an
unknown match or commitment, a second join, a seal, advance or delegation of a
match that is no longer clocked, a second deletion). A commitment's standing
is derived from its latest match rather than tracked. A new reader folds from
the root tournament's creation block, so a restart is a cold start: it
refetches the finalized range of every tournament still live at the
finalized head once, each level from the earliest creation block among its
tournaments (a child resolved before the head is never requested), which
costs response-clock time on a
long dispute behind a provider that caps log ranges, and a bad finalized
prefix (a provider fault or a mixed fork) does not survive it. Omitted
tournament logs follow P2. The reader drops Solid only when something it
needs anyway contradicts it: a finalized event that does not fold onto
Solid, or a read the Hero pins on its path, a match's phase or the standing
it compares with its candidate before waiting under active matches (no extra
RPC). The next tick then takes the same cold path; transport, harvest and
decode failures keep Solid and retry the range. An omission that folds and
contradicts no such read goes undetected. A stale Foam tail can contradict a
phase read too, which costs one refold. A drop repeats while its cause
persists (a provider that keeps omitting the log, or a node bug), adding a
refold per tick to a stall that exists anyway, and an omission that first
surfaces in the latest tail fails every tick, with no Hero action, until its
event finalizes.

After Solid advances, the reader samples latest `H`, deep-clones Solid, and
extends the clone the same way over the numeric range `F + 1..H`. This latest
quantum foam is used once and dropped. It is never promoted, reverse-applied,
or compared with the previous tick. A latest head no higher than `F` (a
lagging backend) adds no tail: the tick observes Solid at `F`. The tail is not
proven to descend from Solid, by decision: the endpoint is trusted to serve
one chain, and a reorg between its reads leaves a stale observation. A reorg or
mixed tail may reject the working tree, delay one action, or propose a stale
mutation. Every stale call either reverts, and the lane skips it at
estimation, or is still this commitment's correct move, except a join (below);
the next tick starts again from Solid.
Oversized ranges use the same binary range partitioning as other log
ingestion.

Events own tournament structure, commitment placement, match lifecycle, and
the inclusive block at which a clock-bearing match can be eliminated, and a
child's immutable descriptor arrives in its `NewInnerTournament` event, which
the factory projects from the child's clone arguments. Point reads add only
the root's descriptor on a cold fold (the node reads no factory logs), one
current standing per reachable tournament, and the phase payload for each
clocked or sealed-leaf match the Hero engages on its one recursive path.
A match resolution drops its child subtree, so the reader stops fetching the
child's stream, even for the range in which the parent resolved: nothing reads
a resolved child, and bond recovery walks the tournaments through its own
`NewInnerTournament` logs.
Standing calls use bounded concurrency. A clock-bearing Hero match needs a
timeout classification and one phase projection; a delegated parent needs no
read, since the observer bounds its child's event-borne descriptor by the
parent's. These reads are pinned to `H`. The observer narrows ABI
values into domain types; it does not reconcile a second whole-tree projection
against events. Transaction signing and submission remain strictly serial.

The timeout classification and selected phase projection for one Hero match
must agree at their pinned head; a contradiction rejects that observation
rather than normalizing it. The empirical watch and diagnostic capture policy
live in [test-harness.md](test-harness.md#known-blind-spots-by-layer).

The Hero joins only a tournament that Solid holds. The contracts accept a join
over any commitment with a valid final-leaf proof, never checking which
computation it encodes, and the factory deploys clones from its nonce, so a
reorg can put an orphan at an address read from latest: a join is the one
stale call that would lock a bond behind a claim the node no longer defends.
Planned on Foam, a join to a tournament in Solid is the join Solid would plan:
Foam is a clone of Solid plus the tail, so the target keeps the descriptor,
and with it the payload, that Solid has; a clone address cannot be re-created
on forks that share the finalized prefix; and join eligibility, the joined
state and the finished state only move one way. That argument must be redone
if a join's decision ever reads anything else. Finalized targets are what let
the lane leave an obsolete pending join to be mined or outbid rather than
cancel it; a join to an unfinalized target would need a cancel or rejoin path
and a second bond.

## Mutation scheduling and transaction submission

The epoch manager follows the durable cursor for its next unfinished epoch. It advances
only after finalized ingestion proves settlement and one finalized view of the
root and its linked descendants shows no remaining bond payment owed to this
claimant. A recovered bond, a foreign claimant, or a no-winner tournament is
complete; running and unknown dispositions are not. Restart resumes that
cursor. The manager handles settled historical epochs using recovery reads
and calls alone, without constructing a Hero or waiting for local execution.
The cursor starts at the directory's seed epoch: a directory seeded at epoch k
owns k and later epochs and never touches an earlier one, so bonds its signer
holds there are the operator's (node README). Until epoch k's seal is
ingested, the manager idles.

Root settlement implies every linked descendant has finished. Creating a child
pauses the parent match's clocks, and resolving that match requires the child
to finish; the same constraint applies recursively regardless of bond
ownership. The `TOURNAMENT_RUNNING` check therefore adds no separate wait after
finalized settlement.

For the current epoch, each tick combines the Hero's action or one cleanup,
a sentry claim or an applicable settlement step, and every available bond
recovery in one batch, in that order.
Recovery runs even while the root is contested and retries on the same
finalized head. Latest may suppress an already-mined payment, but only finalized
state can complete the epoch. Settlement planners stay bound to the cursor's
epoch even if another participant has already settled it.

A sentry's claim does not wait for the root's winner. Cast early, it is a
sign of life: each sentry node shows on chain, soon after the seal, that it
is up, so a dead node whose join is not the one on chain (a second node
behind the first joiner) is noticed while it can still be repaired. Before,
that sign came only once the root had its winner, at its closure at the
earliest. The state is not the point, since a node that joins already
publishes it from the same signer in `CommitmentJoined`; nor is settlement,
whose steps do not move. `submitSentryClaim` checks its caller, the epoch
number, an earlier claim and foreclosure, and the node has the state it
claims once the epoch's settlement material exists. So the claim is planned
from that tick, on every tick until it is on chain, whatever the dispute's
state; staging and acceptance still follow only the node's own win.
The claim is planned from each tick's views alone: nothing read at the latest
head is kept for a later tick. A claim whose block a reorg left behind is
planned again on the tick that no longer sees it, and a slot rotated to the
signer mid-epoch votes on the next tick. Every tick of a dispute reads
foreclosure first, since the consensus refuses every call under it, then the
signer's slot and, for a sentry, its claim. A mark that skipped these reads
once the claim was seen was built first and removed: it kept a latest-head
fact as if it were final, so a claim dropped by a reorg left a healthy
sentry silent until the root's winner, the one thing the early claim is for.
A read that fails before the dispute has its result costs the tick its
claim: it logs a warning and counts as no stall, and the dispute's move
still goes out on that tick. After the result the consensus step is all the
epoch's progress, so a failed read counts as a stall and pages after G. The
move waits for that read to answer or fail, as it does for every read of the
tick, since a batch is sent once it is whole.

The defense comes first and the claim yields, so the claim follows the
Hero's request in the batch. A batch's order is the order of its nonces, of
the pool's admission against one balance, and of the lane's own work on each
call (estimate, sign, send). The first call therefore depends on nothing
behind it: a claim that is refused, reverts or is held costs the dispute's
call of its batch nothing. Across ticks the lane treats a claim as it does a
refund (below). One sent on an earlier tick and still pending has the nonce
a new move needs; the move is turned down as a replacement and waits for the
claim's inclusion. The wait is not always that one inclusion and a polling
interval. A refused head does not stop the rest of the batch, so the lane
sends the claim again behind the move, at the next nonce, and that copy
reverts once the first lands. On a public pool it costs a reverted claim's
gas, and one more refusal of the move if the copy is mined a block after the
first. Behind a revert-protecting relay the copy can no longer succeed and
holds the nonce the move needs next: one more way to the stall of
runbooks/submit-relay.md. A pending refund does all of this today, and none
of it is built against. It takes a claim still pending on the tick a move
comes due. A node that joins sends the claim in the join's batch, and the
two usually mine together, before any later move exists; they are separate
transactions, though, and a block that takes the join alone leaves the
joiner where a node that claimed alone is.

The claim first in the batch was weighed against this. It turns that
refusal into an admission, since a pool admits a new call behind a pending
one and mines the two together. But it puts the dispute's call behind a
call with no deadline on every epoch. A pool short of the whole batch would
admit the claim, about 0.73M gas of reserve, and refuse the bond-carrying
join until the claim mined. And behind a revert-protecting relay a claim
overtaken by foreclosure or a rotation of its slot, between its send and its
inclusion, would hold the join for the relay's hold. A bounded wait of a
later move is the smaller price. What would reopen the order: claims found
pending across ticks often enough for that wait to cost real time, or a
purpose for the claim under which it should not yield.

The copy could be removed in the lane: a call refused as a replacement
would end its batch, costing what follows it, none of which has a deadline,
a tick at most. It was weighed and left. On a public pool it saves a
reverted claim or refund, rarely. Behind a relay the copy is one more
transaction that can no longer succeed, as is the send of every honest node
that loses a race for a step, and the relay's third requirement bounds them
all (runbooks/submit-relay.md). Holding back the claim alone was not
pursued: a refund is a call of the same kind in the same place, and the
lane would have to be told which is which. What would reopen it: a relay in
use that refuses a different transaction at a nonce it holds and frees it
only near G.

The node deliberately finishes its refunds before participating in the next
epoch. Other participants can advance the chain meanwhile. Operation accepts
this modest participation delay within the dispute allowance; there is no
promise that recovery never delays another action.

The Hero's machine work runs inside the manager's tick: commitment builds
while it assembles its path, proofs and descents while it prepares. It hands
the runtime worker off, so the reader and runner keep running, and nothing
deadline-bearing waits on the manager meanwhile. That rests on the
single-path Hero, not on a test: it has one engaged match per level, and a
cold build starts only after the seal that created its level mined, so none
of its own actions is pending; settlement is planned only once the root has a
winner; and a sentry claim and
refunds have no deadline (`tryRecoveringBond` has no time arm). A tick plans
from the view it took before its build and does not observe again: the lane
estimates the action at latest, and every verb's guard (phase, clock expiry,
opening, closure, an initialized clock) makes a stale call revert there or
leaves it the correct move, while a join waits for Solid. So a child that
finalized during the build is joined on the next tick, one polling interval
later, taken from T's slack over the build rather than from G. A stop request
cuts the work short (Process layout). Two cases do put a build on the Hero's
clock: a fresh data directory while a dispute is engaged rebuilds every
engaged level's commitment, so upgrade or rebuild between disputes; and a
reorg that drops a seal mid-build leaves the node silent until the build ends
and one polling interval after. Reads pinned to the heads sampled before the
build (the refund scan's finalized head, the join's bond, the sentry claim's
views) may fail once on a pruned provider after a long build and retry on the
next tick.

The lane is stateless. For every submission it reads the account's mined nonce
at Latest, obtains a fresh EIP-1559 fee estimate, and signs the batch at
consecutive nonces from that base. It submits each raw transaction to the
configured endpoint in order; a rejected submission does not discard the tail.
It does not wait for a receipt. Each gas limit is the estimate at latest plus
half again, at least 650,000: a join or win that finds a rival's commitment
dangling at inclusion takes the pairing branch, which stores new slots, and a
rival can front-run to force it. Under EIP-8037's state-gas pricing
(Glamsterdam, live on Sepolia) a join's move measured 489,365 gas over its
estimate, 76% of the estimate; before the fork the harness measured 110,161.
A call estimated just before the fork activates may still run out of gas
once; the next tick re-estimates at the new prices. The limit stops at the
EIP-7825 cap when the estimate fits under it, so the padding never makes an
admissible call inadmissible and never funds an EIP-8037 reservoir, whose
state gas the refund meter cannot see. A call whose estimate at latest fails,
by a revert or otherwise, is not sent: it costs nothing, and the lane warns
with the reason: the custom error decoded against the consensus, tournament
and step bindings by name, or the RPC error as is. The next tick plans it
again, so a transient failure costs one polling interval, as a failed
planning read does; a guessed limit would not rescue it, since the pool
reserves the whole limit at the max fee against the balance. The manager logs
an error, with that reason, once the same call (verb, target and calldata)
has been planned for G, since the node keeps planning a step it cannot take;
one skip is routine with several honest nodes on one commitment, when another
node's copy of the step mines between this node's read and its estimate. The
node harness fails on any honest skip. Already-known transactions, underpriced
replacements, stale nonces and sends the endpoint did not answer are ordinary
retry states; every later tick rebuilds intent from fresh observation. A
re-signed pending slot repeats its bytes only while the fee quote repeats, so
on a live chain the pool usually answers replacement underpriced rather than
already known, and a signer with a random ECDSA nonce (KMS) changes only that
verdict. The
mempool or a separately configured revert-protecting endpoint arbitrates
races and duplicates. The lane observes no receipts, so a call that passes
its estimate and loses a race before inclusion is paid for. Every contested
step races among the honest nodes that share a commitment, so each may pay for
the reverts of steps another won, a reverted leaf proof's calldata included.
An adversary who orders transactions can impose the same cost on every honest
action by landing an identical copy first, up to the EIP-7623 floor of a
maximum-input leaf proof, about 3.76M gas, at no extra bond
(reviews/2026-10-13-prt-cyber-verification, L-06). On L1 a copy can also pay
for itself: the refund pays whoever lands a step, and its slack can exceed a
copier's cost (prt-refund-accounting.md), so copies may come from
opportunists as well. The copy still makes the move, so without a relay this
is a slow drain on the signer, a degradation and not a loss of defense. A
revert-protecting relay behind `--blockchain-http-submit-endpoint` avoids
that cost, and the node recommends one on L1 as cost protection, logging at
startup when there is none, on any chain but anvil's. A relay has a cost of
its own, a held nonce (below), so one that frees a held nonce quickly is
preferred; on an L2 without a public mempool, and on testnets, where no
known relay includes, one is usually unnecessary.

A slot the pool turns down on price is signed once more at the quote's max
fee with the tip raised to it. geth replaces only on 10% more of both fees,
and the quote's max fee is twice the latest base fee plus the market tip, so
the retry displaces any pending transaction the base fee has outrun, which a
fresh quote with a flat market tip could not. On a public pool, a pending
transaction that survives the retry has a fee cap above 1.8 times the latest
base fee, so it is includable and is waited out: a changed intent behind it
costs at most that transaction's inclusion and a paid revert. The retry has
costs. A replaced slot pays its full max fee, and the excess over the refund
price (base fee plus 10 gwei, dispute-game.md) is not refunded. A healthy
pending transaction is replaced too once the quote's max fee has risen 10%
since it was signed, which ordinary rising congestion does. The retry ignores
intent: when a transient Hero planning failure shrinks a wave to its
recoveries, a recovery may displace the pending Hero action at the same nonce
for a tick. A full pool or a minimum tip (a bare "transaction underpriced")
takes the same retry with a warning, and logs an error when the retry is
refused too.

Behind a revert-protecting relay, waiting out does not hold for a pending
transaction that can no longer succeed: the relay never includes it, so it
holds its nonce until the relay admits another transaction at that nonce,
which the next tick's re-sign then is, or drops the held one. No relay
documents the first, and Flashbots Protect documents the second after 25
blocks by default; runbooks/submit-relay.md measures both. A sentry claim
can become such a transaction between its send and its inclusion, by
foreclosure or its slot rotated away, and then holds the next move's nonce
(runbooks/submit-relay.md, When a relay misbehaves). A race between
honest nodes never holds its winner: the winner's nonce advanced, so it
defends the next step while the losers wait. The commitment waits only when
every honest transaction for a step is doomed at once: by an adversary's
copy, timed blind into the send-to-inclusion window the relay hides, or by the
opponent's expiry overtaking a leaf proof, whose fallback timeout claim then
queues behind it (todo.md, the timeout-claim item). Each such occurrence lands
the next action up to the hold R later, about R + one polling interval +
inclusion - G beyond G, drawn from C: about 40 s with Flashbots' default 25
blocks. The draw is bounded by R and documented rather than engineered away,
so the lane stays stateless: a relay that frees a held nonce well within G
draws nothing, and one whose hold has no bound does not qualify.

The signer must be exclusive to one node instance. A pool admits a batch only
while the balance covers every gas limit at its max fee plus its value, join
bonds included. After its sends the lane reads the balance and logs an error
on each tick whose batch reserves more; the check is advisory, since holding a
dispute step is the stall, and it speaks on the batch's first tick, which
matters behind a private relay that accepts an unaffordable batch silently.
The reserve is a lower bound: transactions an earlier, longer batch left
pooled count too. A join whose bond alone exceeds the balance fails its
estimate, so it is not sent and not counted; it pages once it has been
planned for G, with the estimate's error. The provisioning floor and its
assumed peak fee live in the node README.

## Performance stance

The node claims only that it adds no work over the emulator's own. Whether
a geometry fits an application on given hardware is measured on the node's
own leaf path (the node crate's `measure.rs --constants`,
docs/measurements/constants.md) and sized by the operator; the node never
refuses to run for performance. CI gates deterministic work
counts, never time (`engine/spec.rs`: a leaf build runs each ustep once, an
idle stretch costs one captured cycle per stratum span (at most 256 per
build), folded spans cost no machine work; a join
replays the disputed input's prefix once for the build and once per stored
fanout stratum, five times at height 38, within the measured overhead).
Before releases and hot-path changes, `just measure-node-vs-emulator` times a
cold join and a deep proof against the emulator on the same host, with peak
RSS and disk (docs/measurements/node-vs-emulator.md). At runtime the Hero
logs each action's preparation time, commitment builds included.

## Known debts

None open. A new debt is listed here with the doc that owns its reasoning.

Kept on purpose: `--blockchain-id` must be a chain alloy names, although the
name only sets a client poll interval that no production path polls with and
the `eth_chainId` check is the guard. Every supported chain is named, so the
gate refuses nothing the node supports, and removing it would touch several
signatures for no change in behavior.
