// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

import {Test} from "forge-std/Test.sol";
import {Base} from "scripts/deploy/Base.s.sol";
import {DeployManager} from "scripts/deploy/DeployManager.s.sol";
import {Root, NO_GOVERNANCE} from "scripts/deploy/helpers/DeploymentTypes.sol";

contract DeployManagerHarness is DeployManager {
    constructor(string memory root) {
        projectRoot = root;
    }
}

contract DiscoveryScript is Base {
    bool public constant skip = false;
    string public constant name = "001_Discovery";

    function run() external {
        resolver.addExecution(name, block.timestamp, NO_GOVERNANCE, NO_GOVERNANCE);
    }
}

contract DeployManagerDiscoveryTest is Test {
    function test_run_ignoresNonScriptEntries() public {
        vm.chainId(560048);
        vm.warp(1_800_000_000);

        string memory root = string.concat(vm.projectRoot(), "/build/test-deploy-manager-discovery");
        string memory scripts = string.concat(root, "/scripts/deploy/hoodi");
        string memory artifacts = string.concat(root, "/out/001_Discovery.s.sol");

        vm.createDir(scripts, true);
        vm.createDir(artifacts, true);
        vm.createDir(string.concat(root, "/build"), true);
        vm.writeFile(string.concat(scripts, "/001_Discovery.s.sol"), "");
        vm.writeFile(string.concat(scripts, "/README.md"), "");
        vm.writeFile(string.concat(scripts, "/002_Backup.s.sol.bak"), "");
        vm.writeFile(string.concat(scripts, "/003_NotScript.sol"), "");
        vm.createDir(string.concat(scripts, "/004_Directory.s.sol"), true);
        vm.copyFile("out/DeployManager.t.sol/DiscoveryScript.json", string.concat(artifacts, "/$001_Discovery.json"));

        DeployManagerHarness manager = new DeployManagerHarness(root);
        manager.setUp();
        manager.run();

        Root memory history = abi.decode(vm.parseJson(vm.readFile(manager.getDeploymentFilePath())), (Root));
        assertEq(history.executions.length, 1);
        assertEq(history.executions[0].name, "001_Discovery");

        vm.removeDir(root, true);
    }
}
