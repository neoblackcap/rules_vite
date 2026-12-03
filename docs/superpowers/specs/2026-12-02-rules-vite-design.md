# Design: rules_vite — Bazel Rules for Vite

## Overview

Bazel ruleset that wraps Vite's production build (`vite build`) as a hermetic, cacheable Bazel action. Modeled after `aspect-build/rules_esbuild` with adaptations for Vite's Node.js-based architecture.

**Scope:** Build only. No dev server or preview server support.

## Architecture

```
rules_vite/
├── vite/
│   ├── defs.bzl              # Public API: vite_build macro
│   ├── BUILD.bazel           # bzl_library exports
│   └── private/
│       ├── vite.bzl          # Core vite_build rule implementation
│       ├── helpers.bzl       # Utility functions
│       ├── launcher.js       # JS launcher wrapping vite build API
│       └── BUILD.bazel        # Exports launcher.js
├── examples/
│   └── vite-project/
│       ├── MODULE.bazel       # Independent Bazel project (local_path_override to rules_vite)
│       ├── BUILD.bazel        # npm_link_all_packages + vite_build
│       ├── src/
│       ├── index.html
│       ├── vite.config.ts
│       ├── pnpm-lock.yaml     # Vite + transitive deps lockfile
│       └── pnpm-workspace.yaml
├── MODULE.bazel
├── .npmrc
├── BUILD.bazel               # Root BUILD file
├── README.md
├── LICENSE
└── tools/
    └── integration-test.sh
```

### Key design decisions

- **Vite is a Node.js tool** (not a native binary like esbuild), so the launcher runs via `node` directly, not a native executable
- **Dependencies flow through `JsInfo`** from `aspect_rules_js`, giving proper transitive dependency tracking
- **No self-contained toolchain** — Vite is provided by the user's `node_modules` via `deps` (JsInfo), not by a hermetic toolchain. The `vite_build` macro extracts Vite from deps and passes its path to the launcher
- **No vendored lockfile in toolchain** — the pnpm lockfile lives in `examples/vite-project/`, not in `vite/private/`. External users set up their own npm; the example project demonstrates the setup
- **Direct `node` execution** — the rule runs `node launcher.js` via `ctx.actions.run`, passing Vite's files as action inputs. This avoids js_binary's cross-package entry_point restriction
- **Undeclared `node_modules` scratch dir** — the launcher creates a `node_modules` next to the user's config file (populated with symlinks into the store directory) so config files can `import { defineConfig } from 'vite'`; it is an internal resolution aid, not a declared output (only `dist` is)
- **Bzlmod-only** — no legacy WORKSPACE support

## Core Rule: vite_build

### Macro (defs.bzl)

`vite_build` is a macro that:
1. Finds Vite from `deps` (by label name ending in `"vite"`)
2. Passes Vite as `vite_pkg` to the internal `_vite_build` rule
3. Passes the shared `launcher.js` and `node` executable to the rule

### Rule attributes (vite.bzl)

| Attribute | Type | Required | Description |
|---|---|---|---|
| `name` | string | yes | Rule name, also used for output directory name |
| `srcs` | label_list | no | Source files (TS/JS/HTML/CSS) to build |
| `deps` | label_list | no | Application deps (JsInfo). Vite is passed via `vite_pkg` |
| `config` | label | yes | Path to `vite.config.ts` (or `.js`/`.mjs`) |
| `vite_pkg` | label | yes | The Vite npm package (from deps) |
| `launcher` | label | yes | The launcher.js file |
| `node` | label | yes | The node executable |
| `args` | string_list | no | Extra CLI args passed to vite build |
| `data` | label_list | no | Runtime data files |
| `out_dir` | string | no | Output directory name (default: `"dist"`) |
| `mode` | string | no | Vite mode flag (`--mode`) |
| `vite_log_level` | string | no | Log level (default: `"warn"`) |
| `js_log_level` | string | no | Launcher log level (default: `"error"`) |

### Implementation flow

1. Macro finds Vite from deps, passes it as `vite_pkg`
2. Rule collects all input sources from `srcs` + `deps` + `vite_pkg` (via `JsInfo`)
3. Copies all files to bin dir (so Vite can resolve them in the sandbox)
4. Finds Vite's package directory from `vite_pkg` files
5. Writes an args JSON file with build options (config path, root, outDir, logLevel, mode, viteDir, userPackages)
6. Runs `node launcher.js` via `ctx.actions.run` with all files as inputs
7. Declares a `TreeArtifact` (directory) as output
8. Returns `DefaultInfo` + `JsInfo` with the output directory

### Launcher behavior

The `launcher.js`:

1. Reads the args JSON file (passed via `--vite_args=...`)
2. Finds the rules_js store directory by walking up from Vite's package dir
3. Creates a `node_modules` scratch dir next to the config file, populated with symlinks to the store packages (so the config can resolve `import 'vite'`) — done before requiring vite
4. Reads the user's `vite.config.ts` and loads it via dynamic `import()`
5. Merges config with rule-provided args (rule args override config)
6. Calls `vite.build()` with the merged options
7. Writes the build result into the declared `dist` directory

## Module.bazel & Integration

### Module.bazel

```python
module(
    name = "rules_vite",
    version = "0.1.0",
)

bazel_dep(name = "rules_js", version = "4.0.0-alpha.1")
bazel_dep(name = "bazel_lib", version = "3.7.0")
bazel_dep(name = "bazel_skylib", version = "1.8.2")
```

The example project in `examples/vite-project/` is an independent Bazel project
with its own `MODULE.bazel` that uses `local_path_override` to depend on
`rules_vite` and sets up its own npm:

```python
module(
    name = "vite-example",
    version = "0.0.0",
)

bazel_dep(name = "rules_vite", version = "0.1.0")
local_path_override(module_name = "rules_vite", path = "../..")

bazel_dep(name = "rules_js", version = "4.0.0-alpha.1")
bazel_dep(name = "bazel_lib", version = "3.7.0")
bazel_dep(name = "bazel_skylib", version = "1.8.2")

npm = use_extension("@rules_js//npm:extensions.bzl", "npm")
npm.npm_translate_lock(
    name = "npm",
    npmrc = "@rules_vite//:.npmrc",
    pnpm_lock = "//:pnpm-lock.yaml",
)
use_repo(npm, "npm")
```

### User integration

```python
# In user's MODULE.bazel
bazel_dep(name = "rules_vite", version = "0.1.0")

# User sets up their own npm
npm = use_extension("@rules_js//npm:extensions.bzl", "npm")
npm.npm_translate_lock(
    name = "npm",
    npmrc = "//:.npmrc",
    pnpm_lock = "//:pnpm-lock.yaml",
)
use_repo(npm, "npm")
```

### Usage in BUILD.bazel

```python
load("@npm//:defs.bzl", "npm_link_all_packages")
load("@rules_vite//vite:defs.bzl", "vite_build")

npm_link_all_packages()

vite_build(
    name = "app",
    srcs = glob(["src/**"]),
    config = "vite.config.ts",
    deps = [
        ":node_modules/vite",
        ":node_modules/react",
        ":node_modules/react-dom",
    ],
)
```

## Dependencies

- `rules_js` — for `JsInfo`, `npm_translate_lock`, `node` executable
- `bazel_lib` — for `copy_to_bin` sandbox support
- `bazel_skylib` — for utility libraries

No new external libraries are introduced beyond what `rules_esbuild` already uses.
