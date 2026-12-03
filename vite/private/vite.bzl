"""vite build rule"""

load("@rules_js//js:libs.bzl", "js_binary_lib", "js_lib_constants", "js_lib_helpers")
load("@rules_js//js:providers.bzl", "JsInfo", "js_info")
load("@bazel_lib//lib:copy_to_bin.bzl", "COPY_FILE_TO_BIN_TOOLCHAINS", "copy_files_to_bin_actions")
load("//vite/private:helpers.bzl", "write_args_file")

_ATTRS = {
    "args": attr.string_list(
        default = [],
        doc = """Extra CLI arguments to pass to vite build.

These are passed as additional command-line flags, e.g. `--base=/my/app/`
""",
    ),
    "config": attr.label(
        mandatory = True,
        allow_single_file = True,
        doc = """Vite configuration file (e.g. vite.config.ts).

The config file is loaded by the launcher and merged with rule-provided options.
Options set in the rule override those in the config file.
""",
    ),
    "data": attr.label_list(
        doc = """Runtime dependencies to include in binaries/tests that depend on this target.

Follows the same semantics as `js_library` `data` attribute.""",
        allow_files = True,
    ),
    "deps": attr.label_list(
        default = [],
        doc = """A list of direct dependencies that are required to build the bundle.

Application dependencies (e.g. `@npm//react`). Vite itself is passed via
`vite_pkg`, not here.
""",
        providers = [JsInfo],
    ),
    "launcher": attr.label(
        doc = "Per-target js_binary that wraps the launcher with Vite.",
        executable = True,
        cfg = "exec",
        mandatory = True,
    ),
    "mode": attr.string(
        doc = """Vite mode flag (`--mode`): sets `import.meta.env.MODE` and loads `vite.config.{mode}.ts`.

Default: undefined (uses `production` in build mode). See https://vitejs.dev/config/shared-options#mode
""",
    ),
    "out_dir": attr.string(
        default = "dist",
        doc = """Name of the output directory.

Vite writes all build outputs (JS, CSS, assets, index.html) into this directory.
Default: "dist"
""",
    ),
    "srcs": attr.label_list(
        allow_files = True,
        default = [],
        doc = """Source files to be made available to vite.

Includes TypeScript, JavaScript, HTML, CSS, and any other files Vite needs to process.
""",
    ),
    "vite_log_level": attr.string(
        default = "warn",
        doc = """Set the logging level of vite.

We set a default of "warn" since the vite default of "info" includes
verbose output which may be spammy under Bazel.

See https://vitejs.dev/config/shared-options#loglevel for more details.
""",
        values = ["silent", "error", "warn", "info"],
    ),
    "vite_pkg": attr.label(
        doc = "The Vite npm package (from deps). Provides JsInfo with Vite's files.",
        mandatory = True,
        providers = [JsInfo],
    ),
    "js_log_level": attr.string(
        default = "error",
        doc = """Set the logging level for js_binary launcher.

Log levels: {}""".format(", ".join(js_lib_constants.LOG_LEVELS.keys())),
        values = js_lib_constants.LOG_LEVELS.keys(),
    ),
}

def _bin_relative_path(ctx, file):
    prefix = ctx.bin_dir.path + "/"
    if file.path.startswith(prefix):
        return file.path[len(prefix):]

    # Since file.path is relative to execroot, go up with ".." starting from
    # ctx.bin_dir until we reach execroot, then join that with the file path.
    up = "/".join([".." for _ in ctx.bin_dir.path.split("/")])
    return up + "/" + file.path

def _find_vite_dir(ctx):
    """Find Vite's package directory and store directory (execroot-relative).

    Returns (vite_dir, store_dir).
    """
    vite_files = ctx.attr.vite_pkg.files.to_list()
    nmSegment = "/node_modules/vite/"
    vite_dir = None
    for f in vite_files:
        idx = f.path.find(nmSegment)
        if idx >= 0:
            vite_dir = f.path[:idx + len("/node_modules/vite")]
            break
    if not vite_dir:
        # Fallback: derive from .aspect_rules_js store dir
        for f in vite_files:
            path = f.path
            marker = "/.aspect_rules_js/vite@"
            idx = path.find(marker)
            if idx >= 0:
                storeDir = path[:idx + len(marker)]
                rest = path[idx + len(marker):]
                slash = rest.find("/")
                if slash >= 0:
                    vite_dir = storeDir + rest[:slash] + "/node_modules/vite"
                break
    if not vite_dir:
        fail("Could not find Vite's package directory. File paths: %s" % [f.path for f in vite_files[:10]])

    # Store directory derived from vite_pkg label's package
    pkg = ctx.attr.vite_pkg.label.package
    store_dir = (pkg + "/node_modules/.aspect_rules_js") if pkg else "node_modules/.aspect_rules_js"
    return vite_dir, store_dir

def _user_packages_from_sources(sources):
    """User npm packages derived from gathered sources: {name, dir} pairs."""
    packages = {}
    nmSegment = "/node_modules/"
    for file in sources.to_list():
        path = file.path
        idx = path.rfind(nmSegment)
        if idx < 0:
            continue
        pkgDir = path[:idx + len(nmSegment)]
        rest = path[idx + len(nmSegment):]
        segments = rest.split("/")
        if segments[0].startswith("@"):
            if len(segments) < 2:
                continue
            name = "/".join(segments[:2])
        else:
            name = segments[0]
        packages[name] = pkgDir
    return [{"name": name, "dir": pkgDir} for name, pkgDir in sorted(packages.items())]

def _vite_build_impl(ctx):
    # Copy source files to bin dir so Vite can resolve them in the sandbox
    srcs_bin = copy_files_to_bin_actions(ctx, ctx.files.srcs)
    config_bin = copy_files_to_bin_actions(ctx, [ctx.file.config])

    # Collect all input sources (user deps + Vite + transitive deps)
    input_sources = depset(
        srcs_bin + config_bin,
        transitive = [
            js_lib_helpers.gather_files_from_js_infos(
                targets = ctx.attr.deps,
                include_sources = True,
                include_types = False,
                include_transitive_sources = True,
                include_transitive_types = False,
                include_npm_sources = True,
            ),
            js_lib_helpers.gather_files_from_js_infos(
                targets = [ctx.attr.vite_pkg],
                include_sources = True,
                include_types = False,
                include_transitive_sources = True,
                include_transitive_types = False,
                include_npm_sources = True,
            ),
        ],
    )

    # Find Vite's package directory and store directory
    vite_dir, store_dir = _find_vite_dir(ctx)

    # Build args for the launcher
    config_rel = _bin_relative_path(ctx, config_bin[0])
    config_dir = config_rel.rsplit("/", 1)[0] if "/" in config_rel else "."
    args = {
        "config": config_rel,
        "root": config_dir,
        "logLevel": ctx.attr.vite_log_level,
        "outDir": ctx.attr.out_dir,
        "viteDir": vite_dir,
        "storeDir": store_dir,
    }

    if ctx.attr.mode:
        args["mode"] = ctx.attr.mode

    # User npm packages derived from deps
    args["userPackages"] = _user_packages_from_sources(input_sources)

    # Write args file
    args_file = write_args_file(ctx, args)
    input_sources = depset([args_file], transitive = [input_sources])

    # Declare output directory
    out_dir = ctx.actions.declare_directory(ctx.attr.out_dir)

    # Prepare environment
    env = {}
    for log_level_env in js_lib_helpers.envs_for_log_level(ctx.attr.js_log_level):
        env[log_level_env] = "1"

    # Get launcher info
    launcher_files_to_run = ctx.attr.launcher.files_to_run

    # Build arguments for the launcher
    launcher_args = ctx.actions.args()
    launcher_args.add("--vite_args=%s" % _bin_relative_path(ctx, args_file))

    # Add user-provided CLI args
    for arg in ctx.attr.args:
        launcher_args.add(arg)

    # Run the vite build
    action_kwargs = dict(
        inputs = input_sources,
        outputs = [out_dir],
        arguments = [launcher_args],
        progress_message = "Vite building %s" % ctx.attr.name,
        mnemonic = "vite",
        env = env,
        use_default_shell_env = True,
        executable = launcher_files_to_run,
    )

    js_binary_lib.run_binary_action(ctx, **action_kwargs)

    # Return providers
    output_sources = depset([out_dir])

    npm_sources = js_lib_helpers.gather_npm_sources(
        srcs = ctx.attr.srcs,
        deps = ctx.attr.deps,
    )

    npm_package_store_infos = js_lib_helpers.gather_npm_package_store_infos(
        targets = ctx.attr.data,
    )

    runfiles = js_lib_helpers.gather_runfiles(
        ctx = ctx,
        sources = output_sources,
        data = ctx.attr.data,
        deps = ctx.attr.srcs + ctx.attr.deps,
    )

    return [
        DefaultInfo(
            files = output_sources,
            runfiles = runfiles,
        ),
        js_info(
            target = ctx.label,
            sources = output_sources,
            types = depset(),
            transitive_sources = output_sources,
            transitive_types = depset(),
            npm_sources = npm_sources,
            npm_package_store_infos = npm_package_store_infos,
        ),
    ]

lib = struct(
    attrs = _ATTRS,
    implementation = _vite_build_impl,
    toolchains = COPY_FILE_TO_BIN_TOOLCHAINS,
)

vite_build = rule(
    implementation = _vite_build_impl,
    attrs = _ATTRS,
    toolchains = lib.toolchains,
    doc = """Runs the vite bundler under Bazel

For further information about vite, see https://vitejs.dev/
""",
)
