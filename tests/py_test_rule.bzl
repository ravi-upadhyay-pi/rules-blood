# Copyright 2026 The rules-blood Authors
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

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
