#!/usr/bin/env bash
# Runs the fork and/or smoke suites of one chain on the block pinned by rpc-cache-restore. Run from contracts/.
#   CHAIN     mainnet | base | hyperevm
#   KIND      fork | smoke | all (both, in one forge run)
#   MODE      pinned, fresh: one run. If it fails, the failed tests run once more on the same block (everything
#             runs again when a setUp() failed).
#             refresh: runs until the RPC cache of the pinned block stops growing, so the saved cache is complete.
#   COMPILER  value of forge's --use. Defaults to $SOLAR.
set -uo pipefail

compiler=${COMPILER:-$SOLAR}
case $KIND in
  fork | smoke) match="tests/$KIND/$CHAIN/**" ;;
  all) match="tests/{fork,smoke}/$CHAIN/**" ;;
  *) echo "::error::Unknown kind $KIND"; exit 1 ;;
esac
cache_bytes() { [ -f "$RPC_CACHE_FILE" ] && stat -c %s "$RPC_CACHE_FILE" || echo 0; }
run() { forge test --use "$compiler" --summary -vvv --mp "$match" "$@"; }

# Smoke suites apply the pending deploy scripts through DeployManager, which loads their artifacts from out/
# with vm.deployCode: forge test does not compile them on its own.
if [ "$KIND" != fork ]; then
  forge build --use "$compiler" "scripts/deploy/$CHAIN/" || exit 1
fi

if [ "${MODE:-pinned}" = refresh ]; then
  # A cold run can leave the cache incomplete. Stop when a pass adds less than 4 KB or 1% (re-compressing the
  # file moves its size by about that much), after 4 passes at most.
  for pass in 1 2 3 4; do
    before=$(cache_bytes)
    run
    rc=$?
    grown=$(($(cache_bytes) - before))
    echo "Pass $pass: the RPC cache grew by $grown bytes, to $(cache_bytes)"
    if [ "$grown" -le 4096 ] || [ $((grown * 100)) -le "$(cache_bytes)" ]; then break; fi
  done
  exit "$rc"
fi

log=$(mktemp)
# Tests that failed, or that ran, added up over forge's "Suite result: FAILED. 2 passed; 1 failed; 0 skipped; ..." lines.
count() { awk -v what="$1" '/^Suite result: /{ p += $4; f += $6; s += $8 } END { print (what == "failed") ? f + 0 : p + f + s }' "$log"; }

run 2>&1 | tee "$log"
[ "${PIPESTATUS[0]}" -eq 0 ] && exit 0
failed=$(count failed)

# A failure can come from the RPC rather than from the code: the failed tests get one more try, on the same block.
# forge only records failed tests: a suite whose setUp() failed is not in its list and `--rerun` would leave it
# out, turning the job green. In that case, or when forge did not run again every test that failed, everything
# runs again and that run decides.
if [ "$failed" -gt 0 ] && ! grep -q '^\[FAIL.*\] setUp()' "$log"; then
  echo "::warning::$KIND tests on $CHAIN: $failed failed, running them once more on the same block"
  run --rerun 2>&1 | tee "$log"
  rc=${PIPESTATUS[0]}
  if [ "$rc" -ne 0 ] || [ "$(count ran)" -ge "$failed" ]; then exit "$rc"; fi
fi
echo "::warning::$KIND tests on $CHAIN failed: running everything once more on the same block"
run
