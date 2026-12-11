#!/usr/bin/env bash
# Runs one fork/smoke selection on the pinned blocks exported by rpc-cache-restore. Run from contracts/.
# Env: SUITE (label), MATCH_PATH (forge --mp glob), CHAINS (space separated), MODE (pinned|fresh|refresh), SOLAR.
#   pinned/fresh: one run; on failure `forge test --rerun` once, on the same block (failed tests only).
#   refresh:      runs again until the pinned cache files stop growing (a cold run can leave them half full).
# Prints one METRICS line per forge invocation.
set -uo pipefail

now() { date +%s%3N; }
secs() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", (b - a) / 1000 }'; }
pinned_bytes() {
  local total=0 c var
  for c in $CHAINS; do
    var=RPC_FILE_${c^^}
    [ -f "${!var:-}" ] && total=$(( total + $(stat -c %s "${!var}") ))
  done
  echo "$total"
}
log=$RUNNER_TEMP/forge-test.log

# Smoke suites deploy the pending deploy scripts with vm.deployCode, which reads their artifacts from out/.
build_s=0
if [[ $MATCH_PATH == *smoke* ]]; then
  t=$(now)
  dirs=()
  for c in $CHAINS; do dirs+=("scripts/deploy/$c/"); done
  forge build --use "$SOLAR" "${dirs[@]}" || exit 1
  build_s=$(secs "$t" "$(now)")
fi

run_forge() {
  local label=$1 t rc before after summary compile
  shift
  before=$(pinned_bytes)
  t=$(now)
  forge test --use "$SOLAR" --summary -vvv --mp "$MATCH_PATH" "$@" 2>&1 | tee "$log"
  rc=${PIPESTATUS[0]}
  after=$(pinned_bytes)
  # Sum of the "Suite result" lines (with --summary and failures forge prints no "Ran N test suites" total).
  summary=$(awk '/^Suite result:/ { n++; p += $4; f += $6; s += $8 }
    END { printf "suites=%d passed=%d failed=%d skipped=%d", n, p, f, s }' "$log")
  compile=$(grep -oE '(Solar|Solc) [0-9.]+ finished in [0-9.]+m?s' "$log" | head -1 | awk '{ print $NF }')
  echo "METRICS suite=$SUITE pass=$label rc=$rc wall_s=$(secs "$t" "$(now)") compile=${compile:-none} build_s=$build_s $summary cache_bytes=$before->$after"
  LAST_GREW=$(( after - before ))
  LAST_SIZE=$after
  return "$rc"
}

for c in $CHAINS; do v=FORK_BLOCK_NUMBER_${c^^}; echo "$c pinned at block ${!v}"; done

if [ "${MODE:-pinned}" = refresh ]; then
  # Stop when a pass adds less than 4 KB or 1% (zstd re-compression noise is about 1 KB), at most 4 passes.
  for pass in 1 2 3 4; do
    run_forge "refresh$pass"
    rc=$?
    if [ "$LAST_GREW" -le 4096 ] || [ $(( LAST_GREW * 100 )) -le "$LAST_SIZE" ]; then break; fi
  done
  exit "$rc"
fi

run_forge first && exit 0
echo "::warning::$SUITE failed on the pinned block, running the failed tests again on the same block"
run_forge rerun --rerun
