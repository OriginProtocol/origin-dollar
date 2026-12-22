# Talos action inventory (generated)

> Regenerate: `node scripts/talos/action-chains.mjs > docs/talos-actions-inventory.md`

## A1. Chains supported per action

| chains | actions |
|---|---|
| eth | autoValidatorDeposits, autoValidatorWithdrawals, cowHarvest, executeGovernorSixProposal, feeSplitterDistribute, harvest, manageBribes, managePassThrough, oethbV3BalanceReport, oethbV3RetryDeposit, ognClaimAndForwardRewards, otokenOethRebase, otokenOusdAutoWithdrawal, otokenOusdRebase, ousdRebalancer, ousdSusdeV4Rebalance, ousdUsdeV4Rebalance, ousdV4Rebalance, queueGovernorSixProposal, restartSquid, setXOGNRewardRate, snapBalances, verifyBalances, verifyDeposits |
| hyper | crossChainBalanceUpdateHyperevm |
| base | bridgeBaseFees, claimBribes, crossChainBalanceUpdateBase, oethbV3SettleWithdrawal, otokenOethbHarvest, otokenOethbRebase |
| eth, hyper | crossChainRelayHyperEVM |
| arb | updateVotemarketEpochs |
| eth, base | crossChainRelay, manageMerklBribes, proposeVaultStrategyMoves, relayCCTPMessage |
| hoodi | claimHoodiGovernance, depositToHoodiStakingStrategy, upgradeHoodiBeaconProofRouter, withdrawFromHoodiStakingStrategy |
| eth, hoodi | stakeValidator, withdrawValidator |
| eth, sonic, base, plume | otokenAddWithdrawalQueueLiquidity |
| eth, sonic, hyper, base, arb, plume, hoodi | healthcheck |

## A2. Utility / lib / abi -> union of importing actions' chains

| module | # chains | chains |
|---|---|---|
| `tasks/lib/action` | 7 | eth, sonic, hyper, base, arb, plume, hoodi |
| `tasks/lib/logger` | 7 | eth, sonic, hyper, base, arb, plume, hoodi |
| `tasks/lib/network` | 7 | eth, sonic, hyper, base, arb, plume, hoodi |
| `utils/logger` | 7 | eth, sonic, hyper, base, arb, plume, hoodi |
| `tasks/lib/contracts` | 6 | eth, sonic, hyper, base, plume, hoodi |
| `utils/txLogger` | 6 | eth, sonic, hyper, base, plume, hoodi |
| `tasks/lib/mainnetGasPrice` | 5 | eth, sonic, hyper, base, plume |
| `utils/addresses` | 5 | eth, hyper, base, arb, hoodi |
| `tasks/lib/signer` | 4 | eth, base, arb, hoodi |
| `utils/regex` | 4 | eth, base, arb, hoodi |
| `utils/signers` | 4 | eth, base, arb, hoodi |
| `utils/signersStandalone` | 4 | eth, base, arb, hoodi |
| `tasks/lib/vaultStrategyMoves` | 3 | eth, base, hoodi |
| `utils/cctp` | 3 | eth, hyper, base |
| `utils/localKeyValueStore` | 3 | eth, hyper, base |
| `tasks/lib/oethbV3` | 2 | eth, base |
| `tasks/lib/safeProposal` | 2 | eth, base |
| `utils/anvil` | 2 | eth, hoodi |
| `utils/beacon` | 2 | eth, hoodi |
| `utils/constants` | 2 | eth, hoodi |
| `utils/proofs` | 2 | eth, hoodi |
| `utils/resolvers` | 2 | eth, hoodi |
| `utils/units` | 2 | eth, hoodi |
| `utils/vault` | 2 | eth, hoodi |
| `abi/claim-rewards-module.json` | 1 | eth |
| `abi/passThrough.json` | 1 | eth |
| `tasks/lib/baseFeeBridge` | 1 | base |
| `tasks/lib/cowHarvest` | 1 | eth |
| `tasks/lib/deployments` | 1 | eth |
| `tasks/lib/hoodiStrategyMoves` | 1 | hoodi |
| `tasks/lib/logs` | 1 | eth |
| `tasks/lib/v4BidPricing` | 1 | eth |
| `tasks/lib/v4Liquidity` | 1 | eth |
| `tasks/lib/v4TickMath` | 1 | eth |
| `utils/discord` | 1 | eth |
| `utils/governor` | 1 | hoodi |
| `utils/harvest` | 1 | eth |
| `utils/managePassThrough` | 1 | eth |
| `utils/morpho-apy` | 1 | eth |
| `utils/ogn-buyback-config` | 1 | eth |
| `utils/rebalancer` | 1 | eth |
| `utils/rebalancer-config` | 1 | eth |
| `utils/runtime-helpers` | 1 | hoodi |
