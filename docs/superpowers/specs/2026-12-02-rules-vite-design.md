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
│   ├── repositories.bzl      # Repository rules: fetch Vite npm package
│   ├── toolchain.bzl         # Toolchain rule: ViteInfo provider
│   ├── BUILD.bazel           # toolchain_type, bzl_library exports
│   └── private/
│       ├── vite.bzl          # Core vite_build rule implementation
│       ├── helpers.bzl       # Utility functions
│       ├── toolchains_repo.bzl  # Cross-platform toolchain registration
│       ├── versions.bzl      # Vite versions + integrity hashes
│       ├── launcher.js       # JS launcher wrapping vite build API
│       └── BUILD.bazel       # Private BUILD file
├── MODULE.bazel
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
3. Write an args JSON file with build options
4. Run the JS launcher via `ctx.actions.run` with `js_binary` as executable
5. Declare a `TreeArtifact` (directory) as output
6. Return `DefaultInfo` + `JsInfo` with the output directory

### Launcher behavior

The `launcher.js`:

1. Reads the args JSON file (passed via `--vite_args=...`)
2. Reads the user's `vite.config.ts` and loads it via dynamic `import()`
3. Merges config with rule-provided args (rule args override config)
4. Calls `vite.build()` with the merged options
5. Writes the build result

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

1. `vite_repositories()` macro downloads the Vite npm package via `npm_import` from `aspect_rules_js`
2. Creates a `js_binary` target (`:launcher`) that depends on the Vite package + launcher.js
3. Creates an `vite_toolchain` target pointing to that launcher
4. `toolchains_repo.bzl` generates cross-platform `toolchain()` rules for registration

**Key difference from esbuild:** Since Vite is a Node.js tool, there's no native binary download per platform. The toolchain is a `js_binary` that works on any platform with Node.js installed.

## Module.bazel & Integration

### Module.bazel

```python
module(
    name = "aspect_rules_vite",
    version = "0.0.0",
    compatibility_level = 1,
)

bazel_dep(name = "aspect_rules_js", version = "3.4.0")
bazel_dep(name = "bazel_skylib", version = "1.8.2")
bazel_dep(name = "platforms", version = "1.0.0")

vite = use_extension("@aspect_rules_vite//vite:extensions.bzl", "vite")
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
bazel_dep(name = "aspect_rules_vite", version = "0.1.0")
```

### Usage in BUILD.bazel

```python
load("@aspect_rules_vite//vite:defs.bzl", "vite_build")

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

- `aspect_rules_js` — for `js_binary`, `JsInfo`, `npm_import`
- `bazel_skylib` — for utility libraries
- `platforms` — for platform constraints in toolchain registration

No new external libraries are introduced beyond what `rules_esbuild` already uses.
