// (c) Cartesi and individual authors (see AUTHORS)
// SPDX-License-Identifier: Apache-2.0 (see LICENSE)

// Pub: what the binaries and integration tests import, and
// blockchain_reader, whose AddressBook is a NodeConfig field. The rest
// stays crate-private so rustc reports its dead code.
pub mod args;
pub mod blockchain_reader;
pub mod chain;
mod epoch_manager;
mod escalation;
pub mod fatal;
pub mod machine_runner;
pub mod provider;
pub mod signals;
pub mod storage;

// Shared primitives, folded in from the old common-rs crates: the
// node is their only consumer, and if it ever extracts to its own
// repo they travel inside it.
mod kms;
pub mod merkle;

// The dispute engine: the spec-oracled geometry core (engine) and
// its consumers, the hero's react loop and the tournament layer.
pub mod engine;
mod hero;
mod tournament;

#[cfg(test)]
mod harness;
#[cfg(test)]
mod test_machine;

use args::NodeConfig;

use anyhow::{Context, Result};
use log::info;
use std::convert::Infallible;
use tokio::task::{JoinError, JoinHandle};

use crate::blockchain_reader::BlockchainReader;
use crate::chain::Chain;
use crate::epoch_manager::EpochManager;
use crate::fatal::Panicked;
use crate::machine_runner::MachineRunner;
use crate::signals::StopSignals;

/// Runs the node: one runtime, three workers, explicit spawns and
/// select arms - deliberately not a Worker abstraction, so each edit
/// stays obvious and local. Errors return through JoinHandles. It returns
/// at the first stop signal (SIGINT or SIGTERM), Ok, or at the first worker
/// exit, always a failure: a worker's loop leaves only by an error or a
/// panic. Nothing drains: every stop is a crash, which the node
/// survives by design, so the caller ends the process with the workers
/// still running (main.rs).
pub async fn run(config: NodeConfig) -> Result<()> {
    // Listening first, so a stop during the spawns is caught rather than
    // taking the signal's default action. Storage::initialize already
    // swept the staging leftovers a crash left behind.
    let mut stop_signals = StopSignals::listen().context("failed to listen for stop signals")?;
    // From this line on a stop signal exits 0. The e2e harness waits for it
    // before a SIGTERM whose status it checks (docs/test-harness.md).
    info!("Listening for stop signals");

    // The machine runner is the blocking lane (machine execution +
    // SQLite): plain sync code on a blocking thread. The chain-facing
    // workers are async tasks. The Hero's dispute loop runs inside the
    // epoch manager's task and hands its runtime worker off before
    // machine work (hero::machine_work), so a long commitment build
    // stalls only the manager itself.
    let machine_runner: JoinHandle<Result<Infallible>> = {
        let params = config.clone();
        tokio::task::spawn_blocking(move || {
            let storage = params.storage()?;
            let mut machine_runner =
                MachineRunner::new(storage, params.snapshot_gap_inputs, params.sleep_duration)?;
            machine_runner.start()
        })
    };

    let blockchain_reader: JoinHandle<Result<Infallible>> = {
        let params = config.clone();
        tokio::spawn(async move {
            let storage = params.storage()?;
            let chain = Chain::new(params.read_provider()?);
            let blockchain_reader =
                BlockchainReader::new(storage, params.address_book, params.sleep_duration);
            blockchain_reader.execution_loop(chain).await
        })
    };

    let epoch_manager: JoinHandle<Result<Infallible>> = {
        let params = config.clone();
        tokio::spawn(async move {
            // The manager owns the durable epoch-completion cursor.
            let storage = params.storage()?;
            let read_provider = params.read_provider()?;
            let transaction_lane = params.transaction_lane(read_provider.clone())?;
            let chain = Chain::new(read_provider);
            let epoch_manager = EpochManager::new(
                transaction_lane,
                params.address_book.consensus,
                params.address_book.app,
                params.signer_address,
                storage,
                params.sleep_duration,
            );
            epoch_manager.execution_loop(chain).await
        })
    };

    // Biased so a stop signal never swallows a worker failure that arrives
    // with it: the failure is logged and keeps its status. Whoever asked for
    // the stop does not restart on either status.
    tokio::select! {
        biased;
        r = machine_runner => Err(worker_failure("machine runner", r)),
        r = blockchain_reader => Err(worker_failure("blockchain reader", r)),
        r = epoch_manager => Err(worker_failure("epoch manager", r)),
        name = stop_signals.next() => {
            info!("{name} received, exiting");
            Ok(())
        }
    }
}

/// A worker's exit, which no stop requested.
fn worker_failure(
    name: &str,
    joined: std::result::Result<Result<Infallible>, JoinError>,
) -> anyhow::Error {
    match joined {
        Ok(Err(e)) => e.context(format!("{name} failed")),
        Err(join_error) => Panicked(format!("{name} panicked: {join_error}")).into(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fatal::{Fatal, exit_code};

    /// The exit status operators configure their supervisor against.
    #[tokio::test]
    async fn a_worker_exit_keeps_its_status() {
        let terminal = Ok(Err(Fatal::terminal("diverged").into()));
        assert_eq!(exit_code(&worker_failure("epoch manager", terminal)), 30);
        let panicked = tokio::spawn(async { panic!("worker bug") }).await;
        assert_eq!(exit_code(&worker_failure("machine runner", panicked)), 101);
        let failed = Ok(Err(anyhow::anyhow!("provider down")));
        assert_eq!(exit_code(&worker_failure("blockchain reader", failed)), 1);
    }
}
