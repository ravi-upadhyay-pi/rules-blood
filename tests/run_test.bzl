"""Weld test helper rule used by `tests/BUILD`."""

load("//rules:toolchain.bzl", "DEFAULT_PATH")

def _run_test_impl(ctx):
    cmd = ctx._expand_cmd(
        ctx.attrs.command,
        srcs = [],
        deps = ctx.attrs.data,
        tools = ctx.attrs.tools,
        outs = {},
        ordered_outs = [],
    )
    if ctx.attrs.exe != None:
        cmd = cmd_args(cmd, ctx.attrs.exe[RunInfo])
    return [
        DefaultInfo(),
        TestInfo(
            name = ctx.label.name,
            command = cmd,
            env = {"PATH": DEFAULT_PATH},
            run_from_project_root = True,
        ),
    ]

run_test = rule(
    doc = "Runs a command from the project root and passes when it exits with status 0.",
    impl = _run_test_impl,
    attrs = {
        "command": attrs.list(attrs.string(), default = []),
        "data": attrs.list(attrs.dep(providers = [DefaultInfo]), default = []),
        "exe": attrs.option(attrs.dep(providers = [RunInfo]), default = None),
        "tools": attrs.list(attrs.one_of(attrs.dep(), attrs.source(), attrs.string()), default = []),
    },
    is_test = True,
)
