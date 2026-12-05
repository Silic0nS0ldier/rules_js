"Private rules for lazily generated npm package metadata."

load("//js:providers.bzl", "JsInfo")
load(":npm_package_store_info.bzl", "NpmPackageStoreInfo")

NpmLinksInfo = provider(
    doc = "Metadata for an npm package imported by npm_translate_lock.",
    fields = {
        "bins": "Dictionary of node_modules/.bin entries",
        "exclude_package_contents": "Expanded package content exclusion patterns",
        "key": "Unique package store key",
        "package": "npm package name",
        "version": "npm package version",
    },
)

NpmLinksDepsInfo = provider(
    doc = "Dependencies used by one role in an npm package store target.",
    fields = {
        "deps": "List of (configured target, aliases) pairs",
    },
)

NpmLinksLifecycleInfo = provider(
    doc = "Lifecycle action configuration for an npm package.",
    fields = {
        "execution_requirements": "Execution requirements for lifecycle hooks",
        "env": "Environment variables for lifecycle hooks",
        "use_default_shell_env": "Whether lifecycle hooks use the default shell environment",
    },
)

def _npm_links_info_impl(ctx):
    return [NpmLinksInfo(
        bins = ctx.attr.bins,
        exclude_package_contents = ctx.attr.exclude_package_contents,
        key = ctx.attr.key,
        package = ctx.attr.package,
        version = ctx.attr.version,
    )]

npm_links_info = rule(
    implementation = _npm_links_info_impl,
    attrs = {
        "bins": attr.string_dict(),
        "exclude_package_contents": attr.string_list(),
        "key": attr.string(mandatory = True),
        "package": attr.string(mandatory = True),
        "version": attr.string(mandatory = True),
    },
)

def _npm_links_deps_impl(ctx):
    return [NpmLinksDepsInfo(
        deps = [(dep, aliases) for dep, aliases in ctx.attr.deps.items()],
    )]

npm_links_deps = rule(
    implementation = _npm_links_deps_impl,
    attrs = {
        "deps": attr.label_keyed_string_dict(
            providers = [NpmPackageStoreInfo, JsInfo],
        ),
    },
)

def _npm_links_lifecycle_impl(ctx):
    return [NpmLinksLifecycleInfo(
        execution_requirements = ctx.attr.execution_requirements,
        env = ctx.attr.env,
        use_default_shell_env = ctx.attr.use_default_shell_env,
    )]

npm_links_lifecycle = rule(
    implementation = _npm_links_lifecycle_impl,
    attrs = {
        "env": attr.string_dict(),
        "execution_requirements": attr.string_dict(),
        "use_default_shell_env": attr.bool(),
    },
)
