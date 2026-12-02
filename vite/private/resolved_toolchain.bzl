"""Resolved toolchain alias for backward compatibility."""

def resolved_toolchain_impl(ctx):
    return []

resolved_toolchain = rule(
    implementation = resolved_toolchain_impl,
)
