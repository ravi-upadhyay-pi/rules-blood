"""Pure-Starlark Blood target triples, emit modes, and compiler flag builders."""

TARGET_WASM32 = "wasm32-unknown-unknown"
VALID_EMITS = ["", "exe", "dylib", "cdylib", "staticlib", "ir"]
EXECUTABLE_EMITS = ("", "exe")
LIBRARY_EMITS = ("cdylib", "dylib", "staticlib")
WASM_REQUIRED_LD_FLAGS = ("--export-memory",)

def is_wasm_target(target):
    """Returns True when `target` selects a WebAssembly compilation target."""
    return bool(target) and target.startswith("wasm32")

def is_library_emit(emit):
    """Returns True when `emit` produces a library artifact rather than an executable."""
    return emit in LIBRARY_EMITS

def is_ir_emit(emit):
    """Returns True when `emit` produces a sharded LLVM IR directory."""
    return emit == "ir"

def is_native_executable(target, emit):
    """Returns True when the target produces a runnable host executable."""
    return (not target) and emit in EXECUTABLE_EMITS

def can_use_sharded_ir(target, emit, release, any_allow_ffi):
    """Returns True when a release native executable can compile via sharded LLVM IR."""
    return bool(release) and is_native_executable(target, emit) and not bool(any_allow_ffi)

def default_output_name(name, target = "", out = ""):
    """Returns the output artifact filename for a Blood binary or WASM target."""
    if out:
        return out
    return name + (".wasm" if is_wasm_target(target) else "")

def manifest_entry(pkg_name, entry = "", emit = ""):
    """Returns the `entry` value written into `package.blood`."""
    if is_library_emit(emit):
        return ""
    return entry or "{}.main".format(pkg_name)

def build_entry(pkg_name, entry = "", emit = ""):
    """Returns the entry argument passed to `blood build`."""
    if entry:
        return entry
    return pkg_name if is_library_emit(emit) else "{}.main".format(pkg_name)

def wasm_ld_flags(ld_flags = None):
    """Returns linker flags for a WebAssembly cdylib, ensuring required exports."""
    flags = list(ld_flags or [])
    for required in WASM_REQUIRED_LD_FLAGS:
        if required not in flags:
            flags.append(required)
    return flags

def effective_allow_ffi(allow_ffi = False, ffi_symbols = None, ld_flags = None):
    """Returns True when the package requires FFI permissions."""
    return bool(allow_ffi) or bool(ffi_symbols) or bool(ld_flags)

def build_compiler_args(pkg_name, entry = "", target = "", emit = "", release = False):
    """Constructs the `blood build` subcommand arguments (excluding `-o`)."""
    args = [build_entry(pkg_name, entry = entry, emit = emit)]
    if target:
        args.extend(["--target", target])
    if emit:
        args.extend(["--emit", emit])
    if release:
        args.append("--release")
    elif is_native_executable(target, emit):
        args.append("--dev")
    return args

def cpu_env(cpu):
    """Returns the environment that makes `blood build` compile for `cpu` (empty for its default)."""
    return {"BLOOD_CPU": cpu} if cpu else {}

def lint_args(pkg_name, fix = False, dead = False, entries = None):
    """Constructs `blood lint` arguments scoped strictly to `pkg_name`.

    Passing `pkg_name` keeps `blood lint` from checking dependency packages in
    the same staged workspace. `entries` names live roots for dead-code analysis
    and is rejected unless `dead = True`.
    """
    entries = list(entries or [])
    if entries and not dead:
        fail("`entries` requires `dead = True`")
    args = []
    if fix:
        args.append("--fix")
    if dead:
        args.append("--dead")
        for entry in entries:
            args.extend(["--entry", entry])
    args.append(pkg_name)
    return args

def runner_args(
        blood_path,
        sysroot_path,
        spec_path,
        mode,
        out_path = "",
        extra_args = None,
        package_dir = None,
        cc = None):
    """Constructs the argument vector passed to the Blood runner.

    When `package_dir` is not None (including `""` for the root package), passes
    `--package-dir <package_dir>` so `blood-runner` exports `BLOOD_PACKAGE_ROOT`
    consistently under both test execution and direct `run` invocations. When
    `cc` is not None, passes `--cc <cc>` so direct runner invocations without a
    wrapper environment still honor an explicit C compiler.
    """
    args = [blood_path, sysroot_path, spec_path, mode, out_path]
    if package_dir != None:
        args.extend(["--package-dir", package_dir])
    if cc != None:
        args.extend(["--cc", cc])
    if extra_args:
        args.append("--")
        args.extend(extra_args)
    return args
