"""Buck2 rules for building and testing Blood packages, backed by `//starlark`."""

load(
    "//starlark:package.bzl",
    "dedupe_packages",
    "render_package_blood",
    "render_workspace_blood",
    "stage_files",
)
load(
    "//starlark:targets.bzl",
    "TARGET_WASM32",
    "VALID_EMITS",
    "build_compiler_args",
    "cpu_env",
    "default_output_name",
    "effective_allow_ffi",
    "is_native_executable",
    "is_wasm_target",
    "lint_args",
    "manifest_entry",
    "runner_args",
    "wasm_ld_flags",
)
load(":toolchain.bzl", "BloodToolchainInfo", "blood_toolchain_dep")

BloodPackageSet = transitive_set()

BloodInfo = provider(
    doc = "Transitive Blood package sources and manifest metadata.",
    fields = [
        "allow_ffi",
        "caps",
        "pkg_name",
        "transitive_packages",
    ],
)

BloodWasmInfo = provider(
    doc = "Compiled Blood WebAssembly module metadata.",
    fields = [
        "label",
        "srcs",
        "wasm",
    ],
)

def _make_self_package(ctx, pkg_name, entry):
    manifest = ctx.actions.write(
        "_{}/package.blood".format(ctx.label.name),
        render_package_blood(
            pkg_name = pkg_name,
            entry = entry,
            deps = [dep[BloodInfo] for dep in ctx.attrs.deps],
            caps = ctx.attrs.caps,
            allow_ffi = ctx.attrs.allow_ffi,
            ffi_symbols = ctx.attrs.ffi_symbols,
            ld_flags = ctx.attrs.ld_flags,
        ),
    )
    return struct(
        label = str(ctx.label),
        pkg_name = pkg_name,
        manifest = manifest,
        # Buck2 `Artifact.short_path` is already relative to the owning package.
        srcs = [(src, src.short_path) for src in ctx.attrs.srcs],
    )

def _collect_packages(ctx, self_pkg):
    tset = ctx.actions.tset(
        BloodPackageSet,
        value = self_pkg,
        children = [d[BloodInfo].transitive_packages for d in ctx.attrs.deps],
    )
    return dedupe_packages(list(tset.traverse())), tset

def _toolchain(ctx):
    return ctx.attrs._blood_toolchain[BloodToolchainInfo]

def _stage_workspace(ctx, packages, grants = []):
    """Writes `workspace.blood` and `stage.tsv` for `packages` and returns `stage.tsv`.

    `with_inputs = True` attaches all referenced source and manifest artifacts to
    `stage.tsv` so Buck2 materializes them whenever the spec file is used.
    """
    ws_file = ctx.actions.write(
        "_{}/workspace.blood".format(ctx.label.name),
        render_workspace_blood([p.pkg_name for p in packages], grants),
    )
    return ctx.actions.write(
        "_{}/stage.tsv".format(ctx.label.name),
        [cmd_args(file, "\t", path, delimiter = "") for path, file in stage_files(ws_file, packages).items()],
        with_inputs = True,
    )

def _runner_command(ctx, packages, mode, out = "", grants = [], extra_args = None):
    """Stages `packages` and returns the command that runs `blood <mode>` on them."""
    spec_file = _stage_workspace(ctx, packages, grants = grants)
    toolchain = _toolchain(ctx)
    return cmd_args(
        "/bin/sh",
        ctx.attrs._runner,
        runner_args(toolchain.blood, toolchain.sysroot, spec_file, mode, out, extra_args = extra_args),
        hidden = toolchain.std_store,
    )

def _common_attrs():
    return {
        "allow_ffi": attrs.bool(default = False),
        "caps": attrs.list(attrs.string(), default = []),
        "deps": attrs.list(attrs.dep(providers = [BloodInfo]), default = []),
        "ffi_symbols": attrs.list(attrs.string(), default = []),
        "ld_flags": attrs.list(attrs.string(), default = []),
        "package_name": attrs.string(default = ""),
        "srcs": attrs.list(attrs.source()),
        # Resolves to `@rules_blood//buck2:blood` by default, or the `[blood] toolchain` root config override.
        "_blood_toolchain": blood_toolchain_dep(),
        "_runner": attrs.source(default = "//tools:runner.sh"),
    }

def _blood_library_impl(ctx):
    pkg_name = ctx.attrs.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, tset = _collect_packages(ctx, self_pkg)

    checks = []
    if ctx.attrs.check:
        stamp = ctx.actions.declare_output("_{}/check.ok".format(ctx.label.name))
        ctx.actions.run(
            _runner_command(ctx, packages, "check", out = stamp.as_output()),
            category = "blood_check",
            env = _toolchain(ctx).env,
        )
        checks.append(stamp)

    return [
        # Building the library checks it; depending on it does not.
        DefaultInfo(default_outputs = ctx.attrs.srcs, other_outputs = checks),
        BloodInfo(
            pkg_name = pkg_name,
            caps = ctx.attrs.caps,
            allow_ffi = effective_allow_ffi(ctx.attrs.allow_ffi, ctx.attrs.ffi_symbols, ctx.attrs.ld_flags),
            transitive_packages = tset,
        ),
    ]

blood_library = rule(
    impl = _blood_library_impl,
    attrs = dict(_common_attrs(), **{
        "check": attrs.bool(default = True),
    }),
)

def _blood_binary_impl(ctx):
    pkg_name = ctx.attrs.package_name or ctx.label.name
    self_pkg = _make_self_package(
        ctx,
        pkg_name,
        entry = manifest_entry(pkg_name, entry = ctx.attrs.entry, emit = ctx.attrs.emit),
    )
    packages, _ = _collect_packages(ctx, self_pkg)

    out_name = default_output_name(ctx.label.name, target = ctx.attrs.target, out = ctx.attrs.out)
    out = ctx.actions.declare_output(out_name)

    compiler_args = build_compiler_args(
        pkg_name,
        entry = ctx.attrs.entry,
        target = ctx.attrs.target,
        emit = ctx.attrs.emit,
        release = ctx.attrs.release,
    )
    ctx.actions.run(
        _runner_command(
            ctx,
            packages,
            "build",
            out = out.as_output(),
            grants = ctx.attrs.grants,
            extra_args = compiler_args,
        ),
        category = "blood_build",
        env = _toolchain(ctx).env | cpu_env(ctx.attrs.cpu),
    )

    providers = [DefaultInfo(default_outputs = [out])]
    if is_wasm_target(ctx.attrs.target):
        providers.append(BloodWasmInfo(
            wasm = out,
            label = str(ctx.label),
            srcs = [src for pkg in packages for src, _ in pkg.srcs],
        ))
    if is_native_executable(ctx.attrs.target, ctx.attrs.emit):
        providers.append(RunInfo(args = cmd_args(out)))
    return providers

blood_binary = rule(
    impl = _blood_binary_impl,
    attrs = dict(_common_attrs(), **{
        "cpu": attrs.string(default = ""),
        "emit": attrs.enum(VALID_EMITS, default = ""),
        "entry": attrs.string(default = ""),
        "grants": attrs.list(attrs.string(), default = []),
        "out": attrs.string(default = ""),
        "release": attrs.bool(default = False),
        "target": attrs.string(default = ""),
    }),
)

def blood_wasm(name, ld_flags = None, **kwargs):
    """Builds a `wasm32-unknown-unknown` cdylib `.wasm` module exporting linear memory."""
    blood_binary(
        name = name,
        target = TARGET_WASM32,
        emit = "cdylib",
        ld_flags = wasm_ld_flags(ld_flags),
        **kwargs
    )

def _blood_test_impl(ctx):
    pkg_name = ctx.attrs.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, _ = _collect_packages(ctx, self_pkg)

    cmd = _runner_command(ctx, packages, "test", grants = ctx.attrs.grants)
    return [
        DefaultInfo(),
        # Staged paths are relative to the project root.
        ExternalRunnerTestInfo(
            type = "blood",
            command = [cmd],
            env = _toolchain(ctx).env,
            run_from_project_root = True,
        ),
    ]

blood_test = rule(
    impl = _blood_test_impl,
    attrs = dict(_common_attrs(), **{
        "grants": attrs.list(attrs.string(), default = []),
    }),
)

def _blood_lint_impl(ctx):
    """Builds a Buck2 test target that runs `blood lint` on this package's `srcs` only."""
    pkg_name = ctx.attrs.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, _ = _collect_packages(ctx, self_pkg)

    cmd = _runner_command(
        ctx,
        packages,
        "lint",
        grants = ctx.attrs.grants,
        extra_args = lint_args(pkg_name, dead = ctx.attrs.dead, entries = ctx.attrs.entries),
    )
    return [
        # ExternalRunnerTestInfo registers this target with `buck2 test`; DefaultInfo is empty because linting produces no build artifact.
        DefaultInfo(),
        ExternalRunnerTestInfo(
            type = "blood",
            command = [cmd],
            env = _toolchain(ctx).env,
            run_from_project_root = True,
        ),
    ]

# Test rule that runs `blood lint` scoped to this target's `srcs` (with optional dead-code checking).
blood_lint = rule(
    impl = _blood_lint_impl,
    attrs = dict(_common_attrs(), **{
        "dead": attrs.bool(default = False),
        "entries": attrs.list(attrs.string(), default = []),
        "grants": attrs.list(attrs.string(), default = []),
    }),
)

def _shell_quote(value):
    return "'" + value.replace("'", "'\\''") + "'"

def _quote_cmd_part(arg):
    # Literal strings can be single-quoted directly, while Buck2 artifacts must stay wrapped in `cmd_args` so their paths expand at execution time.
    if type(arg) == "string":
        return _shell_quote(arg)
    return cmd_args('"', arg, '"', delimiter = "")

def _blood_lint_fix_impl(ctx):
    """Builds a runnable target (`buck2 run`) that applies `blood lint --fix` back to editable `srcs`."""
    pkg_name = ctx.attrs.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, _ = _collect_packages(ctx, self_pkg)

    spec_file = _stage_workspace(ctx, packages, grants = ctx.attrs.grants)
    # Record only editable source files belonging to `self_pkg` so writeback never touches dependencies or generated `package.blood` manifests.
    writeback_file = ctx.actions.write(
        "_{}/writeback.tsv".format(ctx.label.name),
        [
            cmd_args(src, "\t", "{}/{}".format(pkg_name, rel), delimiter = "")
            for src, rel in self_pkg.srcs
            if src.is_source
        ],
    )

    toolchain = _toolchain(ctx)
    args = runner_args(
        toolchain.blood,
        toolchain.sysroot,
        spec_file,
        "lint-fix",
        writeback_file,
        extra_args = lint_args(pkg_name, fix = True),
    )
    exec_line = cmd_args(
        "exec /bin/sh",
        [_quote_cmd_part(arg) for arg in [ctx.attrs._runner] + args],
        '"$@"',
        delimiter = " ",
        hidden = toolchain.std_store,
    )
    env_lines = [
        "export {}={}".format(k, _shell_quote(v))
        for k, v in toolchain.env.items()
    ]
    # `buck2 run` does not guarantee CWD is the project root, so walk upward from the launcher until the root containing `stage.tsv` is found, then forward caller flags (e.g. `--dry-run`) via `"$@"`.
    script_parts = [
        "#!/bin/sh",
        "set -eu",
        cmd_args('_spec="', spec_file, '"', delimiter = ""),
        '_dir=$(CDPATH= cd "$(dirname "$0")" && pwd)',
        'while [ "$_dir" != "/" ] && [ ! -f "$_dir/$_spec" ]; do _dir=$(dirname "$_dir"); done',
        'if [ ! -f "$_dir/$_spec" ]; then',
        '  printf "rules_blood: could not locate project root for %s\\n" "$_spec" >&2',
        "  exit 1",
        "fi",
        'CDPATH= cd "$_dir"',
    ] + env_lines + [exec_line, ""]
    launcher = ctx.actions.write(
        "_{}/lint_fix.sh".format(ctx.label.name),
        cmd_args(script_parts, delimiter = "\n"),
        is_executable = True,
        with_inputs = True,
    )
    return [
        # RunInfo makes the target executable with `buck2 run` and `$(exe ...)`; DefaultInfo exposes the generated launcher script.
        DefaultInfo(default_outputs = [launcher]),
        RunInfo(args = cmd_args(launcher)),
    ]

# Runnable rule (`buck2 run`) that runs `blood lint --fix` on this package and writes edits back to `srcs`.
blood_lint_fix = rule(
    impl = _blood_lint_fix_impl,
    attrs = dict(_common_attrs(), **{
        "grants": attrs.list(attrs.string(), default = []),
    }),
)
