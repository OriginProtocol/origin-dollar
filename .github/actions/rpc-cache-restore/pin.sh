#!/usr/bin/env bash
# Picks the fork block of $CHAIN. See action.yml. Never prints the RPC URL: curl runs silent, errors are ours.
set -euo pipefail

upper=${CHAIN^^}
# Forge's cache directory, blocks per hour, rounding of a fresh pin (so that parallel jobs agree on it) and lag
# behind `finalized` (HyperEVM's finalized block is its head).
case $CHAIN in
  mainnet)  dir=mainnet;     per_hour=300;   round=50;   lag=0 ;;
  base)     dir=base;        per_hour=18000; round=1800; lag=0 ;;
  hyperevm) dir=hyperliquid; per_hour=3600;  round=300;  lag=20 ;;
  *) echo "::error::Unknown chain $CHAIN"; exit 1 ;;
esac
url_var=${upper}_PROVIDER_URL
mode=${MODE:-pinned}
t0=$(date +%s%3N)
block='' key='' source=''

# ── Newest cached block, on the default branch or on this run's ref (other refs' caches are never trusted) ──
if [ "$mode" = pinned ]; then
  refs=("refs/heads/$DEFAULT_BRANCH")
  [ "$GITHUB_REF" = "refs/heads/$DEFAULT_BRANCH" ] || refs+=("$GITHUB_REF")
  # Both lists in parallel (about 0.5 s each).
  tmp=$(mktemp -d)
  for i in "${!refs[@]}"; do
    gh api -X GET "repos/$GITHUB_REPOSITORY/actions/caches" -f key="rpc-$CHAIN-" -f ref="${refs[$i]}" \
      -f sort=created_at -f direction=desc -f per_page=100 \
      --jq ".actions_caches[] | \"\(.key) ${refs[$i]}\"" > "$tmp/$i" 2>/dev/null || touch "$tmp/failed" &
  done
  wait
  listed=$(cat "$tmp"/[0-9]*)
  failed=$([ -e "$tmp/failed" ] && echo 1 || true)
  [ -z "$failed" ] || echo "::warning::$CHAIN: could not list the RPC caches (needs permissions: actions: read)"
  # Highest block first, then the biggest cache of that block (the most complete one).
  best=$(printf '%s' "$listed" | grep -E "^rpc-$CHAIN-[0-9]+-[0-9]+ " | sort -t- -k3,3nr -k4,4nr | head -1 || true)
  if [ -n "$best" ]; then
    key=${best%% *}
    source=${best#* }
    block=$(cut -d- -f3 <<< "$key")
  else
    echo "::warning::$CHAIN: no RPC cache on $DEFAULT_BRANCH or on this ref, running cold on a fresh block"
  fi
fi
lookup_ms=$(( $(date +%s%3N) - t0 ))

# ── Fresh block: finalized, minus a lag, minus AGE_HOURS, rounded down ──
if [ -z "$block" ]; then
  finalized=$(curl -s --max-time 15 --retry 3 -X POST -H 'content-type: application/json' \
    --data '{"jsonrpc":"2.0","id":1,"method":"eth_getBlockByNumber","params":["finalized",false]}' \
    "${!url_var}" 2>/dev/null | jq -er '.result.number' 2>/dev/null) || {
    echo "::error::Could not read the finalized $CHAIN block from $url_var"
    exit 1
  }
  age=${AGE_HOURS:-0}
  block=$(( (finalized - lag - age * per_hour) / round * round ))
  source="fresh (finalized $((finalized)), age ${age}h)"
fi

path="~/.foundry/cache/rpc/$dir/$block"
{
  echo "FORK_BLOCK_NUMBER_$upper=$block"
  echo "RPC_PATH_$upper=$path"
  echo "RPC_FILE_$upper=$HOME/.foundry/cache/rpc/$dir/$block"
} >> "$GITHUB_ENV"
{
  echo "key=$key"
  echo "path=$path"
  echo "source=${source// /_}"
  echo "lookup_ms=$lookup_ms"
  echo "done_ms=$(date +%s%3N)"
} >> "$GITHUB_OUTPUT"
echo "$CHAIN: block $block from $source${key:+, cache $key}"
