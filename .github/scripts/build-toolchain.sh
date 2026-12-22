#!/usr/bin/env bash
# forge reuses an artifact as long as its source and its settings are unchanged: it does not see that Foundry,
# Solar or solc was bumped in the Makefile. Every saved build carries the versions that made it, and a restored
# build made by other versions is dropped. Run from contracts/.
#   usage: build-toolchain.sh <out dir> <cache dir> [<out dir> <cache dir> ...]
set -euo pipefail

while [ $# -ge 2 ]; do
  out=$1
  cache=$2
  shift 2
  if [ -d "$cache" ] && [ "$(cat "$cache/toolchain" 2>/dev/null)" != "$TOOLCHAIN" ]; then
    echo "$out was built by '$(cat "$cache/toolchain" 2>/dev/null)', not by '$TOOLCHAIN': dropping it"
    rm -rf -- "./$out" "./$cache"
  fi
  mkdir -p "$cache"
  echo "$TOOLCHAIN" > "$cache/toolchain"
done
