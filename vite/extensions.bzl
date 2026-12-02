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
