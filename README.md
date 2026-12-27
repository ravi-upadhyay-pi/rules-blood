# rules-blood

Bazel and Buck2 build rules for the Blood programming language.

## North Star

`rules-blood` aims to make the Blood programming language a first-class citizen in hermetic, multi-language Bazel and Buck2 workspaces. By providing managed compiler toolchains and idiomatic build rules (`blood_library`, `blood_binary`, and `blood_test`), it enables reproducible, fine-grained, and aggressively cached builds for both native executables and WebAssembly targets.

To avoid duplicating compiler logic across build systems, the repository is designed around a shared, pure-Starlark core—handling compiler flags, target triples, module wiring, and toolchain metadata—backed by thin, idiomatic adapter layers for Bazel (Bzlmod) and Buck2. This allows Blood libraries, CLI tools, and browser-targeted WebAssembly applications to be built, tested, and composed seamlessly alongside Rust, TypeScript, and other targets in a single build graph.

## Architecture

| Directory | Role |
|---|---|
| `starlark/` | Pure-Starlark core shared by Bazel and Buck2 (zero build-system globals): compiler flags, target triples, manifest/workspace rendering, staging specs, toolchain metadata, and first-party package catalog. |
| `blood/` | Thin Bazel (Bzlmod) adapter: `blood_library`, `blood_binary`, `blood_test`, `blood_wasm`, `blood_wasm_dev_server`, toolchain rules, and `@blood_pkgs`. |
| `buck2/` | Thin Buck2 adapter reusing `//starlark`: `blood_library`, `blood_binary`, `blood_test`, `blood_wasm`, `blood_toolchain`, and `blood_packages_download`. |
| `tools/` | Build-system-agnostic runtime helpers: workspace staging runner (`runner.sh`) and WASM live-reload dev server (`wasm_dev_server.py`). |

## Bazel (Bzlmod) Setup

Add `rules_blood` to `MODULE.bazel` and register the pinned Blood toolchain (`0.0.22` for Linux x86-64/arm64 and macOS arm64):

```starlark
bazel_dep(name = "rules_blood", version = "0.1.0")
git_override(
    module_name = "rules_blood",
    commit = "<commit>",
    remote = "https://github.com/ravi-upadhyay-pi/rules-blood.git",
)

blood = use_extension("@rules_blood//blood:extensions.bzl", "blood")
blood.toolchain(version = "0.0.22")
use_repo(blood, "blood_pkgs", "blood_toolchains")
register_toolchains("@blood_toolchains//:all")
```

### Host Prerequisites

| To build | Install |
|---|---|
| Anything | Clang 16 or newer |
| WebAssembly | `wasm-ld`, from LLVM's LLD (`apt install lld`, `dnf install lld`, or `brew install lld`) |
| With the dev server | Python 3.9 or newer |

For WebAssembly builds, `tools/runner.sh` locates `wasm-ld` in this order:

1. `BLOOD_WASM_LD`, if passed via `--action_env=BLOOD_WASM_LD=/path/to/wasm-ld`
2. `PATH`
3. Rust toolchains under `~/.rustup`, `/usr/lib/llvm*`, and Homebrew
4. A plain `lld` or `rust-lld` invoked through a `wasm-ld` symlink

On macOS, Apple's Clang cannot target WebAssembly. Install Homebrew's `llvm` and pass `--action_env=BLOOD_CC=/opt/homebrew/opt/llvm/bin/clang`.

## Quick Start

```starlark
load("@rules_blood//blood:defs.bzl", "blood_binary", "blood_library", "blood_test")

blood_library(
    name = "greeter",
    srcs = ["greeter.blood"],
)

blood_binary(
    name = "hello",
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

Load all Bazel rules from `@rules_blood//blood:defs.bzl`:

| Rule | Description |
|---|---|
| `blood_library` | Transparent library that collects transitive Blood sources and manifests. Runs `blood check` as a Bazel validation action unless `check = False`. |
| `blood_binary` | Compiles a runnable native executable, or another artifact when `target` or `emit` is set. |
| `blood_test` | Runs `blood test` on `srcs` and its transitive `deps`. |
| `blood_wasm` | Compiles a `wasm32-unknown-unknown` `cdylib` `.wasm` module that exports linear memory (`--export-memory`). |
| `blood_wasm_dev_server` | Serves a `blood_wasm` target and static web assets over HTTP with SSE live reload on source edits. |

### Shared Attributes

`blood_library`, `blood_binary`, `blood_test`, and `blood_wasm` share these attributes:

| Attribute | Meaning |
|---|---|
| `srcs` | `.blood` source files belonging to this package. |
| `deps` | `blood_library` dependencies. |
| `package_name` | Blood package namespace. Defaults to the target name. |
| `caps` | Capability names without leading dots (e.g. `["Fs", "Stdio"]`). Omit to leave unrestricted. |
| `ffi_symbols` | C symbols imported or exported via FFI, including every `@export`. |
| `allow_ffi` | Permits FFI without enumerating individual symbols. |
| `ld_flags` | Extra linker flags passed under `ffi.common.Link`. |

`blood_binary`, `blood_test`, and `blood_wasm` also accept `grants` (a list of `Grant { ... }` entries for `workspace.blood`). `blood_binary` and `blood_wasm` additionally accept `entry`, `out` (custom output filename), and `release` (`True` for optimized builds).

## WebAssembly

List every `@export` symbol in `ffi_symbols`:

```starlark
load("@rules_blood//blood:defs.bzl", "blood_wasm")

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

In JavaScript, a Blood slice such as `mut out: [f32]` is passed as two arguments—pointer and length—allocated through the module's `blood_alloc(bytes, 16)` export.

## Dev Server (`blood_wasm_dev_server`)

```starlark
load("@rules_blood//blood:defs.bzl", "blood_wasm_dev_server")

blood_wasm_dev_server(
    name = "dev",
    assets = ["@blood_pkgs//:ui/web/js/host.js"],
    files = {
        "index.html": "index.html",
        "main.js": "main.js",
    },
    wasm = ":app",
    wasm_name = "app.wasm",
)
```

```sh
bazel run //my_app:dev
bazel run //my_app:dev -- --port 9000 --host 127.0.0.1
```

By default the server listens on `0.0.0.0:8080`. Pass `--host 127.0.0.1` to bind locally.

When a watched file changes:

- **Static web assets** trigger an immediate page reload over SSE.
- **`.blood`, `.bzl`, or `BUILD` files** run an incremental `bazel build` of the `wasm` target and then reload.
- **Build failures** display compiler diagnostics in an overlay while continuing to serve the last good `.wasm` module until fixed.

### Served Paths

| Attribute | Served at |
|---|---|
| `files` | The explicit URL path specified in the dict |
| `assets` (same package) | Path relative to the current package |
| `assets` (other workspace package) | Path relative to the workspace root |
| `assets` (external repository) | Path inside that repository so relative ES module imports resolve |

### Controlling Incremental Rebuilds

The dev server resolves the Bazel executable in this order: `--bazel`, `$BAZEL`, then `bazel` or `bazelisk` on `PATH`:

```sh
bazel run //my_app:dev -- --bazel=bazelisk
BAZEL=bazelisk bazelisk run //my_app:dev
```

Pass build flags such as `-c opt` in `bazel_flags` or `$BLOOD_BAZEL_FLAGS` so incremental rebuilds match the launch configuration.

### Custom Reload Handling

Before reloading the page, the injected client dispatches a cancelable `blood:reload` event:

```js
window.addEventListener('blood:reload', (event) => {
  event.preventDefault();
  swapModule();
});
```

`/__blood_status` returns the current build revision, client count, and error state as JSON.

## First-Party Blood Packages (`@blood_pkgs`)

The Bzlmod extension exposes Blood's first-party packages at the pinned compiler version (downloaded lazily on first reference):

```starlark
deps = [
    "@blood_pkgs//:math",
    "@blood_pkgs//:motion",
]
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
| `abi`, `ui_authority`, `ui_doc`, `ui_handoff`, `ui_render_plan`, `ui_tokens` | Sub-packages underlying `ui` |

`@blood_pkgs` also exports the browser host ES modules (`ui/web/js/*.js`) and WGSL shader (`ui/linux/shaders.wgsl.inc`) for use in `blood_wasm_dev_server`.

## Buck2 Usage

The Buck2 adapter in `//buck2` shares the exact same pure-Starlark core (`//starlark`) and runner (`//tools:runner.sh`):

```starlark
# toolchains/BUCK
load("@rules_blood//buck2:toolchain.bzl", "blood_toolchain_download")

blood_toolchain_download(
    name = "blood",
    platform = "linux-x86_64",
    version = "0.0.22",
)
```

```starlark
# app/BUCK
load("@rules_blood//buck2:defs.bzl", "blood_binary", "blood_library", "blood_test", "blood_wasm")

blood_library(
    name = "greeter",
    srcs = ["greeter.blood"],
)

blood_binary(
    name = "hello",
    srcs = ["hello.blood"],
    deps = [":greeter"],
)

blood_test(
    name = "greeter_test",
    srcs = ["greeter_tests.blood"],
    deps = [":greeter"],
)
```

Blood's first-party packages work in Buck2 too. Each one becomes a target, such as `//third_party/blood:math`, and the archive is downloaded on first use:

```starlark
# third_party/blood/BUCK
load("@rules_blood//buck2:pkgs.bzl", "blood_packages_download")

blood_packages_download(name = "blood_packages")
```

The project needs the Buck2 prelude, an execution platform, and cells named `rules_blood` and `toolchains`; `buck2 init` writes the first two. WebAssembly targets also need `wasm-ld`, which is found on the `PATH` or in a Rust toolchain installed with `rustup`.

## Development

Run the full Bazel test suite (pure-Starlark core tests, purity checks, native/WASM builds, `blood_test` targets, `runner.sh` linker resolution tests, and live-reload dev server tests):

```sh
bazel test //...
```
