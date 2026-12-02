# rules_vite

Bazel rules for [Vite](https://vitejs.dev/) — a fast frontend build tool.

## Installation

Add to your `MODULE.bazel`:

```python
bazel_dep(name = "rules_vite", version = "0.1.0")
```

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

The rule produces a directory artifact containing the build output.
