"Private provider-backed npm package store rule."

load(":npm_links.bzl", "NpmLinksDepsInfo", "NpmLinksInfo")
load(":npm_package_store.bzl", _npm_package_store_lib = "npm_package_store_lib")

_INTERNAL_ATTRS_STORE = {
    name: attr
    for name, attr in _npm_package_store_lib.attrs.items()
    if name not in ["deps", "exclude_package_contents", "package", "src", "version"]
} | {
    "src": attr.label(
        doc = """An optional package source.

        Reference targets omit the source to break circular npm dependency graphs.
        """,
    ),
    "deps": attr.label(
        doc = "Dependencies provided by a lazily fetched links repository.",
        providers = [NpmLinksDepsInfo],
    ),
    "info": attr.label(
        doc = "Package metadata provided by a lazily fetched links repository.",
        mandatory = True,
        providers = [NpmLinksInfo],
    ),
}

npm_package_store_internal = rule(
    implementation = _npm_package_store_lib.provider_implementation,
    attrs = _INTERNAL_ATTRS_STORE,
    provides = _npm_package_store_lib.provides,
    toolchains = _npm_package_store_lib.toolchains,
)
