import { action } from "../lib/action";
import { moveHoodiWeth, strategyMoveParams } from "../lib/hoodiStrategyMoves";

action({
  name: "withdrawFromHoodiStakingStrategy",
  chains: [560048],
  description:
    "Withdraw liquid WETH from the Hoodi staking strategy to the OETH Vault",
  params: strategyMoveParams,
  run: (ctx) => moveHoodiWeth(ctx, "withdrawFromStrategy"),
});
