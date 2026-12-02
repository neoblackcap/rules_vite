# rules_vite

Bazel rules for [Vite](https://vitejs.dev/) — a fast frontend build tool.

Wraps `vite build` as a hermetic, cacheable Bazel action. Modeled after
[aspect-build/rules_esbuild](https://github.com/aspect-build/rules_esbuild),
adapted for Vite's Node.js-based architecture: the toolchain is a `js_binary`
launcher that calls Vite's programmatic build API, and Vite (plus its
transitive dependencies: rollup, esbuild, postcss, ...) is fetched
hermetically from a vendored pnpm lockfile via `aspect_rules_js`.

**Scope:** Build only. No dev server or preview server support.

## Installation

Add to your `MODULE.bazel`:

```python
bazel_dep(name = "rules_vite", version = "0.1.0")

vite = use_extension("@rules_vite//vite:extensions.bzl", "vite")
vite.toolchain(
    name = "vite",
    vite_version = "6.3.5",
)
use_repo(vite, "vite_toolchains")

register_toolchains("@vite_toolchains//:all")
```

The Vite toolchain is provided hermetically via a vendored pnpm lockfile
(Vite + all transitive dependencies) — no user setup beyond the above is
required.

## Usage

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

### Attributes

| Attribute | Type | Required | Description |
|---|---|---|---|
| `name` | string | yes | Rule name |
| `srcs` | label_list | no | Source files (TS/JS/HTML/CSS) to build |
| `deps` | label_list | no | Transitive JS deps (must provide `JsInfo`) |
| `config` | label | yes | Path to `vite.config.ts` (or `.js`/`.mjs`) |
| `args` | string_list | no | Extra CLI arguments passed to vite build |
| `data` | label_list | no | Runtime data files |
| `out_dir` | string | no | Output directory name (default: `"dist"`) |
| `mode` | string | no | Vite mode flag (`--mode`) |
| `vite_log_level` | string | no | Log level (default: `"warn"`) |
| `js_log_level` | string | no | Launcher log level (default: `"error"`) |

The rule produces a directory artifact containing the build output. Access
it via `DefaultInfo.files` or chain it into other rules (e.g. `pkg_tar`).

## Example

See [`examples/vite-project/`](examples/vite-project/) for a complete example:

```bash
bazel build //examples/vite-project:app
```

## License

Apache 2.0
