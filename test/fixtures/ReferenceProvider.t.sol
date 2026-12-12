// (c) Cartesi and individual authors (see AUTHORS)
// SPDX-License-Identifier: Apache-2.0

pragma solidity ^0.8.17;

import {Test} from "forge-std-1.17.0/src/Test.sol";

import {LeafProofEnvelope, ReferenceProvider} from "./ReferenceProvider.sol";

/// The roots here are written out by hand for inputs of a few leaves. That
/// the root is the machine's for the witnesses' inputs is held by the leaf
/// gas suite, where the state transition checks it against the emulator's
/// logs. Named a gas test so that coverage, whose instrumentation changes
/// gas, leaves it out.
contract ReferenceProviderGasTest is Test {
    /// @dev What the provider's entry, return and last loop turn, and this
    /// measurement's own steps, add to the allowance. The witnesses carry
    /// the provider's part of it as measured work.
    uint256 constant OVERSHOOT = 1000;

    bytes[] inputs;
    ReferenceProvider provider;

    function setUp() public {
        inputs.push("");
        inputs.push(_bytes(32));
        inputs.push(_bytes(33));
        inputs.push(_bytes(96));
        inputs.push(_bytes(LeafProofEnvelope.INPUT_BYTES));
        provider = new ReferenceProvider();
        for (uint256 i; i < inputs.length; ++i) {
            provider.add(inputs[i]);
        }
    }

    function testRootIsTheSmallestTreeOfWordsZeroPastTheInput() public view {
        bytes32 ones = bytes32(type(uint256).max);
        bytes32 one = bytes32(bytes1(0xff));

        assertEq(_root(0), _leaf(0));
        assertEq(_root(1), _leaf(ones));
        assertEq(_root(2), _node(_leaf(ones), _leaf(one)));
        assertEq(
            _root(3),
            _node(_node(_leaf(ones), _leaf(ones)), _node(_leaf(ones), _leaf(0)))
        );
    }

    function testCallCostsTheAllowanceAtTheLargestInput() public view {
        _assertCostsTheAllowance(4);
    }

    function testCallCostsTheAllowanceAtASmallInput() public view {
        _assertCostsTheAllowance(1);
    }

    function testIndexPastTheInputsAnswersZero() public view {
        assertEq(provider.provideMerkleRootOfInput(inputs.length, ""), 0);
        assertLt(
            LeafProofEnvelope.providerGas(provider, inputs.length, ""), 10_000
        );
    }

    function testAnotherInputIsRefused() public {
        vm.expectRevert(
            abi.encodeWithSelector(ReferenceProvider.InputMismatch.selector, 1)
        );
        provider.provideMerkleRootOfInput(1, inputs[2]);
    }

    function _assertCostsTheAllowance(uint256 index) private view {
        uint256 used =
            LeafProofEnvelope.providerGas(provider, index, inputs[index]);
        assertGe(used, LeafProofEnvelope.PROVIDER_GAS);
        assertLe(used, LeafProofEnvelope.PROVIDER_GAS + OVERSHOOT);
    }

    function _root(uint256 index) private view returns (bytes32) {
        return provider.provideMerkleRootOfInput(index, inputs[index]);
    }

    function _leaf(bytes32 word) private pure returns (bytes32) {
        return keccak256(abi.encodePacked(word));
    }

    function _node(bytes32 left, bytes32 right) private pure returns (bytes32) {
        return keccak256(abi.encodePacked(left, right));
    }

    function _bytes(uint256 length) private pure returns (bytes memory data) {
        data = new bytes(length);
        for (uint256 i; i < length; ++i) {
            data[i] = 0xff;
        }
    }
}
