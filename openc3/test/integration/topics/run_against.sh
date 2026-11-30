#!/usr/bin/env bash
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.

# Run the topic routing benchmarks in this checkout against the openc3 code at
# a git ref and then against this checkout, e.g. to compare with main:
#
#   ./run_against.sh main          # Ruby and Python, 3 runs each
#   ./run_against.sh main ruby 5
#   ./run_against.sh main python
#
# The ref is checked out into a temporary git worktree. The Ruby C extensions
# aren't in git so the ones built in this checkout (bundle exec rake build)
# are copied into the worktree. Results are appended to bench_results.jsonl,
# compare them with compare_bench.py. Start the Valkey servers first (README).

set -euo pipefail

REF=${1:?usage: $0 <git ref> [ruby|python|all] [runs]}
WHICH=${2:-all}
RUNS=${3:-3}

HERE=$(cd "$(dirname "$0")" && pwd)
OPENC3=$(cd "$HERE/../../.." && pwd)
REPO=$(git -C "$OPENC3" rev-parse --show-toplevel)
HEAD_LABEL=$(git -C "$REPO" rev-parse --abbrev-ref HEAD)
# Keep the labels apart when this checkout is on the ref, e.g. comparing
# uncommitted changes against main
if [[ "$HEAD_LABEL" == "$REF" ]]; then
  HEAD_LABEL="$HEAD_LABEL-checkout"
fi

WORKTREE=$(mktemp -d)
cleanup() {
  git -C "$REPO" worktree remove --force "$WORKTREE" > /dev/null 2>&1 || rm -rf "$WORKTREE"
}
trap cleanup EXIT

git -C "$REPO" worktree add --quiet --detach "$WORKTREE" "$REF"
echo "Benchmarking openc3 at $REF ($(git -C "$WORKTREE" rev-parse --short HEAD)) and $HEAD_LABEL"

if [[ "$WHICH" == "all" || "$WHICH" == "ruby" ]]; then
  cp "$OPENC3"/lib/openc3/ext/*.{bundle,so} "$WORKTREE/openc3/lib/openc3/ext/" 2> /dev/null || true
  cd "$OPENC3"
  OPENC3_TEST_LIB="$WORKTREE/openc3/lib" bundle exec ruby test/integration/topics/ruby/benchmark_topic_routing.rb "$REF" "$RUNS"
  bundle exec ruby test/integration/topics/ruby/benchmark_topic_routing.rb "$HEAD_LABEL" "$RUNS"
fi

if [[ "$WHICH" == "all" || "$WHICH" == "python" ]]; then
  cd "$OPENC3/python"
  OPENC3_TEST_PYTHON="$WORKTREE/openc3/python" uv run --no-sync python ../test/integration/topics/python/benchmark_topic_routing.py "$REF" "$RUNS"
  uv run --no-sync python ../test/integration/topics/python/benchmark_topic_routing.py "$HEAD_LABEL" "$RUNS"
fi

echo "Compare with: uv run --project $OPENC3/python python $HERE/compare_bench.py --labels $REF,$HEAD_LABEL"
