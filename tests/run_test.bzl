"""Buck2 test that passes when a command exits with status 0."""

def _run_test_impl(ctx):
    return [DefaultInfo(), ExternalRunnerTestInfo(type = "custom", command = [cmd_args(ctx.attrs.command)])]

run_test = rule(
    impl = _run_test_impl,
    attrs = {"command": attrs.list(attrs.arg())},
)
