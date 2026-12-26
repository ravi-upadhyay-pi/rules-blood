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

"""Pure-Starlark Blood target triples, emit modes, and compiler flag builders."""

TARGET_WASM32 = "wasm32-unknown-unknown"
VALID_EMITS = ("", "exe", "dylib", "cdylib", "staticlib", "ir")
EXECUTABLE_EMITS = ("", "exe")
LIBRARY_EMITS = ("cdylib", "dylib", "staticlib")
WASM_REQUIRED_LD_FLAGS = ("--export-memory",)

def is_wasm_target(target):
    """Returns True when `target` selects a WebAssembly compilation target."""
    return bool(target) and target.startswith("wasm32")

def is_library_emit(emit):
    """Returns True when `emit` produces a library artifact rather than an executable."""
    return emit in LIBRARY_EMITS

def validate_emit(emit):
    """Validates `emit` against `VALID_EMITS`, failing if unsupported."""
    if emit not in VALID_EMITS:
        fail("Unsupported Blood emit {!r}; expected one of {}".format(emit, list(VALID_EMITS)))
    return emit

def is_native_executable(target, emit):
    """Returns True when the target produces a runnable host executable."""
    return (not target) and emit in EXECUTABLE_EMITS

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
    return args

def runner_args(blood_path, sysroot_path, spec_path, mode, out_path = "", extra_args = None):
    """Constructs the argument vector passed to `tools/runner.sh`."""
    args = [blood_path, sysroot_path, spec_path, mode, out_path]
    if extra_args:
        args.append("--")
        args.extend(extra_args)
    return args
