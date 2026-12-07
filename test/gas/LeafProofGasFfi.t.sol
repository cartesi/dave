// (c) Cartesi and individual authors (see AUTHORS)
// SPDX-License-Identifier: Apache-2.0

pragma solidity ^0.8.22;

import {LeafProofEnvelope} from "test/fixtures/ReferenceProvider.sol";

import {LeafTournamentGasFixture} from "./LeafTournamentGasFixture.sol";

contract OrdinaryLeafWinOneFfiTest is LeafTournamentGasFixture {
    function setUp() public {
        _initializeLeafGasFixture(1, new uint256[](0), WinnerSide.ONE);
    }

    function testMeasureOrdinaryStepWithOneWinning() public {
        _measureLeafWin("ordinary step one wins");
    }
}

contract OrdinaryLeafWinTwoFfiTest is LeafTournamentGasFixture {
    function setUp() public {
        _initializeLeafGasFixture(1, new uint256[](0), WinnerSide.TWO);
    }

    function testMeasureOrdinaryStepWithTwoWinning() public {
        _measureLeafWin("ordinary step two wins");
    }
}

contract UnpairedOrdinaryLeafWinTwoFfiTest is LeafTournamentGasFixture {
    function setUp() public {
        _initializeUnpairedLeafGasFixture(1, new uint256[](0), WinnerSide.TWO);
    }

    function testMeasureOrdinaryStepWithTwoWinningUnpaired() public {
        _measureLeafWin("ordinary step two wins unpaired");
    }
}

contract ResetLeafWinOneFfiTest is LeafTournamentGasFixture {
    function setUp() public {
        _initializeLeafGasFixture(
            (1 << 20) - 1, new uint256[](0), WinnerSide.ONE
        );
    }

    function testMeasureResetWithOneWinning() public {
        _measureLeafWin("reset one wins");
    }
}

contract ResetLeafWinTwoFfiTest is LeafTournamentGasFixture {
    function setUp() public {
        _initializeLeafGasFixture(
            (1 << 20) - 1, new uint256[](0), WinnerSide.TWO
        );
    }

    function testMeasureResetWithTwoWinning() public {
        _measureLeafWin("reset two wins");
    }
}

contract RevertLeafWinOneFfiTest is LeafTournamentGasFixture {
    function setUp() public {
        _initializeRevertLeafGasFixture(WinnerSide.ONE);
    }

    function testMeasureRevertWithOneWinning() public {
        _measureLeafWin("revert one wins");
    }
}

contract RevertLeafWinTwoFfiTest is LeafTournamentGasFixture {
    function setUp() public {
        _initializeRevertLeafGasFixture(WinnerSide.TWO);
    }

    function testMeasureRevertWithTwoWinning() public {
        _measureLeafWin("revert two wins");
    }
}

/// The proof opens the epoch's second input, whose size is the witness's.
abstract contract InputLeafWinFfiTest is LeafTournamentGasFixture {
    uint256 internal constant SECOND_INPUT_COUNTER = 1 << 68;

    function _sizes(uint256 secondInputBytes)
        internal
        pure
        returns (uint256[] memory sizes)
    {
        sizes = new uint256[](2);
        sizes[0] = SMALL_INPUT_BYTES;
        sizes[1] = secondInputBytes;
    }
}

contract SmallInputLeafWinOneFfiTest is InputLeafWinFfiTest {
    function setUp() public {
        _initializeLeafGasFixture(
            SECOND_INPUT_COUNTER, _sizes(SMALL_INPUT_BYTES), WinnerSide.ONE
        );
    }

    function testMeasureSmallInputWithOneWinning() public {
        _measureLeafWin("small input one wins");
    }
}

contract SmallInputLeafWinTwoFfiTest is InputLeafWinFfiTest {
    function setUp() public {
        _initializeLeafGasFixture(
            SECOND_INPUT_COUNTER, _sizes(SMALL_INPUT_BYTES), WinnerSide.TWO
        );
    }

    function testMeasureSmallInputWithTwoWinning() public {
        _measureLeafWin("small input two wins");
    }
}

contract RepresentativeInputLeafWinOneFfiTest is InputLeafWinFfiTest {
    function setUp() public {
        _initializeLeafGasFixture(
            SECOND_INPUT_COUNTER,
            _sizes(REPRESENTATIVE_INPUT_BYTES),
            WinnerSide.ONE
        );
    }

    function testMeasureRepresentativeInputWithOneWinning() public {
        _measureLeafWin("representative input one wins");
    }
}

contract MaximumInputLeafWinOneFfiTest is InputLeafWinFfiTest {
    function setUp() public {
        _initializeLeafGasFixture(
            SECOND_INPUT_COUNTER,
            _sizes(LeafProofEnvelope.INPUT_BYTES),
            WinnerSide.ONE
        );
        assertEq(proofInputSize, LeafProofEnvelope.INPUT_BYTES);
    }

    function testMeasureMaximumInputWithOneWinning() public {
        _measureLeafWin("maximum input one wins");
    }
}

contract MaximumInputLeafWinTwoFfiTest is InputLeafWinFfiTest {
    function setUp() public {
        _initializeLeafGasFixture(
            SECOND_INPUT_COUNTER,
            _sizes(LeafProofEnvelope.INPUT_BYTES),
            WinnerSide.TWO
        );
        assertEq(proofInputSize, LeafProofEnvelope.INPUT_BYTES);
    }

    function testMeasureMaximumInputWithTwoWinning() public {
        _measureLeafWin("maximum input two wins");
    }
}

contract OutOfRangeInputLeafWinOneFfiTest is InputLeafWinFfiTest {
    function setUp() public {
        uint256[] memory sizes = new uint256[](1);
        sizes[0] = SMALL_INPUT_BYTES;
        _initializeLeafGasFixture(SECOND_INPUT_COUNTER, sizes, WinnerSide.ONE);
    }

    function testMeasureOutOfRangeInputWithOneWinning() public {
        _measureLeafWin("out of range input one wins");
    }
}
