# rules-blood

Weld build rules for the Blood programming language.

## North Star

`rules-blood` makes the Blood programming language a first-class citizen in hermetic, multi-language Weld workspaces. Managed compiler toolchains and idiomatic build rules (`blood_library`, `blood_binary`, `blood_test`, `blood_lint`, `blood_lint_fix`, `blood_wasm`, and `blood_check_test`) provide reproducible, fine-grained, cached builds for both native executables and WebAssembly targets.

Build-system-agnostic Starlark logic lives in `starlark/` (compiler flags, generated manifests, source layout, releases, and the package catalog), backed by the thin Weld adapter in `rules/`.

## Architecture

| Directory | Role |
|---|---|
| `starlark/` | Pure-Starlark core: compiler flags, generated manifests, source layout, releases, and the package catalog |
| `rules/` | Weld adapter rules, default toolchain, and first-party package macros |
| `pkgs/` | Public targets for Blood's first-party packages (`@rules_blood//pkgs:<name>`) and the `bproto` code generator |
| `tools/` | The workspace-staging runner (`runner.blood`), bootstrapped directly with the downloaded Blood compiler |

## What You Need Installed

| To build | Requirement |
|---|---|
| Native targets | Clang 16 or newer (or an explicit `config = {"blood": {"cc": ...}}` / `BLOOD_CC` setting) |
| WebAssembly targets | A configured `wasm-ld` target (such as `@third_party//zig:wasm_ld`), explicit `BLOOD_WASM_LD`, or `wasm-ld` on `PATH` |

The Blood compiler itself (`0.0.22` for Linux x86-64/arm64 and macOS arm64) is downloaded at a pinned version. A copy in `~/.blood` is not used.

The Blood runner (`tools/runner.blood`) never probes host directories. Configure `wasm-ld` or Clang explicitly under `config = {"blood": ...}` in `WELD` (or `config(blood = {...})` in `.weld.local` for machine-local paths):

```python
repo(
    name = "my_app",
    config = {
        "blood": {
            # Hermetic Zig-bundled wasm-ld target (recommended for WebAssembly builds):
            "wasm_ld": "@third_party//zig:wasm_ld",
            # Or an explicit local path:
            # "wasm_ld": "/path/to/wasm-ld",
            # "cc": "/path/to/clang",
        },
    },
)
```

Values containing `//` are Weld executable targets (`@repo//pkg:target` or `@//pkg:target`), built automatically when needed. Workspaces that only build native Blood targets do not need a `config["blood"]["wasm_ld"]` setting.

On macOS, Apple's Clang cannot target WebAssembly. Install Homebrew's `llvm` and set `"cc": "/opt/homebrew/opt/llvm/bin/clang"`.

## Setup

`rules_blood` provides its own default Blood toolchain (`@rules_blood//rules:blood`), downloaded lazily using Weld's built-in platform constraints.

1. Add `rules_blood` to `WELD`:

   ```python
   repo(name = "my_app")

   git_dep(
       name = "rules_blood",
       url = "https://github.com/ravi-upadhyay-pi/rules-blood.git",
       rev = "<commit>",
   )
   ```

2. For WebAssembly builds, also add `third_party` and point `config["blood"]["wasm_ld"]` at `@third_party//zig:wasm_ld`:

   ```python
   repo(
       name = "my_app",
       config = {
           "blood": {
               "wasm_ld": "@third_party//zig:wasm_ld",
           },
       },
   )

   git_dep(
       name = "third_party",
       url = "https://github.com/ravi-upadhyay-pi/third-party.git",
       rev = "<commit>",
   )
   ```

3. To override the default Blood toolchain (for example, to pin a different release or point at a local compiler), declare a `blood_toolchain_download` or `blood_toolchain` target and set `config["blood"]["toolchain"]` in `WELD`:

   ```starlark
   # toolchains/BUILD
   load("@rules_blood//rules:toolchain.bzl", "blood_toolchain_download")

   blood_toolchain_download(name = "blood", version = "0.0.22")
   ```

   ```python
   repo(
       name = "my_app",
       config = {
           "blood": {
               "toolchain": "@//toolchains:blood",
           },
       },
   )
   ```

## Quick Start

```starlark
load("@rules_blood//rules:defs.bzl", "blood_binary", "blood_library", "blood_test")

blood_library(
    name = "greeter",
    srcs = ["greeter.blood"],
)

blood_binary(
    name = "hello",
    caps = ["Stdio"],
    srcs = ["hello.blood"],
    deps = [":greeter"],
)

blood_test(
    name = "greeter_test",
    srcs = ["greeter_tests.blood"],
    deps = [":greeter"],
)
```

Each target defines one Blood package named after the target unless `package_name` is set. `blood_binary` invokes `<package_name>.main` unless `entry` is overridden. The rules generate `package.blood` and `workspace.blood` directly from the build graph.

## Rules

Load the rules from `@rules_blood//rules:defs.bzl`:

| Rule | Description |
|---|---|
| `blood_library` | A package that other targets can depend on. Building it runs `blood check` unless `check = False`. |
| `blood_binary` | Compiles a runnable native executable, or another artifact when `target` or `emit` is set. |
| `blood_test` | Runs `blood test` on `srcs` and its transitive `deps` via `weld test`, and is also directly runnable via `weld run`. |
| `blood_lint` | Runs `blood lint` on `srcs` (scoped to this package, not transitive `deps`). |
| `blood_lint_fix` | Runnable target (`weld run`) that runs `blood lint --fix` on this package and writes fixes back to `srcs`. |
| `blood_wasm` | Compiles a `wasm32-unknown-unknown` `cdylib` `.wasm` module that exports linear memory (`--export-memory`). |
| `blood_check_test` | Runs `blood check` on a `blood_library` target (`pkg`) and its transitive `deps` as a test, without adding check overhead to consumers. |

### Shared Attributes

`blood_library`, `blood_binary`, `blood_test`, `blood_lint`, `blood_lint_fix`, and `blood_wasm` share these attributes:

| Attribute | Meaning |
|---|---|
| `srcs` | `.blood` source files or filtered directory targets belonging to this package. |
| `deps` | `blood_library` dependencies. |
| `package_name` | Blood package namespace. Defaults to the target name. |
| `caps` | Host services that the package may use, such as `["Fs", "Stdio"]`. The default is none. |
| `ffi_symbols` | C symbols imported or exported via FFI, including every `@export`. |
| `allow_ffi` | Permits FFI without enumerating individual symbols. |
| `ld_flags` | Extra linker flags passed under `ffi.common.Link`. |

`blood_binary`, `blood_test`, `blood_lint`, `blood_lint_fix`, and `blood_wasm` also accept `grants` (`Grant { ... }` entries for `workspace.blood`). `blood_test` also accepts `data` (files staged into the test workspace at their package-relative paths, e.g. `data = glob(["golden/**"])`) and exports `BLOOD_PACKAGE_ROOT` pointing at the target's source package directory under both `weld test` and `weld run`. `blood_lint` also accepts `dead` and `entries`. `blood_binary` and `blood_wasm` additionally accept `entry`, `out`, `release`, and `cpu`.

### Capabilities

Valid capability names are `Clock`, `Db`, `Env`, `Fs`, `Net`, `Process`, `Random`, `Scheduler`, `Stdio`, and `Tty`. A target must also list every capability required by its `deps`.

## Linting

```starlark
load("@rules_blood//rules:defs.bzl", "blood_lint", "blood_lint_fix")

blood_lint(
    name = "hello_lint",
    caps = ["Stdio"],
    srcs = ["hello.blood"],
    dead = True,
    entries = ["hello.main"],
    deps = [":greeter"],
)

blood_lint_fix(
    name = "hello_lint_fix",
    caps = ["Stdio"],
    srcs = ["hello.blood"],
    deps = [":greeter"],
)
```

```sh
weld run //my_app:hello_lint_fix
weld run //my_app:hello_lint_fix -- --dry-run
```

## WebAssembly

```starlark
load("@rules_blood//rules:defs.bzl", "blood_wasm")

blood_wasm(
    name = "app",
    srcs = ["app.blood"],
    ffi_symbols = ["app_step"],
    release = True,
)
```

Use `cpu = "-mno-simd128"` to disable WASM SIMD for older browsers, or `cpu = "generic"` for native binaries targeting older processors.

## First-Party Blood Packages

Depend on Blood's first-party packages directly as `@rules_blood//pkgs:<name>`. Sources are downloaded once via `http_archive` and filtered lazily via `ctx.actions.filtered_dir`:

```starlark
load("@rules_blood//rules:defs.bzl", "blood_binary")

blood_binary(
    name = "server",
    caps = ["Clock", "Fs", "Net", "Process", "Random", "Scheduler", "Stdio"],
    srcs = ["server.blood"],
    deps = [
        "@rules_blood//pkgs:bsqlite",
        "@rules_blood//pkgs:http",
    ],
)
```

`@rules_blood//pkgs:bproto` shares the same archive and exposes Blood's `.proto` code generator:

```sh
weld run @rules_blood//pkgs:bproto -- generate --proto-path protos --out generated api/user.proto
```

## Development

```sh
weld build //...
weld test //...
```
