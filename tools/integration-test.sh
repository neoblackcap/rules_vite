#!/usr/bin/env bash
# Integration test: scaffold a standalone consumer project that depends
# on rules_vite via local_path_override, then build it with Bazel.
#
# Usage: tools/integration-test.sh [consumer_project_dir]
#
# This simulates what an external project experiences when depending on
# rules_vite (via BCR bazel_dep in real life, local_path_override here).

set -euo pipefail

CONSUMER_DIR="${1:-/tmp/rules_vite_consumer}"
RULES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

rm -rf "$CONSUMER_DIR"
mkdir -p "$CONSUMER_DIR"

# Consumer project files
cat > "$CONSUMER_DIR/MODULE.bazel" <<EOF
module(
    name = "vite-consumer",
    version = "0.0.0",
)

bazel_dep(name = "rules_vite", version = "0.1.0")
local_path_override(module_name = "rules_vite", path = "$RULES_DIR")

vite = use_extension("@rules_vite//vite:extensions.bzl", "vite")
vite.toolchain(
    name = "vite",
    vite_version = "6.3.5",
)
use_repo(vite, "vite_toolchains")

register_toolchains("@vite_toolchains//:all")
EOF

cat > "$CONSUMER_DIR/BUILD.bazel" <<'EOF'
load("@rules_vite//vite:defs.bzl", "vite_build")

vite_build(
    name = "app",
    srcs = [
        "index.html",
        "src/main.ts",
    ],
    config = "vite.config.ts",
)
EOF

cat > "$CONSUMER_DIR/index.html" <<'EOF'
<!DOCTYPE html>
<html lang="en">
  <head>
    <meta charset="UTF-8" />
    <title>Consumer integration test</title>
  </head>
  <body>
    <div id="app"></div>
    <script type="module" src="/src/main.ts"></script>
  </body>
</html>
EOF

mkdir -p "$CONSUMER_DIR/src"
cat > "$CONSUMER_DIR/src/main.ts" <<'EOF'
const app = document.querySelector("#app");
if (app) {
  app.textContent = "hello from consumer";
}
EOF

cat > "$CONSUMER_DIR/vite.config.ts" <<'EOF'
import { defineConfig } from "vite";

export default defineConfig({
  build: {
    target: "es2020",
  },
});
EOF

echo "== consumer project: $CONSUMER_DIR =="
cd "$CONSUMER_DIR"
bazel build //:app

echo
echo "== build output =="
ls bazel-bin/dist bazel-bin/dist/assets
