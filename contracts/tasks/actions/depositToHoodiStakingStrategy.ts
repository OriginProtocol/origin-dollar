import { action } from "../lib/action";
import { moveHoodiWeth, strategyMoveParams } from "../lib/hoodiStrategyMoves";

action({
  name: "depositToHoodiStakingStrategy",
  chains: [560048],
  description:
    "Deposit WETH from the Hoodi OETH Vault into the staking strategy",
  params: strategyMoveParams,
  run: (ctx) => moveHoodiWeth(ctx, "depositToStrategy"),
});
