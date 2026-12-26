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

"""Buck2 rules for building and testing Blood packages, backed by `//starlark`."""

load(
    "//starlark:package.bzl",
    "dedupe_packages",
    "render_package_blood",
    "render_workspace_blood",
)
load(
    "//starlark:targets.bzl",
    "TARGET_WASM32",
    "build_compiler_args",
    "default_output_name",
    "effective_allow_ffi",
    "is_library_emit",
    "is_wasm_target",
    "manifest_entry",
    "validate_emit",
    "wasm_ld_flags",
)
load(":toolchain.bzl", "BloodToolchainInfo")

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
    dep_specs = [
        {
            "pkg_name": d[BloodInfo].pkg_name,
            "caps": d[BloodInfo].caps,
            "allow_ffi": d[BloodInfo].allow_ffi,
        }
        for d in ctx.attrs.deps
    ]
    manifest = ctx.actions.write(
        "_{}/package.blood".format(ctx.label.name),
        render_package_blood(
            pkg_name = pkg_name,
            entry = entry,
            dep_specs = dep_specs,
            caps = ctx.attrs.caps,
            allow_ffi = ctx.attrs.allow_ffi,
            ffi_symbols = ctx.attrs.ffi_symbols,
            ld_flags = ctx.attrs.ld_flags,
        ),
    )
    return {
        "label": str(ctx.label),
        "pkg_name": pkg_name,
        "manifest": manifest,
        "srcs": list(ctx.attrs.srcs),
    }

def _collect_packages(ctx, self_pkg):
    tset = ctx.actions.tset(
        BloodPackageSet,
        value = self_pkg,
        children = [d[BloodInfo].transitive_packages for d in ctx.attrs.deps],
    )
    ordered = dedupe_packages(list(tset.traverse()))
    return ordered, tset

def _write_stage_files(ctx, packages, grants):
    ws_file = ctx.actions.write(
        "_{}/workspace.blood".format(ctx.label.name),
        render_workspace_blood([p["pkg_name"] for p in packages], grants),
    )
    # Buck2 `Artifact.short_path` is already relative to the owning package.
    spec_lines = cmd_args(cmd_args(ws_file, format = "{}\tworkspace.blood"))
    for pkg in packages:
        name = pkg["pkg_name"]
        spec_lines.add(cmd_args(pkg["manifest"], format = "{}\t" + name + "/package.blood"))
        for src in pkg["srcs"]:
            rel = src.short_path or src.basename
            spec_lines.add(cmd_args(src, format = "{}\t" + name + "/" + rel))
    return ctx.actions.write(
        "_{}/stage.tsv".format(ctx.label.name),
        spec_lines,
        with_inputs = True,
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
        "_blood_toolchain": attrs.toolchain_dep(
            default = "toolchains//:blood",
            providers = [BloodToolchainInfo],
        ),
        "_runner": attrs.source(default = "//tools:runner.sh"),
    }

def _blood_library_impl(ctx):
    pkg_name = ctx.attrs.package_name or ctx.label.name
    self_pkg = _make_self_package(ctx, pkg_name, entry = "")
    packages, tset = _collect_packages(ctx, self_pkg)

    sub_targets = {}
    if ctx.attrs.check:
        tc = ctx.attrs._blood_toolchain[BloodToolchainInfo]
        spec_file, stage_inputs = _write_stage_files(ctx, packages, grants = [])
        stamp = ctx.actions.declare_output("_{}/check.ok".format(ctx.label.name))
        cmd = cmd_args(
            "/bin/sh",
            ctx.attrs._runner,
            tc.blood,
            tc.sysroot,
            spec_file,
            "check",
            stamp.as_output(),
            hidden = [stage_inputs, tc.std_store],
        )
        ctx.actions.run(cmd, category = "blood_check", identifier = ctx.label.name)
        sub_targets["check"] = [DefaultInfo(default_outputs = [stamp])]

    return [
        DefaultInfo(default_outputs = list(ctx.attrs.srcs), sub_targets = sub_targets),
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
    emit = validate_emit(ctx.attrs.emit)
    pkg_name = ctx.attrs.package_name or ctx.label.name
    is_lib = is_library_emit(emit)
    is_wasm = is_wasm_target(ctx.attrs.target)
    self_pkg = _make_self_package(
        ctx,
        pkg_name,
        entry = manifest_entry(pkg_name, entry = ctx.attrs.entry, emit = emit),
    )
    packages, _ = _collect_packages(ctx, self_pkg)

    tc = ctx.attrs._blood_toolchain[BloodToolchainInfo]
    spec_file, stage_inputs = _write_stage_files(ctx, packages, grants = ctx.attrs.grants)

    out_name = default_output_name(ctx.label.name, target = ctx.attrs.target, out = ctx.attrs.out)
    out = ctx.actions.declare_output(out_name)

    compiler_args = build_compiler_args(
        pkg_name,
        entry = ctx.attrs.entry,
        target = ctx.attrs.target,
        emit = emit,
        release = ctx.attrs.release,
    )
    cmd = cmd_args(
        "/bin/sh",
        ctx.attrs._runner,
        tc.blood,
        tc.sysroot,
        spec_file,
        "build",
        out.as_output(),
        "--",
        compiler_args,
        hidden = [stage_inputs, tc.std_store],
    )
    ctx.actions.run(cmd, category = "blood_build", identifier = ctx.label.name)

    providers = [DefaultInfo(default_outputs = [out])]
    if is_wasm:
        all_srcs = []
        for pkg in packages:
            all_srcs.extend(pkg["srcs"])
        providers.append(BloodWasmInfo(
            wasm = out,
            label = str(ctx.label),
            srcs = all_srcs,
        ))
    elif not is_lib:
        providers.append(RunInfo(args = cmd_args(out)))
    return providers

blood_binary = rule(
    impl = _blood_binary_impl,
    attrs = dict(_common_attrs(), **{
        "emit": attrs.string(default = ""),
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

    tc = ctx.attrs._blood_toolchain[BloodToolchainInfo]
    spec_file, stage_inputs = _write_stage_files(ctx, packages, grants = ctx.attrs.grants)

    cmd = cmd_args(
        "/bin/sh",
        ctx.attrs._runner,
        tc.blood,
        tc.sysroot,
        spec_file,
        "test",
        "",
        hidden = [stage_inputs, tc.std_store],
    )
    return [
        DefaultInfo(),
        RunInfo(args = cmd),
        ExternalRunnerTestInfo(type = "blood", command = [cmd]),
    ]

blood_test = rule(
    impl = _blood_test_impl,
    attrs = dict(_common_attrs(), **{
        "grants": attrs.list(attrs.string(), default = []),
    }),
)
