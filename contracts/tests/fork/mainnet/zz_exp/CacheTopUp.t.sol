// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

import {BaseFork} from "tests/fork/BaseFork.t.sol";

// SCRATCH (CI experiment): a pull request that adds fork tests reading state the RPC cache does not hold yet.
contract Fork_Exp_CacheTopUp_Small_Test is BaseFork {
    function setUp() public virtual override {
        super.setUp();
        _createAndSelectForkMainnet();
    }

    // A realistic new test: a couple of contracts the other suites never touch.
    function test_small_readsNewState() public view {
        assertGt(address(0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D).code.length, 0); // Uniswap V2 router
        (bool ok, bytes memory ret) =
            address(0x514910771AF9Ca656af840dff83E8264EcF986CA).staticcall(abi.encodeWithSignature("totalSupply()")); // LINK
        assertTrue(ok);
        assertGt(abi.decode(ret, (uint256)), 0);
    }
}
