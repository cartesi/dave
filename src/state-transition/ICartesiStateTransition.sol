// (c) Cartesi and individual authors (see AUTHORS)
// SPDX-License-Identifier: Apache-2.0

pragma solidity ^0.8.17;

import {IStateTransition} from "prt-contracts/IStateTransition.sol";

/// @title ICartesiStateTransition
/// @notice What `CartesiStateTransition` exposes besides the transition
/// itself: the two constants that identify the machine it verifies, and the
/// errors its own checks raise.
/// @dev `transitionState` also reverts in ways these errors do not name. At
/// an input's first position, a proof shorter than the input prefix it
/// declares reverts at the calldata slice. The code it calls raises its own:
/// OpenZeppelin's `SafeCast.SafeCastOverflowedUintDowncast` for an input
/// length outside CMIO's `uint32` domain, the data provider's errors, and
/// solidity-step's for a proof that does not verify.
interface ICartesiStateTransition is IStateTransition {
    /// @notice The counter is not a leaf of the epoch.
    error CounterOutsideEpoch(uint256 counter);

    /// @notice The access log was not consumed exactly: the proof carries
    /// trailing bytes, or is truncated.
    error InvalidAccessLogProofLength(uint256 consumed, uint256 provided);

    /// @notice The proof carries input bytes at a position the data provider
    /// answers with no input.
    error InputBytesWithoutInput(uint64 inputLength);

    /// @notice Cartesi Machine architecture ID qualified by this transition.
    function CM_MARCHID() external view returns (uint64);

    /// @notice Hash of the pristine uarch state that every uarch reset
    /// restores in this verifier.
    function UARCH_PRISTINE_STATE_HASH() external view returns (bytes32);
}
