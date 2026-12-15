#!/bin/bash
# Kaggle notebook: build bitcoinfuzz and fuzz the corpora targets. Internet must be ON.
# Usage in a cell: !bash kaggle_fuzz.sh 3600   (seconds per target)
set -u
T=${1:-3600}
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends autoconf automake binutils ca-certificates clang-19 curl gcc git \
  libboost-dev libc6-dev libclang-rt-19-dev libfuzzer-19-dev libsodium-dev libsqlite3-dev libtool llvm-19-dev make pkgconf python3 rustup \
  || { echo "apt failed (clang-19 missing?)"; exit 1; }
curl -sSfL https://go.dev/dl/go1.26.10.linux-amd64.tar.gz | tar -C /usr/local -xz
export PATH=/usr/local/go/bin:$PATH
rustup set profile minimal && rustup default nightly
cd /kaggle/working
[ -d bitcoinfuzz ] || git clone -q --depth 1 --recurse-submodules --shallow-submodules https://github.com/bitcoinfuzz/bitcoinfuzz
[ -d corpora ] || git clone -q https://github.com/ARYAMANN7279/corpora
cd bitcoinfuzz
export CC=/usr/bin/clang-19 CXX=/usr/bin/clang++-19 LDFLAGS=-lsodium
export CXXFLAGS="-DBITCOIN_CORE -DRUST_BITCOIN -DBTCD -DGOCOIN -DLIBWALLY_CORE"
PARALLEL_JOBS=2 ./scripts/auto_build.py || { echo build failed; exit 1; }
cd /kaggle/working
for pair in bech32_convert_bits:BITCOIN_CORE,BTCD bech32_roundtrip:BITCOIN_CORE,RUST_BITCOIN,BTCD,LIBWALLY_CORE \
  merkle_root_compute:BITCOIN_CORE,RUST_BITCOIN,BTCD,GOCOIN partial_merkle_tree:BITCOIN_CORE,RUST_BITCOIN \
  sighash_compute:BITCOIN_CORE,RUST_BITCOIN,BTCD,GOCOIN; do
  t=${pair%%:*}; m=${pair#*:}; d=out/$t
  mkdir -p $d/corpus $d/crashes $d/min
  git -C corpora archive origin/corpus/$t $t 2>/dev/null | tar -x --strip-components=1 -C $d/corpus
  cp -r $d/corpus $d/seeds
  ( cd bitcoinfuzz && FUZZ=$t MODULES=$m ASAN_OPTIONS=detect_leaks=0:detect_container_overflow=0 \
    ./bitcoinfuzz -fork=2 -ignore_crashes=1 -ignore_timeouts=1 -ignore_ooms=1 -rss_limit_mb=2000 -detect_leaks=0 \
    -max_len=32768 -timeout=60 -max_total_time=$T -artifact_prefix=/kaggle/working/$d/crashes/ /kaggle/working/$d/corpus > /kaggle/working/$d/fuzz.log 2>&1
    FUZZ=$t MODULES=$m ./bitcoinfuzz -merge=1 -max_len=32768 -detect_leaks=0 /kaggle/working/$d/min /kaggle/working/$d/seeds /kaggle/working/$d/corpus > /kaggle/working/$d/merge.log 2>&1 )
  echo "$t done: $(ls $d/min | wc -l) inputs, $(ls $d/crashes | wc -l) crashes"
done
