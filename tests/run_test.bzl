"""Buck2 test that passes when a binary exits with status 0."""

def _run_test_impl(ctx):
    command = ctx.attrs.binary[RunInfo]
    return [DefaultInfo(), ExternalRunnerTestInfo(type = "custom", command = [command])]

run_test = rule(
    impl = _run_test_impl,
    attrs = {"binary": attrs.dep(providers = [RunInfo])},
)
