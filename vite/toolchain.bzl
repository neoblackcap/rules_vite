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
