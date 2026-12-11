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

// A bigger addition: the code of large contracts no other suite touches, well over 10% of the mainnet cache.
contract Fork_Exp_CacheTopUp_Large_Test is BaseFork {
    function setUp() public virtual override {
        super.setUp();
        _createAndSelectForkMainnet();
    }

    function test_large_readsNewCode() public view {
        address[10] memory targets = [
            0xBA12222222228d8Ba445958a75a0704d566BF2C8, // Balancer V2 vault
            0x00000000000000ADc04C56Bf30aC9d3c0aAF14dC, // Seaport 1.5
            0xC36442b4a4522E871399CD717aBDD847Ab11FE88, // Uniswap V3 position manager
            0xE592427A0AEce92De3Edee1F18E0157C05861564, // Uniswap V3 swap router
            0x68b3465833fb72A70ecDF485E0e4C7bD8665Fc45, // Uniswap V3 swap router 02
            0x3fC91A3afd70395Cd496C647d5a6CC9D4B2b7FAD, // Uniswap universal router
            0x1111111254EEB25477B68fb85Ed929f73A960582, // 1inch v5 router
            0x111111125421cA6dc452d289314280a0f8842A65, // 1inch v6 router
            0xDef1C0ded9bec7F1a1670819833240f027b25EfF, // 0x exchange proxy
            0x9008D19f58AAbD9eD0D60971565AA8510560ab41 // CoW settlement
        ];
        for (uint256 i; i < targets.length; ++i) {
            assertGt(targets[i].code.length, 0);
        }
    }
}
