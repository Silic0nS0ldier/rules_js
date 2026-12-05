"Runs npm lifecycle hooks using metadata supplied by provider targets."

load("@bazel_skylib//lib:dicts.bzl", "dicts")
load("//js:providers.bzl", "JsInfo")
load(":npm_links.bzl", "NpmLinksInfo", "NpmLinksLifecycleInfo")
load(":npm_package_info.bzl", "NpmPackageInfo")
load(":utils.bzl", "utils")

def _npm_lifecycle_impl(ctx):
    info = ctx.attr.info[NpmLinksInfo]
    lifecycle = ctx.attr.lifecycle[NpmLinksLifecycleInfo]
    output_dir = "node_modules/{}/{}/node_modules/{}".format(
        utils.package_store_root,
        utils.package_store_name(info.key),
        info.package,
    )
    output = ctx.actions.declare_directory(output_dir)

    src_files = ctx.attr.src[DefaultInfo].files.to_list()
    if len(src_files) != 1 or src_files[0].is_directory:
        fail("{} expected src to provide exactly one file".format(ctx.label))

    inputs = depset(
        src_files + ctx.files.srcs,
        transitive = [
            ctx.attr.pre_lifecycle[DefaultInfo].default_runfiles.files,
        ],
    )
    executable = ctx.executable.tool
    tool = []
    spawn_binary = None
    if ctx.attr.silent_on_success:
        spawn_binary = ctx.toolchains["@bazel_lib//lib:spawn_binary_toolchain_type"].spawn_binary_info.bin
        executable = spawn_binary
        tool = [ctx.attr.tool[DefaultInfo].files_to_run]

    action_args = ctx.actions.args()
    if spawn_binary:
        action_args.add("--silent-on-success")
        action_args.add("--")
        action_args.add(ctx.executable.tool)
    action_args.add("--bazel-bindir")
    action_args.add(output.root.path)
    action_args.add(info.package)
    action_args.add("../../../" + src_files[0].path)
    action_args.add("../../../" + output.path)
    action_args.add_all(ctx.attr.platform_args)

    env = {"JS_BINARY__PATCH_NODE_FS": "1"} | lifecycle.env
    if ctx.attr.use_execroot_entry_point:
        env["JS_BINARY__USE_EXECROOT_ENTRY_POINT"] = "1"

    ctx.actions.run(
        executable = executable,
        inputs = inputs,
        outputs = [output],
        arguments = [action_args],
        mnemonic = "NpmLifecycleHook",
        progress_message = "Running lifecycle hooks on npm package %s@%s" % (info.package, info.version),
        execution_requirements = lifecycle.execution_requirements,
        env = dicts.add(ctx.configuration.default_shell_env, env),
        use_default_shell_env = lifecycle.use_default_shell_env,
        tools = tool,
        toolchain = "@bazel_lib//lib:spawn_binary_toolchain_type" if spawn_binary else None,
    )

    return [
        DefaultInfo(files = depset([output])),
        NpmPackageInfo(
            package = info.package,
            version = info.version,
            src = output,
            npm_package_store_infos = depset(),
        ),
        OutputGroupInfo(package_directory = depset([output])),
    ]

npm_lifecycle = rule(
    implementation = _npm_lifecycle_impl,
    attrs = {
        "info": attr.label(
            mandatory = True,
            providers = [NpmLinksInfo],
        ),
        "lifecycle": attr.label(
            mandatory = True,
            providers = [NpmLinksLifecycleInfo],
        ),
        "platform_args": attr.string_list(),
        "pre_lifecycle": attr.label(
            mandatory = True,
            providers = [JsInfo],
        ),
        "silent_on_success": attr.bool(),
        "srcs": attr.label_list(),
        "use_execroot_entry_point": attr.bool(),
        "src": attr.label(mandatory = True),
        "tool": attr.label(
            executable = True,
            cfg = "exec",
            mandatory = True,
        ),
    },
    toolchains = [
        config_common.toolchain_type("@bazel_lib//lib:spawn_binary_toolchain_type", mandatory = False),
    ],
)
