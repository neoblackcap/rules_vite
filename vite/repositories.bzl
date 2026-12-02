"""Declare runtime dependencies

The Vite toolchain itself lives in the main repository (vite/private)
where npm_link_all_packages() links packages from the pnpm lockfile
translated by the npm module extension in MODULE.bazel.
"""

load("//vite/private:toolchains_repo.bzl", "toolchains_repo")

DEFAULT_VITE_REPOSITORY = "vite"

def vite_register_toolchains(name = DEFAULT_VITE_REPOSITORY, **kwargs):
    """Convenience macro for users which does typical setup.

    Args:
        name: base name for the generated toolchains repository
    """
    toolchains_repo(
        name = name + "_toolchains",
        user_repository_name = name,
        **kwargs
    )
