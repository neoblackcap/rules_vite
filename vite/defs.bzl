"""Public API"""

load("@rules_js//js:defs.bzl", "js_binary")
load("//vite/private:vite.bzl", _vite_build = "vite_build")

def vite_build(
        name,
        srcs = [],
        config = None,
        node_modules = None,
        args = [],
        data = [],
        out_dir = "dist",
        mode = None,
        vite_log_level = "warn",
        js_log_level = "error",
        **kwargs):
    """Runs the vite bundler under Bazel.

    Vite and all its dependencies are provided via a single `node_modules`
    label (e.g. `:node_modules` from `npm_link_all_packages()`). The rule
    extracts Vite from node_modules and links all packages into the
    project's node_modules at runtime.

    For further information about vite, see https://vitejs.dev/

    Args:
        name: A unique name for this target.

        srcs: Source files (TS/JS/HTML/CSS) to build.

        config: Path to `vite.config.ts` (or `.js`/`.mjs`).

        node_modules: Label pointing to the linked node_modules target
            (e.g. `:node_modules` from `npm_link_all_packages()`). Vite
            and all its dependencies are resolved from here.

        args: Extra CLI arguments passed to vite build.

        data: Runtime data files.

        out_dir: Output directory name (default: `"dist"`).

        mode: Vite mode flag (`--mode`).

        vite_log_level: Vite log level (default: `"warn"`).

        js_log_level: Launcher log level (default: `"error"`).

        **kwargs: Other common arguments such as `tags` and `visibility`.
    """
    if not node_modules:
        fail("node_modules is required, e.g. node_modules = ':node_modules'")

    # Create per-target js_binary that wraps the launcher with node_modules.
    # copy_data_to_bin = False allows the entry_point to be in a different
    # package and avoids copying the entire node_modules to bin.
    js_binary(
        name = "_{}_launcher".format(name),
        entry_point = "@rules_vite//vite/private:launcher.js",
        data = [node_modules],
        copy_data_to_bin = False,
    )

    _vite_build(
        name = name,
        launcher = "_{}_launcher".format(name),
        node_modules = node_modules,
        srcs = srcs,
        config = config,
        args = args,
        data = data,
        out_dir = out_dir,
        mode = mode,
        vite_log_level = vite_log_level,
        js_log_level = js_log_level,
        **kwargs
    )
