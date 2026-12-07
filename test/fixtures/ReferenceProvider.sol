// (c) Cartesi and individual authors (see AUTHORS)
// SPDX-License-Identifier: Apache-2.0

pragma solidity ^0.8.17;

import {IDataProvider} from "prt-contracts/IDataProvider.sol";

/// @notice What `Gas.WIN_LEAF_MATCH` was selected for: the largest input,
/// and what the data provider's call may cost at it.
/// @dev A leaf proof is this project's work plus one call to a provider this
/// project does not own. The witnesses in `test/gas/` measure both at an
/// input of `INPUT_BYTES`, with a provider whose call costs `PROVIDER_GAS`
/// (`ReferenceProvider`). With larger inputs, or a provider that costs
/// more, a leaf proof can cost more than the allocation refunds. A
/// deployment's own tests should hold its inputs and its provider to these
/// two numbers.
///
/// The numbers were chosen for the Cartesi Rollups contracts: their input
/// limit, and their consensus contract's call at the largest input their
/// input box produces.
library LeafProofEnvelope {
    error ProviderCallFailed();

    uint256 internal constant INPUT_BYTES = 1 << 16;
    uint256 internal constant PROVIDER_GAS = 2_081_000;

    /// @notice What one `provideMerkleRootOfInput` call costs its caller.
    /// @dev The provider's own spending plus the caller's charge for
    /// reaching it. Both are larger for accounts and storage not yet touched
    /// in the transaction, which is how a leaf proof finds them. So measure a
    /// provider that the measuring test has not touched, nor what it reads:
    /// set them up in `setUp`.
    function providerGas(
        IDataProvider provider,
        uint256 index,
        bytes memory input
    ) internal view returns (uint256 used) {
        bytes memory data = abi.encodeCall(
            IDataProvider.provideMerkleRootOfInput, (index, input)
        );
        uint256 gasBefore = gasleft();
        (bool success, bytes memory root) = address(provider).staticcall(data);
        used = gasBefore - gasleft();
        require(success && root.length == 32, ProviderCallFailed());
    }
}

/// @notice A data provider whose call costs what the envelope allows.
/// @dev It stands for a provider's cost, not for its algorithm. It keeps the
/// hash and the Merkle root of each input added to it; asked for one, it
/// binds the input by the hash, answers the root and spends
/// `LeafProofEnvelope.PROVIDER_GAS`. A witness run with it therefore
/// measures this project's work plus the whole allowance, whatever the
/// input's size. An index past its inputs answers zero and spends nothing
/// more.
contract ReferenceProvider is IDataProvider {
    error InputMismatch(uint256 index);

    struct Input {
        bytes32 hash;
        bytes32 root;
    }

    /// @dev What a caller pays to reach a contract it has not touched
    /// (EIP-2929). It is part of what the call costs the caller, so this
    /// contract spends the allowance less it.
    uint256 private constant COLD_ACCOUNT_ACCESS = 2600;

    Input[] private _inputs;

    /// @notice Appends an input to the epoch this provider serves.
    function add(bytes calldata input) external {
        _inputs.push(Input(keccak256(input), _merkleRoot(input)));
    }

    function provideMerkleRootOfInput(uint256 index, bytes calldata input)
        external
        view
        override
        returns (bytes32 root)
    {
        uint256 gasAtEntry = gasleft();
        if (index >= _inputs.length) {
            return bytes32(0);
        }
        Input storage known = _inputs[index];
        require(keccak256(input) == known.hash, InputMismatch(index));
        root = known.root;

        uint256 floor =
            gasAtEntry - (LeafProofEnvelope.PROVIDER_GAS - COLD_ACCOUNT_ACCESS);
        while (gasleft() > floor) {}
    }

    /// @dev The root of the smallest tree of 32-byte leaves that fits the
    /// input, zero past its end: what the machine's memory holds once the
    /// input is written to it.
    function _merkleRoot(bytes calldata input) private pure returns (bytes32) {
        uint256 leaves = 1;
        while (leaves << 5 < input.length) {
            leaves <<= 1;
        }
        bytes32[] memory nodes = new bytes32[](leaves);
        for (uint256 i; i < leaves; ++i) {
            nodes[i] = keccak256(abi.encode(_word(input, i << 5)));
        }
        for (; leaves > 1; leaves >>= 1) {
            for (uint256 i; i < leaves >> 1; ++i) {
                nodes[i] =
                    keccak256(abi.encode(nodes[i << 1], nodes[(i << 1) + 1]));
            }
        }
        return nodes[0];
    }

    function _word(bytes calldata input, uint256 start)
        private
        pure
        returns (bytes32)
    {
        if (start >= input.length) {
            return bytes32(0);
        }
        uint256 end = start + 32;
        return bytes32(input[start:end < input.length ? end : input.length]);
    }
}
