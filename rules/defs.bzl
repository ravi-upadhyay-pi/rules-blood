"""Weld rules for building, testing, and linting Blood packages, backed by `//starlark`."""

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
load(":toolchain.bzl", "BloodToolchainInfo", "blood_toolchain_dep", "toolchain_env")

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

def blood_wasm(name, ld_flags = None, **kwargs):
    """Builds a `wasm32-unknown-unknown` cdylib `.wasm` module exporting linear memory."""
    blood_binary(
        name = name,
        target = TARGET_WASM32,
        emit = "cdylib",
        ld_flags = wasm_ld_flags(ld_flags),
        **kwargs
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
        "_blood_toolchain": blood_toolchain_dep(),
    }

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
        srcs = [(src, src.short_path) for src in ctx.attrs.srcs],
    )

def _collect_packages(ctx, self_pkg):
    tset = ctx.actions.tset(
        BloodPackageSet,
        value = self_pkg,
        children = [dep[BloodInfo].transitive_packages for dep in ctx.attrs.deps],
    )
    return dedupe_packages(list(tset.traverse())), tset

def _toolchain(ctx):
    return ctx.attrs._blood_toolchain[BloodToolchainInfo]

def _stage_workspace(ctx, packages, grants = [], data = None):
    ws_file = ctx.actions.write(
        "_{}/workspace.blood".format(ctx.label.name),
        render_workspace_blood([pkg.pkg_name for pkg in packages], grants),
    )
    return ctx.actions.write(
        "_{}/stage.tsv".format(ctx.label.name),
        [cmd_args(file, "\t", path, delimiter = "") for path, file in stage_files(ws_file, packages, data = data).items()],
        with_inputs = True,
    )

def _runner_command_from_spec(
        toolchain,
        spec_file,
        mode,
        out = "",
        extra_args = None,
        package_dir = None,
        cc = None,
        trailing_separator = False):
    trailing = ["--"] if trailing_separator and not extra_args else []
    return cmd_args(
        toolchain.runner,
        runner_args(
            toolchain.blood,
            toolchain.sysroot,
            spec_file,
            mode,
            out,
            extra_args = extra_args,
            package_dir = package_dir,
            cc = cc,
        ),
        trailing,
        hidden = toolchain.std_store,
    )

def _runner_command(ctx, packages, mode, out = "", grants = [], extra_args = None, data = None, package_dir = None):
    spec_file = _stage_workspace(ctx, packages, grants = grants, data = data)
    return _runner_command_from_spec(
        _toolchain(ctx),
        spec_file,
        mode,
        out = out,
        extra_args = extra_args,
        package_dir = package_dir,
    )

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
            env = toolchain_env(_toolchain(ctx)),
        )
        checks.append(stamp)
    return [
        DefaultInfo(
            default_outputs = [src for src, _ in self_pkg.srcs],
            other_outputs = checks,
        ),
        BloodInfo(
            pkg_name = pkg_name,
            caps = ctx.attrs.caps,
            allow_ffi = effective_allow_ffi(ctx.attrs.allow_ffi, ctx.attrs.ffi_symbols, ctx.attrs.ld_flags),
            transitive_packages = tset,
        ),
    ]

blood_library = rule(
    doc = "Defines a Blood library package; building it runs `blood check` unless `check = False`.",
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
    out = ctx.actions.declare_output(default_output_name(ctx.label.name, target = ctx.attrs.target, out = ctx.attrs.out))
    is_wasm = is_wasm_target(ctx.attrs.target)
    ctx.actions.run(
        _runner_command(
            ctx,
            packages,
            "build",
            out = out.as_output(),
            grants = ctx.attrs.grants,
            extra_args = build_compiler_args(
                pkg_name,
                entry = ctx.attrs.entry,
                target = ctx.attrs.target,
                emit = ctx.attrs.emit,
                release = ctx.attrs.release,
            ),
        ),
        category = "blood_build",
        env = toolchain_env(_toolchain(ctx), include_wasm_ld = is_wasm) | cpu_env(ctx.attrs.cpu),
    )
    providers = [DefaultInfo(default_outputs = [out])]
    if is_wasm:
        providers.append(BloodWasmInfo(
            wasm = out,
            label = str(ctx.label),
            srcs = [src for pkg in packages for src, _ in pkg.srcs],
        ))
    if is_native_executable(ctx.attrs.target, ctx.attrs.emit):
        providers.append(RunInfo(args = cmd_args(out)))
    return providers

blood_binary = rule(
    doc = "Compiles a Blood executable or library artifact (`target` / `emit` / `release`).",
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

def _blood_test_impl(ctx):
    pkg_name = ctx.attrs.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, _ = _collect_packages(ctx, self_pkg)
    data = [(f, f.short_path) for f in ctx.attrs.data]
    package_dir = ctx.label.package
    spec_file = _stage_workspace(ctx, packages, grants = ctx.attrs.grants, data = data)
    toolchain = _toolchain(ctx)
    cmd = _runner_command_from_spec(toolchain, spec_file, "test", package_dir = package_dir)
    run_cmd = _runner_command_from_spec(
        toolchain,
        spec_file,
        "test",
        package_dir = package_dir,
        cc = toolchain.cc,
        trailing_separator = True,
    )
    return [
        DefaultInfo(),
        TestInfo(
            name = ctx.label.name,
            command = cmd,
            env = toolchain_env(toolchain),
            run_from_project_root = True,
        ),
        RunInfo(args = run_cmd),
    ]

blood_test = rule(
    doc = "Runs `blood test` via `weld test` and exposes `RunInfo` for `weld run`.",
    impl = _blood_test_impl,
    attrs = dict(_common_attrs(), **{
        "data": attrs.list(attrs.source(), default = []),
        "grants": attrs.list(attrs.string(), default = []),
    }),
    is_test = True,
)

def _blood_lint_impl(ctx):
    pkg_name = ctx.attrs.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, _ = _collect_packages(ctx, self_pkg)
    toolchain = _toolchain(ctx)
    cmd = _runner_command(
        ctx,
        packages,
        "lint",
        grants = ctx.attrs.grants,
        extra_args = lint_args(pkg_name, dead = ctx.attrs.dead, entries = ctx.attrs.entries),
    )
    return [
        DefaultInfo(),
        TestInfo(
            name = ctx.label.name,
            command = cmd,
            env = toolchain_env(toolchain),
            run_from_project_root = True,
        ),
    ]

blood_lint = rule(
    doc = "Runs `blood lint` scoped to this target's `srcs` (with optional dead-code checking).",
    impl = _blood_lint_impl,
    attrs = dict(_common_attrs(), **{
        "dead": attrs.bool(default = False),
        "entries": attrs.list(attrs.string(), default = []),
        "grants": attrs.list(attrs.string(), default = []),
    }),
    is_test = True,
)

def _blood_lint_fix_impl(ctx):
    pkg_name = ctx.attrs.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, _ = _collect_packages(ctx, self_pkg)
    spec_file = _stage_workspace(ctx, packages, grants = ctx.attrs.grants)
    writeback_file = ctx.actions.write(
        "_{}/writeback.tsv".format(ctx.label.name),
        [
            cmd_args(src, "\t", "{}/{}".format(pkg_name, rel), delimiter = "")
            for src, rel in self_pkg.srcs
            if src.is_source
        ],
    )
    toolchain = _toolchain(ctx)
    run_cmd = _runner_command_from_spec(
        toolchain,
        spec_file,
        "lint-fix",
        out = writeback_file,
        extra_args = lint_args(pkg_name, fix = True),
        cc = toolchain.cc,
    )
    return [
        DefaultInfo(),
        RunInfo(args = run_cmd),
    ]

blood_lint_fix = rule(
    doc = "Runnable target (`weld run`) applying `blood lint --fix` back to editable `srcs`.",
    impl = _blood_lint_fix_impl,
    attrs = dict(_common_attrs(), **{
        "grants": attrs.list(attrs.string(), default = []),
    }),
)

def _blood_check_test_impl(ctx):
    packages = dedupe_packages(list(ctx.attrs.pkg[BloodInfo].transitive_packages.traverse()))
    toolchain = _toolchain(ctx)
    return [
        DefaultInfo(),
        TestInfo(
            name = ctx.label.name,
            command = _runner_command(ctx, packages, "check", grants = ctx.attrs.grants),
            env = toolchain_env(toolchain),
            run_from_project_root = True,
        ),
    ]

blood_check_test = rule(
    doc = "Runs `blood check` on a `blood_library` target without adding check overhead to its consumers.",
    impl = _blood_check_test_impl,
    attrs = {
        "grants": attrs.list(attrs.string(), default = []),
        "pkg": attrs.dep(providers = [BloodInfo]),
        "_blood_toolchain": blood_toolchain_dep(),
    },
    is_test = True,
)
