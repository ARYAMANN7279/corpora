#!/usr/bin/env bash
# Fuzz one target from its seeds, then keep the seeds plus inputs that add coverage.
set -euo pipefail

root="$PWD"
seconds="${FUZZ_SECONDS:-3600}"
export ASAN_OPTIONS="detect_leaks=0:detect_container_overflow=0"
export FUZZ="$TARGET"

mkdir -p work result/corpus result/crashes crashes
cp "seeds/$TARGET"/* result/corpus/
# inputs kept from earlier runs
if [ -d "grown/$TARGET" ]; then cp -n "grown/$TARGET"/* result/corpus/ || true; fi
cp result/corpus/* work/

( cd bitcoinfuzz && CC=/usr/bin/clang CXX=/usr/bin/clang++ CXXFLAGS="$TARGET_CXXFLAGS" make )
bin="$root/bitcoinfuzz/bitcoinfuzz"

before=$(ls result/corpus | wc -l)
# keep going after a crash or mismatch so one finding does not end the run
"$bin" -fork="$(nproc)" -ignore_crashes=1 -ignore_timeouts=1 -ignore_ooms=1 \
  -max_total_time="$seconds" -max_len=32768 -timeout=60 -detect_leaks=0 \
  -artifact_prefix="$root/crashes/" "$root/work" > fuzz.log 2>&1 || echo "fuzzer exit $?"
tail -n 40 fuzz.log

"$bin" -merge=1 -max_len=32768 -timeout=60 -detect_leaks=0 \
  -artifact_prefix="$root/crashes/" "$root/result/corpus" "$root/work" > merge.log 2>&1
tail -n 5 merge.log

# at most 50 crash inputs; replay each to record what failed
: > result/findings.txt
find crashes -type f | head -n 50 | while read -r f; do
  cp "$f" result/crashes/
  {
    echo "=== $(basename "$f")"
    timeout 120 "$bin" "$root/$f" 2>&1 | grep -v '^ *#' | grep -E -A5 'failed|ERROR:|SUMMARY|Assertion|runtime error|panic' | head -n 20 | cut -c1-600
  } >> result/findings.txt || true
done
tail -n 200 fuzz.log > result/fuzz-tail.log
{
  echo "target: $TARGET"
  echo "bitcoinfuzz: $(git -C bitcoinfuzz rev-parse HEAD)"
  echo "seconds: $seconds"
  echo "inputs before: $before"
  echo "inputs after: $(ls result/corpus | wc -l)"
  echo "crash files: $(find crashes -type f | wc -l)"
} | tee result/summary.txt
