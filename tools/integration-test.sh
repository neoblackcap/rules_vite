#!/usr/bin/env bash
# Integration test: build the example project as an independent Bazel project.
#
# Usage: tools/integration-test.sh [consumer_project_dir]
#
# This simulates what an external project experiences when depending on
# rules_vite (via BCR bazel_dep in real life, local_path_override here).

set -euo pipefail

EXAMPLE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../examples/vite-project" && pwd)"

echo "== building example project: $EXAMPLE_DIR =="
cd "$EXAMPLE_DIR"
bazel build //:app

echo
echo "== build output =="
ls bazel-bin/dist bazel-bin/dist/assets
