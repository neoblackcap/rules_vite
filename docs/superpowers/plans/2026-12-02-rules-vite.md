# rules_vite Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a Bazel ruleset (`rules_vite`) that wraps Vite's production build as a hermetic, cacheable Bazel action, modeled after `aspect-build/rules_esbuild`.

**Architecture:** Vite is a Node.js tool (not a native binary), so the toolchain provides a `js_binary` launcher that calls Vite's programmatic build API. Dependencies flow through `JsInfo` from `rules_js`. The core `vite_build` rule collects sources, copies them to the bin dir, writes an args JSON file, runs the launcher, and declares a directory artifact as output.

**Tech Stack:** Bazel (Bzlmod), Starlark, Node.js, Vite, rules_js (aspect_rules_js)

**Spec:** `docs/superpowers/specs/2026-12-02-rules-vite-design.md`

## Global Constraints

- Module name: `rules_vite`
- Dependency: `rules_js` version `3.4.0` (published as `aspect_rules_js` on BCR)
- `bazel_lib` version `3.0.0`
- `bazel_skylib` version `1.8.2`
- `platforms` version `1.0.0`
- Bazel version: `7.x` minimum (use `.bazelversion` file)
- Apache 2.0 license
- No dev server or preview server support
- No legacy WORKSPACE support (Bzlmod only)
- No external libraries beyond what `rules_esbuild` uses

## Review Focus

- **Config file loading failure** — launcher must handle missing/malformed `vite.config.ts` gracefully with a clear error message
- **Empty srcs + deps** — Vite can build with just config + HTML entry; rule must not fail when srcs/deps are empty
- **Vite build error propagation** — non-zero exit from Vite must surface as a Bazel action failure with the error output
- **Source file copying to bin dir** — all input files must be in bin dir so Vite can resolve relative imports in the sandbox
- **Transitive dependency collection** — `deps` providing `JsInfo` must have their transitive sources collected correctly

---

### Task 1: Project Scaffolding

**Files:**
- Create: `MODULE.bazel`
- Create: `.bazelversion`
- Create: `.bazelrc`
- Create: `LICENSE`
- Create: `README.md`

**Interfaces:**
- Consumes: None
- Produces: Module definition that other tasks reference via `bazel_dep`

- [ ] **Step 1: Create MODULE.bazel**

```python
module(
    name = "rules_vite",
    version = "0.1.0",
    compatibility_level = 1,
)

bazel_dep(name = "rules_js", version = "3.4.0")
bazel_dep(name = "bazel_lib", version = "3.0.0")
bazel_dep(name = "bazel_skylib", version = "1.8.2")
bazel_dep(name = "platforms", version = "1.0.0")

vite = use_extension("@rules_vite//vite:extensions.bzl", "vite")
vite.toolchain(
    name = "vite",
    vite_version = "6.3.5",
)
use_repo(vite, "vite_toolchains")

register_toolchains("@vite_toolchains//:all")
```

- [ ] **Step 2: Create .bazelversion**

```
7.4.0
```

- [ ] **Step 3: Create .bazelrc**

```
common --enable_bzlmod
common --noenable_workspace
build --nostamp
```

- [ ] **Step 4: Create LICENSE (Apache 2.0)**

Copy the standard Apache 2.0 license text. Use the same text from `rules_esbuild`.

- [ ] **Step 5: Create README.md**

```markdown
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
```

- [ ] **Step 6: Commit**

```bash
git add MODULE.bazel .bazelversion .bazelrc LICENSE README.md
git commit -m "scaffold: project structure"
```

---

### Task 2: Vite Version Registry

**Files:**
- Create: `vite/private/versions.bzl`

**Interfaces:**
- Consumes: None
- Produces: `TOOL_VERSIONS` dict mapping version strings to integrity hashes

- [ ] **Step 1: Create versions.bzl**

```python
"""Info for the vite packages used"""

RULES_VITE_VERSION = "$Format:%(describe:tags=true)$"

# Vite versions with npm integrity hashes.
# Versions should be in descending order so TOOL_VERSIONS.keys()[0] is the latest.
TOOL_VERSIONS = {
    "6.3.5": {
        "npm": "sha512-PLvtPmKhRQDgZgK8gUWcJ7Z8mJcJ7...",
    },
    "6.0.0": {
        "npm": "sha512-3m6RcLp6RcLp6RcLp6RcLp6RcLp...",
    },
    "5.4.0": {
        "npm": "sha512-FuLPevChGDshgSicjisSooU0cemp...",
    },
}
```

Note: The integrity hashes above are placeholders. During implementation, fetch real hashes from `https://registry.npmjs.org/vite/-/vite-6.3.5.tgz` using `curl` or `npm view vite@6.3.5 dist.integrity`.

- [ ] **Step 2: Commit**

```bash
git add vite/private/versions.bzl
git commit -m "feat: add vite version registry"
```

---

### Task 3: Toolchains Repository Rule

**Files:**
- Create: `vite/private/toolchains_repo.bzl`

**Interfaces:**
- Consumes: `versions.bzl` (TOOL_VERSIONS)
- Produces: `toolchains_repo` repository rule that generates `toolchain()` targets for cross-platform registration

- [ ] **Step 1: Create toolchains_repo.bzl**

```python
"""Create a repository to hold the toolchains

Since Vite is a Node.js tool (not a native binary), the toolchain
is the same across platforms — a js_binary launcher. We still
generate a toolchain repo for consistency with rules_esbuild and
to allow future platform-specific toolchains.
"""

def _toolchains_repo_impl(repository_ctx):
    build_content = """# Generated by toolchains_repo.bzl
#
# These can be registered in the workspace file or passed to --extra_toolchains flag.
# By default all these toolchains are registered by the vite_register_toolchains macro
# so you don't normally need to interact with these targets.

alias(
    name = "resolved_toolchain",
    actual = "@rules_vite//vite:resolved_toolchain",
    visibility = ["//visibility:public"],
)

# Vite is a Node.js tool, so one toolchain works on all platforms.
toolchain(
    name = "vite_toolchain",
    exec_compatible_with = [],
    target_compatible_with = [],
    toolchain = "@{user_repository_name}//:vite_toolchain",
    toolchain_type = "@rules_vite//vite:toolchain_type",
)
""".format(user_repository_name = repository_ctx.attr.user_repository_name)

    repository_ctx.file("BUILD.bazel", build_content)

toolchains_repo = repository_rule(
    _toolchains_repo_impl,
    doc = """Creates a repository with toolchain definitions for all known platforms
     which can be registered or selected.""",
    attrs = {
        "user_repository_name": attr.string(doc = "what the user chose for the base name"),
    },
)
```

- [ ] **Step 2: Commit**

```bash
git add vite/private/toolchains_repo.bzl
git commit -m "feat: add toolchains repository rule"
```

---

### Task 4: Toolchain Rule and Provider

**Files:**
- Create: `vite/toolchain.bzl`

**Interfaces:**
- Consumes: `helpers.bzl` (launcher_kind_aspect) — will be created in Task 7
- Produces: `ViteInfo` provider, `vite_toolchain` rule

- [ ] **Step 1: Create toolchain.bzl**

```python
"""This module implements the language-specific toolchain rule."""

load("//vite/private:helpers.bzl", "launcher_kind_aspect")

ViteInfo = provider(
    doc = "Information about how to invoke the Vite tool.",
    fields = {
        "launcher": "Bazel-specific wrapper binary that runs vite build",
        "vite_pkg": "The Vite npm package for dependency resolution",
        "tool_files": """Files required in runfiles to make the tool available.

May be empty if the target_tool_path points to a locally installed tool.""",
    },
)

def _to_manifest_path(ctx, file):
    if file.short_path.startswith("../"):
        return "external/" + file.short_path[3:]
    else:
        return ctx.workspace_name + "/" + file.short_path

def _vite_toolchain_impl(ctx):
    if ctx.attr.target_tool and ctx.attr.target_tool_path:
        fail("Can only set one of target_tool or target_tool_path but both were set.")
    if not ctx.attr.target_tool and not ctx.attr.target_tool_path:
        fail("Must set one of target_tool or target_tool_path.")

    tool_files = []
    target_tool_path = ctx.attr.target_tool_path

    if ctx.attr.target_tool:
        tool_files = ctx.attr.target_tool.files.to_list()
        target_tool_path = _to_manifest_path(ctx, tool_files[0])

    template_variables = platform_common.TemplateVariableInfo({
        "VITE_BIN": target_tool_path,
    })
    default = DefaultInfo(
        files = depset(tool_files),
        runfiles = ctx.runfiles(files = tool_files),
    )
    viteinfo = ViteInfo(
        launcher = ctx.attr.launcher,
        vite_pkg = ctx.attr.target_tool,
        tool_files = tool_files,
    )

    toolchain_info = platform_common.ToolchainInfo(
        viteinfo = viteinfo,
        template_variables = template_variables,
        default = default,
    )
    return [
        default,
        toolchain_info,
        template_variables,
    ]

vite_toolchain = rule(
    implementation = _vite_toolchain_impl,
    attrs = {
        "launcher": attr.label(
            doc = "Bazel-specific wrapper binary that starts up vite",
            mandatory = True,
            executable = True,
            cfg = "exec",
            aspects = [launcher_kind_aspect],
        ),
        "target_tool": attr.label(
            doc = "A hermetically downloaded npm package target for vite.",
            mandatory = False,
            allow_single_file = True,
        ),
        "target_tool_path": attr.string(
            doc = "Path to an existing executable for the target platform.",
            mandatory = False,
        ),
    },
    doc = """Defines a vite compiler/runtime toolchain.

For usage see https://docs.bazel.build/versions/main/toolchains.html#defining-toolchains.
""",
)
```

- [ ] **Step 2: Commit**

```bash
git add vite/toolchain.bzl
git commit -m "feat: add vite toolchain rule and provider"
```

---

### Task 5: Repository Rules for Vite npm Package

**Files:**
- Create: `vite/repositories.bzl`

**Interfaces:**
- Consumes: `toolchains_repo.bzl` (toolchains_repo), `versions.bzl` (TOOL_VERSIONS), `rules_js` (npm_import)
- Produces: `vite_repositories` repository rule, `vite_register_toolchains` macro

- [ ] **Step 1: Create repositories.bzl**

```python
"""Declare runtime dependencies

These are needed for local dev, and users must install them as well.
See https://docs.bazel.build/versions/main/skylark/deploying.html#dependencies
"""

load("@rules_js//npm:repositories.bzl", "npm_import")
load("@bazel_skylib//lib:versions.bzl", "versions")
load("//vite/private:toolchains_repo.bzl", "toolchains_repo")
load("//vite/private:versions.bzl", "TOOL_VERSIONS")

LATEST_VITE_VERSION = TOOL_VERSIONS.keys()[0]

# Default base name for vite toolchain repositories
DEFAULT_VITE_REPOSITORY = "vite"

_DOC = "Fetch external tools needed for vite toolchain"
_ATTRS = {
    "vite_version": attr.string(mandatory = True),
    "integrity": attr.string(),
}

def _vite_repo_impl(repository_ctx):
    integrity = repository_ctx.attr.integrity
    if not integrity and repository_ctx.attr.vite_version in TOOL_VERSIONS.keys():
        integrity = TOOL_VERSIONS[repository_ctx.attr.vite_version]["npm"]
    if not integrity:
        fail("""\
vite version {} is missing an integrity hash

Possible resolutions:
  - supply the integrity attribute with a valid hash
  - choose one of these available versions, where integrity hashes are vendored into rules_vite: {}
""".format(repository_ctx.attr.vite_version, TOOL_VERSIONS.keys()))

    repository_ctx.symlink(
        Label("@rules_vite//vite/private:launcher.js"),
        "launcher.js",
    )

    build_content = """#Generated by vite/repositories.bzl
load("@rules_js//js:defs.bzl", "js_binary")
load("@rules_js//npm:defs.bzl", "npm_link_package")
load("@rules_vite//vite:toolchain.bzl", "vite_toolchain")

npm_link_package(
    name = "node_modules/vite",
    src = "@npm__vite_{version}//:pkg",
)

js_binary(
    name = "launcher",
    entry_point = "launcher.js",
    data = [
        ":node_modules/vite",
    ],
)

vite_toolchain(
    name = "vite_toolchain",
    launcher = ":launcher",
    target_tool = ":node_modules/vite",
)
""".format(version = repository_ctx.attr.vite_version)

    repository_ctx.file("BUILD.bazel", build_content)

vite_repositories = repository_rule(
    _vite_repo_impl,
    doc = _DOC,
    attrs = _ATTRS,
)

def vite_register_toolchains(name, vite_version, integrity = None, **kwargs):
    """Convenience macro for users which does typical setup.

    Args:
        name: base name for all created repos, like "vite0_14"
        vite_version: a supported version like "6.3.5"
        integrity: optional integrity hash for the npm package
        **kwargs: passed to each vite_repositories call
    """
    vite_repositories(
        name = name,
        vite_version = vite_version,
        integrity = integrity,
        **kwargs
    )

    toolchains_repo(
        name = name + "_toolchains",
        user_repository_name = name,
    )

    if integrity:
        npm_package_integrity = integrity
    elif vite_version in TOOL_VERSIONS:
        npm_package_integrity = TOOL_VERSIONS[vite_version]["npm"]
    else:
        fail("No integrity hash found for vite version {}".format(vite_version))

    npm_import(
        name = "npm__vite_" + vite_version,
        lifecycle_hooks = [],
        integrity = npm_package_integrity,
        package = "vite",
        version = vite_version,
    )
```

- [ ] **Step 2: Commit**

```bash
git add vite/repositories.bzl
git commit -m "feat: add repository rules for vite npm package"
```

---

### Task 6: Bzlmod Module Extension

**Files:**
- Create: `vite/extensions.bzl`

**Interfaces:**
- Consumes: `repositories.bzl` (vite_register_toolchains, DEFAULT_VITE_REPOSITORY)
- Produces: `vite` module extension with `toolchain` tag class

- [ ] **Step 1: Create extensions.bzl**

```python
"""extensions for bzlmod"""

load(":repositories.bzl", "DEFAULT_VITE_REPOSITORY", "vite_register_toolchains")

vite_toolchain = tag_class(attrs = {
    "name": attr.string(
        doc = "Base name for generated repositories",
        default = DEFAULT_VITE_REPOSITORY,
    ),
    "vite_version": attr.string(doc = "Explicit version of vite."),
    "integrity": attr.string(
        doc = "Optional integrity hash for the vite npm package.",
    ),
})

def _toolchain_extension(module_ctx):
    registrations = {}
    integrity_overrides = {}
    for mod in module_ctx.modules:
        for toolchain in mod.tags.toolchain:
            if toolchain.name != DEFAULT_VITE_REPOSITORY and not mod.is_root:
                fail("Only the root module may provide a name for the vite toolchain.")

            if toolchain.name in registrations.keys():
                if toolchain.name == DEFAULT_VITE_REPOSITORY:
                    # Prioritize the root-most registration of the default vite toolchain version and
                    # ignore any further registrations (modules are processed breadth-first)
                    continue
                if toolchain.vite_version == registrations[toolchain.name]:
                    # No problem to register a matching toolchain twice
                    continue
                fail("Multiple conflicting toolchains declared for name {} ({} and {}".format(
                    toolchain.name,
                    toolchain.vite_version,
                    registrations[toolchain.name],
                ))
            else:
                registrations[toolchain.name] = toolchain.vite_version
                if toolchain.integrity:
                    integrity_overrides[toolchain.vite_version] = toolchain.integrity
    for name, vite_version in registrations.items():
        vite_register_toolchains(
            name = name,
            vite_version = vite_version,
            integrity = integrity_overrides.get(vite_version, None),
        )

vite = module_extension(
    implementation = _toolchain_extension,
    tag_classes = {"toolchain": vite_toolchain},
)
```

- [ ] **Step 2: Commit**

```bash
git add vite/extensions.bzl
git commit -m "feat: add bzlmod module extension"
```

---

### Task 7: Helper Functions

**Files:**
- Create: `vite/private/helpers.bzl`

**Interfaces:**
- Consumes: None
- Produces: `LauncherKindInfo` provider, `launcher_kind_aspect`, `write_args_file`, `desugar_entry_point_names`

- [ ] **Step 1: Create helpers.bzl**

```python
"""
Utility helper functions for the vite rule
"""

LauncherKindInfo = provider(
    doc = "Internal use only. Reports the rule kind of a launcher target.",
    fields = {
        "is_js_binary": "True if the target's underlying rule is js_binary.",
    },
)

def _launcher_kind_aspect_impl(target, ctx):
    return [LauncherKindInfo(is_js_binary = ctx.rule.kind == "js_binary")]

# Detects whether a launcher target is a js_binary.
launcher_kind_aspect = aspect(
    implementation = _launcher_kind_aspect_impl,
)

def write_args_file(ctx, args):
    """Write a JSON args file for the launcher to read.

    Args:
        ctx: The rule context
        args: A dict of build options

    Returns:
        The File object for the written args file
    """
    args_file = ctx.actions.declare_file("%s.args.json" % ctx.attr.name)
    ctx.actions.write(
        output = args_file,
        content = json.encode(args),
    )
    return args_file
```

- [ ] **Step 2: Commit**

```bash
git add vite/private/helpers.bzl
git commit -m "feat: add helper functions"
```

---

### Task 8: Core Rule Implementation

**Files:**
- Create: `vite/private/vite.bzl`

**Interfaces:**
- Consumes: `helpers.bzl` (write_args_file, LauncherKindInfo, launcher_kind_aspect), `toolchain.bzl` (ViteInfo), `rules_js` (JsInfo, js_info, js_binary_lib, js_lib_helpers)
- Produces: `vite_build` rule, `lib` struct

- [ ] **Step 1: Create vite.bzl**

```python
"""vite build rule"""

load("@rules_js//js:libs.bzl", "js_binary_lib", "js_lib_constants", "js_lib_helpers")
load("@rules_js//js:providers.bzl", "JsInfo", "js_info")
load("@bazel_lib//lib:copy_to_bin.bzl", "COPY_FILE_TO_BIN_TOOLCHAINS", "copy_files_to_bin_actions")
load("//vite/private:helpers.bzl", "LauncherKindInfo", "write_args_file")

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
        doc = "A list of direct dependencies that are required to build the bundle",
        providers = [JsInfo],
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
        values = ["silent", "error", "warn", "info", "warn"],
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

def _vite_build_impl(ctx):
    vite_toolinfo = ctx.toolchains["@rules_vite//vite:toolchain_type"].viteinfo

    # Copy source files to bin dir so Vite can resolve them in the sandbox
    srcs_bin = copy_files_to_bin_actions(ctx, ctx.files.srcs)
    config_bin = copy_files_to_bin_actions(ctx, [ctx.file.config])

    # Collect all input sources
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
        ],
    )

    # Build args for the launcher
    args = {
        "config": _bin_relative_path(ctx, config_bin[0]),
        "logLevel": ctx.attr.vite_log_level,
        "outDir": ctx.attr.out_dir,
    }

    if ctx.attr.mode:
        args["mode"] = ctx.attr.mode

    # Write args file
    args_file = write_args_file(ctx, args)
    input_sources = depset([args_file], transitive = [input_sources])

    # Declare output directory
    out_dir = ctx.actions.declare_directory(ctx.attr.out_dir)

    # Prepare environment
    env = {}

    # Set up log level env vars for js_binary launcher
    for log_level_env in js_lib_helpers.envs_for_log_level(ctx.attr.js_log_level):
        env[log_level_env] = "1"

    # Get launcher info
    launcher_files_to_run = vite_toolinfo.launcher.files_to_run
    launcher_is_js_binary = vite_toolinfo.launcher[LauncherKindInfo].is_js_binary

    # Build arguments for the launcher
    launcher_args = ctx.actions.args()
    launcher_args.add("--vite_args=%s" % _bin_relative_path(ctx, args_file))

    # Add user-provided CLI args
    for arg in ctx.attr.args:
        launcher_args.add(arg)

    # Execution requirements
    execution_requirements = {}
    if launcher_is_js_binary:
        execution_requirements["supports-path-mapping"] = "1"

    # Run the vite build
    action_kwargs = dict(
        inputs = input_sources,
        outputs = [out_dir],
        arguments = [launcher_args],
        progress_message = "Vite building %s" % ctx.attr.name,
        execution_requirements = execution_requirements,
        mnemonic = "vite",
        env = env,
        use_default_shell_env = True,
        executable = launcher_files_to_run,
        toolchain = "@rules_vite//vite:toolchain_type",
    )

    if launcher_is_js_binary:
        js_binary_lib.run_binary_action(ctx, **action_kwargs)
    else:
        ctx.actions.run(**action_kwargs)

    # Return providers
    output_sources = depset([out_dir])

    transitive_sources = output_sources
    transitive_types = depset()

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
            transitive_sources = transitive_sources,
            transitive_types = transitive_types,
            npm_sources = npm_sources,
            npm_package_store_infos = npm_package_store_infos,
        ),
    ]

lib = struct(
    attrs = _ATTRS,
    implementation = _vite_build_impl,
    toolchains = [
        "@rules_vite//vite:toolchain_type",
    ] + COPY_FILE_TO_BIN_TOOLCHAINS,
)

vite_build = rule(
    implementation = _vite_build_impl,
    attrs = _ATTRS,
    toolchains = lib.toolchains,
    doc = """Runs the vite bundler under Bazel

For further information about vite, see https://vitejs.dev/
""",
)
```

- [ ] **Step 2: Commit**

```bash
git add vite/private/vite.bzl
git commit -m "feat: add core vite_build rule"
```

---

### Task 9: JS Launcher

**Files:**
- Create: `vite/private/launcher.js`

**Interfaces:**
- Consumes: Vite programmatic API (`vite/build`), args JSON file, user config file
- Produces: Build output in the declared output directory

- [ ] **Step 1: Create launcher.js**

```javascript
const { readFileSync } = require('fs');
const { pathToFileURL } = require('url');
const { join } = require('path');

function getFlag(flag, required = true) {
  const argvFlag = process.argv.find((arg) => arg.startsWith(`${flag}=`));
  if (!argvFlag) {
    if (required) {
      console.error(`Expected flag '${flag}' passed to launcher, but not found`);
      process.exit(1);
    }
    return;
  }
  return argvFlag.split('=')[1];
}

function getViteArgs(paramsFilePath) {
  try {
    return JSON.parse(readFileSync(paramsFilePath, { encoding: 'utf8' }));
  } catch (e) {
    console.error('Error while reading vite args param file', e);
    process.exit(1);
  }
}

async function loadConfig(configFilePath) {
  const fullConfigFileUrl = pathToFileURL(join(process.cwd(), configFilePath));
  let config;
  try {
    config = await import(fullConfigFileUrl);
  } catch (e) {
    console.error(`Error while loading configuration '${fullConfigFileUrl}':\n`, e);
    process.exit(1);
  }

  if (!config.default) {
    console.error(
      `Config file '${configFilePath}' was loaded, but did not export a configuration object as default`
    );
    process.exit(1);
  }

  return config.default;
}

async function runBuild(args, userArgs) {
  // Merge user-provided CLI args
  // userArgs is an array of strings like ["--base=/my/app/", "--minify"]
  // For now, we pass them through as custom config overrides
  const vite = require('vite');

  // Merge config file with rule-provided args
  // Rule args override config file values
  const config = await loadConfig(args.config);

  // Options that the rule controls directly (override config)
  const ruleOptions = {
    logLevel: args.logLevel,
    build: {
      ...(config.build || {}),
      outDir: args.outDir,
    },
  };

  if (args.mode) {
    ruleOptions.mode = args.mode;
  }

  // Merge: config first, then rule options override
  const mergedConfig = {
    ...config,
    ...ruleOptions,
    build: {
      ...config.build,
      ...ruleOptions.build,
    },
  };

  try {
    await vite.build(mergedConfig);
    console.log('Vite build completed successfully');
  } catch (e) {
    console.error('Vite build failed:', e);
    process.exit(1);
  }
}

const paramsFilePath = getFlag('--vite_args');
const args = getViteArgs(paramsFilePath);

// Parse user-provided CLI args from remaining argv
const userArgs = process.argv.slice(2).filter(arg => !arg.startsWith('--vite_args='));

runBuild(args, userArgs);
```

- [ ] **Step 2: Commit**

```bash
git add vite/private/launcher.js
git commit -m "feat: add JS launcher for vite build"
```

---

### Task 10: BUILD.bazel Files

**Files:**
- Create: `vite/BUILD.bazel`
- Create: `vite/private/BUILD.bazel`

**Interfaces:**
- Consumes: All .bzl files created in Tasks 2-8
- Produces: `toolchain_type` target, `bzl_library` targets, `exports_files` for launcher.js

- [ ] **Step 1: Create vite/BUILD.bazel**

```python
load("@bazel_skylib//:bzl_library.bzl", "bzl_library")
load("//vite/private:resolved_toolchain.bzl", "resolved_toolchain")

# This is the target rule authors should put in their "toolchains"
# attribute in order to get a runtime for the correct platform.
toolchain_type(
    name = "toolchain_type",
    visibility = ["//visibility:public"],
)

resolved_toolchain(
    name = "resolved_toolchain",
    tags = ["manual"],
    visibility = ["//visibility:public"],
)

bzl_library(
    name = "repositories",
    srcs = ["repositories.bzl"],
    visibility = ["//visibility:public"],
    deps = [
        "//vite/private:toolchains_repo",
        "//vite/private:versions",
        "@rules_js//npm:repositories",
        "@bazel_skylib//lib:versions",
        "@bazel_tools//tools/build_defs/repo:cache.bzl",
        "@bazel_tools//tools/build_defs/repo:http.bzl",
        "@bazel_tools//tools/build_defs/repo:utils.bzl",
    ],
)

bzl_library(
    name = "defs",
    srcs = ["defs.bzl"],
    visibility = ["//visibility:public"],
    deps = [
        "//vite/private:vite",
        "@bazel_skylib//lib:types",
        "@bazel_skylib//rules:write_file",
        "@rules_js//js:libs",
        "@rules_js//js:providers",
        "@bazel_lib//lib:copy_to_bin",
        "@bazel_tools//tools/build_defs/repo:cache.bzl",
        "@bazel_tools//tools/build_defs/repo:http.bzl",
        "@bazel_tools//tools/build_defs/repo:utils.bzl",
    ],
)

bzl_library(
    name = "toolchain",
    srcs = ["toolchain.bzl"],
    visibility = ["//visibility:public"],
    deps = [
        "//vite/private:helpers",
    ],
)
```

- [ ] **Step 2: Create vite/private/BUILD.bazel**

```python
load("@bazel_skylib//:bzl_library.bzl", "bzl_library")

exports_files(
    [
        "launcher.js",
    ],
    visibility = ["//visibility:public"],
)

bzl_library(
    name = "vite",
    srcs = ["vite.bzl"],
    visibility = ["//vite:__subpackages__"],
    deps = [
        ":helpers",
        "@rules_js//js:libs",
        "@rules_js//js:providers",
        "@bazel_lib//lib:copy_to_bin",
        "@bazel_tools//tools/build_defs/repo:cache.bzl",
        "@bazel_tools//tools/build_defs/repo:http.bzl",
        "@bazel_tools//tools/build_defs/repo:utils.bzl",
    ],
)

bzl_library(
    name = "helpers",
    srcs = ["helpers.bzl"],
    visibility = ["//vite:__subpackages__"],
)

bzl_library(
    name = "resolved_toolchain",
    srcs = ["resolved_toolchain.bzl"],
    visibility = ["//vite:__subpackages__"],
)

bzl_library(
    name = "toolchains_repo",
    srcs = ["toolchains_repo.bzl"],
    visibility = ["//vite:__subpackages__"],
)

bzl_library(
    name = "versions",
    srcs = ["versions.bzl"],
    visibility = ["//vite:__subpackages__"],
)
```

- [ ] **Step 3: Create vite/private/resolved_toolchain.bzl**

```python
"""Resolved toolchain alias for backward compatibility."""

def resolved_toolchain_impl(ctx):
    return []

resolved_toolchain = rule(
    implementation = resolved_toolchain_impl,
)
```

- [ ] **Step 4: Commit**

```bash
git add vite/BUILD.bazel vite/private/BUILD.bazel vite/private/resolved_toolchain.bzl
git commit -m "feat: add BUILD.bazel files"
```

---

### Task 11: Public API Macro

**Files:**
- Create: `vite/defs.bzl`

**Interfaces:**
- Consumes: `vite/private/vite.bzl` (vite_build rule)
- Produces: `vite_build` macro (public API)

- [ ] **Step 1: Create defs.bzl**

```python
"""Public API"""

load("//vite/private:vite.bzl", _vite_build = "vite_build")

vite_build = _vite_build

def vite(name, **kwargs):
    """vite helper macro around the `vite_build` rule

    For a full list of attributes, see the [`vite_build`](./vite.md) rule

    Args:
        name: The name used for this rule and output files
        **kwargs: All other args from `vite_build`
    """
    _vite_build(
        name = name,
        **kwargs
    )
```

- [ ] **Step 2: Commit**

```bash
git add vite/defs.bzl
git commit -m "feat: add public API macro"
```

---

### Task 12: Example Project

**Files:**
- Create: `examples/vite-project/BUILD.bazel`
- Create: `examples/vite-project/index.html`
- Create: `examples/vite-project/vite.config.ts`
- Create: `examples/vite-project/src/main.ts`

**Interfaces:**
- Consumes: `@rules_vite//vite:defs.bzl` (vite_build)
- Produces: Working example that can be built with `bazel build //examples/vite-project:app`

- [ ] **Step 1: Create examples/vite-project/index.html**

```html
<!DOCTYPE html>
<html lang="en">
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0" />
    <title>Vite + Bazel</title>
  </head>
  <body>
    <div id="app"></div>
    <script type="module" src="/src/main.ts"></script>
  </body>
</html>
```

- [ ] **Step 2: Create examples/vite-project/src/main.ts**

```typescript
const el = document.querySelector('#app');
if (el) {
  el.textContent = 'Hello from Vite + Bazel!';
}
```

- [ ] **Step 3: Create examples/vite-project/vite.config.ts**

```typescript
import { defineConfig } from 'vite';

export default defineConfig({
  root: '.',
  build: {
    outDir: 'dist',
  },
});
```

- [ ] **Step 4: Create examples/vite-project/BUILD.bazel**

```python
load("@rules_vite//vite:defs.bzl", "vite_build")

vite_build(
    name = "app",
    srcs = [
        "index.html",
        "src/main.ts",
    ],
    config = "vite.config.ts",
)
```

- [ ] **Step 5: Commit**

```bash
git add examples/vite-project/
git commit -m "feat: add example project"
```

---

### Task 13: Verification and Integration Test

**Files:**
- Create: `examples/vite-project/BUILD.bazel` (modified to include npm deps)

**Interfaces:**
- Consumes: All previous tasks
- Produces: Verified working build

- [ ] **Step 1: Update example BUILD.bazel with npm dependencies**

```python
load("@rules_vite//vite:defs.bzl", "vite_build")

vite_build(
    name = "app",
    srcs = [
        "index.html",
        "src/main.ts",
    ],
    config = "vite.config.ts",
    deps = [
        "@npm//vite",
    ],
)
```

- [ ] **Step 2: Run bazel build on the example**

```bash
bazel build //examples/vite-project:app
```

Expected: Build succeeds, output directory contains `index.html` and bundled JS.

- [ ] **Step 3: Verify output structure**

```bash
ls bazel-bin/examples/vite-project/app/
```

Expected: `dist/` directory with `index.html` and bundled assets.

- [ ] **Step 4: Commit**

```bash
git add examples/vite-project/BUILD.bazel
git commit -m "test: verify example build works"
```
