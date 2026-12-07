// Copyright Cartesi and individual authors (see AUTHORS)
// SPDX-License-Identifier: Apache-2.0

pragma solidity ^0.8.22;

import {EmulatorConstants} from "step/src/EmulatorConstants.sol";

import {Util} from "test/Util.sol";

/// Proofs for CartesiStateTransition from the generators beside this file.
/// The emulator's CLI is the reference for every transition of an epoch on
/// the yield image (cli_proofs.lua). The transitions it cannot be asked for
/// are logged from hand-built machines (constructed_proofs.lua).
///
/// The adapter takes a counter and the CLI a position, so the split below is
/// this suite's reading of the counter: an input offset in the epoch, an
/// mcycle offset in the input and a uarch cycle.
abstract contract StepProofs is Util {
    uint256 private constant LOG2_UARCH_SPAN =
        EmulatorConstants.ROLLUP_LOG2_MAX_UARCH_CYCLES_PER_MCYCLE;
    uint256 private constant LOG2_INPUT_SPAN = LOG2_UARCH_SPAN
        + EmulatorConstants.ROLLUP_LOG2_MAX_MCYCLES_PER_ADVANCE_STATE;

    /// The transition at `counter` of the epoch whose inputs are the first
    /// `inputs` of this suite's Provider.
    function cliProof(uint256 counter, uint256 inputs)
        internal
        returns (bytes32 before, bytes32 next, bytes memory proof)
    {
        return abi.decode(
            _cli(counter, vm.toString(inputs), ""), (bytes32, bytes32, bytes)
        );
    }

    /// The same, with the ends of the proof's first two segments: a segment
    /// is the input prefix or one access log.
    function cliProofLayout(uint256 counter, uint256 inputs)
        internal
        returns (
            bytes32 before,
            bytes32 next,
            uint256 firstEnd,
            uint256 secondEnd,
            bytes memory proof
        )
    {
        return abi.decode(
            _cli(counter, vm.toString(inputs), "layout"),
            (bytes32, bytes32, uint256, uint256, bytes)
        );
    }

    /// The transition at `counter` of the epoch whose only input is the
    /// 32-byte word `index`, at that offset.
    function cliSparseProof(uint256 counter, uint256 index)
        internal
        returns (bytes32 before, bytes32 next, bytes memory proof)
    {
        return abi.decode(
            _cli(counter, "sparse", vm.toString(index)),
            (bytes32, bytes32, bytes)
        );
    }

    /// The transition at `counter` of the epoch whose input i is `sizes[i]`
    /// bytes of 0xff.
    function cliSizedProof(uint256 counter, uint256[] memory sizes)
        internal
        returns (bytes32 before, bytes32 next, bytes memory proof)
    {
        string memory list;
        for (uint256 i; i < sizes.length; ++i) {
            list = string.concat(list, vm.toString(sizes[i]), ",");
        }
        return
            abi.decode(_cli(counter, "sized", list), (bytes32, bytes32, bytes));
    }

    /// The closing that reverts the yield image's rejection of input 0: the
    /// last position of the last mcycle the input runs.
    function cliRejectionClosing()
        internal
        returns (
            uint256 counter,
            bytes32 before,
            bytes32 next,
            bytes memory proof
        )
    {
        string[] memory cmd = new string[](3);
        cmd[0] = "lua";
        cmd[1] = "test/step/cli_proofs.lua";
        cmd[2] = "first-input-mcycles";
        uint256 mcycles = abi.decode(_ffi(cmd), (uint256));
        counter = (mcycles << LOG2_UARCH_SPAN) - 1;
        (before, next, proof) = cliProof(counter, 1);

        // The revert lands on the state before the input, and no earlier: a
        // closing after it would also end there, the one before it does not.
        (bytes32 template,,) = cliProof(0, 1);
        (, bytes32 running,) = cliProof(counter - (1 << LOG2_UARCH_SPAN), 1);
        assertEq(next, template, "the rejection reverts to the template");
        assertNotEq(running, template, "the input runs up to this mcycle");
    }

    /// A case of constructed_proofs.lua, with the counter it is for.
    function constructedProof(string memory name)
        internal
        returns (
            uint256 counter,
            bytes32 before,
            bytes32 next,
            bytes memory proof
        )
    {
        return abi.decode(
            _constructed(name, ""), (uint256, bytes32, bytes32, bytes)
        );
    }

    /// The same, with the ends of the proof's first two segments.
    function constructedProofLayout(string memory name)
        internal
        returns (
            uint256 counter,
            bytes32 before,
            bytes32 next,
            uint256 firstEnd,
            uint256 secondEnd,
            bytes memory proof
        )
    {
        return abi.decode(
            _constructed(name, "layout"),
            (uint256, bytes32, bytes32, uint256, uint256, bytes)
        );
    }

    function _cli(uint256 counter, string memory epoch, string memory option)
        private
        returns (bytes memory)
    {
        string[] memory cmd = new string[](7);
        cmd[0] = "lua";
        cmd[1] = "test/step/cli_proofs.lua";
        cmd[2] = vm.toString(counter >> LOG2_INPUT_SPAN);
        cmd[3] = vm.toString(
            (counter & ((1 << LOG2_INPUT_SPAN) - 1)) >> LOG2_UARCH_SPAN
        );
        cmd[4] = vm.toString(counter & ((1 << LOG2_UARCH_SPAN) - 1));
        cmd[5] = epoch;
        cmd[6] = option;
        return _ffi(cmd);
    }

    function _constructed(string memory name, string memory option)
        private
        returns (bytes memory)
    {
        string[] memory cmd = new string[](4);
        cmd[0] = "lua";
        cmd[1] = "test/step/constructed_proofs.lua";
        cmd[2] = name;
        cmd[3] = option;
        return _ffi(cmd);
    }

    function _ffi(string[] memory cmd) private returns (bytes memory) {
        /// forge-lint: disable-next-line(unsafe-cheatcode)
        return vm.ffi(cmd);
    }
}
