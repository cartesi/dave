// Copyright Cartesi and individual authors (see AUTHORS)
// SPDX-License-Identifier: Apache-2.0

pragma solidity ^0.8.22;

import {Test} from "forge-std-1.17.0/src/Test.sol";
import {EmulatorConstants} from "step/src/EmulatorConstants.sol";

/// The step library this project pins and the emulator the proofs come from
/// are released separately. This holds every generated constant of the first
/// to the second, so a version of one that does not describe the other fails
/// here by name rather than as a proof mismatch somewhere in the suites.
contract EmulatorConstantsFfiTest is Test {
    string[] names;
    uint256[] values;

    /// Each line pairs the emulator's name for a constant, as step's
    /// generator reads it, with step's value: a name of the CLI's constant
    /// dump, or `reg:` and a register for that register's address.
    function testStepConstantsMatchTheEmulator() public {
        _expect("MARCHID", EmulatorConstants.CM_MARCHID);
        _expect(
            "UARCH_PRISTINE_STATE_HASH",
            uint256(EmulatorConstants.UARCH_PRISTINE_STATE_HASH)
        );
        _expect("reg:uarch_cycle", EmulatorConstants.UARCH_CYCLE_ADDRESS);
        _expect("UARCH_CYCLE_MAX", EmulatorConstants.UARCH_CYCLE_MAX);
        _expect(
            "ROLLUP_LOG2_MAX_MCYCLES_PER_ADVANCE_STATE",
            EmulatorConstants.ROLLUP_LOG2_MAX_MCYCLES_PER_ADVANCE_STATE
        );
        _expect(
            "ROLLUP_LOG2_MAX_UARCH_CYCLES_PER_MCYCLE",
            EmulatorConstants.ROLLUP_LOG2_MAX_UARCH_CYCLES_PER_MCYCLE
        );
        _expect(
            "ROLLUP_LOG2_MAX_OUTPUT_COUNT",
            EmulatorConstants.ROLLUP_LOG2_MAX_OUTPUT_COUNT
        );
        _expect(
            "ROLLUP_LOG2_MAX_ADVANCE_STATES_PER_EPOCH",
            EmulatorConstants.ROLLUP_LOG2_MAX_ADVANCE_STATES_PER_EPOCH
        );
        _expect("reg:uarch_halt", EmulatorConstants.UARCH_HALT_ADDRESS);
        _expect("reg:uarch_pc", EmulatorConstants.UARCH_PC_ADDRESS);
        _expect("reg:uarch_x0", EmulatorConstants.UARCH_X0_ADDRESS);
        _expect(
            "UARCH_SHADOW_START_ADDRESS",
            EmulatorConstants.UARCH_SHADOW_START_ADDRESS
        );
        _expect("UARCH_SHADOW_LENGTH", EmulatorConstants.UARCH_SHADOW_LENGTH);
        _expect("AR_SHADOW_TLB_START", EmulatorConstants.AR_SHADOW_TLB_START);
        _expect("AR_SHADOW_TLB_LENGTH", EmulatorConstants.AR_SHADOW_TLB_LENGTH);
        _expect("TLB_NUM_SETS", EmulatorConstants.TLB_NUM_SETS);
        _expect("TLB_SET_SIZE", EmulatorConstants.TLB_SET_SIZE);
        _expect("SHADOW_TLB_SLOT_SIZE", EmulatorConstants.TLB_SLOT_LENGTH);
        _expect(
            "UARCH_RAM_START_ADDRESS", EmulatorConstants.UARCH_RAM_START_ADDRESS
        );
        _expect("UARCH_RAM_LENGTH", EmulatorConstants.UARCH_RAM_LENGTH);
        _expect(
            "UARCH_STATE_START_ADDRESS",
            EmulatorConstants.UARCH_STATE_START_ADDRESS
        );
        _expect("UARCH_ECALL_FN_HALT", EmulatorConstants.UARCH_ECALL_FN_HALT);
        _expect(
            "UARCH_ECALL_FN_PUTCHAR", EmulatorConstants.UARCH_ECALL_FN_PUTCHAR
        );
        _expect(
            "UARCH_ECALL_FN_WRITE_TLB",
            EmulatorConstants.UARCH_ECALL_FN_WRITE_TLB
        );
        _expect("reg:htif_iyield", EmulatorConstants.HTIF_YIELD);
        _expect("reg:iflags_Y", EmulatorConstants.IFLAGS_Y_ADDRESS);
        _expect("reg:mcycle", EmulatorConstants.MCYCLE_ADDRESS);
        _expect("reg:imcyclemax", EmulatorConstants.IMCYCLEMAX_ADDRESS);
        _expect("reg:htif_fromhost", EmulatorConstants.HTIF_FROMHOST_ADDRESS);
        _expect("reg:htif_tohost", EmulatorConstants.HTIF_TOHOST_ADDRESS);
        _expect(
            "HTIF_YIELD_REASON_ADVANCE_STATE",
            EmulatorConstants.HTIF_YIELD_REASON_ADVANCE_STATE
        );
        _expect(
            "HASH_TREE_LOG2_WORD_SIZE",
            EmulatorConstants.HASH_TREE_LOG2_WORD_SIZE
        );
        _expect("HTIF_DEV_SHIFT", EmulatorConstants.HTIF_DEV_SHIFT);
        _expect("HTIF_CMD_SHIFT", EmulatorConstants.HTIF_CMD_SHIFT);
        _expect("HTIF_REASON_SHIFT", EmulatorConstants.HTIF_REASON_SHIFT);
        _expect("HTIF_DEV_MASK", EmulatorConstants.HTIF_DEV_MASK);
        _expect("HTIF_CMD_MASK", EmulatorConstants.HTIF_CMD_MASK);
        _expect("HTIF_REASON_MASK", EmulatorConstants.HTIF_REASON_MASK);
        _expect("HTIF_DEV_YIELD", EmulatorConstants.HTIF_DEV_YIELD);
        _expect(
            "HTIF_YIELD_CMD_MANUAL", EmulatorConstants.HTIF_YIELD_CMD_MANUAL
        );
        _expect(
            "HTIF_YIELD_MANUAL_REASON_RX_ACCEPTED",
            EmulatorConstants.HTIF_YIELD_MANUAL_REASON_RX_ACCEPTED
        );
        _expect(
            "HTIF_YIELD_MANUAL_REASON_RX_REJECTED",
            EmulatorConstants.HTIF_YIELD_MANUAL_REASON_RX_REJECTED
        );
        _expect(
            "HTIF_YIELD_MANUAL_REASON_TX_EXCEPTION",
            EmulatorConstants.HTIF_YIELD_MANUAL_REASON_TX_EXCEPTION
        );
        _expect(
            "UARCH_STATE_LOG2_SIZE", EmulatorConstants.UARCH_STATE_LOG2_SIZE
        );
        _expect(
            "AR_CMIO_RX_BUFFER_START", EmulatorConstants.AR_CMIO_RX_BUFFER_START
        );
        _expect(
            "AR_CMIO_RX_BUFFER_LOG2_SIZE",
            EmulatorConstants.AR_CMIO_RX_BUFFER_LOG2_SIZE
        );
        _expect(
            "AR_CMIO_TX_BUFFER_START", EmulatorConstants.AR_CMIO_TX_BUFFER_START
        );
        _expect(
            "AR_CMIO_TX_BUFFER_LOG2_SIZE",
            EmulatorConstants.AR_CMIO_TX_BUFFER_LOG2_SIZE
        );
        _expect(
            "AR_SHADOW_REVERT_ROOT_HASH_START",
            EmulatorConstants.REVERT_ROOT_HASH_ADDRESS
        );

        string[] memory cmd = new string[](names.length + 2);
        cmd[0] = "lua";
        cmd[1] = "test/step/emulator_constants.lua";
        for (uint256 i; i < names.length; ++i) {
            cmd[i + 2] = names[i];
        }
        /// forge-lint: disable-next-line(unsafe-cheatcode)
        uint256[] memory emulator = abi.decode(vm.ffi(cmd), (uint256[]));

        assertEq(emulator.length, names.length);
        for (uint256 i; i < names.length; ++i) {
            assertEq(values[i], emulator[i], names[i]);
        }
    }

    function _expect(string memory name, uint256 value) private {
        names.push(name);
        values.push(value);
    }
}
