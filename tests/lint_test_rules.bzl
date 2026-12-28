"""Buck2 test helper asserting that `blood_lint(dead = True)` fails on unreachable code."""

load("//buck2:toolchain.bzl", "BloodToolchainInfo", "blood_toolchain_dep")
load("//starlark:package.bzl", "render_package_blood", "render_workspace_blood", "stage_files")
load("//starlark:targets.bzl", "lint_args", "runner_args")

def _blood_lint_expect_fail_impl(ctx):
    """Wraps `blood lint --dead` in `lint_test.py --expect-dead` to invert the expected exit code."""
    pkg_name = ctx.attrs.package_name or ctx.label.name
    manifest = ctx.actions.write(
        "_{}/package.blood".format(ctx.label.name),
        render_package_blood(pkg_name = pkg_name),
    )
    self_pkg = struct(
        label = str(ctx.label),
        pkg_name = pkg_name,
        manifest = manifest,
        srcs = [(src, src.short_path) for src in ctx.attrs.srcs],
    )
    ws_file = ctx.actions.write(
        "_{}/workspace.blood".format(ctx.label.name),
        render_workspace_blood([pkg_name]),
    )
    spec_file = ctx.actions.write(
        "_{}/stage.tsv".format(ctx.label.name),
        [cmd_args(file, "\t", path, delimiter = "") for path, file in stage_files(ws_file, [self_pkg]).items()],
        with_inputs = True,
    )
    toolchain = ctx.attrs._blood_toolchain[BloodToolchainInfo]
    cmd = cmd_args(
        "python3",
        ctx.attrs._script,
        "--expect-dead",
        ctx.attrs.expected_symbol,
        "/bin/sh",
        ctx.attrs._runner,
        runner_args(
            toolchain.blood,
            toolchain.sysroot,
            spec_file,
            "lint",
            "",
            extra_args = lint_args(pkg_name, dead = True, entries = ctx.attrs.entries),
        ),
        hidden = toolchain.std_store,
    )
    return [
        DefaultInfo(),
        ExternalRunnerTestInfo(
            type = "custom",
            command = [cmd],
            env = toolchain.env,
            run_from_project_root = True,
        ),
    ]

blood_lint_expect_fail = rule(
    impl = _blood_lint_expect_fail_impl,
    attrs = {
        "entries": attrs.list(attrs.string(), default = []),
        "expected_symbol": attrs.string(),
        "package_name": attrs.string(default = ""),
        "srcs": attrs.list(attrs.source()),
        # Uses the same internal default or `[blood] toolchain` override as the main Blood rules.
        "_blood_toolchain": blood_toolchain_dep(),
        "_runner": attrs.source(default = "//tools:runner.sh"),
        "_script": attrs.source(default = "//tests:lint_test_script"),
    },
)
