"""Public API"""

load("@rules_js//js:defs.bzl", "js_binary")
load("//vite/private:vite.bzl", _vite_build = "vite_build")

def _label_name(label_str):
    """Extract the target name from a label string.

    Examples:
        "@npm//vite" -> "vite"
        ":node_modules/vite" -> "vite"
        "//package:vite" -> "vite"
    """
    if "//" in label_str:
        label_str = label_str.split("//", 1)[1]
    if ":" in label_str:
        label_str = label_str.split(":")[-1]
    if "/" in label_str:
        label_str = label_str.rsplit("/", 1)[-1]
    return label_str

def vite_build(
        name,
        srcs = [],
        config = None,
        deps = [],
        args = [],
        data = [],
        out_dir = "dist",
        mode = None,
        vite_log_level = "warn",
        js_log_level = "error",
        **kwargs):
    """Runs the vite bundler under Bazel.

    Vite must be provided as a dependency (e.g. `:node_modules/vite`). The rule
    extracts Vite from deps and creates a per-target js_binary that wraps
    Vite's programmatic build API.

    For further information about vite, see https://vitejs.dev/

    Args:
        name: A unique name for this target.

        srcs: Source files (TS/JS/HTML/CSS) to build.

        config: Path to `vite.config.ts` (or `.js`/`.mjs`).

        deps: Transitive JS deps (must provide `JsInfo`). Vite itself must
            be included here (e.g. `:node_modules/vite`). Other deps should be
            application dependencies (e.g. `:node_modules/react`).

        args: Extra CLI arguments passed to vite build.

        data: Runtime data files.

        out_dir: Output directory name (default: `"dist"`).

        mode: Vite mode flag (`--mode`).

        vite_log_level: Vite log level (default: `"warn"`).

        js_log_level: Launcher log level (default: `"error"`).

        **kwargs: Other common arguments such as `tags` and `visibility`.
    """
    # Find Vite from deps (by target name)
    vite_dep = None
    user_deps = []
    for dep in deps:
        if _label_name(dep) == "vite":
            vite_dep = dep
        else:
            user_deps.append(dep)

    if not vite_dep:
        fail("Vite must be included in deps, e.g. deps = [':node_modules/vite']")

    # Create per-target js_binary that wraps the launcher with Vite from deps.
    # copy_data_to_bin = False allows the entry_point to be in a different package.
    js_binary(
        name = "_{}_launcher".format(name),
        entry_point = "@rules_vite//vite/private:launcher.js",
        data = [vite_dep],
        copy_data_to_bin = False,
    )

    _vite_build(
        name = name,
        launcher = "_{}_launcher".format(name),
        vite_pkg = vite_dep,
        srcs = srcs,
        config = config,
        deps = user_deps,
        args = args,
        data = data,
        out_dir = out_dir,
        mode = mode,
        vite_log_level = vite_log_level,
        js_log_level = js_log_level,
        **kwargs
    )
