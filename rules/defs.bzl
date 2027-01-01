"""Weld rules for building, testing, and linting Blood packages, backed by `//starlark`."""

load("//starlark:ir_manifest.bzl", "parse_ir_manifest", "rewrite_native_cflags", "sharded_ir_link_flags")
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
    "can_use_sharded_ir",
    "cpu_env",
    "default_output_name",
    "effective_allow_ffi",
    "is_ir_emit",
    "is_native_executable",
    "is_wasm_target",
    "lint_args",
    "manifest_entry",
    "runner_args",
    "wasm_ld_flags",
)
load(":toolchain.bzl", "BloodToolchainInfo", "DEFAULT_PATH", "blood_toolchain_dep", "toolchain_env")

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
        allow_ffi = effective_allow_ffi(ctx.attrs.allow_ffi, ctx.attrs.ffi_symbols, ctx.attrs.ld_flags),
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

def _stage_workspace_files(ctx, packages, grants = [], data = None):
    ws_file = ctx.actions.write(
        "_{}/workspace.blood".format(ctx.label.name),
        render_workspace_blood([pkg.pkg_name for pkg in packages], grants),
    )
    spec_file = ctx.actions.write(
        "_{}/stage.tsv".format(ctx.label.name),
        [cmd_args(file, "\t", path, delimiter = "") for path, file in stage_files(ws_file, packages, data = data).items()],
        with_inputs = True,
    )
    return ws_file, spec_file

def _stage_workspace(ctx, packages, grants = [], data = None):
    _, spec_file = _stage_workspace_files(ctx, packages, grants = grants, data = data)
    return spec_file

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
    sub_targets = {"check": [DefaultInfo(default_output = checks[0])]} if checks else {}
    return [
        DefaultInfo(
            default_outputs = [src for src, _ in self_pkg.srcs],
            other_outputs = checks,
            sub_targets = sub_targets,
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

def _rewrite_native_cflags(cflags, ir_dir):
    return rewrite_native_cflags(
        cflags,
        lambda path: cmd_args("-I", ir_dir.project(path), delimiter = ""),
    )

def _compile_and_link_sharded_ir(ctx, artifacts, outputs, cc, ir_dir, manifest, out, target_name):
    parsed = parse_ir_manifest(artifacts[manifest].read_string())
    compiler = cc if cc != None else (parsed["cc_path"] or "clang")
    env = {"PATH": DEFAULT_PATH}
    objs = []
    for idx, native_src in enumerate(parsed["native_sources"]):
        obj = ctx.actions.declare_output("_{}/native_{}.o".format(target_name, idx))
        src_path = native_src["path"]
        parent_dir = src_path.rsplit("/", 1)[0] if "/" in src_path else ""
        hidden = [ir_dir.project(parent_dir)] if parent_dir else []
        ctx.actions.run(
            cmd_args(
                compiler,
                "-c",
                _rewrite_native_cflags(native_src["cflags"], ir_dir),
                ir_dir.project(src_path),
                "-o",
                obj.as_output(),
                hidden = hidden,
            ),
            category = "blood_cc_native",
            env = env,
        )
        objs.append(obj)
    for shard in parsed["shards"]:
        obj = ctx.actions.declare_output("_{}/shard_{}.o".format(target_name, shard["stem"]))
        ctx.actions.run(
            cmd_args(
                compiler,
                "-c",
                parsed["cflags"],
                ir_dir.project(shard["file"]),
                "-o",
                obj.as_output(),
            ),
            category = "blood_cc_shard",
            env = env,
        )
        objs.append(obj)
    flags = sharded_ir_link_flags(parsed["target"], parsed["cflags"])
    ctx.actions.run(
        cmd_args(compiler, flags["pre"], objs, "-o", outputs[out].as_output(), flags["post"]),
        category = "blood_link",
        env = env,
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
    is_wasm = is_wasm_target(ctx.attrs.target)
    is_ir = is_ir_emit(ctx.attrs.emit)
    any_ffi = any([pkg.allow_ffi for pkg in packages])
    toolchain = _toolchain(ctx)
    if can_use_sharded_ir(ctx.attrs.target, ctx.attrs.emit, ctx.attrs.release, any_ffi):
        ir_dir = ctx.actions.declare_output("_{}/ir".format(ctx.label.name), dir = True)
        ctx.actions.run(
            _runner_command(
                ctx,
                packages,
                "build",
                out = ir_dir.as_output(),
                grants = ctx.attrs.grants,
                extra_args = build_compiler_args(
                    pkg_name,
                    entry = ctx.attrs.entry,
                    target = ctx.attrs.target,
                    emit = "ir",
                    release = True,
                ),
            ),
            category = "blood_emit_ir",
            env = toolchain_env(toolchain) | cpu_env(ctx.attrs.cpu),
        )
        manifest = ir_dir.project("MANIFEST.txt")
        out = ctx.actions.declare_output(out_name)
        ctx.actions.dynamic_output(
            dynamic = [manifest],
            inputs = [],
            outputs = [out.as_output()],
            f = _compile_and_link_sharded_ir,
            args = {
                "cc": toolchain.cc,
                "ir_dir": ir_dir,
                "manifest": manifest,
                "out": out,
                "target_name": ctx.label.name,
            },
        )
        return [DefaultInfo(default_outputs = [out]), RunInfo(args = cmd_args(out))]
    out = ctx.actions.declare_output(out_name, dir = is_ir)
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
        category = "blood_emit_ir" if is_ir else "blood_build",
        env = toolchain_env(toolchain, include_wasm_ld = is_wasm) | cpu_env(ctx.attrs.cpu),
    )
    sub_targets = {"manifest": [DefaultInfo(default_output = out.project("MANIFEST.txt"))]} if is_ir else {}
    providers = [DefaultInfo(default_outputs = [out], sub_targets = sub_targets)]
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
    ws_file, spec_file = _stage_workspace_files(ctx, packages, grants = ctx.attrs.grants, data = data)
    toolchain = _toolchain(ctx)
    env = toolchain_env(toolchain)
    discover_cmd = _runner_command_from_spec(toolchain, spec_file, "test-discover", package_dir = package_dir)
    batch_cmd = _runner_command_from_spec(toolchain, spec_file, "test-batch", package_dir = package_dir)
    run_cmd = _runner_command_from_spec(
        toolchain,
        spec_file,
        "test",
        package_dir = package_dir,
        cc = toolchain.cc,
        trailing_separator = True,
    )
    manifests = [pkg.manifest for pkg in packages]
    data_files = [f for f, _ in data]
    blood_srcs = [src for pkg in packages for src, _ in pkg.srcs]
    map_inputs = (
        [toolchain.blood, toolchain.sysroot, toolchain.runner, ws_file, spec_file]
        + list(toolchain.std_store)
        + list(toolchain.cc_outputs)
        + manifests
        + data_files
        + blood_srcs
    )
    ctx.actions.map(
        name = "cases",
        discover = discover_cmd,
        run = batch_cmd,
        env = env,
        inputs = map_inputs,
        fingerprint_covered_inputs = [src for src in blood_srcs if src not in data_files],
        batch = True,
        is_test = True,
    )
    return [
        DefaultInfo(),
        TestInfo(
            name = ctx.label.name,
            command = batch_cmd,
            env = env,
            discover = True,
            batch = True,
            run_from_project_root = True,
            type = "weld_mapped",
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
