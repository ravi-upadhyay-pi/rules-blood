"""Bazel test rule that passes when a program exits with status 0."""

def _program_test_impl(ctx):
    executable = ctx.actions.declare_file(ctx.label.name)
    ctx.actions.symlink(
        output = executable,
        target_file = ctx.executable.program,
        is_executable = True,
    )
    runfiles = ctx.runfiles(files = ctx.files.data)
    for target in [ctx.attr.program] + ctx.attr.data:
        runfiles = runfiles.merge(target[DefaultInfo].default_runfiles)
    return [DefaultInfo(executable = executable, runfiles = runfiles)]

program_test = rule(
    doc = "Runs `program` with `args` and passes when it exits with status 0.",
    implementation = _program_test_impl,
    test = True,
    attrs = {
        "data": attr.label_list(allow_files = True, default = []),
        "program": attr.label(cfg = "target", executable = True, mandatory = True),
    },
)
