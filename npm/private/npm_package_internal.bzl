"npm_package_internal rule"

load(":npm_package_info.bzl", "NpmPackageInfo")

_ATTRS = {
    "src": attr.label(
        doc = "A source directory or output directory to use for this package.",
        allow_single_file = True,
        mandatory = True,
    ),
    "package": attr.string(
        doc = """The package name. Defaults to the source NpmPackageInfo.""",
    ),
    "version": attr.string(
        doc = """The package version. Defaults to the source NpmPackageInfo.""",
    ),
}

def _npm_package_internal_impl(ctx):
    if ctx.file.src.is_source or ctx.file.src.is_directory:
        # pass the source archive, source directory or TreeArtifact through
        dst = ctx.file.src
    else:
        fail("Expected src to be a source directory or an output directory")

    package = ctx.attr.package
    version = ctx.attr.version
    if NpmPackageInfo in ctx.attr.src:
        package = package or ctx.attr.src[NpmPackageInfo].package
        version = version or ctx.attr.src[NpmPackageInfo].version

    if not package or not version:
        fail("{} must set package and version or use a source providing NpmPackageInfo".format(ctx.label))

    return [
        DefaultInfo(
            files = depset([dst]),
        ),
        NpmPackageInfo(
            package = package,
            version = version,
            src = dst,
            npm_package_store_infos = depset(),
        ),
    ]

npm_package_internal = rule(
    implementation = _npm_package_internal_impl,
    attrs = _ATTRS,
    provides = [DefaultInfo, NpmPackageInfo],
)
