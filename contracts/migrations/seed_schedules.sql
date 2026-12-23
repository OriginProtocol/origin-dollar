-- contracts/migrations/seed_schedules.sql
-- Apply against the shared automaton Postgres.
-- Commands match the original contracts/cron/cron-jobs.ts; the container's
-- runContainer spawns them via sh -c in workdir /app.

-- Drop the deprecated plume-only row (superseded by the per-network
-- otoken_addWithdrawalQueueLiquidity_* rows below, whose action it called no
-- longer exists). Runs every boot; idempotent — no-op once gone.
DELETE FROM schedules
WHERE product = 'origin-dollar'
  AND name = 'otoken_oethp_addWithdrawalQueueLiquidity';

-- Drop the Sonic staking/rebase rows: the OS staking strategy and SwapX AMO
-- are empty and the vault holds enough wS for every outstanding claim, so
-- these keepers have nothing left to do and their actions have been removed.
-- otoken_addWithdrawalQueueLiquidity_sonic stays: the dapp only shows a request
-- as claimable once the queue's claimable amount covers it. Idempotent.
DELETE FROM schedules
WHERE product = 'origin-dollar'
  AND name IN (
    'sonic_staking_request_withdraw',
    'sonic_staking_claim_withdraw',
    'otoken_os_collectAndRelease',
    'otoken_os_sonicRestakeRewards',
    'otoken_os_rebase',
    'module_rebase_sonic'
  );

-- base/008 removed the BridgedWOETHStrategy from the OETHb vault on 2026-11-02.
-- Its oracle price no longer values anything, so the daily update is retired. Idempotent.
DELETE FROM schedules
WHERE product = 'origin-dollar'
  AND name IN ('otoken_oethb_updateWoethPrice');

-- Move the addWithdrawalQueueLiquidity rows from daily to every 10 minutes
-- (the action now skips the tx when there is nothing to add). The INSERT below
-- is ON CONFLICT DO NOTHING, so existing rows need this UPDATE. Guarded on the
-- old daily crons so it never overrides a cron later changed in the UI.
UPDATE schedules
SET cron_expr = '*/10 * * * *'
WHERE product = 'origin-dollar'
  AND name IN (
    'otoken_addWithdrawalQueueLiquidity_mainnet',
    'otoken_addWithdrawalQueueLiquidity_base',
    'otoken_addWithdrawalQueueLiquidity_sonic',
    'otoken_addWithdrawalQueueLiquidity_plume'
  )
  AND cron_expr IN ('20 0 * * *', '30 0 * * *', '35 0 * * *', '25 0 * * *');

INSERT INTO schedules (product, name, command, cron_expr, timezone, enabled, note) VALUES
('origin-dollar', 'manage_merkle_morpho_bribe',               'cd /app && pnpm exec tsx tasks/run.ts manageMerklBribes --network mainnet',            '30 13 * * 3',           'UTC', false, 'permissioned'),
('origin-dollar', 'manage_curve_pb_mainnet',                  'cd /app && pnpm exec tsx tasks/run.ts manageBribes --network mainnet',                 '30 09 * * 5',           'UTC', false, 'permissioned'),
('origin-dollar', 'update_votemarket_epochs',                 'cd /app && pnpm exec tsx tasks/run.ts updateVotemarketEpochs --network arbitrumOne',   '0 6 * * 5',             'UTC', false, 'permissioned'),
('origin-dollar', 'OETHandOUSD_harvest_CRV_MOPRHO_native_staking','cd /app && pnpm exec tsx tasks/run.ts harvest --network mainnet',                  '25 11,23 * * *',        'UTC', false, NULL),
('origin-dollar', 'manage_pass_through',                      'cd /app && pnpm exec tsx tasks/run.ts managePassThrough --network mainnet',            '30 12 * * 0',           'UTC', false, NULL),
('origin-dollar', 'claim_bribes_base',                        'cd /app && pnpm exec tsx tasks/run.ts claimBribes --network base',                     '30 10 * * 4',           'UTC', false, 'permissioned'),
('origin-dollar', 'manage_bribes_base',                       'cd /app && pnpm exec tsx tasks/run.ts manageMerklBribes --network base',               '35 13 * * 3',           'UTC', false, 'permissioned'),
('origin-dollar', 'healthcheck',                              'cd /app && pnpm exec tsx tasks/run.ts healthcheck --network mainnet',                  '*/5 * * * *',           'UTC', false, NULL),
('origin-dollar', 'restart_squid_prod',                       'cd /app && pnpm exec tsx tasks/run.ts restartSquid --network mainnet',                 '15 3 * * *',            'UTC', false, 'Daily restart of origin-squid:prod on SQD Cloud. Needs SQD_API_TOKEN.'),
('origin-dollar', 'daily_snap_balances',                      'cd /app && pnpm exec tsx tasks/run.ts snapBalances --network mainnet',                 '2 0 * * *',             'UTC', false, NULL),
('origin-dollar', 'daily_verify_balances',                    'cd /app && pnpm exec tsx tasks/run.ts verifyBalances --network mainnet',               '6 0 * * *',             'UTC', false, NULL),
('origin-dollar', 'daily_verify_deposits',                    'cd /app && pnpm exec tsx tasks/run.ts verifyDeposits --network mainnet',               '11 */4 * * *',          'UTC', false, 'Disabled until consolidations done'),
('origin-dollar', 'daily_auto_validator_deposits',            'cd /app && pnpm exec tsx tasks/run.ts autoValidatorDeposits --network mainnet',        '14 1 * * *',            'UTC', false, 'Do not enable — deposit queue is 50 days long'),
('origin-dollar', 'daily_auto_validator_withdrawals',         'cd /app && pnpm exec tsx tasks/run.ts autoValidatorWithdrawals --network mainnet',     '24 1 * * *',            'UTC', false, 'Do not enable — AMO covers liquidity'),
('origin-dollar', 'stake_validator',                          'cd /app && pnpm exec tsx tasks/run.ts stakeValidator --network mainnet',               '0 0 1 1 *',             'UTC', false, 'Manual validator staking. Provide amount, pubkey, sig, and deposit-message-root.'),
('origin-dollar', 'withdraw_validator',                       'cd /app && pnpm exec tsx tasks/run.ts withdrawValidator --network mainnet',            '0 0 1 1 *',             'UTC', false, 'Manual validator partial withdrawal or full exit. Provide amount and pubkey; amount 0 requests a full exit.'),
('origin-dollar', 'remove_validator',                         'cd /app && pnpm exec tsx tasks/run.ts removeValidator --network mainnet',              '0 0 1 1 *',             'UTC', false, 'Manual validator removal. Provide operatorids and pubkey.'),
('origin-dollar', 'otoken_ousd_autoWithdrawal',               'cd /app && pnpm exec tsx tasks/run.ts otokenOusdAutoWithdrawal --network mainnet',     '35 11,23 * * *',        'UTC', false, NULL),
('origin-dollar', 'otoken_addWithdrawalQueueLiquidity_mainnet', 'cd /app && pnpm exec tsx tasks/run.ts otokenAddWithdrawalQueueLiquidity --network mainnet', '*/10 * * * *',   'UTC', false, NULL),
('origin-dollar', 'otoken_addWithdrawalQueueLiquidity_base',    'cd /app && pnpm exec tsx tasks/run.ts otokenAddWithdrawalQueueLiquidity --network base',    '*/10 * * * *',   'UTC', false, NULL),
('origin-dollar', 'otoken_addWithdrawalQueueLiquidity_sonic',   'cd /app && pnpm exec tsx tasks/run.ts otokenAddWithdrawalQueueLiquidity --network sonic',   '*/10 * * * *',   'UTC', false, NULL),
('origin-dollar', 'otoken_addWithdrawalQueueLiquidity_plume',   'cd /app && pnpm exec tsx tasks/run.ts otokenAddWithdrawalQueueLiquidity --network plume',   '*/10 * * * *',   'UTC', false, NULL),
('origin-dollar', 'otoken_oethb_rebase',                      'cd /app && pnpm exec tsx tasks/run.ts otokenOethbRebase --network base',               '25 9,21 * * *',         'UTC', false, NULL),
('origin-dollar', 'cross_chain_balance_update_base',          'cd /app && pnpm exec tsx tasks/run.ts crossChainBalanceUpdateBase --network base',     '40 7,15,23 * * *',      'UTC', false, 'permissioned'),
('origin-dollar', 'cross_chain_balance_update_hyperevm',      'cd /app && pnpm exec tsx tasks/run.ts crossChainBalanceUpdateHyperevm --network hyperevm', '50 7,15,23 * * *',  'UTC', false, 'permissioned'),
('origin-dollar', 'cross_chain_base_mainnet',                 'cd /app && pnpm exec tsx tasks/run.ts relayCCTPMessage --network base',                '27 2,8,14,20 * * *',    'UTC', false, 'permissioned'),
('origin-dollar', 'cross_chain_mainnet_base',                 'cd /app && pnpm exec tsx tasks/run.ts relayCCTPMessage --network mainnet',             '43 4,10,16,22 * * *',   'UTC', false, 'permissioned'),
('origin-dollar', 'cross_chain_hyper_mainnet',                'cd /app && pnpm exec tsx tasks/run.ts crossChainRelayHyperEVM --network hyperevm',     '17 1,6,11,16,21 * * *', 'UTC', false, 'permissioned'),
('origin-dollar', 'cross_chain_mainnet_hyper',                'cd /app && pnpm exec tsx tasks/run.ts crossChainRelayHyperEVM --network mainnet',      '7 3,8,13,18,23 * * *',  'UTC', false, 'permissioned'),
('origin-dollar', 'otoken_ousd_oeth_rebase',                  'cd /app && pnpm exec tsx tasks/run.ts otokenOusdOethRebase --network mainnet',         '45 11,23 * * *',        'UTC', false, NULL),
('origin-dollar', 'otoken_oeth_rebase',                       'cd /app && pnpm exec tsx tasks/run.ts otokenOethRebase --network mainnet',             '45 11,23 * * *',        'UTC', false, NULL),
('origin-dollar', 'otoken_ousd_rebase',                       'cd /app && pnpm exec tsx tasks/run.ts otokenOusdRebase --network mainnet',             '45 11,23 * * *',        'UTC', false, NULL),
('origin-dollar', 'ogn_claimAndForwardRewards',               'cd /app && pnpm exec tsx tasks/run.ts ognClaimAndForwardRewards --network mainnet',    '50 0 * * 2',            'UTC', false, NULL),
('origin-dollar', 'fee_splitter_distribute',                   'cd /app && pnpm exec tsx tasks/run.ts feeSplitterDistribute --network mainnet',        '10 12 * * *',           'UTC', false, 'Daily on purpose: the CoW harvester has no on-chain price check, so a daily cadence caps what is exposed to the bot key to about one day of fees.'),
('origin-dollar', 'bridge_base_fees',                          'cd /app && pnpm exec tsx tasks/run.ts bridgeBaseFees --network base',                  '45 10 * * *',           'UTC', false, 'Daily check, sends a tx only when needed: claims and bridges the pending redeem once claimable, opens at most one request a week. The relayer attaches the CCIP fee to the claim, so the Safe needs no ETH. Needs BaseFeeBridgeModule deployed (base/009) and enabled on the fee Safe, and FeeSplitter.addAsset(WETH) on Ethereum; keep disabled until then.'),
('origin-dollar', 'cow_harvest_ousd',                          'cd /app && pnpm exec tsx tasks/run.ts cowHarvest --network mainnet --harvester ousd', '0 */4 * * *', 'UTC', false, 'Replaces the Railway "Harvester: OUSD" cron. Posts CoW orders signed with the Talos key, which must be bot() on the harvester. Add --dryrun to quote and sign without posting.'),
('origin-dollar', 'cow_harvest_oeth',                          'cd /app && pnpm exec tsx tasks/run.ts cowHarvest --network mainnet --harvester oeth', '0 */4 * * *', 'UTC', false, 'Replaces the Railway "Harvester: OETH" cron. Posts CoW orders signed with the Talos key, which must be bot() on the harvester. Add --dryrun to quote and sign without posting.'),
('origin-dollar', 'cow_harvest_ogn',                           'cd /app && pnpm exec tsx tasks/run.ts cowHarvest --network mainnet --harvester ogn', '0 */4 * * *', 'UTC', false, 'Replaces the Railway "Harvester: OGN" cron. Posts CoW orders signed with the Talos key, which must be bot() on the harvester. Add --dryrun to quote and sign without posting.'),
('origin-dollar', 'set_xogn_reward_rate',                      'cd /app && pnpm exec tsx tasks/run.ts setXOGNRewardRate --network mainnet',            '20 1 * * 2',            'UTC', false, 'Reads config from scripts/config/ogn-buyback.json. Add --dryrun to report the rate without broadcasting.'),
('origin-dollar', 'ousd_v4_rebalance',                         'cd /app && pnpm exec tsx tasks/run.ts ousdV4Rebalance --network mainnet --quote-size 100000', '7,37 * * * *',          'UTC', false, 'Off the */10 minutes of the jobs on the same signer. Needs UniswapV4RebalanceModule deployed, enabled and configured on the OUSD v4 liquidity Safe. --quote-size sizes the Kyber reference quote.'),
('origin-dollar', 'ousd_usde_v4_rebalance',                    'cd /app && pnpm exec tsx tasks/run.ts ousdUsdeV4Rebalance --network mainnet', '*/2 * * * *',           'UTC', false, 'Every 2 min: pulls OUSD/USDe fills before bots buy them back and re-ranges on the KyberSwap bid. Needs UniswapV4LiquidityModule deployed (010), enabled and configured on the OUSD v4 liquidity Safe. Replaces ousd_v4_rebalance: disable that one first; keep this disabled until then.'),
('origin-dollar', 'ousd_susde_v4_rebalance',                   'cd /app && pnpm exec tsx tasks/run.ts ousdSusdeV4Rebalance --network mainnet', '22,52 * * * *',         'UTC', false, 'Every 30 min, off the */10 minutes and ousd_v4_rebalance (same signer). Needs UniswapV4ERC4626RebalanceModule deployed (009) and enabled on the OUSD v4 liquidity Safe; keep disabled until then.'),
('origin-dollar', 'otoken_oethb_harvest',                     'cd /app && pnpm exec tsx tasks/run.ts otokenOethbHarvest --network base',              '55 11 * * *',           'UTC', false, NULL),
('origin-dollar', 'oethb_v3_balance_report',                  'cd /app && pnpm exec tsx tasks/run.ts oethbV3BalanceReport --network mainnet',         '15 0 * * *',            'UTC', false, 'permissioned: Talos is operator on the OETHb V3 Remote strategy. Tops up Remote''s CCIP fee pool when it runs low. Daily; lands on Base ~00:30, so both the 09:25 and 21:25 OETHb rebases see it.'),
('origin-dollar', 'oethb_v3_settle_withdrawal',               'cd /app && pnpm exec tsx tasks/run.ts oethbV3SettleWithdrawal --network base',         '5,35 * * * *',          'UTC', false, 'permissioned: finishes stored Superbridge messages (anyone) and triggers leg 2 of Master withdrawals (operator). Sends a tx only when needed. Enable after the first balance report lands.'),
('origin-dollar', 'oethb_v3_retry_deposit',                   'cd /app && pnpm exec tsx tasks/run.ts oethbV3RetryDeposit --network mainnet',          '0 0 1 1 *',             'UTC', false, 'Manual: run after DepositUnderlyingFailed or WithdrawRequestUnderlyingFailed on the OETHb V3 Remote strategy.'),
('origin-dollar', 'ousd_rebalancer',                          'cd /app && pnpm exec tsx tasks/run.ts ousdRebalancer --network mainnet',               '0 0 1 1 *',             'UTC', false, 'Manual: Run now to rebalance OUSD Morpho strategies'),
('origin-dollar', 'propose_vault_strategy_moves_mainnet',     'cd /app && pnpm exec tsx tasks/run.ts proposeVaultStrategyMoves --network mainnet --vault OUSD --moves "withdrawAll:REPLACE_WITH_STRATEGY"', '0 0 1 1 *', 'UTC', false, 'Manual Ethereum launcher: replace vault and moves before Run now. Proposes a Strategist Safe transaction; never enable this schedule.'),
('origin-dollar', 'propose_vault_strategy_moves_base',        'cd /app && pnpm exec tsx tasks/run.ts proposeVaultStrategyMoves --network base --vault SuperOETH --moves "withdrawAll:REPLACE_WITH_STRATEGY"', '0 0 1 1 *', 'UTC', false, 'Manual Base launcher: replace moves before Run now. Proposes a Strategist Safe transaction; never enable this schedule.'),
('origin-dollar', 'queue_proposal',                           'cd /app && pnpm exec tsx tasks/run.ts queueGovernorSixProposal --network mainnet',     '0 0 1 1 *',             'UTC', false, 'Manual: add --propid then Run now'),
('origin-dollar', 'execute_proposal',                         'cd /app && pnpm exec tsx tasks/run.ts executeGovernorSixProposal --network mainnet',   '0 0 1 1 *',             'UTC', false, 'Manual: add --propid then Run now'),
('origin-dollar', 'claim_hoodi_governance',                   'cd /app && pnpm exec tsx tasks/run.ts claimHoodiGovernance --network hoodi',           '0 0 1 1 *',             'UTC', false, 'Manual Hoodi bootstrap: Run now to claim governance of the fresh OETH, vault and staking strategy proxies. Never enable this schedule.'),
('origin-dollar', 'deposit_to_hoodi_staking_strategy',        'cd /app && pnpm exec tsx tasks/run.ts depositToHoodiStakingStrategy --network hoodi', '0 0 1 1 *', 'UTC', false, 'Manual only. Add --amount in WETH to move funds from the OETH Vault to the staking strategy. Add --dryrun to simulate.'),
('origin-dollar', 'withdraw_from_hoodi_staking_strategy',     'cd /app && pnpm exec tsx tasks/run.ts withdrawFromHoodiStakingStrategy --network hoodi', '0 0 1 1 *', 'UTC', false, 'Manual only. Add --amount in WETH to return liquid funds from the staking strategy to the OETH Vault. Add --dryrun to simulate.'),
('origin-dollar', 'stake_validator_hoodi',                    'cd /app && pnpm exec tsx tasks/run.ts stakeValidator --network hoodi',                 '0 0 1 1 *',             'UTC', false, 'Manual Hoodi staking. Set --pubkey and --amount in ETH. First deposits require --sig and --deposit-message-root.'),
('origin-dollar', 'withdraw_validator_hoodi',                 'cd /app && pnpm exec tsx tasks/run.ts withdrawValidator --network hoodi',              '0 0 1 1 *',             'UTC', false, 'Manual Hoodi validator withdrawal. Set --pubkey and --amount in ETH. Use 0 only for a full exit.'),
('origin-dollar', 'upgrade_hoodi_beacon_proof_router',        'cd /app && pnpm exec tsx tasks/run.ts upgradeHoodiBeaconProofRouter --network hoodi --implementation REPLACE_WITH_IMPLEMENTATION', '0 0 1 1 *', 'UTC', false, 'Manual Hoodi upgrade: set --implementation to the CompoundingStakingStrategy deployed by 002_FixBeaconProofForkRouter, then Run now. Never enable this schedule.'),
('origin-dollar', 'send_hoodi_transaction',                  'cd /app && pnpm exec tsx tasks/run.ts sendHoodiTransaction --network hoodi --to REPLACE_WITH_ADDRESS --data REPLACE_WITH_CALLDATA', '0 0 1 1 *', 'UTC', false, 'Manual Hoodi transaction: replace destination and calldata before Run now. Add --dryrun to estimate gas only. Never enable this schedule.')
ON CONFLICT (product, name) DO NOTHING;
