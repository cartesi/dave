// (c) Cartesi and individual authors (see AUTHORS)
// SPDX-License-Identifier: Apache-2.0

pragma solidity ^0.8.22;

import {Vm} from "forge-std-1.17.0/src/Vm.sol";

import {ITournament} from "src/ITournament.sol";
import {ITournamentParametersProvider} from "src/arbitration-config/ITournamentParametersProvider.sol";
import {CartesiStateTransition} from "src/state-transition/CartesiStateTransition.sol";
import {Tournament} from "src/tournament/Tournament.sol";
import {MultiLevelTournamentFactory} from "src/tournament/factories/MultiLevelTournamentFactory.sol";
import {Bond} from "src/tournament/libs/Bond.sol";
import {Gas} from "src/tournament/libs/Gas.sol";
import {Match} from "src/tournament/libs/Match.sol";
import {Time} from "src/tournament/libs/Time.sol";
import {Machine} from "src/types/Machine.sol";
import {TournamentParameters} from "src/types/TournamentParameters.sol";
import {Tree} from "src/types/Tree.sol";

import {
    LeafProofEnvelope,
    ReferenceProvider
} from "test/fixtures/ReferenceProvider.sol";
import {TournamentInspector} from "test/fixtures/TournamentInspector.sol";
import {StepProofs} from "test/step/StepProofs.sol";

using TournamentInspector for ITournament;

library LeafGasGeometry {
    uint64 internal constant LEVELS = 2;
    uint64 internal constant ROOT_LOG2_STEP = 1;
    uint64 internal constant ROOT_HEIGHT = 1;
    uint64 internal constant LEAF_LOG2_STEP = 0;
    uint64 internal constant LEAF_HEIGHT = 1;
    uint64 internal constant RESPONSE_BUDGET = 300;
    uint64 internal constant MAX_ALLOWANCE = 1_000_000;
}

contract LeafGasParametersProvider is ITournamentParametersProvider {
    function tournamentParameters(uint64 level)
        external
        pure
        override
        returns (TournamentParameters memory)
    {
        require(level < LeafGasGeometry.LEVELS);
        return TournamentParameters({
            levels: LeafGasGeometry.LEVELS,
            log2step: level == 0
                ? LeafGasGeometry.ROOT_LOG2_STEP
                : LeafGasGeometry.LEAF_LOG2_STEP,
            height: level == 0
                ? LeafGasGeometry.ROOT_HEIGHT
                : LeafGasGeometry.LEAF_HEIGHT,
            responseBudget: Time.Duration.wrap(LeafGasGeometry.RESPONSE_BUDGET),
            commitmentBudget: Time.ZERO_DURATION,
            maxAllowance: Time.Duration.wrap(LeafGasGeometry.MAX_ALLOWANCE)
        });
    }
}

/// A sealed leaf match over one transition of an epoch on the yield image,
/// measured through `Tournament.winLeafMatch`. The emulator's CLI gives the
/// states and the proof (test/step/cli_proofs.lua); the data provider is the
/// reference provider, whose call costs the envelope's allowance.
abstract contract LeafTournamentGasFixture is StepProofs {
    using Tree for Tree.Node;

    enum WinnerSide {
        ONE,
        TWO
    }

    struct ProofVector {
        Machine.Hash tournamentInitialState;
        Machine.Hash agreeState;
        Machine.Hash nextState;
        bytes proof;
    }

    struct Measurement {
        uint256 allocationUnits;
        uint256 completeCallGas;
        uint256 calldataBytes;
        uint256 zeroCalldataBytes;
        uint256 nonzeroCalldataBytes;
    }

    uint64 internal constant LEAF_LEVEL = 1;
    uint256 private constant INPUT_SPAN = 1 << 68;

    /// @dev The sizes the Cartesi Rollups input box gives an empty and a
    /// 4096-byte payload. The calibration records before this suite ran
    /// them, and they are kept so the records compare.
    uint256 internal constant SMALL_INPUT_BYTES = 292;
    uint256 internal constant REPRESENTATIVE_INPUT_BYTES = 4_388;

    bytes32 internal constant WRONG_STATE = bytes32(uint256(0xdead));
    bytes32 internal constant DANGLING_LEFT = bytes32(uint256(0xdad1));

    MultiLevelTournamentFactory internal immutable FACTORY;

    ReferenceProvider internal provider;
    ITournament internal tournament;
    Match.Id internal matchId;
    Tree.Node internal winnerCommitment;
    Tree.Node internal danglingCommitment;
    ProofVector internal vector;
    uint256 internal proofInputSize;
    uint256 internal fundedBalance;

    constructor() {
        FACTORY = new MultiLevelTournamentFactory(
            new Tournament(),
            new LeafGasParametersProvider(),
            new CartesiStateTransition()
        );
    }

    receive() external payable {}

    /// @dev The epoch's input i is `inputSizes[i]` bytes of 0xff.
    function _initializeLeafGasFixture(
        uint256 counter,
        uint256[] memory inputSizes,
        WinnerSide winner
    ) internal {
        _initializeLeafGasFixture(counter, inputSizes, winner, true);
    }

    /// @dev Without a dangling rival the winner stays dangling with no live
    /// match, so `StandingChanged` reads its final state and clock instead of
    /// re-pairing it.
    function _initializeUnpairedLeafGasFixture(
        uint256 counter,
        uint256[] memory inputSizes,
        WinnerSide winner
    ) internal {
        _initializeLeafGasFixture(counter, inputSizes, winner, false);
    }

    function _initializeLeafGasFixture(
        uint256 counter,
        uint256[] memory inputSizes,
        WinnerSide winner,
        bool withDanglingRival
    ) private {
        require(counter > 0);
        _initializeEnvironment();

        for (uint256 i; i < inputSizes.length; ++i) {
            provider.add(_nonzeroBytes(inputSizes[i]));
        }
        if (
            counter % INPUT_SPAN == 0
                && counter / INPUT_SPAN < inputSizes.length
        ) {
            proofInputSize = inputSizes[counter / INPUT_SPAN];
        }

        (bytes32 agree, bytes32 next, bytes memory proof) =
            cliSizedProof(counter, inputSizes);
        (bytes32 initial,,) = cliSizedProof(counter - 1, inputSizes);
        _setVector(initial, agree, next, proof);
        _initializeMatch(counter, winner, withDanglingRival);
    }

    /// @dev The closing that reverts the yield image's rejection of the one
    /// input of the step suites' epoch, the 32-byte word zero.
    function _initializeRevertLeafGasFixture(WinnerSide winner) internal {
        _initializeEnvironment();
        provider.add(new bytes(32));

        (uint256 counter, bytes32 agree, bytes32 next, bytes memory proof) =
            cliRejectionClosing();
        (bytes32 initial,,) = cliProof(counter - 1, 1);
        _setVector(initial, agree, next, proof);
        _initializeMatch(counter, winner, true);
    }

    function _initializeEnvironment() private {
        vm.roll(100);
        vm.warp(1_000);
        vm.fee(0);
        vm.txGasPrice(0);

        provider = new ReferenceProvider();
    }

    function _setVector(
        bytes32 initial,
        bytes32 agree,
        bytes32 next,
        bytes memory proof
    ) private {
        vector = ProofVector({
            tournamentInitialState: Machine.Hash.wrap(initial),
            agreeState: Machine.Hash.wrap(agree),
            nextState: Machine.Hash.wrap(next),
            proof: proof
        });
    }

    function _initializeMatch(
        uint256 counter,
        WinnerSide winner,
        bool withDanglingRival
    ) private {
        // A right-branch divergence makes the fixture a coherent two-state
        // commitment and exercises the nonzero-position settlement path.
        Tree.Node agree = Tree.Node.wrap(Machine.Hash.unwrap(vector.agreeState));
        Tree.Node correct = Tree.Node
            .wrap(
                keccak256(
                    abi.encodePacked(
                        Machine.Hash.unwrap(vector.agreeState),
                        Machine.Hash.unwrap(vector.nextState)
                    )
                )
            );
        Tree.Node incorrect = Tree.Node
            .wrap(
                keccak256(
                    abi.encodePacked(
                        Machine.Hash.unwrap(vector.agreeState), WRONG_STATE
                    )
                )
            );

        Tree.Node one = winner == WinnerSide.ONE ? correct : incorrect;
        Tree.Node two = winner == WinnerSide.ONE ? incorrect : correct;
        Machine.Hash finalOne = winner == WinnerSide.ONE
            ? vector.nextState
            : Machine.Hash.wrap(WRONG_STATE);
        Machine.Hash finalTwo = winner == WinnerSide.ONE
            ? Machine.Hash.wrap(WRONG_STATE)
            : vector.nextState;

        (tournament,) = FACTORY.instantiateInner(
            vector.tournamentInitialState,
            one,
            finalOne,
            two,
            finalTwo,
            Time.Duration.wrap(LeafGasGeometry.MAX_ALLOWANCE),
            counter - 1,
            LEAF_LEVEL,
            provider
        );

        _join(
            one, finalOne, agree, Tree.Node.wrap(Machine.Hash.unwrap(finalOne))
        );
        _join(
            two, finalTwo, agree, Tree.Node.wrap(Machine.Hash.unwrap(finalTwo))
        );
        matchId = Match.Id(one, two);
        winnerCommitment = winner == WinnerSide.ONE ? one : two;

        uint256 joined = 2;
        if (withDanglingRival) {
            Tree.Node danglingRight =
                Tree.Node.wrap(Machine.Hash.unwrap(finalOne));
            danglingCommitment = _danglingLeftNode().join(danglingRight);
            _join(
                danglingCommitment, finalOne, _danglingLeftNode(), danglingRight
            );
            ++joined;
        }

        bytes32[] memory agreeProof = new bytes32[](1);
        agreeProof[0] = Machine.Hash.unwrap(finalOne);
        tournament.sealLeafMatch(
            matchId,
            agree,
            Tree.Node.wrap(Machine.Hash.unwrap(finalOne)),
            vector.agreeState,
            agreeProof
        );

        assertEq(tournament.getMatchCycle(Match.hashFromId(matchId)), counter);
        fundedBalance = address(tournament).balance;
        assertEq(fundedBalance, joined * tournament.bondValue());
    }

    function _danglingLeftNode() private pure returns (Tree.Node) {
        return Tree.Node.wrap(DANGLING_LEFT);
    }

    function _join(
        Tree.Node root,
        Machine.Hash finalState,
        Tree.Node left,
        Tree.Node right
    ) private {
        assertTrue(root.eq(left.join(right)));
        bytes32[] memory finalProof = new bytes32[](1);
        finalProof[0] = Tree.Node.unwrap(left);
        uint256 bond = tournament.bondValue();
        vm.deal(address(this), address(this).balance + bond);
        tournament.joinTournament{value: bond}(
            finalState, finalProof, left, right
        );
    }

    function _measureLeafWin(string memory label)
        internal
        returns (Measurement memory result)
    {
        Tree.Node agree = Tree.Node.wrap(Machine.Hash.unwrap(vector.agreeState));
        Tree.Node next = Tree.Node.wrap(Machine.Hash.unwrap(vector.nextState));
        bytes memory callData = abi.encodeCall(
            ITournament.winLeafMatch, (matchId, agree, next, vector.proof)
        );
        (result.zeroCalldataBytes, result.nonzeroCalldataBytes) =
            _byteComposition(callData);
        result.calldataBytes = callData.length;

        vm.fee(0);
        vm.txGasPrice(1);
        vm.recordLogs();
        uint256 gasBefore = gasleft();
        (bool success, bytes memory ret) = address(tournament).call(callData);
        result.completeCallGas = gasBefore - gasleft();
        if (!success) {
            assembly ("memory-safe") {
                revert(add(ret, 32), mload(ret))
            }
        }

        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 refundEvents;
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory entry = logs[i];
            if (
                entry.emitter != address(tournament)
                    || entry.topics[0] != ITournament.PartialBondRefund.selector
            ) {
                continue;
            }
            ++refundEvents;
            assertEq(entry.topics[1], bytes32(uint256(uint160(address(this)))));
            assertEq(entry.topics[2], bytes32(uint256(1)));
            result.allocationUnits = abi.decode(entry.data, (uint256));
        }
        assertEq(refundEvents, 1);
        assertGt(result.allocationUnits, Gas.TX);
        assertLt(
            result.allocationUnits, Bond.actionRefundCap(Gas.WIN_LEAF_MATCH)
        );
        assertLt(result.allocationUnits, fundedBalance);
        assertLe(_minimumReviewedAllocation(result), Gas.WIN_LEAF_MATCH);

        Match.State memory oldMatch =
            tournament.getMatch(Match.hashFromId(matchId));
        assertFalse(Match.exists(oldMatch));
        if (danglingCommitment.isZero()) {
            assertEq(tournament.getMatchCreatedCount(), 1);
            assertEq(tournament.getMatchDeletedCount(), 1);
            ITournament.TournamentStandingView memory standing =
                tournament.tournamentStanding();
            assertTrue(standing.hasCandidate);
            assertTrue(standing.candidate.eq(winnerCommitment));
        } else {
            Match.Id memory repaired =
                Match.Id(danglingCommitment, winnerCommitment);
            assertTrue(
                Match.exists(tournament.getMatch(Match.hashFromId(repaired)))
            );
            assertEq(tournament.getMatchCreatedCount(), 2);
            assertEq(tournament.getMatchDeletedCount(), 1);
        }

        _logMeasurement(label, result);
    }

    function _logMeasurement(string memory label, Measurement memory result)
        private
    {
        emit log_named_uint(label, result.allocationUnits);
        emit log_named_uint(
            string.concat(label, " reviewed minimum"),
            _minimumReviewedAllocation(result)
        );
        emit log_named_uint(
            string.concat(label, " rounded recommendation"),
            _roundUpToThousand(_minimumReviewedAllocation(result))
        );
        emit log_named_uint(
            string.concat(label, " complete call"), result.completeCallGas
        );
        emit log_named_uint(
            string.concat(label, " proof bytes"), vector.proof.length
        );
        emit log_named_bytes32(
            string.concat(label, " proof keccak"), keccak256(vector.proof)
        );
        emit log_named_uint(
            string.concat(label, " proof input bytes"), proofInputSize
        );
        // The provider spends the allowance when the proof carries an input.
        emit log_named_uint(
            string.concat(label, " provider allowance"),
            proofInputSize == 0 ? 0 : LeafProofEnvelope.PROVIDER_GAS
        );
        emit log_named_uint(
            string.concat(label, " calldata bytes"), result.calldataBytes
        );
        emit log_named_uint(
            string.concat(label, " zero calldata bytes"),
            result.zeroCalldataBytes
        );
        emit log_named_uint(
            string.concat(label, " nonzero calldata bytes"),
            result.nonzeroCalldataBytes
        );

        uint256 tokens =
            result.zeroCalldataBytes + 4 * result.nonzeroCalldataBytes;
        emit log_named_uint(
            string.concat(label, " legacy calldata intrinsic"),
            21_000 + 4 * tokens
        );
        emit log_named_uint(
            string.concat(label, " Prague calldata floor"), 21_000 + 10 * tokens
        );
        emit log_named_uint(
            string.concat(label, " Prague transaction estimate"),
            21_000 + _max(4 * tokens + result.completeCallGas, 10 * tokens)
        );
    }

    function _minimumReviewedAllocation(Measurement memory result)
        internal
        pure
        returns (uint256)
    {
        uint256 measuredDelta = result.allocationUnits - Gas.TX;
        uint256 proportionalMargin = (measuredDelta + 9) / 10;
        uint256 margin =
            proportionalMargin > 10_000 ? proportionalMargin : 10_000;
        return result.allocationUnits + margin;
    }

    function _roundUpToThousand(uint256 value) internal pure returns (uint256) {
        return (value + 999) / 1000 * 1000;
    }

    function _nonzeroBytes(uint256 length)
        private
        pure
        returns (bytes memory data)
    {
        data = new bytes(length);
        for (uint256 i; i < length; ++i) {
            data[i] = 0xff;
        }
    }

    function _byteComposition(bytes memory data)
        private
        pure
        returns (uint256 zeroBytes, uint256 nonzeroBytes)
    {
        for (uint256 i; i < data.length; ++i) {
            if (data[i] == 0) {
                ++zeroBytes;
            } else {
                ++nonzeroBytes;
            }
        }
    }

    function _max(uint256 a, uint256 b) private pure returns (uint256) {
        return a > b ? a : b;
    }
}
