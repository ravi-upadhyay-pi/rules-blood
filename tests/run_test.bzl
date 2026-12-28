"""Buck2 test rule that passes when a host command exits with status 0."""

def _run_test_impl(ctx):
    hidden = [out for dep in ctx.attrs.data for out in dep[DefaultInfo].default_outputs]
    parts = list(ctx.attrs.command)
    if ctx.attrs.exe != None:
        parts.append(ctx.attrs.exe[RunInfo])
    cmd = cmd_args(parts, hidden = hidden)
    return [
        DefaultInfo(),
        ExternalRunnerTestInfo(
            type = "custom",
            command = [cmd],
            run_from_project_root = True,
        ),
    ]

run_test = rule(
    doc = "Runs a command from the project root and passes when it exits with status 0.",
    impl = _run_test_impl,
    attrs = {
        "command": attrs.list(attrs.arg(), default = []),
        "data": attrs.list(attrs.dep(), default = []),
        "exe": attrs.option(attrs.dep(providers = [RunInfo]), default = None),
    },
)
