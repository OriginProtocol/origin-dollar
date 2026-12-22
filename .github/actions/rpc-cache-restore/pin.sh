#!/usr/bin/env bash
# Picks the fork block of $CHAIN and tells the action which cache to restore. See action.yml.
# Never prints the RPC URL: curl runs silent and the error messages only name the variable.
set -euo pipefail

upper=${CHAIN^^}
# Forge's cache directory for the chain, rounding of a fresh pin (so that parallel jobs agree on the block)
# and lag behind `finalized` (HyperEVM's finalized block is its head).
case $CHAIN in
  mainnet)  dir=mainnet;     round=50;   lag=0 ;;
  base)     dir=base;        round=1800; lag=0 ;;
  hyperevm) dir=hyperliquid; round=300;  lag=20 ;;
  *) echo "::error::Unknown chain $CHAIN"; exit 1 ;;
esac
url_var=${upper}_PROVIDER_URL
mode=${MODE:-pinned}

# ── The newest cached block: on the default branch, or on this run's own ref ──
# A run can only restore caches of those two refs. Keys are rpc-<chain>-<block>-<bytes>.
refs=("refs/heads/$DEFAULT_BRANCH")
[ "$GITHUB_REF" = "refs/heads/$DEFAULT_BRANCH" ] || refs+=("$GITHUB_REF")
tmp=$(mktemp -d)
for i in "${!refs[@]}"; do
  gh api -X GET "repos/$GITHUB_REPOSITORY/actions/caches" -f key="rpc-$CHAIN-" -f ref="${refs[$i]}" \
    -f sort=created_at -f direction=desc -f per_page=100 --jq '.actions_caches[].key' > "$tmp/$i" 2> /dev/null \
    || touch "$tmp/failed" &
done
wait
[ ! -e "$tmp/failed" ] || echo "::warning::$CHAIN: could not list the RPC caches (needs permissions: actions: read)"
# Highest block first, then the biggest cache of that block: the most complete one.
newest=$(cat "$tmp"/[0-9]* | grep -E "^rpc-$CHAIN-[0-9]+-[0-9]+$" | sort -t- -k3,3nr -k4,4nr | head -1 || true)
newest_block=$(cut -d- -f3 <<< "$newest")
newest_bytes=$(cut -d- -f4 <<< "$newest")

if [ "$mode" = pinned ] && [ -n "$newest" ]; then
  block=$newest_block key=$newest
  echo "$CHAIN: block $block, pinned by cache $key"
else
  # ── A fresh block: finalized, minus the lag, rounded down ──
  [ "$mode" != pinned ] || echo "::warning::$CHAIN: no RPC cache on $DEFAULT_BRANCH or on this ref, running cold on a fresh block"
  finalized=$(curl -s --max-time 15 --retry 3 -X POST -H 'content-type: application/json' \
    --data '{"jsonrpc":"2.0","id":1,"method":"eth_getBlockByNumber","params":["finalized",false]}' \
    "${!url_var}" 2> /dev/null | jq -er '.result.number' 2> /dev/null) || {
    echo "::error::Could not read the finalized $CHAIN block from $url_var"
    exit 1
  }
  block=$(((finalized - lag) / round * round))
  # The fresh block may be the one already cached (two runs within the rounding window): use that cache.
  key=$([ "$block" = "$newest_block" ] && echo "$newest" || true)
  echo "$CHAIN: block $block, fresh (finalized is $((finalized)))${key:+, already cached as $key}"
fi

path="~/.foundry/cache/rpc/$dir/$block"
{
  echo "FORK_BLOCK_NUMBER_$upper=$block"
  echo "RPC_CACHE_PATH=$path"
  echo "RPC_CACHE_FILE=$HOME/.foundry/cache/rpc/$dir/$block"
  # Size of the cache that pull requests use today: a refresh must not replace it with a much smaller one.
  echo "RPC_CACHE_PINNED_BYTES=${newest_bytes:-0}"
} >> "$GITHUB_ENV"
{
  echo "key=$key"
  echo "path=$path"
} >> "$GITHUB_OUTPUT"
