// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

// Moves ETH to EoAs from inside contract execution, so the chain's
// checkIfAffectsEoaBalances rule sees every balance increase a call causes.
contract EoaBalanceProbe {
    event Paid(address indexed to, uint256 amount);

    // Forwards msg.value to `to`. Reverts if the transfer fails.
    function pay(address payable to) external payable {
        (bool ok, ) = to.call{value: msg.value}("");
        require(ok, "pay failed");
        emit Paid(to, msg.value);
    }

    // Splits msg.value between two recipients in one call.
    function payTwo(address payable a, address payable b) external payable {
        uint256 half = msg.value / 2;
        (bool okA, ) = a.call{value: half}("");
        require(okA, "pay a failed");
        (bool okB, ) = b.call{value: msg.value - half}("");
        require(okB, "pay b failed");
        emit Paid(a, half);
        emit Paid(b, msg.value - half);
    }

    // Does nothing. A call that moves no value must always pass the rule.
    function noop() external {}
}
