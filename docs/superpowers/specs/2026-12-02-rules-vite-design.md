# Design: rules_vite — Bazel Rules for Vite

## Overview

Bazel ruleset that wraps Vite's production build (`vite build`) as a hermetic, cacheable Bazel action. Modeled after `aspect-build/rules_esbuild` with adaptations for Vite's Node.js-based architecture.

**Scope:** Build only. No dev server or preview server support.

## Architecture

```
rules_vite/
├── vite/
│   ├── defs.bzl              # Public API: vite_build macro
│   ├── extensions.bzl        # Bzlmod module extension
│   ├── repositories.bzl      # Toolchain registration helpers
│   ├── toolchain.bzl         # Toolchain rule: ViteInfo provider
│   ├── BUILD.bazel           # toolchain_type, bzl_library exports
│   └── private/
│       ├── vite.bzl          # Core vite_build rule implementation
│       ├── helpers.bzl       # Utility functions
│       ├── toolchains_repo.bzl  # Toolchain registration targets
│       ├── versions.bzl      # Vite versions + integrity hashes
│       ├── launcher.js       # JS launcher wrapping vite build API
│       ├── pnpm-lock.yaml    # Vendored lockfile (Vite + transitive deps)
│       ├── pnpm-workspace.yaml  # allowBuilds for lifecycle hooks
│       └── BUILD.bazel       # Toolchain BUILD file (npm_link_all_packages)
├── MODULE.bazel
├── .npmrc
├── BUILD.bazel               # Root BUILD file (required by npm_translate_lock)
├── README.md
├── LICENSE
└── examples/
    └── vite-project/
        ├── BUILD.bazel
        ├── src/
        ├── index.html
        └── vite.config.ts
```

### Key design decisions

- **Vite is a Node.js tool** (not a native binary like esbuild), so the launcher is a `js_binary` from `aspect_rules_js`, not a native executable
- **Dependencies flow through `JsInfo`** from `aspect_rules_js`, giving proper transitive dependency tracking
- **Toolchain provides Vite via hermetic npm download** — no user-managed `node_modules` required for the tool itself
- **Vendored pnpm lockfile translated with `npm_translate_lock`** — Vite is a JS package with its own transitive dependency tree (rollup, esbuild, postcss, ...), so a single-package `npm_import` is not enough; the lockfile pins all ~64 packages hermetically
- **Toolchain lives in the main repository** (`vite/private`) — the translated npm repo's package links (`npm_link_all_packages`) are only usable inside the main repo, so the toolchain targets live there and the registration repo only holds `toolchain()` rules
- **Undeclared `node_modules` scratch dir** — the launcher creates a `node_modules` next to the user's config file (populated with symlinks into the launcher runfiles) so config files can `import { defineConfig } from 'vite'`; it is an internal resolution aid, not a declared output (only `dist` is). Packages are linked directly from the rules_js store directory (`.aspect_rules_js/<pkg>@<version>/node_modules/<pkg>`), which is layout-independent: some rules_js store layouts link packages via a shared `s/` directory, which the launcher repairs by symlinking `s` to the store dir. Linking happens BEFORE `require('vite')` because vite's own modules resolve their deps at require time
- **Bzlmod-only** — no legacy WORKSPACE support

## Core Rule: vite_build

### Attributes

| Attribute | Type | Required | Description |
|---|---|---|---|
| `name` | string | yes | Rule name, also used for output directory name |
| `srcs` | label_list | no | Source files (TS/JS/HTML/CSS) to build |
| `deps` | label_list | no | Transitive JS deps (must provide `JsInfo`) |
| `config` | label | yes | Path to `vite.config.ts` (or `.js`/`.mjs`) |
| `args` | string_list | no | Extra CLI args passed to vite build |
| `data` | label_list | no | Runtime data files |
| `out_dir` | string | no | Output directory name (default: `"dist"`) |
| `mode` | string | no | Vite mode flag (`--mode`): sets `import.meta.env.MODE` and loads `vite.config.{mode}.ts`. Default: undefined (uses `production` in build mode) |
| `vite_log_level` | string | no | Log level (default: `"warn"`) |

### Implementation flow

1. Collect all input sources from `srcs` + `deps` (via `JsInfo`)
2. Copy all files to bin dir (so Vite can resolve them in the sandbox)
3. Write an args JSON file with build options (config path, root — the project dir in the bin dir, `.` when the config lives at the project root, outDir, logLevel, mode)
4. Run the JS launcher via `js_binary_lib.run_binary_action` with the launcher as executable
5. Declare a `TreeArtifact` (directory) as output
6. Return `DefaultInfo` + `JsInfo` with the output directory

### Launcher behavior

The `launcher.js`:

1. Reads the args JSON file (passed via `--vite_args=...`)
2. Creates a `node_modules` scratch dir next to the config file, populated with symlinks to the toolchain packages (so the config can resolve `import 'vite'`) — done before requiring vite
3. Reads the user's `vite.config.ts` and loads it via dynamic `import()`
3. Merges config with rule-provided args (rule args override config)
4. Calls `vite.build()` with the merged options
5. Writes the build result into the declared `dist` directory

## Toolchain System

### vite_toolchain rule (toolchain.bzl)

- `launcher`: A `js_binary` target that wraps Vite's build API (the `launcher.js` file)
- `target_tool`: Label pointing to the Vite npm package (for dependency resolution)

### ViteInfo provider

```python
ViteInfo = provider(
    fields = {
        "launcher": "js_binary that runs vite build",
        "vite_pkg": "The Vite npm package for dependency resolution",
        "tool_files": "Files needed in runfiles",
    },
)
```

### Repository setup (repositories.bzl)

1. `MODULE.bazel` translates the vendored `vite/private/pnpm-lock.yaml` via `npm_translate_lock` (repo `@vite_npm`), which fetches Vite and all transitive deps hermetically
2. `vite/private/BUILD.bazel` calls `npm_link_all_packages()` (loaded from `@vite_npm//:defs.bzl`) to link packages into `vite/private/node_modules`
3. A `js_binary` target (`:launcher`) depends on the Vite package + launcher.js
4. A `vite_toolchain` target points to that launcher
5. `toolchains_repo.bzl` generates a repo holding `toolchain()` rules pointing at `@rules_vite//vite/private:vite_toolchain`
6. `pnpm-workspace.yaml` declares `allowBuilds` (esbuild) so rules_js can generate lifecycle hooks

**Key difference from esbuild:** Since Vite is a Node.js tool, there's no native binary download per platform. The toolchain is a `js_binary` that works on any platform with Node.js installed.

## Module.bazel & Integration

### Module.bazel

```python
module(
    name = "rules_vite",
    version = "0.1.0",
    compatibility_level = 1,
)

bazel_dep(name = "aspect_rules_js", version = "3.4.0")
bazel_dep(name = "bazel_lib", version = "3.7.0")
bazel_dep(name = "bazel_skylib", version = "1.8.2")
bazel_dep(name = "platforms", version = "1.0.0")

npm = use_extension("@aspect_rules_js//npm:extensions.bzl", "npm")
npm.npm_translate_lock(
    name = "vite_npm",
    npmrc = "//:.npmrc",
    pnpm_lock = "//vite/private:pnpm-lock.yaml",
)
use_repo(npm, "vite_npm")

vite = use_extension("@rules_vite//vite:extensions.bzl", "vite")
vite.toolchain(
    name = "vite",
    vite_version = "6.3.5",
)
use_repo(vite, "vite_toolchains")

register_toolchains("@vite_toolchains//:all")
```

### User integration

```python
# In user's MODULE.bazel
bazel_dep(name = "rules_vite", version = "0.1.0")
```

### Usage in BUILD.bazel

```python
load("@rules_vite//vite:defs.bzl", "vite_build")

vite_build(
    name = "app",
    srcs = glob(["src/**"]),
    config = "vite.config.ts",
    deps = [
        "@npm//react",
        "@npm//react-dom",
    ],
)
```

The rule returns a directory artifact. Users access it via `DefaultInfo.files` or chain it into other rules (e.g., `pkg_tar`, `http_file`).

## Error Handling

- Missing config file: fail at analysis time with clear message
- Vite build failure: launcher exits non-zero, Bazel surfaces the error
- Invalid `mode` value: fail at analysis time
- Both `srcs` and `deps` empty: allow (Vite can build with just config + HTML entry)

## Testing Strategy

- Unit tests for `helpers.bzl` functions (via `bazel_skylib` test rules)
- E2E example project in `examples/vite-project/` that exercises the full build
- CI pipeline runs `bazel build //examples/...` on Linux + macOS

## Dependencies

- `aspect_rules_js` — for `js_binary`, `JsInfo`, `npm_translate_lock`
- `bazel_lib` — for `copy_to_bin` sandbox support
- `bazel_skylib` — for utility libraries
- `platforms` — for platform constraints in toolchain registration

No new external libraries are introduced beyond what `rules_esbuild` already uses.
