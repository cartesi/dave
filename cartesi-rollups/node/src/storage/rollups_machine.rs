// (c) Cartesi and individual authors (see AUTHORS)
// SPDX-License-Identifier: Apache-2.0 (see LICENSE)

use std::path::Path;

use crate::engine::constants::LOG2_INPUT_WINDOW_SPAN;
use crate::storage::{LeafProof, MACHINE_MEMORY_PROOF_SIBLING_COUNT, MachineValidityProof, Proof};
use cartesi_machine::{
    cartesi_machine_sys::{
        CM_HTIF_CMD_MASK, CM_HTIF_CMD_SHIFT, CM_HTIF_DEV_MASK, CM_HTIF_DEV_SHIFT,
        CM_HTIF_DEV_YIELD, CM_HTIF_REASON_MASK, CM_HTIF_REASON_SHIFT, CM_HTIF_YIELD_CMD_MANUAL,
        CM_HTIF_YIELD_MANUAL_REASON_RX_ACCEPTED, CM_REG_HTIF_TOHOST, CM_REG_IFLAGS_Y,
    },
    config::runtime::RuntimeConfig,
    constants::{
        ar::TX_START,
        machine::{HASH_TREE_LOG2_ROOT_SIZE, HASH_TREE_LOG2_WORD_SIZE},
    },
    error::MachineResult,
    machine::Machine,
    stored::Volatile,
    types::Hash,
};

const DATA_BLOCK_SIZE: u64 = 1 << HASH_TREE_LOG2_WORD_SIZE;
const DATA_BLOCK_MASK: u64 = DATA_BLOCK_SIZE - 1;
const _: () = assert!(
    MACHINE_MEMORY_PROOF_SIBLING_COUNT
        == (HASH_TREE_LOG2_ROOT_SIZE - HASH_TREE_LOG2_WORD_SIZE) as usize
);

fn data_block_word(data_block: &Hash, address: u64) -> u64 {
    let offset = (address & DATA_BLOCK_MASK) as usize;
    let end = offset + size_of::<u64>();
    let bytes = data_block
        .get(offset..end)
        .expect("canonical machine register must fit in its data block");
    u64::from_le_bytes(bytes.try_into().unwrap())
}

fn validity_register_addresses() -> (u64, u64) {
    let iflags_y = Machine::reg_address(CM_REG_IFLAGS_Y)
        .unwrap_or_else(|error| panic!("Cartesi Machine has no iflags_Y address: {error}"));
    let htif_tohost = Machine::reg_address(CM_REG_HTIF_TOHOST)
        .unwrap_or_else(|error| panic!("Cartesi Machine has no HTIF tohost address: {error}"));
    (iflags_y, htif_tohost)
}

impl MachineValidityProof {
    /// Whether the proven state can settle: the state predicate of
    /// LibMachineValidityProof, a manual RX_ACCEPTED yield. A terminal app
    /// (halted, or yielded with an exception) ends its epoch in a state the
    /// node must still defend in the dispute but can never stage. The HTIF
    /// data field is intentionally ignored.
    pub fn settles(&self) -> bool {
        let (iflags_y_address, htif_tohost_address) = validity_register_addresses();
        let htif_tohost = data_block_word(&self.htif_tohost_proof.data_block, htif_tohost_address);
        let device = (htif_tohost & CM_HTIF_DEV_MASK) >> CM_HTIF_DEV_SHIFT;
        let command = (htif_tohost & CM_HTIF_CMD_MASK) >> CM_HTIF_CMD_SHIFT;
        let reason = (htif_tohost & CM_HTIF_REASON_MASK) >> CM_HTIF_REASON_SHIFT;
        data_block_word(&self.iflags_y_proof.data_block, iflags_y_address) != 0
            && device == u64::from(CM_HTIF_DEV_YIELD)
            && command == u64::from(CM_HTIF_YIELD_CMD_MANUAL)
            && reason == u64::from(CM_HTIF_YIELD_MANUAL_REASON_RX_ACCEPTED)
    }
}

fn capture_machine_memory_proof(
    machine: &mut Machine,
    label: &str,
    address: u64,
) -> MachineResult<LeafProof> {
    let target_address = address & !DATA_BLOCK_MASK;
    let proof = machine.proof(
        target_address,
        HASH_TREE_LOG2_WORD_SIZE,
        HASH_TREE_LOG2_ROOT_SIZE,
    )?;
    let data = machine.read_memory(target_address, DATA_BLOCK_SIZE)?;
    let actual = data.len();
    let data_block = data.try_into().unwrap_or_else(|_| {
        panic!(
            "invalid {label} machine memory proof data block: read returned {actual} bytes, expected {DATA_BLOCK_SIZE}"
        )
    });
    let siblings = Proof::new(proof.sibling_hashes)
        .expect("the emulator's word proof has the canonical height");

    Ok(LeafProof {
        data_block,
        siblings,
    })
}

/// Level-0 leaves in one input window at the run stride (the pinned
/// geometry's root stride); also the height of a window's subtree.
pub fn window_height(log2_run_stride: u64) -> u64 {
    LOG2_INPUT_WINDOW_SPAN - log2_run_stride
}

/// The canonical quartet coordinate of a window's final level-0
/// subtree root: one ordinary cache row per input, written by the
/// open regime as the window closes. It is final by the frontier rule:
/// the window lies entirely left of the input frontier.
pub fn window_root_quartet(
    log2_run_stride: u64,
    epoch: u64,
    window: u64,
) -> crate::engine::Quartet {
    crate::engine::Quartet {
        epoch,
        log2_stride: log2_run_stride,
        height: window_height(log2_run_stride),
        shift: alloy::primitives::U256::from(window),
    }
}

/// The root stride of the table storage tests pin through `setup_storage`.
#[cfg(test)]
pub fn test_run_stride() -> u64 {
    crate::engine::TournamentGeometry::two_level().root_stride()
}

pub struct RollupsMachine {
    /// None only between [`RollupsMachine::close`] and
    /// [`RollupsMachine::reopen_shared`] - the chain-of-clones swap
    /// window, where the old instance must be destroyed (releasing
    /// its directory locks) before its directory can be cloned.
    machine: Option<Machine>,
    epoch_number: u64,
    next_input_index_in_epoch: u64,
}

impl RollupsMachine {
    pub fn new(
        path: &Path,
        epoch_number: u64,
        next_input_index_in_epoch: u64,
    ) -> MachineResult<Self> {
        let runtime_config = RuntimeConfig::quiet_console();
        let machine = Machine::load(path, &runtime_config)?;

        Ok(Self {
            machine: Some(machine),
            epoch_number,
            next_input_index_in_epoch,
        })
    }

    /// Opens a working clone shared: the directory IS the live state,
    /// mutated in place, exclusively locked and owned by the machine
    /// until close.
    pub(super) fn load_shared(
        working: Volatile,
        epoch_number: u64,
        next_input_index_in_epoch: u64,
    ) -> MachineResult<Self> {
        let machine = working.open(&RuntimeConfig::quiet_console())?;

        Ok(Self {
            machine: Some(machine),
            epoch_number,
            next_input_index_in_epoch,
        })
    }

    /// Destroys the machine instance, checked, releasing its locks;
    /// epoch and input bookkeeping survive the swap. Returns the working
    /// clone it was open on, closed. After a rejected input there is
    /// none: the machine here is then a private reload of the
    /// checkpoint, and the poisoned clone went with the machine the stf
    /// dropped. Every other method panics until reopen_shared.
    pub(super) fn close(&mut self) -> MachineResult<Option<Volatile>> {
        match self.machine.take() {
            Some(machine) => machine.close(),
            None => Ok(None),
        }
    }

    /// Reopens after close: on the directory just closed after an
    /// accepted input, on a fresh clone of the checkpoint after a
    /// rejected one.
    pub(super) fn reopen_shared(&mut self, working: Volatile) -> MachineResult<()> {
        assert!(self.machine.is_none(), "reopen requires a closed machine");
        self.machine = Some(working.open(&RuntimeConfig::quiet_console())?);
        Ok(())
    }

    fn inner(&mut self) -> &mut Machine {
        self.machine
            .as_mut()
            .expect("machine open (closed only inside the rotation)")
    }

    pub fn epoch(&self) -> u64 {
        self.epoch_number
    }

    pub fn next_input_index_in_epoch(&self) -> u64 {
        self.next_input_index_in_epoch
    }

    /// Captures the machine's root and the three data-block proofs that
    /// DaveConsensus validates against it at staging.
    pub fn machine_validity_proof(&mut self) -> MachineResult<(Hash, MachineValidityProof)> {
        machine_validity_proof_for(self.inner())
    }

    pub fn state_hash(&mut self) -> MachineResult<Hash> {
        self.inner().root_hash()
    }

    pub fn increment_input(&mut self) {
        self.next_input_index_in_epoch += 1;
    }

    /// Moves the machine out for a window-sized engine collect (the
    /// runner wraps it in the advance stf); the counterpart of
    /// [`RollupsMachine::put_machine`]. Distinct from close(), which
    /// drops the instance to release its directory.
    pub(crate) fn take_machine(&mut self) -> Machine {
        self.machine
            .take()
            .expect("machine open (taken only around a window collect)")
    }

    /// Returns the machine after a window collect: the same instance
    /// (accepted) or the boundary-restored one (reverted); the record
    /// verbs swap the backing clone either way.
    pub(crate) fn put_machine(&mut self, machine: Machine) {
        assert!(self.machine.is_none(), "put requires a taken machine");
        self.machine = Some(machine);
    }
}

pub(super) fn machine_validity_proof_for(
    machine: &mut Machine,
) -> MachineResult<(Hash, MachineValidityProof)> {
    let (iflags_y_address, htif_tohost_address) = validity_register_addresses();
    let root = machine.root_hash()?;

    let iflags_y_proof = capture_machine_memory_proof(machine, "iflags_Y", iflags_y_address)?;
    let htif_tohost_proof =
        capture_machine_memory_proof(machine, "HTIF tohost", htif_tohost_address)?;
    let tx_buffer_proof = capture_machine_memory_proof(machine, "CMIO tx buffer", TX_START)?;

    let proof = MachineValidityProof {
        iflags_y_proof,
        htif_tohost_proof,
        tx_buffer_proof,
    };
    Ok((root, proof))
}

#[cfg(test)]
mod tests {
    use super::*;

    use std::path::PathBuf;

    use alloy::{
        primitives::{Address, U256},
        sol_types::SolCall,
    };
    use cartesi_machine::{
        config::runtime::RuntimeConfig,
        constants::break_reason,
        types::cmio::{CmioRequest, CmioResponseReason, ManualReason},
    };
    use cartesi_rollups_contracts::inputs::Inputs::EvmAdvanceCall;

    fn required_image(program: &str) -> PathBuf {
        let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../../test/programs")
            .join(program)
            .join("machine-image");
        path.canonicalize().unwrap_or_else(|error| {
            panic!(
                "{program} machine image is unavailable at {}: {error}; run `just programs::build-{program}`",
                path.display()
            )
        })
    }

    fn evm_advance_input(payload: &[u8]) -> Vec<u8> {
        EvmAdvanceCall {
            chainId: U256::from(31337),
            appContract: Address::ZERO,
            msgSender: Address::ZERO,
            blockNumber: U256::from(1),
            blockTimestamp: U256::from(1),
            prevRandao: U256::ZERO,
            index: U256::ZERO,
            payload: payload.to_vec().into(),
        }
        .abi_encode()
    }

    fn machine_after_advance(program: &str) -> MachineResult<Machine> {
        let mut machine = Machine::load(&required_image(program), &RuntimeConfig::quiet_console())?;
        assert!(machine.iflags_y()?, "template machine must be yielded");
        assert!(
            matches!(
                machine.receive_cmio_request()?,
                CmioRequest::Manual(ManualReason::RxAccepted { .. })
            ),
            "template machine must be awaiting input"
        );

        let revert_root = machine.root_hash()?;
        machine.send_cmio_response(
            CmioResponseReason::Advance,
            &evm_advance_input(b"hello dave"),
            Some(&revert_root),
        )?;
        assert!(
            !machine.iflags_y()?,
            "Advance response must clear the yield flag"
        );
        Ok(machine)
    }

    fn run_to_manual_yield(machine: &mut Machine) -> MachineResult<CmioRequest> {
        loop {
            let reason = machine.run(u64::MAX)?;
            assert_ne!(reason, break_reason::FAILED, "machine run failed");
            assert_ne!(
                reason,
                break_reason::HALTED,
                "machine halted before yielding"
            );
            assert_ne!(
                reason,
                break_reason::MCYCLE_OVERFLOW,
                "machine overflowed before yielding"
            );
            if machine.iflags_y()? {
                return machine.receive_cmio_request();
            }
        }
    }

    #[test]
    fn proof_requires_the_canonical_machine_tree_height() {
        assert!(Proof::new(vec![[0; 32]; MACHINE_MEMORY_PROOF_SIBLING_COUNT - 1]).is_err());
        assert!(Proof::new(vec![[0; 32]; MACHINE_MEMORY_PROOF_SIBLING_COUNT + 1]).is_err());

        let proof = Proof::new(vec![[0xAB; 32]; MACHINE_MEMORY_PROOF_SIBLING_COUNT]).unwrap();
        let flattened = proof.flatten();
        assert_eq!(Proof::from_flattened(flattened).unwrap(), proof);
        assert!(
            Proof::from_flattened(vec![0; MACHINE_MEMORY_PROOF_SIBLING_COUNT * 32 - 1]).is_err()
        );
    }

    #[test]
    fn a_real_machine_before_it_yields_does_not_settle() -> MachineResult<()> {
        let mut machine = machine_after_advance("echo")?;

        let (_, proof) = machine_validity_proof_for(&mut machine)?;
        assert!(!proof.settles());
        Ok(())
    }

    #[test]
    fn captures_proof_after_a_real_echo_advance() -> MachineResult<()> {
        let mut machine = machine_after_advance("echo")?;
        let output_hashes_root_hash = match run_to_manual_yield(&mut machine)? {
            CmioRequest::Manual(ManualReason::RxAccepted {
                output_hashes_root_hash,
            }) => output_hashes_root_hash,
            request => panic!("echo machine must accept the input, found {request:?}"),
        };
        let expected_root = machine.root_hash()?;

        let (root, proof) = machine_validity_proof_for(&mut machine)?;

        assert_eq!(root, expected_root);
        assert!(proof.settles());
        assert_eq!(
            proof.outputs_merkle_root().as_slice(),
            output_hashes_root_hash.as_slice()
        );
        Ok(())
    }

    #[test]
    fn a_real_rx_rejected_yield_does_not_settle() -> MachineResult<()> {
        let mut machine = machine_after_advance("yield")?;
        let request = run_to_manual_yield(&mut machine)?;
        assert!(
            matches!(request, CmioRequest::Manual(ManualReason::RxRejected)),
            "yield machine must reject the input"
        );

        let (_, proof) = machine_validity_proof_for(&mut machine)?;
        assert!(!proof.settles());
        Ok(())
    }

    #[test]
    fn a_halted_machine_does_not_settle() -> MachineResult<()> {
        let mut config = Machine::default_config()?;
        config.ram.length = 4096;
        config.processor.registers.iflags.h = 1;
        let mut machine = Machine::create(&config, &RuntimeConfig::quiet_console())?;

        let (_, proof) = machine_validity_proof_for(&mut machine)?;
        assert!(!proof.settles());
        Ok(())
    }

    #[test]
    fn an_exception_yield_does_not_settle() -> MachineResult<()> {
        use cartesi_machine::cartesi_machine_sys::CM_HTIF_YIELD_MANUAL_REASON_TX_EXCEPTION;
        let mut config = Machine::default_config()?;
        config.ram.length = 4096;
        let mut machine = Machine::create(&config, &RuntimeConfig::quiet_console())?;

        // The ordinary terminal app: a manual yield with an exception and,
        // as libcmt writes it, the payload length in the data field.
        let htif_tohost = (u64::from(CM_HTIF_DEV_YIELD) << CM_HTIF_DEV_SHIFT)
            | (u64::from(CM_HTIF_YIELD_CMD_MANUAL) << CM_HTIF_CMD_SHIFT)
            | (u64::from(CM_HTIF_YIELD_MANUAL_REASON_TX_EXCEPTION) << CM_HTIF_REASON_SHIFT)
            | 0x20;
        machine.write_reg(CM_REG_IFLAGS_Y, 1)?;
        machine.write_reg(CM_REG_HTIF_TOHOST, htif_tohost)?;

        let (_, proof) = machine_validity_proof_for(&mut machine)?;
        assert!(!proof.settles());
        Ok(())
    }

    #[test]
    fn proof_validation_ignores_the_htif_data_field() -> MachineResult<()> {
        let mut config = Machine::default_config()?;
        config.ram.length = 4096;
        let mut machine = Machine::create(&config, &RuntimeConfig::quiet_console())?;

        let htif_tohost = (u64::from(CM_HTIF_DEV_YIELD) << CM_HTIF_DEV_SHIFT)
            | (u64::from(CM_HTIF_YIELD_CMD_MANUAL) << CM_HTIF_CMD_SHIFT)
            | (u64::from(CM_HTIF_YIELD_MANUAL_REASON_RX_ACCEPTED) << CM_HTIF_REASON_SHIFT)
            | 0xFFFF_FFFF;
        machine.write_reg(CM_REG_IFLAGS_Y, 1)?;
        machine.write_reg(CM_REG_HTIF_TOHOST, htif_tohost)?;

        let (_, proof) = machine_validity_proof_for(&mut machine)?;

        assert_eq!(
            word_at(
                &proof.htif_tohost_proof.data_block,
                Machine::reg_address(CM_REG_HTIF_TOHOST)?
            ),
            htif_tohost
        );
        assert!(proof.settles());
        // The engine classifies it as the step does: awaiting input.
        assert!(crate::engine::machine_stf::awaits_input(&mut machine).unwrap());
        Ok(())
    }

    fn word_at(data_block: &Hash, address: u64) -> u64 {
        let offset = (address & DATA_BLOCK_MASK) as usize;
        u64::from_le_bytes(data_block[offset..offset + 8].try_into().unwrap())
    }
}
