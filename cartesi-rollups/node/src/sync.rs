// (c) Cartesi and individual authors (see AUTHORS)
// SPDX-License-Identifier: Apache-2.0 (see LICENSE)

//! The process's stop signals. A stop is a crash: run() returns at the
//! first signal and main ends the process, so no worker observes it.

use tokio::signal::unix::{Signal, SignalKind, signal};

/// The process's stop signals: SIGINT (a terminal's Ctrl-C) and SIGTERM
/// (what docker, systemd and Kubernetes send). Listening starts at
/// construction, so a signal raised before the first poll is kept; the
/// handlers then stay installed for the life of the process, so a stop
/// signal exits 0 through run() instead of killing the process by signal.
#[derive(Debug)]
pub struct StopSignals {
    interrupt: Signal,
    terminate: Signal,
}

impl StopSignals {
    pub fn listen() -> std::io::Result<Self> {
        Ok(Self {
            interrupt: signal(SignalKind::interrupt())?,
            terminate: signal(SignalKind::terminate())?,
        })
    }

    /// Resolves to the name of the next stop signal.
    pub async fn next(&mut self) -> &'static str {
        tokio::select! {
            _ = self.interrupt.recv() => "SIGINT",
            _ = self.terminate.recv() => "SIGTERM",
        }
    }
}
