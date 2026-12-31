"""Weld test rule checking that programs and build tools share one built artifact."""

def _same_artifact_test_impl(ctx):
    programs = ctx.attrs.target[DefaultInfo].default_outputs
    build_tools = ctx.attrs.exec_target[DefaultInfo].default_outputs
    if not programs:
        fail("{} has no outputs to compare".format(ctx.attrs.target.label))
    if programs != build_tools:
        fail("{} produced different artifacts for target and exec: {} vs {}".format(
            ctx.attrs.target.label,
            programs,
            build_tools,
        ))
    return [
        DefaultInfo(),
        TestInfo(
            name = ctx.label.name,
            command = cmd_args("/usr/bin/true"),
        ),
    ]

_same_artifact_test = rule(
    impl = _same_artifact_test_impl,
    attrs = {
        "exec_target": attrs.exec_dep(),
        "target": attrs.dep(),
    },
    is_test = True,
)

def same_artifact_test(name, target):
    """Passes when `target` is built only once for use in both programs and build tools."""
    _same_artifact_test(
        name = name,
        exec_target = target,
        target = target,
    )
