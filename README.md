# rules_vite

Bazel rules for [Vite](https://vitejs.dev/) — a fast frontend build tool.

Wraps `vite build` as a hermetic, cacheable Bazel action. Modeled after
[aspect-build/rules_esbuild](https://github.com/aspect-build/rules_esbuild),
adapted for Vite's Node.js-based architecture: the toolchain is a `js_binary`
launcher that calls Vite's programmatic build API, and Vite (plus its
transitive dependencies: rollup, esbuild, postcss, ...) is provided by the
user's `node_modules` via `aspect_rules_js`.

**Scope:** Build only. No dev server or preview server support.

## Installation

Add to your `MODULE.bazel`:

```python
bazel_dep(name = "rules_vite", version = "0.1.0")
bazel_dep(name = "rules_js", version = "4.0.0-alpha.1")
bazel_dep(name = "bazel_lib", version = "3.7.0")
bazel_dep(name = "bazel_skylib", version = "1.8.2")

npm = use_extension("@rules_js//npm:extensions.bzl", "npm")
npm.npm_translate_lock(
    name = "npm",
    npmrc = "//:.npmrc",
    pnpm_lock = "//:pnpm-lock.yaml",
)
use_repo(npm, "npm")
```

Vite must be available in your `node_modules`. You can use the pre-vendored
lockfile from the example project (see below) or set up your own.

### Using the pre-vendored Vite lockfile

The example project in `examples/vite-project/` ships a pnpm lockfile for
Vite + all transitive deps. Reuse it in your `MODULE.bazel`:

```python
npm.npm_translate_lock(
    name = "npm",
    npmrc = "@rules_vite//:.npmrc",
    pnpm_lock = "@rules_vite//examples/vite-project:pnpm-lock.yaml",
)
```

## Usage

```python
load("@npm//:defs.bzl", "npm_link_all_packages")
load("@rules_vite//vite:defs.bzl", "vite_build")

npm_link_all_packages()

vite_build(
    name = "app",
    srcs = glob(["src/**"]),
    config = "vite.config.ts",
    node_modules = ":node_modules",
)
```

Vite and all its dependencies are provided via a single `node_modules` label
(e.g. `:node_modules` from `npm_link_all_packages()`). No need to list
individual packages in `deps` — `package.json` is the single source of truth.

### Attributes

| Attribute | Type | Required | Description |
|---|---|---|---|
| `name` | string | yes | Rule name |
| `srcs` | label_list | no | Source files (TS/JS/HTML/CSS) to build |
| `config` | label | yes | Path to `vite.config.ts` (or `.js`/`.mjs`) |
| `node_modules` | label | yes | Linked node_modules target (e.g. `:node_modules`) |
| `args` | string_list | no | Extra CLI arguments passed to vite build |
| `data` | label_list | no | Runtime data files |
| `out_dir` | string | no | Output directory name (default: `"dist"`) |
| `mode` | string | no | Vite mode flag (`--mode`) |
| `vite_log_level` | string | no | Log level (default: `"warn"`) |
| `js_log_level` | string | no | Launcher log level (default: `"error"`) |

The rule produces a directory artifact containing the build output. Access
it via `DefaultInfo.files` or chain it into other rules (e.g. `pkg_tar`).

## Example

See [`examples/vite-project/`](examples/vite-project/) for a complete example.
It is an independent Bazel project with its own `MODULE.bazel`:

```bash
cd examples/vite-project
bazel build //:app
```

## License

Apache 2.0
