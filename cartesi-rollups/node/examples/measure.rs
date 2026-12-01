// (c) Cartesi and individual authors (see AUTHORS)
// SPDX-License-Identifier: Apache-2.0 (see LICENSE)

//! The measurement harness times operations that must fit within dispute
//! deadlines. It regenerates docs/measurements/measurements.md. Run through
//! `just measure`; committing a regenerated table is a reviewed act,
//! fixtures-style.

use anyhow::Result;
use clap::{Parser, ValueEnum};
use std::fmt::Write as _;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use alloy::primitives::{Address, U256};
use alloy::sol_types::SolCall;
use cartesi_machine::constants::rollup::LOG2_MAX_UARCH_CYCLES_PER_MCYCLE;
use cartesi_sling_node::engine::{
    DisputeSource, EngineConfig, Hashing, Level, MachineStf, Positioner, Quartet, Stf, Structure,
    TournamentGeometry, fold_runs,
};
use cartesi_sling_node::machine_runner::DEFAULT_SNAPSHOT_GAP_INPUTS;
use cartesi_sling_node::merkle::Digest;
use cartesi_sling_node::storage::{Input as StorageInput, InputId, Seed, Storage, Template};

#[derive(Clone, Copy, Debug, Eq, PartialEq, ValueEnum)]
enum BaselineProfile {
    Echo,
    Stress,
}

impl BaselineProfile {
    fn regeneration_command(self, full: bool) -> &'static str {
        match (self, full) {
            (Self::Echo, false) => "just measure",
            (Self::Echo, true) => "just measure --full",
            (Self::Stress, false) => "just measure-stress",
            (Self::Stress, true) => "just measure-stress --full",
        }
    }

    fn caveat(self) -> &'static str {
        match self {
            Self::Echo => {
                "Caveats: the echo workload is idle-dominated (it yields almost\n\
                 immediately), so span replays here exercise the idle-churn path.\n\
                 Use `just measure-stress --full` for the instruction-heavy synthetic\n\
                 sample."
            }
            Self::Stress => {
                "Caveats: the stress workload is a synthetic SHA-256 burn with high\n\
                 instruction density. Its rows are workload-specific samples, not\n\
                 protocol worst cases or a representative application average."
            }
        }
    }
}

#[derive(Parser)]
struct Args {
    /// Machine template image (built by `just setup-local`).
    #[arg(long, default_value = "test/programs/echo/machine-image")]
    machine: PathBuf,

    /// Workload profile used to label baseline report provenance and caveats.
    #[arg(long, value_enum, default_value = "echo")]
    profile: BaselineProfile,

    /// Write the report here instead of stdout.
    #[arg(long)]
    out: Option<PathBuf>,

    /// Include the 2^44-ustep span replay at stride 2^27, potentially
    /// minutes of machine time.
    #[arg(long)]
    full: bool,

    /// Derive tournament level constants instead of the baseline report.
    /// Needs a compute-heavy workload (the stress image).
    #[arg(long)]
    constants: bool,

    /// Accepted slowdown of the root-level eager commitment
    /// (docs/dimensioning.md: an aggregate authored by the trusted
    /// app, so priced at average density).
    #[arg(long, default_value_t = 2.0)]
    root_slowdown: f64,

    /// Commitment budgets T (minutes) to derive for: the time every inner
    /// tournament's commitment must build within.
    #[arg(long, value_delimiter = ',', default_values_t = vec![60u64, 120])]
    commitment_budget_minutes: Vec<u64>,

    /// Pragmatic stand-in for a reference machine: measured throughput
    /// is divided by this before any derivation, and the factor is
    /// printed into the output so results carry their caveat.
    #[arg(long, default_value_t = 2.0)]
    hardware_slack: f64,

    /// Time a cold leaf join and a deep proof against the emulator doing
    /// the same work in process: the runbook recipe for the node's
    /// no-overhead claim (node-architecture.md, performance stance).
    #[arg(long)]
    node_vs_emulator: bool,

    /// Snapshot gap for --node-vs-emulator. The join targets the gap's
    /// last input, so positioning replays the whole gap.
    #[arg(long, default_value_t = DEFAULT_SNAPSHOT_GAP_INPUTS)]
    gap_inputs: u64,

    /// Leaf-tournament height for --node-vs-emulator: 38 is the
    /// canonical two-level leaf; lower it for a quick run.
    #[arg(long, default_value_t = CANONICAL_LEAF_HEIGHT)]
    leaf_height: u64,

    /// Internal: runs one --node-vs-emulator row in this process, so its
    /// peak RSS is its own.
    #[arg(long, hide = true)]
    row: Option<String>,
}

fn main() -> Result<()> {
    let args = Args::parse();
    if let Some(row) = &args.row {
        println!("{}", versus::run_row(row)?);
        return Ok(());
    }
    let image = args.machine.canonicalize()?;
    let scratch_root = std::env::temp_dir().join(format!("dave-measure-{}", std::process::id()));
    fs::create_dir_all(&scratch_root)?;

    if args.constants {
        let mut report = String::new();
        constants_report(&mut report, &args, &image, &scratch_root)?;
        let _ = fs::remove_dir_all(&scratch_root);
        return emit(&report, args.out.as_deref());
    }

    if args.node_vs_emulator {
        let mut report = String::new();
        versus::report(&mut report, &args, &image, &scratch_root)?;
        let _ = fs::remove_dir_all(&scratch_root);
        return emit(&report, args.out.as_deref());
    }

    let mut report = String::new();
    // Reports record the workload path as given, not canonicalized:
    // absolute session-worktree paths rotted in committed baselines.
    preamble(&mut report, &args.machine, args.profile, args.full)?;
    bench_level0_fold(&mut report)?;
    bench_snapshot(&mut report, &image, &scratch_root)?;
    bench_clone_loop(&mut report, &image, &scratch_root)?;
    if args.profile == BaselineProfile::Echo {
        bench_runner(&mut report, &image, &scratch_root)?;
    }
    bench_atoms(&mut report, &image, &scratch_root)?;
    bench_quartets(&mut report, &image, &scratch_root, args.full)?;

    let _ = fs::remove_dir_all(&scratch_root);
    emit(&report, args.out.as_deref())
}

fn emit(report: &str, out: Option<&Path>) -> Result<()> {
    match out {
        Some(path) => {
            fs::write(path, report)?;
            eprintln!("wrote {}", path.display());
        }
        None => print!("{report}"),
    }
    Ok(())
}

fn preamble(report: &mut String, image: &Path, profile: BaselineProfile, full: bool) -> Result<()> {
    writeln!(report, "# Measurement baseline")?;
    writeln!(report)?;
    writeln!(
        report,
        "Generated by `{}` (cartesi-rollups/node/examples/measure.rs);\n\
         regenerate on the machine that matters and commit the diff. One\n\
         sample per operation - treat entries as order-of-magnitude until\n\
         the harness grows repetitions and percentiles.",
        profile.regeneration_command(full),
    )?;
    writeln!(report)?;
    writeln!(report, "Workload: `{}`.", image.display())?;
    writeln!(report, "{}", profile.caveat())?;
    writeln!(
        report,
        "Not yet measured: get_logs probe, RSS per worker, disk breakdown\n\
         per epoch (logged node-side at roll).{}",
        if full {
            ""
        } else {
            "\n2^44-ustep span replay skipped (run with --full)."
        }
    )?;
    writeln!(report)?;
    Ok(())
}

/// Worst-case folds: alternating distinct hashes, no adjacent-run
/// merging, tail-padded to one 2^24-leaf tier - the shape of the
/// frontier's top fold (window roots plus padding). The per-window
/// fold the runner pays at each record has the same shape at height
/// 68 minus the root stride, 24 only at a 2^44 root stride; folds are
/// run-compressed, so the run count, more than the height, drives cost.
/// The 1M-run row is the OQ9 corner, now amortized one window per
/// input instead of a whole-epoch fold at every Hero construction.
fn bench_level0_fold(report: &mut String) -> Result<()> {
    writeln!(
        report,
        "## Level-0 fold (synthetic runs, one 2^24-leaf tier)"
    )?;
    writeln!(report)?;
    writeln!(report, "| runs | fold time |")?;
    writeln!(report, "|---:|---:|")?;
    const LOG2_LEAVES: u64 = 24; // the top tree: 2^24 windows
    for &count in &[1_000u64, 10_000, 100_000, 1_000_000] {
        let total: u64 = 1 << LOG2_LEAVES;
        let runs = (0..count).map(move |i| {
            let mut bytes = [0u8; 32];
            bytes[..8].copy_from_slice(&i.to_le_bytes());
            bytes[8] = 1;
            let repetitions = if i == count - 1 {
                total - (count - 1)
            } else {
                1
            };
            (Digest::from_digest(&bytes).expect("32 bytes"), repetitions)
        });
        let (_, elapsed) = timed(|| fold_runs(runs, LOG2_LEAVES))?;
        writeln!(report, "| {count} | {} |", fmt_duration(elapsed))?;
    }
    writeln!(report)?;
    Ok(())
}

fn bench_snapshot(report: &mut String, image: &Path, scratch_root: &Path) -> Result<()> {
    let (mut stf, load_template) = timed(|| MachineStf::load(image, Hashing::Sampled))?;
    let store_path = scratch_root.join("stored-machine");
    let (_, store) = timed(|| stf.store(&store_path))?;
    let (_, resume) = timed(|| MachineStf::resume(&store_path, Hashing::Sampled))?;
    let size_mb = dir_size(&store_path)? as f64 / (1024.0 * 1024.0);

    writeln!(report, "## Snapshot store and load")?;
    writeln!(report)?;
    writeln!(report, "| operation | time |")?;
    writeln!(report, "|---|---:|")?;
    writeln!(
        report,
        "| load template | {} |",
        fmt_duration(load_template)
    )?;
    writeln!(report, "| store | {} |", fmt_duration(store))?;
    writeln!(report, "| resume from store | {} |", fmt_duration(resume))?;
    writeln!(report, "| stored size | {size_mb:.1} MB |")?;
    writeln!(report)?;
    Ok(())
}

/// The CoW clone loop: the per-input cost
/// of clone -> shared open -> advance -> root_hash -> close,
/// the physical cost of each kept boundary, and the mapping-mode A/B
/// for the hash-hot sampling loop. Boundary cost is a free-space
/// delta: order of magnitude only (any concurrent writer moves it),
/// but immune to the shared-extent overcounting that breaks du on
/// reflinked files. On a filesystem without reflinks the loop
/// degrades to sparse copies and these rows price exactly that.
fn bench_clone_loop(report: &mut String, image: &Path, scratch_root: &Path) -> Result<()> {
    use cartesi_machine::config::runtime::RuntimeConfig;
    use cartesi_machine::stored::{Durable, Stored};

    let quiet = RuntimeConfig::quiet_console();
    let chain_root = scratch(scratch_root, "clone-chain")?;
    let (first, template_clone) =
        timed(|| Ok(Durable::at(image)?.clone_to(&chain_root.join("boundary-0"))?))?;
    // Every boundary stays until the loop ends, as a kept one would.
    let mut boundaries = vec![first];

    writeln!(report, "## The boundary clone loop")?;
    writeln!(report)?;
    writeln!(
        report,
        "Chain of clones over workload inputs: clone the previous boundary,\n\
         load SHARING_ALL, advance one input, root_hash (sidecars exact),\n\
         destroy. Boundary cost is the free-space delta of one whole\n\
         iteration - what keeping that boundary physically costs.\n\
         Template clone: {}.",
        fmt_duration(template_clone)
    )?;
    writeln!(report)?;
    writeln!(
        report,
        "| input | clone | load | advance | root_hash | destroy | boundary cost |"
    )?;
    writeln!(report, "|---:|---:|---:|---:|---:|---:|---:|")?;

    // The echo fixture rejects input 2 (build-echo.sh), and a rejected
    // yield takes no further input until the node reverts it.
    const INPUTS: u64 = 2;
    for k in 0..INPUTS {
        let working = chain_root.join(format!("boundary-{}", k + 1));
        let free_before = free_space_kb(&chain_root)?;
        let last = boundaries.last().expect("the template's clone");
        let (working, clone) = timed(|| Ok(last.clone_to(&working)?))?;
        let (mut machine, load) = timed(|| Ok(working.open(&quiet)?))?;
        let input = evm_advance_input(k, b"measure");
        let (_, advance) = timed(|| advance_one_input(&mut machine, &input))?;
        let (_, hash) = timed(|| Ok(machine.root_hash()?))?;
        let (closed, destroy) = timed(|| Ok(machine.close()?))?;
        boundaries.push(closed.expect("a shared open owns its directory"));
        let free_after = free_space_kb(&chain_root)?;
        let churn_mb = (free_before as i64 - free_after as i64) as f64 / 1024.0;

        writeln!(
            report,
            "| {k} | {} | {} | {} | {} | {} | {churn_mb:.1} MB |",
            fmt_duration(clone),
            fmt_duration(load),
            fmt_duration(advance),
            fmt_duration(hash),
            fmt_duration(destroy),
        )?;
    }
    writeln!(report)?;

    // The hash-hot sampling loop under each mapping: does MAP_SHARED
    // slow the ustep + root_hash pair the leaf level's collect lives
    // in? A fresh clone per mapping (a shared open locks and mutates
    // its directory).
    writeln!(report, "| hash-hot pairs (uarch step + root_hash) | rate |")?;
    writeln!(report, "|---|---:|")?;
    let last = boundaries.last().expect("the template's clone");
    for (tag, label, shared) in [
        ("private", "private mapping", false),
        ("shared", "shared mapping", true),
    ] {
        let clone = last.clone_to(&chain_root.join(format!("pairs-{tag}")))?;
        let mut machine = if shared {
            clone.open(&quiet)?
        } else {
            clone.load(&quiet)?
        };
        let pairs = 500u64;
        let start = Instant::now();
        for _ in 0..pairs {
            if machine.uarch_halt_flag()? {
                machine.reset_uarch()?;
            } else {
                let ucycle = machine.ucycle()?;
                machine.run_uarch(ucycle + 1)?;
            }
            machine.root_hash()?;
        }
        let elapsed = start.elapsed();
        writeln!(
            report,
            "| {label} | {:.0}/s |",
            pairs as f64 / elapsed.as_secs_f64()
        )?;
    }
    writeln!(report)?;

    Ok(())
}

/// The runner's whole time per input on its production path
/// (`MachineRunner::process_rollup`: the plan, the window collect at the
/// root stride, the clone rotation and one publication per gap), over
/// full batches of the default gap. The window roots make the root stride
/// part of the figure, so this runs on the canonical table, not on
/// `bench_geometry`'s coarser one. The echo fixture rejects by the
/// input's index field (build-echo.sh), so a batch carrying that index is
/// a batch of rejections. Three streams: all accepted, all rejected, and
/// alternating, a rejection before each accepted input: there every
/// accepted input runs on a fresh clone, and every rejected one reloads
/// a checkpoint nothing has read.
fn bench_runner(report: &mut String, image: &Path, scratch_root: &Path) -> Result<()> {
    use cartesi_sling_node::machine_runner::MachineRunner;
    use cartesi_sling_node::sync::ShutdownSignal;

    const BATCHES: u64 = 4;
    const REJECTED_INDEX: u64 = 2;
    let count = BATCHES * DEFAULT_SNAPSHOT_GAP_INPUTS;

    writeln!(report, "## The runner per input")?;
    writeln!(report)?;
    writeln!(
        report,
        "`MachineRunner::process_rollup` over {count} inputs per stream at the\n\
         default gap of {DEFAULT_SNAPSHOT_GAP_INPUTS}, on the canonical two-level table \
         (window roots at\n\
         stride 2^{CANONICAL_LEAF_HEIGHT}): the whole time per input, the application's \
         work and one\n\
         publication per gap included. The alternating stream rejects an input\n\
         before each one it accepts."
    )?;
    writeln!(report)?;
    writeln!(report, "| inputs | time per input | rate |")?;
    writeln!(report, "|---|---:|---:|")?;

    // The index field of the `j`th accepted input: any but the rejected.
    let accepted = |j: u64| if j >= REJECTED_INDEX { j + 1 } else { j };
    // Where the accepted stream stood half way. The alternating stream
    // takes the same inputs, a rejection before each, so it ends there.
    let mut accepted_half_way = None;

    for label in ["accepted", "rejected", "alternating"] {
        let state_dir = scratch(scratch_root, &format!("runner-{label}"))?;
        let geometry = two_level_geometry(CANONICAL_LEAF_HEIGHT)?;
        let mut storage = seeded_storage(&state_dir, image, geometry)?;
        let rows: Vec<StorageInput> = (0..count)
            .map(|k| {
                let index = match label {
                    "accepted" => accepted(k),
                    "rejected" => REJECTED_INDEX,
                    _ if k % 2 == 0 => REJECTED_INDEX,
                    _ => accepted(k / 2),
                };
                StorageInput {
                    id: InputId {
                        epoch_number: 0,
                        input_index_in_epoch: k,
                    },
                    data: evm_advance_input(index, b"measure"),
                }
            })
            .collect();
        storage.insert_consensus_data(0, rows.iter(), std::iter::empty())?;
        let boundary = *storage
            .snapshot_hash(0, 0)?
            .as_ref()
            .expect("the seed registers the epoch start");

        let mut runner = MachineRunner::new(
            Storage::new(&state_dir)?,
            DEFAULT_SNAPSHOT_GAP_INPUTS,
            Duration::ZERO,
            ShutdownSignal::default(),
        )?;
        let (_, elapsed) = timed(|| runner.process_rollup())?;
        let published = storage.snapshot_hash(0, count)?;
        anyhow::ensure!(published.is_some(), "the runner left inputs unpublished");
        // A rejection restores the pre-input state, so a batch of them
        // ends where it started, and one between two accepted inputs
        // leaves no trace.
        let taken_as_such = match label {
            "accepted" => {
                accepted_half_way = storage.snapshot_hash(0, count / 2)?;
                published != Some(boundary)
            }
            "rejected" => published == Some(boundary),
            _ => published == accepted_half_way,
        };
        anyhow::ensure!(
            taken_as_such,
            "the workload did not take the {label} inputs as such"
        );

        let per_input = elapsed / count as u32;
        writeln!(
            report,
            "| {label} | {} | {:.1}/s |",
            fmt_duration(per_input),
            1.0 / per_input.as_secs_f64(),
        )?;
        drop(runner);
        let _ = fs::remove_dir_all(&state_dir);
    }
    writeln!(report)?;
    Ok(())
}

/// One input through a raw machine, the advance path's shape minus
/// leaf collection: CMIO delivery with the pre-input revert root, then
/// run to the next manual yield.
fn advance_one_input(machine: &mut cartesi_machine::machine::Machine, input: &[u8]) -> Result<()> {
    use cartesi_machine::constants::break_reason;
    use cartesi_machine::types::cmio::CmioResponseReason;

    anyhow::ensure!(machine.iflags_y()?, "machine must be awaiting input");
    let revert_root = machine.root_hash()?;
    machine.send_cmio_response(CmioResponseReason::Advance, input, Some(&revert_root))?;
    loop {
        match machine.run(u64::MAX)? {
            break_reason::YIELDED_AUTOMATICALLY | break_reason::YIELDED_SOFTLY => continue,
            break_reason::YIELDED_MANUALLY => break Ok(()),
            reason => anyhow::bail!("unexpected break reason {reason}"),
        }
    }
}

/// Available space of the filesystem holding `path`, in KB (df).
fn free_space_kb(path: &Path) -> Result<u64> {
    let out = std::process::Command::new("df")
        .arg("-k")
        .arg(path)
        .output()?;
    anyhow::ensure!(out.status.success(), "df failed");
    let text = String::from_utf8_lossy(&out.stdout);
    let row = text
        .lines()
        .nth(1)
        .ok_or_else(|| anyhow::anyhow!("df: no data row"))?;
    let avail = row
        .split_whitespace()
        .nth(3)
        .ok_or_else(|| anyhow::anyhow!("df: no available column"))?;
    Ok(avail.parse()?)
}

/// The primitive rates every extrapolation is built from, measured on
/// the real machine: idle churn (the ustep/ureset cycle a yielded
/// machine burns per big cycle), the input feed, active usteps, and
/// the ustep+state_hash pair that leaf-level sampling pays per leaf.
fn bench_atoms(report: &mut String, image: &Path, scratch_root: &Path) -> Result<()> {
    let input = evm_advance_input(0, b"measure");
    let mut stf = MachineStf::load(image, Hashing::PerStep)?
        .with_inputs(vec![input], scratch(scratch_root, "atoms")?);

    // Idle churn on the pristine yielded machine. Counts real usteps
    // (ustep is identity once the uarch halts, so drive whole cycles).
    let idle_cycles = 2_000u64;
    let mut idle_usteps = 0u64;
    let start = Instant::now();
    let mut cycles = 0u64;
    while cycles < idle_cycles {
        if stf.uarch_halted()? {
            stf.ureset()?;
            cycles += 1;
        } else {
            stf.ustep()?;
            idle_usteps += 1;
        }
    }
    let idle_elapsed = start.elapsed();
    let idle_per_cycle = idle_usteps as f64 / idle_cycles as f64;

    // One real input feed (the fused transition's expensive half).
    let (_, feed) = timed(|| stf.feed(0))?;

    // Active usteps: the fed input gives the uarch real work.
    let active_usteps = 200_000u64;
    let start = Instant::now();
    let mut done = 0u64;
    while done < active_usteps {
        if stf.uarch_halted()? {
            stf.ureset()?;
        } else {
            stf.ustep()?;
            done += 1;
        }
    }
    let active_elapsed = start.elapsed();

    // The leaf level's sampling workload: every ustep dirties state,
    // every sample pays a root hash.
    let pairs = 500u64;
    let start = Instant::now();
    for _ in 0..pairs {
        if stf.uarch_halted()? {
            stf.ureset()?;
        } else {
            stf.ustep()?;
        }
        stf.state_hash()?;
    }
    let pairs_elapsed = start.elapsed();

    writeln!(report, "## Machine atoms")?;
    writeln!(report)?;
    writeln!(report, "| atom | rate |")?;
    writeln!(report, "|---|---:|")?;
    writeln!(
        report,
        "| idle big cycles (churn + ureset) | {:.0}/s ({:.1} usteps/cycle) |",
        idle_cycles as f64 / idle_elapsed.as_secs_f64(),
        idle_per_cycle,
    )?;
    writeln!(report, "| input feed | {} |", fmt_duration(feed))?;
    writeln!(
        report,
        "| active usteps | {:.2} M/s |",
        active_usteps as f64 / active_elapsed.as_secs_f64() / 1e6,
    )?;
    writeln!(
        report,
        "| ustep + state_hash pair | {:.0}/s |",
        pairs as f64 / pairs_elapsed.as_secs_f64(),
    )?;
    writeln!(report)?;
    Ok(())
}

/// Real span replays through the facade's node(), each on a fresh
/// storage and factory (guaranteed miss), then the same quartet
/// again (hit).
fn bench_quartets(
    report: &mut String,
    image: &Path,
    scratch_root: &Path,
    full: bool,
) -> Result<()> {
    let mut spans: Vec<(&str, u64, u64)> = vec![
        ("uarch span", 0, LOG2_MAX_UARCH_CYCLES_PER_MCYCLE),
        ("mid stride", 27, 10),
        ("coarse", 44, 4),
        ("dense 2^27 usteps", 0, 27),
    ];
    if full {
        spans.push(("2^44 usteps at mid stride", 27, 17));
    }

    let workload = image
        .parent()
        .and_then(|p| p.file_name())
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| "unknown".into());
    writeln!(
        report,
        "## Span replays (get_or_compute, two-input {workload} epoch)"
    )?;
    writeln!(report)?;
    writeln!(report, "| span | quartet | miss | cache hit |")?;
    writeln!(report, "|---|---|---:|---:|")?;

    for (index, (label, log2_stride, height)) in spans.into_iter().enumerate() {
        let mut source = two_input_epoch(image, scratch_root, &format!("quartet-{index}"))?;
        let quartet = Quartet::level_root(0, log2_stride, height);

        let (_, miss) = timed(|| source.node(&quartet))?;
        let (_, hit) = timed(|| source.node(&quartet))?;
        writeln!(
            report,
            "| {label} | r{log2_stride} h{height} | {} | {} |",
            fmt_duration(miss),
            fmt_duration(hit),
        )?;
    }
    Ok(())
}

/// A store seeded at epoch 0 from `image`, which stands for the
/// deployment's initial state.
fn seeded_storage(state_dir: &Path, image: &Path, geometry: TournamentGeometry) -> Result<Storage> {
    let image = Template::inspect(image)?;
    let config =
        EngineConfig::for_deployment(0, Address::ZERO, Address::ZERO, *image.hash(), geometry);
    let seed = Seed {
        image,
        epoch: 0,
        watermark: 0,
    };
    Ok(Storage::initialize(state_dir, Some(&seed), &config)?)
}

/// A dispute source over a two-input epoch 0 of the workload.
fn two_input_epoch(
    image: &Path,
    scratch_root: &Path,
    tag: &str,
) -> Result<DisputeSource<Positioner>> {
    let inputs = [
        evm_advance_input(0, b"hello dave"),
        evm_advance_input(1, b"hello again, dave"),
    ];
    let mut storage = seeded_storage(&scratch(scratch_root, tag)?, image, bench_geometry()?)?;
    let rows: Vec<StorageInput> = inputs
        .iter()
        .enumerate()
        .map(|(i, data)| StorageInput {
            id: InputId {
                epoch_number: 0,
                input_index_in_epoch: i as u64,
            },
            data: data.clone(),
        })
        .collect();
    storage.insert_consensus_data(0, rows.iter(), std::iter::empty())?;
    DisputeSource::on_store(storage, 0)
}

/// Peak resident set size of this process so far.
fn peak_rss_bytes() -> u64 {
    let mut usage = std::mem::MaybeUninit::<libc::rusage>::zeroed();
    // SAFETY: getrusage only writes the struct it is handed.
    let usage = unsafe {
        libc::getrusage(libc::RUSAGE_SELF, usage.as_mut_ptr());
        usage.assume_init()
    };
    let max = u64::try_from(usage.ru_maxrss).unwrap_or(0);
    // macOS reports bytes, Linux kibibytes.
    if cfg!(target_os = "macos") {
        max
    } else {
        max * 1024
    }
}

/// The canonical input encoding (Inputs.sol EvmAdvance), mirroring the
/// differential tests; raw bytes would crash the rollup driver.
fn evm_advance_input(index: u64, payload: &[u8]) -> Vec<u8> {
    alloy::sol! {
        function EvmAdvance(
            uint256 chainId,
            address appContract,
            address msgSender,
            uint256 blockNumber,
            uint256 blockTimestamp,
            uint256 prevRandao,
            uint256 index,
            bytes memory payload
        ) external;
    }
    EvmAdvanceCall {
        chainId: U256::from(31337),
        appContract: Address::ZERO,
        msgSender: Address::ZERO,
        blockNumber: U256::from(1),
        blockTimestamp: U256::from(1),
        prevRandao: U256::from(0),
        index: U256::from(index),
        payload: payload.to_vec().into(),
    }
    .abi_encode()
}

fn timed<T>(f: impl FnOnce() -> Result<T>) -> Result<(T, Duration)> {
    let start = Instant::now();
    let value = f()?;
    Ok((value, start.elapsed()))
}

fn scratch(root: &Path, tag: &str) -> Result<PathBuf> {
    let path = root.join(tag);
    fs::create_dir_all(&path)?;
    Ok(path)
}

fn dir_size(path: &Path) -> Result<u64> {
    let mut total = 0;
    for entry in fs::read_dir(path)? {
        let entry = entry?;
        let meta = entry.metadata()?;
        total += if meta.is_dir() {
            dir_size(&entry.path())?
        } else {
            meta.len()
        };
    }
    Ok(total)
}

fn fmt_duration(d: Duration) -> String {
    let secs = d.as_secs_f64();
    if secs >= 1.0 {
        format!("{secs:.2} s")
    } else if secs >= 1e-3 {
        format!("{:.1} ms", secs * 1e3)
    } else {
        format!("{:.0} us", secs * 1e6)
    }
}

//
// prt/measure_constants remains a complementary emulator-level
// harness. Measurement invariants
// (docs/dimensioning.md): halt AND yield guarded on every timed
// region, steady-state input-fed sampling instead of boot,
// conservative floor rounding instead of floor+1.
//

const LOG2_EPOCH_RULER_SPAN: u64 = Structure::PRODUCTION.log2_ruler_span();

const BENCH_LOG2STEP: [u64; 3] = [44, 27, 0];
const BENCH_HEIGHT: [u64; 3] = [
    LOG2_EPOCH_RULER_SPAN - BENCH_LOG2STEP[0],
    BENCH_LOG2STEP[0] - BENCH_LOG2STEP[1],
    BENCH_LOG2STEP[1] - BENCH_LOG2STEP[2],
];

/// The three-level table the span replays pin; they never touch window
/// roots, so only its validity matters.
fn bench_geometry() -> Result<TournamentGeometry> {
    let levels = BENCH_LOG2STEP
        .iter()
        .zip(BENCH_HEIGHT)
        .map(|(&log2_stride, height)| Level {
            log2_stride,
            height,
        })
        .collect();
    TournamentGeometry::new(levels, &Structure::PRODUCTION)
}

/// The leaf height of the canonical two-level table [38, 0] / [54, 38]
/// (docs/dimensioning.md).
const CANONICAL_LEAF_HEIGHT: u64 = 38;

/// The two-level table whose root stride is its leaf's height.
fn two_level_geometry(leaf_height: u64) -> Result<TournamentGeometry> {
    let structure = Structure::PRODUCTION;
    let levels = vec![
        Level {
            log2_stride: leaf_height,
            height: structure.log2_ruler_span() - leaf_height,
        },
        Level {
            log2_stride: 0,
            height: leaf_height,
        },
    ];
    TournamentGeometry::new(levels, &structure)
}

/// Big cycles per timed leaf-build sample, and the samples whose median
/// prices the leaf.
const LEAF_SAMPLE_BIGS: u64 = 1 << 10;
const LEAF_SAMPLES: usize = 5;

/// Steady-state rates plus the hash-cost curve, all measured
/// mid-computation on a fed machine.
struct SteadyAtoms {
    avg_usteps_per_big: f64,
    dense_bigs_per_sec: f64,
    /// (delta in big cycles, median run time, median hash time).
    curve: Vec<(u64, Duration, Duration)>,
}

/// A machine kept in active computation: re-feeds inputs as the
/// workload consumes them, and refuses to let any timed region see an
/// input boundary or terminal state.
struct ActiveMachine {
    stf: MachineStf,
    inputs: Vec<Vec<u8>>,
    next_input: usize,
}

impl ActiveMachine {
    /// Loaded as the dispute loads the work being priced: per-step for
    /// the leaf build, sampled for the hash-cost curve.
    fn load(image: &Path, scratch_root: &Path, hashing: Hashing) -> Result<Self> {
        let inputs: Vec<Vec<u8>> = (0..16)
            .map(|i| evm_advance_input(i, b"constants"))
            .collect();
        let stf = MachineStf::load(image, hashing)?.with_inputs(
            inputs.clone(),
            scratch(scratch_root, &format!("constants-{hashing:?}"))?,
        );
        let mut this = Self {
            stf,
            inputs,
            next_input: 0,
        };
        this.ensure_active()?;
        Ok(this)
    }

    /// Feeds the next input if the workload yielded, then skips the
    /// input handler's prologue so sampling sees the workload proper:
    /// the stress handler's process startup (fork/exec, the first ~15k
    /// big cycles) is denser and slower than the steady burn after it.
    fn ensure_active(&mut self) -> Result<()> {
        anyhow::ensure!(
            !self.stf.terminal()?,
            "machine became terminal; --constants needs a yielding compute workload"
        );
        if self.stf.yielded()? {
            anyhow::ensure!(
                self.next_input < self.inputs.len(),
                "workload too light for --constants (exhausted {} inputs); use the stress image",
                self.inputs.len(),
            );
            let window = self.next_input as u64;
            self.next_input += 1;
            self.stf.feed(window)?;
            const PROLOGUE_BIGS: u64 = 1 << 20;
            let ran = self.stf.run_big(PROLOGUE_BIGS)?;
            anyhow::ensure!(ran == PROLOGUE_BIGS, "input's compute too small to sample");
        }
        Ok(())
    }

    fn assert_active(&mut self, context: &str) -> Result<()> {
        anyhow::ensure!(
            !self.stf.yielded()? && !self.stf.terminal()?,
            "machine left the active state during {context}; workload too light"
        );
        Ok(())
    }
}

fn measure_steady_atoms(image: &Path, scratch_root: &Path) -> Result<SteadyAtoms> {
    let machine = &mut ActiveMachine::load(image, scratch_root, Hashing::PerStep)?;
    // The density label, stepped and untimed: the bulk collector does
    // not report usteps.
    machine.ensure_active()?;
    let bigs_target = 500u64;
    let mut usteps = 0u64;
    let mut bigs = 0u64;
    while bigs < bigs_target {
        if machine.stf.uarch_halted()? {
            machine.stf.ureset()?;
            bigs += 1;
        } else {
            machine.stf.ustep()?;
            usteps += 1;
        }
    }
    machine.assert_active("the density sample")?;
    let avg_usteps_per_big = usteps as f64 / bigs as f64;

    // The leaf build rate on the node's own path: the bulk collection
    // build_tall drives (MachineStf::load collects in bulk). Mid-input
    // it returns every requested root.
    let mut leaf = Vec::new();
    for _ in 0..LEAF_SAMPLES {
        let start = Instant::now();
        let roots = machine.stf.big_cycle_roots(LEAF_SAMPLE_BIGS)?;
        leaf.push(start.elapsed());
        machine.assert_active("the leaf sample")?;
        anyhow::ensure!(
            roots.len() as u64 == LEAF_SAMPLE_BIGS,
            "leaf sample ran short"
        );
    }
    leaf.sort();
    let dense_bigs_per_sec = LEAF_SAMPLE_BIGS as f64 / leaf[LEAF_SAMPLES / 2].as_secs_f64();

    // The hash-cost curve: per delta, clear the dirty set with an
    // untimed hash, run delta big cycles, then time one root hash
    // over the accumulated dirt. Samples that hit an input boundary
    // are discarded, never timed short.
    let machine = &mut ActiveMachine::load(image, scratch_root, Hashing::Sampled)?;
    let mut curve = Vec::new();
    for log2_delta in (8..=24u64).step_by(2) {
        let delta = 1u64 << log2_delta;
        let mut runs = Vec::new();
        let mut hashes = Vec::new();
        let mut attempts = 0;
        while runs.len() < 7 {
            attempts += 1;
            anyhow::ensure!(
                attempts <= 24,
                "workload too light to sample delta 2^{log2_delta}"
            );
            machine.ensure_active()?;
            machine.stf.state_hash()?;
            let start = Instant::now();
            let ran = machine.stf.run_big(delta)?;
            let run_time = start.elapsed();
            if ran < delta {
                continue;
            }
            let start = Instant::now();
            machine.stf.state_hash()?;
            hashes.push(start.elapsed());
            runs.push(run_time);
        }
        runs.sort();
        hashes.sort();
        curve.push((delta, runs[3], hashes[3]));
    }

    Ok(SteadyAtoms {
        avg_usteps_per_big,
        dense_bigs_per_sec,
        curve,
    })
}

/// (run seconds, hash seconds) at an arbitrary delta: log-space linear
/// between measured points; run scales linearly below and above; hash
/// is flat below the first point (dirt is at least page-granular) and
/// scales linearly above the last (conservative: real dirt saturates).
fn interp_curve(curve: &[(u64, Duration, Duration)], delta: u64) -> (f64, f64) {
    let pts: Vec<(f64, f64, f64)> = curve
        .iter()
        .map(|(d, r, h)| ((*d as f64).log2(), r.as_secs_f64(), h.as_secs_f64()))
        .collect();
    let x = (delta as f64).log2();
    let (first, last) = (pts[0], pts[pts.len() - 1]);
    if x <= first.0 {
        let ratio = delta as f64 / 2f64.powf(first.0);
        return (first.1 * ratio, first.2);
    }
    if x >= last.0 {
        let ratio = delta as f64 / 2f64.powf(last.0);
        return (last.1 * ratio, last.2 * ratio);
    }
    let i = pts.windows(2).position(|w| x <= w[1].0).unwrap();
    let (a, b) = (pts[i], pts[i + 1]);
    let t = (x - a.0) / (b.0 - a.0);
    (a.1 + t * (b.1 - a.1), a.2 + t * (b.2 - a.2))
}

struct Derived {
    commitment_budget_minutes: u64,
    /// Top-down, ArbitrationConstants order.
    log2step: Vec<u64>,
    height: Vec<u64>,
    root_slowdown: f64,
}

fn derive(
    atoms: &SteadyAtoms,
    root_slowdown_budget: f64,
    commitment_budget_minutes: u64,
    slack: f64,
) -> Result<Derived> {
    let budget_secs = (commitment_budget_minutes * 60) as f64;

    // Leaf level: the tallest dense build that fits the budget at the
    // measured average density, hardware slack applied, floor rounded.
    let n_bigs = atoms.dense_bigs_per_sec / slack * budget_secs;
    anyhow::ensure!(
        n_bigs >= 2.0,
        "commitment budget too small for any leaf level"
    );
    let h_leaf = LOG2_MAX_UARCH_CYCLES_PER_MCYCLE + n_bigs.log2().floor() as u64;

    let mut log2step = vec![0u64];
    let mut height = vec![h_leaf];
    let mut stride = h_leaf;

    let root_slowdown_at = |stride: u64| {
        let d = 1u64 << (stride - LOG2_MAX_UARCH_CYCLES_PER_MCYCLE);
        let (run_s, hash_s) = interp_curve(&atoms.curve, d);
        (run_s + hash_s) / run_s
    };

    while root_slowdown_at(stride) > root_slowdown_budget {
        anyhow::ensure!(
            stride < LOG2_EPOCH_RULER_SPAN,
            "no stride within the ruler satisfies the slowdown budget"
        );
        anyhow::ensure!(log2step.len() < 8, "runaway level stack");
        let d = 1u64 << (stride - LOG2_MAX_UARCH_CYCLES_PER_MCYCLE);
        let (run_s, hash_s) = interp_curve(&atoms.curve, d);
        let per_leaf = (run_s + hash_s) * slack;
        let n = budget_secs / per_leaf;
        anyhow::ensure!(
            n >= 2.0,
            "commitment budget too small for a level at stride 2^{stride}"
        );
        let h = (n.log2().floor() as u64).min(LOG2_EPOCH_RULER_SPAN - stride);
        log2step.push(stride);
        height.push(h);
        stride += h;
    }
    anyhow::ensure!(
        stride < LOG2_EPOCH_RULER_SPAN,
        "level stack consumed the whole ruler"
    );

    let root_slowdown = root_slowdown_at(stride);
    log2step.push(stride);
    height.push(LOG2_EPOCH_RULER_SPAN - stride);
    log2step.reverse();
    height.reverse();

    Ok(Derived {
        commitment_budget_minutes,
        log2step,
        height,
        root_slowdown,
    })
}

fn constants_report(
    report: &mut String,
    args: &Args,
    image: &Path,
    scratch_root: &Path,
) -> Result<()> {
    let atoms = measure_steady_atoms(image, scratch_root)?;

    writeln!(report, "# Tournament constants derivation")?;
    writeln!(report)?;
    writeln!(
        report,
        "Generated by `just measure-level-constants` (measure.rs --constants).\n\
         Model: docs/dimensioning.md - clocks price the trusted app's AVERAGE\n\
         density; coordinates stay worst-case. Every timed region asserts the\n\
         machine is neither yielded nor halted; rounding is floor, never\n\
         floor+1."
    )?;
    writeln!(report)?;
    writeln!(
        report,
        "Workload `{}`; root slowdown budget {}; hardware slack {} (divide-\n\
         measured-throughput stand-in for a reference machine). Host {} {}\n\
         with {} threads; emulator {}.",
        args.machine.display(),
        args.root_slowdown,
        args.hardware_slack,
        std::env::consts::OS,
        std::env::consts::ARCH,
        std::thread::available_parallelism().map_or(0, |n| n.get()),
        cartesi_machine::format_emulator_version(cartesi_machine::EXPECTED_EMULATOR_VERSION),
    )?;
    writeln!(report)?;

    writeln!(report, "## Steady-state atoms")?;
    writeln!(report)?;
    writeln!(report, "| atom | value |")?;
    writeln!(report, "|---|---:|")?;
    writeln!(
        report,
        "| executed usteps per big cycle (density label) | {:.1} |",
        atoms.avg_usteps_per_big
    )?;
    writeln!(
        report,
        "| dense big cycles, the node's bulk leaf path (leaf build rate) | {:.0}/s |",
        atoms.dense_bigs_per_sec
    )?;
    writeln!(report)?;
    writeln!(
        report,
        "The leaf rate is the median of {LEAF_SAMPLES} samples of 2^{} big cycles\n\
         through MachineStf::big_cycle_roots, the emulator's bulk uarch\n\
         collector that build_tall drives for tall leaves, on a machine\n\
         loaded as a leaf build loads it. The density label comes from a\n\
         separate, untimed stepped sample.",
        LEAF_SAMPLE_BIGS.ilog2(),
    )?;
    writeln!(report)?;

    writeln!(
        report,
        "## Hash-cost curve (dirt accumulated over delta big cycles)"
    )?;
    writeln!(report)?;
    writeln!(
        report,
        "| delta (bigs) | stride | run | root hash | slowdown |"
    )?;
    writeln!(report, "|---:|---|---:|---:|---:|")?;
    for (delta, run, hash) in &atoms.curve {
        let slowdown = (run.as_secs_f64() + hash.as_secs_f64()) / run.as_secs_f64();
        writeln!(
            report,
            "| 2^{} | 2^{} | {} | {} | {:.2}x |",
            delta.ilog2(),
            delta.ilog2() as u64 + LOG2_MAX_UARCH_CYCLES_PER_MCYCLE,
            fmt_duration(*run),
            fmt_duration(*hash),
            slowdown,
        )?;
    }
    writeln!(report)?;

    writeln!(report, "## Derivations")?;
    writeln!(report)?;
    writeln!(
        report,
        "| commitment budget | levels | log2step | height | root slowdown |"
    )?;
    writeln!(report, "|---|---|---|---|---:|")?;
    for &budget in &args.commitment_budget_minutes {
        let d = derive(&atoms, args.root_slowdown, budget, args.hardware_slack)?;
        writeln!(
            report,
            "| {} min | {} | {:?} | {:?} | {:.2}x |",
            d.commitment_budget_minutes,
            d.log2step.len(),
            d.log2step,
            d.height,
            d.root_slowdown,
        )?;
    }
    writeln!(report)?;
    writeln!(
        report,
        "Heights always sum to {LOG2_EPOCH_RULER_SPAN}, and one descent earns at most one\n\
         response discount (G, responseBudget) per height unit plus the leaf\n\
         win (docs/dimensioning.md), whatever the shape; level count changes\n\
         only the per-level join and its T + 2G refill."
    )?;
    writeln!(report)?;

    writeln!(report, "## Coordinated-bump checklist")?;
    writeln!(report)?;
    writeln!(
        report,
        "Constants changes cross the contract-client compatibility boundary.\n\
         Adopt a bump only with coordinated validation of:\n\
         ArbitrationConstants.sol (LEVELS, log2step, height, COMMITMENT_BUDGET);\n\
         docs/computation-hash.md's level table; harness fixtures. The node\n\
         discovers and pins the deployed table, so it carries no stride constant."
    )?;
    writeln!(report)?;
    writeln!(report, "## Caveats")?;
    writeln!(report)?;
    writeln!(
        report,
        "One host, one run (medians within it); the density label above is\n\
         this workload's, and clocks dimensioned here inherit the\n\
         trusted-app assumption (docs/dimensioning.md). The root\n\
         slowdown figure interpolates the curve's steepest band, so it\n\
         wobbles run to run - the derived level shape is the stable\n\
         output. Rerun on validator-grade hardware before adopting\n\
         anything."
    )?;
    Ok(())
}

/// The runbook recipe behind the node's claim that it adds no overhead
/// over the emulator (node-architecture.md, performance stance): two
/// dispute actions at the heaviest placement the snapshot gap allows, each
/// timed against the emulator doing the same work in process.
///
/// - Cold join: the leaf commitment over the last dense leaf of the gap's
///   last input, on a fresh store, so the whole gap replays first, plus the
///   children and last-leaf proof the join posts. The emulator replays the
///   same inputs with cm_run and collects the span with
///   cm_collect_uarch_cycle_root_hashes, one bundle per big cycle. The two
///   roots must agree.
/// - Deep proof: the closing slot at the end of that leaf, from the input
///   boundary the join published. The emulator loads the same snapshot,
///   runs to the slot, and logs the step and the reset.
///
/// Each row runs in its own process, so its peak RSS is its own. Disk is
/// the row's free-space delta on the scratch filesystem (TMPDIR), which
/// should be the node's.
mod versus {
    use super::*;
    use anyhow::{bail, ensure};
    use cartesi_machine::config::runtime::RuntimeConfig;
    use cartesi_machine::constants::break_reason;
    use cartesi_machine::machine::Machine;
    use cartesi_machine::types::{LogType, cmio::CmioResponseReason};
    use cartesi_machine::{EXPECTED_EMULATOR_VERSION, format_emulator_version};
    use cartesi_sling_node::engine::LevelCoords;
    use serde_json::{Value, json};

    const EPOCH: u64 = 0;
    /// Mcycles per emulator collection call: bounds the result's size.
    const COLLECT_CHUNK: u64 = 4096;

    pub fn report(
        report: &mut String,
        args: &Args,
        image: &Path,
        scratch_root: &Path,
    ) -> Result<()> {
        let structure = Structure::PRODUCTION;
        let c = structure.log2_uarch_span;
        let height = args.leaf_height;
        ensure!(height > c, "the leaf must span whole big cycles");
        ensure!(args.gap_inputs >= 1, "the gap needs an input");
        let input = args.gap_inputs - 1;

        let state = scratch(scratch_root, "state")?;
        let geometry = two_level_geometry(height)?;
        let mut storage = seeded_storage(&state, image, geometry)?;
        let rows: Vec<StorageInput> = (0..args.gap_inputs)
            .map(|i| StorageInput {
                id: InputId {
                    epoch_number: EPOCH,
                    input_index_in_epoch: i,
                },
                data: evm_advance_input(i, b"versus"),
            })
            .collect();
        storage.insert_consensus_data(EPOCH, rows.iter(), std::iter::empty())?;
        drop(storage);

        // A leaf three quarters into the input: deep, and safely inside
        // its computation, since inputs of the same workload vary in
        // length (the stress image's by more than a height-27 leaf).
        let active = input_big_cycles(image)?;
        let leaf_cycles = 1u64 << (height - c);
        let leaf = active / 4 * 3 / leaf_cycles;
        ensure!(
            leaf > 0,
            "an input runs {active} big cycles, too few to fill a height-{height} \
             leaf deep inside it; use the stress image"
        );
        let window_start = U256::from(input) << structure.log2_window_span();
        let base = window_start + (U256::from(leaf) << height);
        let last = base + (U256::from(1) << height) - U256::from(1);

        let state_arg = state.to_string_lossy();
        let emulator_join = spawn(&json!({
            "row": "emulator-join", "state": state_arg, "input": input,
            "base": base.to_string(), "height": height,
        }))?;
        let node_join = spawn(&json!({
            "row": "node-join", "state": state_arg, "base": base.to_string(), "height": height,
        }))?;
        ensure!(
            node_join["root"] == emulator_join["root"],
            "the node's leaf commitment {} differs from the emulator's {}",
            node_join["root"],
            emulator_join["root"]
        );
        let emulator_proof = spawn(&json!({
            "row": "emulator-proof", "state": state_arg, "input": input,
            "position": last.to_string(),
        }))?;
        let node_proof = spawn(&json!({
            "row": "node-proof", "state": state_arg, "position": last.to_string(),
            "pre": emulator_proof["pre"], "post": emulator_proof["post"],
        }))?;

        writeln!(report, "# Node versus emulator")?;
        writeln!(report)?;
        writeln!(
            report,
            "Generated by `just measure-node-vs-emulator` (measure.rs --node-vs-emulator).\n\
             One sample per row, each in its own process. Workload `{}`; snapshot\n\
             gap {} inputs; leaf height {height}; {} {} with {} threads; emulator {}.",
            args.machine.display(),
            args.gap_inputs,
            std::env::consts::OS,
            std::env::consts::ARCH,
            std::thread::available_parallelism().map_or(0, |n| n.get()),
            format_emulator_version(EXPECTED_EMULATOR_VERSION),
        )?;
        let (source, fingerprint) = provenance(image);
        writeln!(report)?;
        writeln!(
            report,
            "Source tree `{source}`; workload fingerprint `{fingerprint}`."
        )?;
        writeln!(report)?;
        writeln!(
            report,
            "The emulator rows are the baseline: the library in process, cm_run to\n\
             the position, then cm_collect_uarch_cycle_root_hashes bundled per big\n\
             cycle over the leaf (the join) or cm_log_step_uarch and\n\
             cm_log_reset_uarch (the proof). Disk is the row's free-space delta."
        )?;
        writeln!(report)?;
        writeln!(
            report,
            "| action | node | emulator | node / emulator | node peak RSS | emulator peak RSS | node disk |"
        )?;
        writeln!(report, "|---|---:|---:|---:|---:|---:|---:|")?;
        for (action, node, emulator) in [
            ("cold join", &node_join, &emulator_join),
            ("deep proof", &node_proof, &emulator_proof),
        ] {
            let (n, e) = (seconds(node), seconds(emulator));
            writeln!(
                report,
                "| {action} | {} | {} | {:.2}x | {:.0} MiB | {:.0} MiB | {:.1} MiB |",
                fmt_duration(Duration::from_secs_f64(n)),
                fmt_duration(Duration::from_secs_f64(e)),
                n / e,
                node["peak_rss_mib"].as_f64().unwrap_or(f64::NAN),
                emulator["peak_rss_mib"].as_f64().unwrap_or(f64::NAN),
                node["disk_mib"].as_f64().unwrap_or(f64::NAN),
            )?;
        }
        writeln!(report)?;
        writeln!(
            report,
            "Cold join: leaf {leaf}, three quarters into input {input}, the gap's last,\n\
             positioned from the epoch start, so {input} inputs replay first. The\n\
             node's time covers opening the store, positioning (whole inputs on\n\
             copy-on-write clones), the commitment, its children and the last-leaf\n\
             proof. The emulator positioned in {} and collected in {}.\n\
             {} of the leaf's {} big cycles ran active.",
            fmt_duration(Duration::from_secs_f64(
                emulator_join["position_seconds"]
                    .as_f64()
                    .unwrap_or(f64::NAN)
            )),
            fmt_duration(Duration::from_secs_f64(
                emulator_join["collect_seconds"]
                    .as_f64()
                    .unwrap_or(f64::NAN)
            )),
            emulator_join["active_cycles"],
            emulator_join["span_cycles"],
        )?;
        writeln!(report)?;
        writeln!(
            report,
            "Deep proof: the closing slot that ends that leaf, positioned from input\n\
             {input}'s boundary, which the join published."
        )?;
        Ok(())
    }

    /// The source tree (dirty when tracked files are uncommitted) and the
    /// workload's fingerprint line, so runs can be compared. A tree hash,
    /// not a commit: the repository merges by rebase, which rewrites every
    /// commit hash, while a tree hash names the measured content itself.
    fn provenance(image: &Path) -> (String, String) {
        let git = |args: &[&str]| {
            std::process::Command::new("git")
                .args(args)
                .output()
                .ok()
                .filter(|output| output.status.success())
                .map(|output| String::from_utf8_lossy(&output.stdout).trim().to_string())
        };
        let source = match (
            git(&["rev-parse", "HEAD^{tree}"]),
            git(&["status", "--porcelain", "--untracked-files=no"]),
        ) {
            (Some(tree), Some(status)) if status.is_empty() => tree,
            (Some(tree), Some(_)) => format!("{tree}-dirty"),
            _ => "unknown".into(),
        };
        let fingerprint = fs::read_to_string(image.with_extension("fingerprint"))
            .map(|text| text.trim().to_string())
            .unwrap_or_else(|_| "unknown".into());
        (source, fingerprint)
    }

    /// Runs one row in a child process and returns its JSON line.
    fn spawn(spec: &Value) -> Result<Value> {
        let output = std::process::Command::new(std::env::current_exe()?)
            .arg("--row")
            .arg(spec.to_string())
            .stderr(std::process::Stdio::inherit())
            .output()?;
        ensure!(output.status.success(), "row {} failed", spec["row"]);
        let stdout = String::from_utf8(output.stdout)?;
        let line = stdout.lines().last().unwrap_or_default();
        Ok(serde_json::from_str(line)?)
    }

    pub fn run_row(spec: &str) -> Result<String> {
        let spec: Value = serde_json::from_str(spec)?;
        let state = PathBuf::from(field(&spec, "state")?.into_owned());
        let u64_of = |key: &str| -> Result<u64> { Ok(field(&spec, key)?.parse()?) };
        let u256_of = |key: &str| -> Result<U256> { Ok(field(&spec, key)?.parse()?) };
        let digest_of =
            |key: &str| -> Result<Digest> { Ok(Digest::from_digest_hex(&field(&spec, key)?)?) };

        let free_before = free_space_kb(&state)?;
        let started = Instant::now();
        let mut out = match field(&spec, "row")?.as_ref() {
            "emulator-join" => emulator_join(
                &state,
                u64_of("input")?,
                u256_of("base")?,
                u64_of("height")?,
            )?,
            "node-join" => node_join(&state, u256_of("base")?, u64_of("height")?)?,
            "emulator-proof" => emulator_proof(&state, u64_of("input")?, u256_of("position")?)?,
            "node-proof" => node_proof(
                &state,
                u256_of("position")?,
                digest_of("pre")?,
                digest_of("post")?,
            )?,
            other => bail!("unknown row {other}"),
        };
        out["seconds"] = json!(started.elapsed().as_secs_f64());
        out["peak_rss_mib"] = json!(peak_rss_bytes() as f64 / (1u64 << 20) as f64);
        out["disk_mib"] = json!((free_before as f64 - free_space_kb(&state)? as f64) / 1024.0);
        Ok(out.to_string())
    }

    /// A spec field as a string; numbers are accepted in either form.
    fn field<'a>(spec: &'a Value, key: &str) -> Result<std::borrow::Cow<'a, str>> {
        match &spec[key] {
            Value::String(text) => Ok(text.as_str().into()),
            Value::Number(number) => Ok(number.to_string().into()),
            _ => bail!("row spec lacks {key}"),
        }
    }

    fn seconds(row: &Value) -> f64 {
        row["seconds"].as_f64().unwrap_or(f64::NAN)
    }

    fn load(path: &Path) -> Result<Machine> {
        Ok(Machine::load(path, &RuntimeConfig::quiet_console())?)
    }

    fn payload(storage: &mut Storage, input: u64) -> Result<Vec<u8>> {
        let id = InputId {
            epoch_number: EPOCH,
            input_index_in_epoch: input,
        };
        Ok(storage
            .input(&id)?
            .ok_or_else(|| anyhow::anyhow!("input {input} missing"))?
            .data)
    }

    /// Delivers an input, recording the pre-input root as its revert root.
    fn feed(machine: &mut Machine, payload: &[u8]) -> Result<()> {
        let root = machine.root_hash()?;
        machine.send_cmio_response(CmioResponseReason::Advance, payload, Some(&root))?;
        Ok(())
    }

    /// Runs the big machine to `mcycle` through automatic yields; a manual
    /// yield or halt short of it is an error.
    fn run_to(machine: &mut Machine, mcycle: u64) -> Result<()> {
        loop {
            match machine.run(mcycle)? {
                break_reason::REACHED_TARGET_MCYCLE => return Ok(()),
                break_reason::YIELDED_AUTOMATICALLY | break_reason::YIELDED_SOFTLY => {}
                reason => bail!("stopped with break reason {reason} short of mcycle {mcycle}"),
            }
        }
    }

    /// Big cycles the workload spends on one input.
    fn input_big_cycles(image: &Path) -> Result<u64> {
        let mut machine = load(image)?;
        let start = machine.mcycle()?;
        advance_one_input(&mut machine, &evm_advance_input(0, b"versus"))?;
        Ok(machine.mcycle()? - start)
    }

    fn emulator_join(state: &Path, input: u64, base: U256, height: u64) -> Result<Value> {
        let structure = Structure::PRODUCTION;
        let c = structure.log2_uarch_span;
        let mut storage = Storage::new(state)?;
        let (_, template) = storage.nearest_boundary_at_or_before(EPOCH, 0)?;
        let payloads = (0..=input)
            .map(|i| payload(&mut storage, i))
            .collect::<Result<Vec<_>>>()?;
        drop(storage);

        let started = Instant::now();
        let mut machine = load(&template)?;
        for payload in &payloads[..input as usize] {
            advance_one_input(&mut machine, payload)?;
        }
        // The idle period of the machine awaiting the input: the revert
        // tail the collector needs.
        let mcycle = machine.mcycle()?;
        let tail = machine
            .collect_uarch_cycle_root_hashes(mcycle, 0, None)?
            .hashes;
        feed(&mut machine, &payloads[input as usize])?;
        let window_start = U256::from(input) << structure.log2_window_span();
        let offset = u64::try_from((base - window_start) >> c)?;
        let first = machine.mcycle()? + offset;
        run_to(&mut machine, first)?;
        let positioned = started.elapsed();

        let cycles = 1u64 << (height - c);
        let end = first + cycles;
        let mut roots: Vec<(Digest, u64)> = vec![];
        let mut push = |root: Digest, count: u64| match roots.last_mut() {
            Some((last, repetitions)) if *last == root => *repetitions += count,
            _ => roots.push((root, count)),
        };
        let mut active = 0u64;
        while active < cycles {
            let before = machine.mcycle()?;
            let part = machine.collect_uarch_cycle_root_hashes(
                end.min(before + COLLECT_CHUNK),
                c as u32,
                Some(&tail),
            )?;
            let ran = machine.mcycle()? - before;
            // Bundled per big cycle, each period's last entry is the big
            // cycle's root.
            let mut periods = part.periods();
            for period in periods.by_ref().take(ran as usize) {
                push(Digest::from(*period.last().expect("a period")), 1);
            }
            active += ran;
            if matches!(
                part.break_reason,
                break_reason::YIELDED_MANUALLY
                    | break_reason::HALTED
                    | break_reason::MCYCLE_OVERFLOW
            ) {
                // A fixed point repeats its period for the rest of the leaf.
                let idle = periods.next().expect("a fixed point reports its period");
                push(
                    Digest::from(*idle.last().expect("a period")),
                    cycles - active,
                );
                break;
            }
            ensure!(ran > 0, "the collector made no progress");
        }
        let collected = started.elapsed() - positioned;
        let root = fold_runs(roots, height - c)?.root_hash();
        Ok(json!({
            "root": root.to_hex(),
            "position_seconds": positioned.as_secs_f64(),
            "collect_seconds": collected.as_secs_f64(),
            "active_cycles": active,
            "span_cycles": cycles,
        }))
    }

    fn node_join(state: &Path, base: U256, height: u64) -> Result<Value> {
        let mut source = DisputeSource::on_store(Storage::new(state)?, EPOCH)?;
        let level = LevelCoords::new(EPOCH, base, 0, height);
        let root = source.node(&level.root())?;
        source.children(&level.root())?;
        source.prove_last(&level)?;
        Ok(json!({ "root": root.to_hex() }))
    }

    fn emulator_proof(state: &Path, input: u64, position: U256) -> Result<Value> {
        let structure = Structure::PRODUCTION;
        let c = structure.log2_uarch_span;
        let mut storage = Storage::new(state)?;
        let (boundary, snapshot) = storage.nearest_boundary_at_or_before(EPOCH, input)?;
        ensure!(
            boundary.0 == input,
            "the join should have written input {input}'s boundary back"
        );
        let payload = payload(&mut storage, input)?;
        drop(storage);

        let mut machine = load(&snapshot)?;
        feed(&mut machine, &payload)?;
        let offset = position - (U256::from(input) << structure.log2_window_span());
        let slot = u64::try_from(offset & U256::from(structure.big_span() - 1))?;
        ensure!(
            slot == structure.big_span() - 1,
            "the recipe proves a closing slot"
        );
        let first = machine.mcycle()? + u64::try_from(offset >> c)?;
        run_to(&mut machine, first)?;
        // Up to the closing slot the uarch runs to its halt; the slot's
        // ustep is then the identity and the reset closes the cycle.
        machine.run_uarch(u64::MAX)?;
        let pre = Digest::from(machine.root_hash()?);
        machine.log_step_uarch(LogType::default())?;
        machine.log_reset_uarch(LogType::default())?;
        let post = Digest::from(machine.root_hash()?);
        Ok(json!({ "pre": pre.to_hex(), "post": post.to_hex() }))
    }

    fn node_proof(state: &Path, position: U256, pre: Digest, post: Digest) -> Result<Value> {
        let mut source = DisputeSource::on_store(Storage::new(state)?, EPOCH)?;
        let proof = source.prove_transition(position, pre, post)?;
        Ok(json!({ "proof_bytes": proof.len() }))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn baseline_profile_is_selected_from_the_cli() {
        let args = Args::try_parse_from(["measure", "--profile", "stress"]).unwrap();

        assert_eq!(args.profile, BaselineProfile::Stress);
    }

    #[test]
    fn checked_in_baseline_preambles_match_the_renderer() -> Result<()> {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        let fixtures = [
            (
                BaselineProfile::Echo,
                false,
                "test/programs/echo/machine-image",
                "docs/measurements/measurements.md",
            ),
            (
                BaselineProfile::Stress,
                true,
                "test/programs/stress/machine-image",
                "docs/measurements/measurements-stress.md",
            ),
        ];

        for (profile, full, image, fixture) in fixtures {
            let mut expected = String::new();
            preamble(&mut expected, Path::new(image), profile, full)?;
            let actual = fs::read_to_string(root.join(fixture))?;

            assert!(
                actual.starts_with(&expected),
                "{fixture} has stale generated preamble prose"
            );
        }

        Ok(())
    }
}
