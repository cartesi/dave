// (c) Cartesi and individual authors (see AUTHORS)
// SPDX-License-Identifier: Apache-2.0 (see LICENSE)

pragma solidity ^0.8.30;

import {Create2} from "@openzeppelin-contracts-5.5.0/utils/Create2.sol";

import {WithdrawalConfig} from "cartesi-rollups-contracts-3.0.0/src/common/WithdrawalConfig.sol";
import {IOutputsMerkleRootValidator} from "cartesi-rollups-contracts-3.0.0/src/consensus/IOutputsMerkleRootValidator.sol";
import {IApplication} from "cartesi-rollups-contracts-3.0.0/src/dapp/IApplication.sol";
import {IApplicationFactory} from "cartesi-rollups-contracts-3.0.0/src/dapp/IApplicationFactory.sol";
import {IInputBox} from "cartesi-rollups-contracts-3.0.0/src/inputs/IInputBox.sol";

import {ITournamentFactory} from "prt-contracts/ITournamentFactory.sol";
import {Machine} from "prt-contracts/types/Machine.sol";

import {DaveConsensus} from "./DaveConsensus.sol";
import {IDaveAppFactory} from "./IDaveAppFactory.sol";
import {IDaveConsensus} from "./IDaveConsensus.sol";

contract DaveAppFactory is IDaveAppFactory {
    IInputBox immutable INPUT_BOX;
    IApplicationFactory immutable APP_FACTORY;
    ITournamentFactory immutable TOURNAMENT_FACTORY;

    IOutputsMerkleRootValidator constant NO_VALIDATOR = IOutputsMerkleRootValidator(address(0));

    constructor(IInputBox inputBox, IApplicationFactory appFactory, ITournamentFactory tournamentFactory) {
        INPUT_BOX = inputBox;
        APP_FACTORY = appFactory;
        TOURNAMENT_FACTORY = tournamentFactory;
    }

    function getTournamentFactory() external view override returns (ITournamentFactory) {
        return TOURNAMENT_FACTORY;
    }

    function newDaveApp(
        bytes32 templateHash,
        uint256 claimStagingPeriod,
        address sentryManager,
        address[] calldata sentries,
        WithdrawalConfig calldata withdrawalConfig,
        bytes32 salt
    ) external override returns (IApplication appContract, IDaveConsensus daveConsensus) {
        appContract = _newApplication(
            templateHash, withdrawalConfig, _applicationSalt(claimStagingPeriod, sentryManager, sentries, salt)
        );
        daveConsensus =
            _newDaveConsensus(address(appContract), templateHash, claimStagingPeriod, sentryManager, sentries, salt);
        appContract.migrateToOutputsMerkleRootValidator(daveConsensus);
        appContract.renounceOwnership();
        emit DaveAppCreated(appContract, daveConsensus);
    }

    function calculateDaveAppAddress(
        bytes32 templateHash,
        uint256 claimStagingPeriod,
        address sentryManager,
        address[] calldata sentries,
        WithdrawalConfig calldata withdrawalConfig,
        bytes32 salt
    ) external view override returns (address appContractAddress, address daveConsensusAddress) {
        appContractAddress = _calculateApplicationAddress(
                templateHash, withdrawalConfig, _applicationSalt(claimStagingPeriod, sentryManager, sentries, salt)
            );
        daveConsensusAddress = _calculateDaveConsensusAddress(
            appContractAddress, templateHash, claimStagingPeriod, sentryManager, sentries, salt
        );
    }

    /// @notice Instantiate a new application contract owned by the current contract,
    /// with no outputs Merkle root validator (the zero address), and with the input box
    /// as the data-availability source, at the address reserved for the current contract.
    function _newApplication(bytes32 templateHash, WithdrawalConfig calldata withdrawalConfig, bytes32 salt)
        internal
        returns (IApplication)
    {
        return APP_FACTORY.newReservedApplication(
            NO_VALIDATOR, address(this), templateHash, INPUT_BOX, withdrawalConfig, salt
        );
    }

    /// @notice Instantiate a new `DaveConsensus` contract.
    function _newDaveConsensus(
        address appContract,
        bytes32 templateHash,
        uint256 claimStagingPeriod,
        address sentryManager,
        address[] calldata sentries,
        bytes32 salt
    ) internal returns (DaveConsensus) {
        Machine.Hash initialMachineStateHash = Machine.Hash.wrap(templateHash);
        return new DaveConsensus{salt: salt}(
            INPUT_BOX,
            appContract,
            TOURNAMENT_FACTORY,
            initialMachineStateHash,
            claimStagingPeriod,
            sentryManager,
            sentries
        );
    }

    /// @notice Calculates the address of an application contract,
    /// which the application factory reserves for the current contract.
    function _calculateApplicationAddress(
        bytes32 templateHash,
        WithdrawalConfig calldata withdrawalConfig,
        bytes32 salt
    ) internal view returns (address) {
        return APP_FACTORY.calculateReservedApplicationAddress(
            NO_VALIDATOR, address(this), templateHash, INPUT_BOX, withdrawalConfig, salt, address(this)
        );
    }

    function _applicationSalt(
        uint256 claimStagingPeriod,
        address sentryManager,
        address[] calldata sentries,
        bytes32 salt
    ) internal pure returns (bytes32) {
        // Different consensus settings must never occupy the same application address.
        return keccak256(abi.encode(claimStagingPeriod, sentryManager, sentries, salt));
    }

    /// @notice Calculates the address of a `DaveConsensus` contract.
    function _calculateDaveConsensusAddress(
        address appContract,
        bytes32 templateHash,
        uint256 claimStagingPeriod,
        address sentryManager,
        address[] calldata sentries,
        bytes32 salt
    ) internal view returns (address) {
        return Create2.computeAddress(
            salt,
            keccak256(
                abi.encodePacked(
                    type(DaveConsensus).creationCode,
                    abi.encode(
                        INPUT_BOX,
                        appContract,
                        TOURNAMENT_FACTORY,
                        templateHash,
                        claimStagingPeriod,
                        sentryManager,
                        sentries
                    )
                )
            )
        );
    }
}
