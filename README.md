# rules-blood

Bazel and Buck2 build rules for the Blood programming language.

## North Star

`rules-blood` aims to make the Blood programming language a first-class citizen in hermetic, multi-language Bazel and Buck2 workspaces. By providing managed compiler toolchains and idiomatic build rules (`blood_library`, `blood_binary`, and `blood_test`), it enables reproducible, fine-grained, and aggressively cached builds for both native executables and WebAssembly targets.

To avoid duplicating compiler logic across build systems, the repository is designed around a shared, pure-Starlark core—handling compiler flags, target triples, module wiring, and toolchain metadata—backed by thin, idiomatic adapter layers for Bazel (Bzlmod) and Buck2. This allows Blood libraries, CLI tools, and browser-targeted WebAssembly applications to be built, tested, and composed seamlessly alongside Rust, TypeScript, and other targets in a single build graph.

## Architecture

| Directory | Role |
|---|---|
| `starlark/` | Logic shared by both build systems: compiler flags, generated manifests, source layout, releases, and the package catalog |
| `bazel/` | Bazel rules, toolchain, and `@blood_pkgs` |
| `buck2/` | Buck2 rules, default toolchain, and first-party packages |
| `pkgs/` | Public Buck2 targets for Blood's first-party packages (`@rules_blood//pkgs:<name>`) and the `bproto` code generator |
| `tools/` | The workspace-staging runner (`runner.blood`), bootstrapped with the downloaded Blood compiler |

## What You Need Installed

| To build | Requirement |
|---|---|
| Native targets | Clang 16 or newer (or an explicit `[blood] cc` / `BLOOD_CC` setting) |
| WebAssembly targets | A configured `wasm-ld` target (such as `third_party//zig:wasm_ld`), explicit `BLOOD_WASM_LD`, or `wasm-ld` on `PATH` |

The Blood compiler itself (`0.0.22` for Linux x86-64/arm64 and macOS arm64) is downloaded at a pinned version. A copy in `~/.blood` is not used.

The Blood runner (`tools/runner.blood`) never probes host directories (`~/.rustup`, `/usr/lib/llvm*`, or Homebrew). To configure `wasm-ld` or Clang explicitly in Buck2, set them under `[blood]` in `.buckconfig` (or `.buckconfig.local` for machine-local paths):

```ini
[blood]
# Hermetic Zig-bundled wasm-ld target (recommended for WebAssembly builds):
wasm_ld = third_party//zig:wasm_ld
# Or an explicit local path:
# wasm_ld = /path/to/wasm-ld
# cc = /path/to/clang
```

Values containing `//` are Buck2 executable targets, built automatically when needed. They must start with a cell name, such as `third_party//zig:wasm_ld` or `root//tools:clang`. Workspaces that only build native Blood targets do not need a `third_party` cell or a `[blood] wasm_ld` setting. In Bazel, pass `--action_env=BLOOD_WASM_LD=/path/to/wasm-ld` or `--action_env=BLOOD_CC=/path/to/clang` if the tools are not on `PATH`.

On macOS, Apple's Clang cannot target WebAssembly. Install Homebrew's `llvm` and set `cc = /opt/homebrew/opt/llvm/bin/clang`.

## Buck2 Setup

`rules_blood` provides its own default Blood toolchain (`@rules_blood//buck2:blood`), downloaded lazily for your machine, so no `toolchains/BUCK` file is needed.

1. Run `buck2 init` if the project does not use Buck2 yet. It sets up the prelude and an execution platform. (If the project does not declare a `toolchains` cell for other languages, add `toolchains = none` under `[cell_aliases]` to satisfy the Buck2 prelude.)
2. Add `rules_blood` to `.buckconfig`:

   ```ini
   [cells]
   rules_blood = rules_blood

   [external_cells]
   rules_blood = git

   [external_cell_rules_blood]
   git_origin = https://github.com/ravi-upadhyay-pi/rules-blood.git
   commit_hash = <commit>
   ```

3. For WebAssembly builds, add the `third_party` cell and point `[blood] wasm_ld` at `third_party//zig:wasm_ld`:

   ```ini
   [cells]
   third_party = third_party

   [external_cells]
   third_party = git

   [external_cell_third_party]
   git_origin = https://github.com/ravi-upadhyay-pi/third-party.git
   commit_hash = <commit>

   [blood]
   wasm_ld = third_party//zig:wasm_ld
   ```

4. To override the default Blood toolchain (for example, to pin a different release or point at a local compiler), declare a `blood_toolchain_download` or `blood_toolchain` target and set `[blood] toolchain` to its cell-qualified label in the root `.buckconfig`:

   ```starlark
   # toolchains/BUCK
   load("@rules_blood//buck2:toolchain.bzl", "blood_toolchain_download")

   blood_toolchain_download(name = "blood", version = "0.0.22")
   ```

   ```ini
   [blood]
   toolchain = toolchains//:blood
   ```

## Quick Start

```starlark
load("@rules_blood//buck2:defs.bzl", "blood_binary", "blood_library", "blood_test")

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

Each target defines one Blood package named after the target unless `package_name` is set. `blood_binary` invokes `<package_name>.main` unless `entry` is overridden. You do not need to author `package.blood` or `workspace.blood`; the rules generate them from the build graph.

## Rules

Load the Buck2 rules from `@rules_blood//buck2:defs.bzl`:

| Rule | Description |
|---|---|
| `blood_library` | A package that other targets can depend on. Building it runs `blood check` unless `check = False`. |
| `blood_binary` | Compiles a runnable native executable, or another artifact when `target` or `emit` is set. |
| `blood_test` | Runs `blood test` on `srcs` and its transitive `deps` via `buck2 test`, and is also directly runnable via `buck2 run`. |
| `blood_lint` | Runs `blood lint` on `srcs` (scoped to this package, not transitive `deps`). |
| `blood_lint_fix` | Runnable target (`buck2 run`) that runs `blood lint --fix` on this package and writes fixes back to `srcs`. |
| `blood_wasm` | Compiles a `wasm32-unknown-unknown` `cdylib` `.wasm` module that exports linear memory (`--export-memory`). |
| `blood_check_test` | Runs `blood check` on a `blood_library` target (`pkg`) and its transitive `deps` as a test, without adding check overhead to consumers. |

### Shared Attributes

`blood_library`, `blood_binary`, `blood_test`, `blood_lint`, `blood_lint_fix`, and `blood_wasm` share these attributes:

| Attribute | Meaning |
|---|---|
| `srcs` | `.blood` source files belonging to this package. |
| `deps` | `blood_library` dependencies. |
| `package_name` | Blood package namespace. Defaults to the target name. |
| `caps` | Host services that the package may use, such as `["Fs", "Stdio"]`. The default is none. See [Capabilities](#capabilities). |
| `ffi_symbols` | C symbols imported or exported via FFI, including every `@export`. |
| `allow_ffi` | Permits FFI without enumerating individual symbols. |
| `ld_flags` | Extra linker flags passed under `ffi.common.Link`. |

`blood_binary`, `blood_test`, `blood_lint`, `blood_lint_fix`, and `blood_wasm` also accept `grants` (a list of `Grant { ... }` entries for `workspace.blood`). `blood_test` also accepts `data` (files staged into the test workspace at their package-relative paths, e.g. `data = glob(["golden/**"])`) and exports `BLOOD_PACKAGE_ROOT` pointing at the target's source package directory under both `buck2 test` and `buck2 run` (for workflows such as in-place golden updates via `UPDATE_GOLDENS=1 buck2 run //:test`). `blood_lint` also accepts `dead` (`True` to enable dead-code analysis) and `entries` (entry symbols considered live when `dead = True`). `blood_binary` and `blood_wasm` additionally accept `entry`, `out` (custom output filename), `release` (`True` for optimized builds), and `cpu` (which processor features to use; see [Older Browsers and Processors](#older-browsers-and-processors)).

### Capabilities

A Blood package can use a host service, such as the file system, only if its target lists that service in `caps`. This applies to tests too. The valid names are `Clock`, `Db`, `Env`, `Fs`, `Net`, `Process`, `Random`, `Scheduler`, `Stdio`, and `Tty`. Providing `std.sys.Host` to code that reads its arguments, files, and output streams, for example, needs `["Env", "Fs", "Stdio"]`.

A target must also list what its `deps` list. Otherwise, the compiler names the dependency and the missing capability.

## Linting

`blood_lint` checks only the target's own `srcs` (leaving transitive `deps` unlinted). Set `dead = True` with `entries` to report unreachable definitions, and add `blood_lint_fix` to apply lint autofixes in place:

```starlark
load("@rules_blood//buck2:defs.bzl", "blood_lint", "blood_lint_fix")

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
buck2 run //my_app:hello_lint_fix
buck2 run //my_app:hello_lint_fix -- --dry-run
```

`blood 0.0.22` does not ship a formatter yet; only `blood lint --fix` autofixes are available.

## WebAssembly

List every `@export` symbol in `ffi_symbols`:

```starlark
load("@rules_blood//buck2:defs.bzl", "blood_wasm")

blood_wasm(
    name = "app",
    srcs = ["app.blood"],
    ffi_symbols = ["app_step"],
    release = True,
)
```

```blood
namespace app

@export("app_step")
pub fn app_step(dt: f32, mut out: [f32]) -> i32 {
    if out.len() < 1 { return -1 }
    out[0] = dt
    0
}
```

In JavaScript, a Blood slice such as `mut out: [f32]` is passed as two arguments—pointer and length—allocated through the module's `blood_alloc(bytes, 16)` export. A `blood_wasm` target has one output, the `.wasm` file, so it can be used wherever a rule takes a source file.

### Older Browsers and Processors

Blood's WebAssembly uses SIMD instructions by default, which Safari supports from version 16.4. To support older browsers, turn them off:

```starlark
blood_wasm(
    name = "app",
    srcs = ["app.blood"],
    cpu = "-mno-simd128",
)
```

For a `blood_binary` that has to run on older processors, use `cpu = "generic"`. The value is passed to the compiler as `BLOOD_CPU`.

## First-Party Blood Packages

In Buck2, depend on Blood's first-party packages directly as `@rules_blood//pkgs:<name>`. Their sources are downloaded only when a target needs one:

```starlark
load("@rules_blood//buck2:defs.bzl", "blood_binary")

blood_binary(
    name = "server",
    # Everything that `bsqlite` and `http` may use.
    caps = ["Clock", "Fs", "Net", "Process", "Random", "Scheduler", "Stdio"],
    srcs = ["server.blood"],
    deps = [
        "@rules_blood//pkgs:bsqlite",
        "@rules_blood//pkgs:http",
    ],
)
```

| Target | Package |
|---|---|
| `math` | Vectors, matrices, quaternions, and transforms |
| `motion` | Springs and easing curves |
| `noise` | Seeded procedural noise |
| `materials` | Physical materials with procedural surfaces |
| `timeline` | Frame, shutter, and edit timing |
| `color` | Color spaces, corrections, and LUTs |
| `shader` | WGSL fragment shaders that also run on the CPU |
| `svg`, `xml` | SVG rendering and its XML scanner |
| `image` | Image decoding, resizing, and encoding |
| `audio`, `audio_sfx` | Sound synthesis and built-in effects |
| `ui`, `ui_web` | The `ui` toolkit and browser adapter for `blood_wasm` targets |
| `bsqlite` | SQLite 3 reader, transaction engine, and WAL writer |
| `http` | HTTP/1.1 and HTTP/2 clients and servers (TLS and cryptography are early pre-alpha and unaudited upstream) |
| `tls`, `tls_io` | TLS 1.3 and its non-blocking network streams (early pre-alpha and unaudited upstream) |
| `schedule` | Composable retry and repeat schedules |
| `proto`, `proto_gen` | Protobuf wire codecs, and the library behind the `bproto` code generator |
| `grpc` | gRPC clients and servers over `http` (TLS and cryptography are early pre-alpha and unaudited upstream) |
| `lz4` | LZ4 compression and decompression |
| `verify` | Property-based tests and model checking, for use in `blood_test` |
| `abi`, `ui_authority`, `ui_doc`, `ui_handoff`, `ui_render_plan`, `ui_tokens` | Sub-packages underlying `ui` |

`@rules_blood//pkgs:bproto` is Blood's code generator for `.proto` files. In Buck2 it reuses the same downloaded source archive as the first-party packages and extracts only `apps/bproto` when needed. Use it as a tool in your own rules, or run it directly:

```sh
buck2 run rules_blood//pkgs:bproto -- generate --proto-path protos --out generated api/user.proto
```

## Bazel (Bzlmod) Setup

Add `rules_blood` to `MODULE.bazel` and register the pinned Blood toolchain (`0.0.22` for Linux x86-64/arm64 and macOS arm64):

```starlark
bazel_dep(name = "rules_blood", version = "0.1.0")
git_override(
    module_name = "rules_blood",
    commit = "<commit>",
    remote = "https://github.com/ravi-upadhyay-pi/rules-blood.git",
)

blood = use_extension("@rules_blood//bazel:extensions.bzl", "blood")
blood.toolchain(version = "0.0.22")
use_repo(blood, "blood_pkgs", "blood_toolchains")
register_toolchains("@blood_toolchains//:all")
```

Load the Bazel rules from `@rules_blood//bazel:defs.bzl`. External Bazel consumers depend on Blood's first-party libraries via `@blood_pkgs//:<name>` (with browser host assets `ui/web/js/*.js` and `ui/linux/shaders.wgsl.inc` under `@blood_pkgs`). Inside this repository, `pkgs/BUILD.bazel` aliases `//pkgs:<name>` to `@blood_pkgs//:<name>` so the shared test fixture uses the same labels in both build systems; those aliases are not usable from external Bazel workspaces while `MODULE.bazel` marks `blood_pkgs` as a dev dependency.

### Buck2 vs Bazel Differences

Shared public rules accept the same attribute names and defaults in both build systems. Inherent platform differences:

| Area | Buck2 | Bazel |
|---|---|---|
| `srcs` | Files or directories (used by `//pkgs:*`) | `.blood` files only (`allow_files = [".blood"]`) |
| `blood_library` `check = True` | Runs on direct `buck2 build`, skipped on consumers | Validation action runs on direct build and on consumers (unless `--norun_validations`) |
| `blood_binary` / `blood_lint` | Direct `rule(...)`s | Macro wrappers (required for static `executable` and `*_test` naming; `target`/`emit` cannot be `select()`ed) |
| `BloodWasmInfo.srcs` | `list` | `depset[File]` |
| `blood_test` `data` | Staged at `f.short_path` | Staged at package-relative path (falls back to `f.basename` for external/cross-package files) |
| `blood_test` / `blood_lint` `size` | Not applicable | Standard Bazel test attribute |
| `blood_lint_fix` writeback | Filters `src.is_source` | Filters `src.is_source` and excludes external repos (`../`) |
| First-party labels (external consumers) | `@rules_blood//pkgs:<name>` | `@blood_pkgs//:<name>` (in-repo tests also use `//pkgs:<name>` aliases) |
| `wasm-ld` | Hermetic `third_party//zig:wasm_ld` via `[blood] wasm_ld` | `PATH` or `--action_env=BLOOD_WASM_LD=/path/to/wasm-ld` (CI uses `mlugg/setup-zig` `0.17.1` with `tools/zig_wasm_ld.sh`) |

## Development

Run the tests in Buck2 and Bazel (both include `*_pkg_check` targets running `blood check` on every exposed first-party package without adding check overhead to ordinary consumers):

```sh
buck2 build //... && buck2 test //...
bazel test --action_env=BLOOD_WASM_LD=/path/to/wasm-ld //...
```
