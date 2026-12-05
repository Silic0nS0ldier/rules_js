"""Analysis tests for npm_package_store."""

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")
load("//npm/private:npm_link_package.bzl", "npm_link_package")
load("//npm/private:npm_links.bzl", "npm_links_deps", "npm_links_info")
load("//npm/private:npm_package_store_internal.bzl", "npm_package_store_internal")

DepsMarkerInfo = provider(
    doc = "Collects labels visited by an aspect propagating through deps.",
    fields = ["labels"],
)

def _deps_marker_aspect_impl(target, ctx):
    transitive = []
    deps = getattr(ctx.rule.attr, "deps", None)
    if type(deps) == "dict":
        deps = deps.keys()
    elif deps:
        deps = [deps]
    else:
        deps = []

    for dep in deps:
        if DepsMarkerInfo in dep:
            transitive.append(dep[DepsMarkerInfo].labels)

    return [DepsMarkerInfo(labels = depset([target.label], transitive = transitive))]

_deps_marker_aspect = aspect(
    implementation = _deps_marker_aspect_impl,
    attr_aspects = ["deps"],
    provides = [DepsMarkerInfo],
)

def _deps_marker_subject_impl(ctx):
    return [ctx.attr.target[DepsMarkerInfo]]

_deps_marker_subject = rule(
    implementation = _deps_marker_subject_impl,
    attrs = {
        "target": attr.label(
            aspects = [_deps_marker_aspect],
            providers = [DepsMarkerInfo],
        ),
    },
    provides = [DepsMarkerInfo],
)

def _deps_aspect_impl(ctx):
    env = analysistest.begin(ctx)
    labels = ctx.attr.target_under_test[DepsMarkerInfo].labels.to_list()
    asserts.true(
        env,
        Label("//:.aspect_rules_js/node_modules/typescript@5.8.2") in labels,
        "expected the aspect to traverse provider-backed store dependencies through deps",
    )
    return analysistest.end(env)

_deps_aspect_test = analysistest.make(_deps_aspect_impl)

ApiAttributesInfo = provider(
    doc = "Records whether package-store rule kinds expose selected attributes.",
    fields = ["has_deps_from", "has_info", "has_inline_metadata"],
)

def _api_attributes_aspect_impl(_target, ctx):
    return [ApiAttributesInfo(
        has_deps_from = hasattr(ctx.rule.attr, "deps_from"),
        has_info = hasattr(ctx.rule.attr, "info"),
        has_inline_metadata = (
            hasattr(ctx.rule.attr, "key") or
            hasattr(ctx.rule.attr, "package") or
            hasattr(ctx.rule.attr, "version") or
            hasattr(ctx.rule.attr, "exclude_package_contents")
        ),
    )]

_api_attributes_aspect = aspect(
    implementation = _api_attributes_aspect_impl,
)

def _api_attributes_subject_impl(ctx):
    return [ctx.attr.target[ApiAttributesInfo]]

_api_attributes_subject = rule(
    implementation = _api_attributes_subject_impl,
    attrs = {
        "target": attr.label(
            aspects = [_api_attributes_aspect],
            providers = [ApiAttributesInfo],
        ),
    },
    provides = [ApiAttributesInfo],
)

def _api_attributes_impl(ctx):
    env = analysistest.begin(ctx)
    attrs = ctx.attr.target_under_test[ApiAttributesInfo]
    asserts.false(env, attrs.has_info, "expected no info attribute")
    asserts.false(env, attrs.has_deps_from, "expected no deps_from attribute")
    asserts.true(env, attrs.has_inline_metadata, "expected inline public metadata")
    return analysistest.end(env)

_api_attributes_test = analysistest.make(_api_attributes_impl)

def npm_package_store_test_suite(name):
    """Creates analysis tests for invalid package-store attribute combinations.

    Args:
        name: The name of the test suite.
    """
    npm_links_info(
        name = "test_npm_links_info",
        key = "test-package@1.0.0",
        package = "test-package",
        version = "1.0.0",
        tags = ["manual"],
    )
    npm_links_deps(
        name = "test_npm_links_deps",
        deps = {"//:.aspect_rules_js/node_modules/typescript@5.8.2": ""},
        tags = ["manual"],
    )
    npm_package_store_internal(
        name = ".aspect_rules_js/npm_package_store_provider_subject",
        info = ":test_npm_links_info",
        deps = ":test_npm_links_deps",
        tags = ["manual"],
    )
    _deps_marker_subject(
        name = "npm_package_store_provider_aspect_subject",
        target = ":.aspect_rules_js/npm_package_store_provider_subject",
        tags = ["manual"],
    )
    npm_link_package(
        name = "node_modules/api-test",
        src = ":node_modules/typescript",
        package = "api-test",
    )
    _api_attributes_subject(
        name = "public_store_api_subject",
        target = ":.aspect_rules_js/node_modules/api-test",
        tags = ["manual"],
    )
    native.test_suite(
        name = name,
        tests = [
            ":api_attributes_test",
            ":deps_aspect_test",
        ],
    )
    _deps_aspect_test(
        name = "deps_aspect_test",
        target_under_test = ":npm_package_store_provider_aspect_subject",
    )
    _api_attributes_test(
        name = "api_attributes_test",
        target_under_test = ":public_store_api_subject",
    )
