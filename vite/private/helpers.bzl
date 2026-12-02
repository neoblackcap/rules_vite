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
