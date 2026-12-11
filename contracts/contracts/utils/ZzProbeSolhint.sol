// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

contract ZzProbeSolhint {
    function origin() external view returns (address) {
        return tx.origin;
    }
}
