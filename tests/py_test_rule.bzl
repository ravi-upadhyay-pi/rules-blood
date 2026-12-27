"""Minimal Python test rule so `rules_blood` tests need zero extra Bzlmod deps."""

def _py_script_test_impl(ctx):
    script = ctx.actions.declare_file(ctx.label.name + ".sh")
    env_lines = [
        'export {}="{}"'.format(k, v)
        for k, v in ctx.attr.env.items()
    ]
    ctx.actions.write(
        output = script,
        is_executable = True,
        content = """\
#!/bin/sh
set -eu
{env_lines}
exec python3 "./{main}" "$@"
""".format(
            env_lines = "\n".join(env_lines),
            main = ctx.file.main.short_path,
        ),
    )
    runfiles = ctx.runfiles(files = [ctx.file.main] + ctx.files.data)
    for dep in ctx.attr.data:
        runfiles = runfiles.merge(dep[DefaultInfo].default_runfiles)
    return [DefaultInfo(executable = script, runfiles = runfiles)]

py_script_test = rule(
    implementation = _py_script_test_impl,
    test = True,
    attrs = {
        "data": attr.label_list(allow_files = True, default = []),
        "env": attr.string_dict(default = {}),
        "main": attr.label(allow_single_file = [".py"], mandatory = True),
    },
)
