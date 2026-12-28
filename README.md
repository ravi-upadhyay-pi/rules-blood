# rules-blood

Bazel and Buck2 build rules for the Blood programming language.

## North Star

`rules-blood` aims to make the Blood programming language a first-class citizen in hermetic, multi-language Bazel and Buck2 workspaces. By providing managed compiler toolchains and idiomatic build rules (`blood_library`, `blood_binary`, and `blood_test`), it enables reproducible, fine-grained, and aggressively cached builds for both native executables and WebAssembly targets.

To avoid duplicating compiler logic across build systems, the repository is designed around a shared, pure-Starlark core—handling compiler flags, target triples, module wiring, and toolchain metadata—backed by thin, idiomatic adapter layers for Bazel (Bzlmod) and Buck2. This allows Blood libraries, CLI tools, and browser-targeted WebAssembly applications to be built, tested, and composed seamlessly alongside Rust, TypeScript, and other targets in a single build graph.

## Architecture

| Directory | Role |
|---|---|
| `starlark/` | Logic shared by both build systems: compiler flags, generated manifests, source layout, releases, and the package catalog |
| `blood/` | Bazel rules, toolchain, and `@blood_pkgs` |
| `buck2/` | Buck2 rules, toolchain, and packages |
| `tools/` | The script that runs the compiler (`runner.sh`) and the live-reload server (`wasm_dev_server.py`) |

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

## What You Need Installed

| To build | Install |
|---|---|
| Anything | Clang 16 or newer |
| WebAssembly | `wasm-ld`, from LLVM's LLD (`apt install lld`, `dnf install lld`, or `brew install lld`) or a [rustup](https://rustup.rs) toolchain |
| With the Bazel dev server | Python 3.9 or newer |

The Blood compiler itself is downloaded at a pinned version. A copy in `~/.blood` is not used.

`wasm-ld` is looked for on the `PATH`, then in `~/.rustup`, `/usr/lib/llvm*`, and Homebrew. To choose the tools yourself:

| | `wasm-ld` | Clang |
|---|---|---|
| Bazel | `--action_env=BLOOD_WASM_LD=/path/to/wasm-ld` | `--action_env=BLOOD_CC=/path/to/clang` |
| Buck2 | `wasm_ld = /path/to/wasm-ld` | `cc = /path/to/clang` |

The Buck2 settings go under `[blood]` in the project's `.buckconfig`, or in `.buckconfig.local` if they are only for your machine.

On macOS, Apple's Clang cannot target WebAssembly. Install Homebrew's `llvm` and choose `/opt/homebrew/opt/llvm/bin/clang`.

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

Load the Bazel rules from `@rules_blood//blood:defs.bzl`:

| Rule | Description |
|---|---|
| `blood_library` | A package that other targets can depend on. Building it runs `blood check` unless `check = False`. |
| `blood_binary` | Compiles a runnable native executable, or another artifact when `target` or `emit` is set. |
| `blood_test` | Runs `blood test` on `srcs` and its transitive `deps`. |
| `blood_lint` | Runs `blood lint` on `srcs` (scoped to this package, not transitive `deps`). |
| `blood_lint_fix` | Runnable target (`bazel run` / `buck2 run`) that runs `blood lint --fix` on this package and writes fixes back to `srcs`. |
| `blood_wasm` | Compiles a `wasm32-unknown-unknown` `cdylib` `.wasm` module that exports linear memory (`--export-memory`). |
| `blood_wasm_dev_server` | Serves a `blood_wasm` target and static web assets over HTTP with SSE live reload on source edits. |

### Shared Attributes

`blood_library`, `blood_binary`, `blood_test`, `blood_lint`, `blood_lint_fix`, and `blood_wasm` share these attributes:

| Attribute | Meaning |
|---|---|
| `srcs` | `.blood` source files belonging to this package. |
| `deps` | `blood_library` dependencies. |
| `package_name` | Blood package namespace. Defaults to the target name. |
| `caps` | Capability names without leading dots (e.g. `["Fs", "Stdio"]`). Omit to leave unrestricted. |
| `ffi_symbols` | C symbols imported or exported via FFI, including every `@export`. |
| `allow_ffi` | Permits FFI without enumerating individual symbols. |
| `ld_flags` | Extra linker flags passed under `ffi.common.Link`. |

`blood_binary`, `blood_test`, `blood_lint`, `blood_lint_fix`, and `blood_wasm` also accept `grants` (a list of `Grant { ... }` entries for `workspace.blood`). `blood_lint` also accepts `dead` (`True` to enable dead-code analysis) and `entries` (entry symbols considered live when `dead = True`). `blood_binary` and `blood_wasm` additionally accept `entry`, `out` (custom output filename), `release` (`True` for optimized builds), and `cpu` (which processor features to use; see [Older Browsers and Processors](#older-browsers-and-processors)).

## Linting

`blood_lint` checks only the target's own `srcs` (leaving transitive `deps` unlinted). Set `dead = True` with `entries` to report unreachable definitions, and add `blood_lint_fix` to apply lint autofixes in place:

```starlark
load("@rules_blood//blood:defs.bzl", "blood_lint", "blood_lint_fix")

blood_lint(
    name = "hello_lint",
    srcs = ["hello.blood"],
    dead = True,
    entries = ["hello.main"],
    deps = [":greeter"],
)

blood_lint_fix(
    name = "hello_lint_fix",
    srcs = ["hello.blood"],
    deps = [":greeter"],
)
```

```sh
bazel run //my_app:hello_lint_fix
bazel run //my_app:hello_lint_fix -- --dry-run
buck2 run //my_app:hello_lint_fix -- --dry-run
```

`blood 0.0.22` does not ship a formatter yet; only `blood lint --fix` autofixes are available.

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

## Buck2

`blood_library`, `blood_binary`, `blood_test`, `blood_lint`, `blood_lint_fix`, and `blood_wasm` take the same attributes in Buck2. Load them from `@rules_blood//buck2:defs.bzl`.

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

3. To use Blood's first-party packages, declare them in a directory of your choice. Each becomes a target, such as `//third_party/blood:math`:

   ```starlark
   # third_party/blood/BUCK
   load("@rules_blood//buck2:pkgs.bzl", "blood_packages_download")

   blood_packages_download(name = "blood_packages")
   ```

To override the default Blood toolchain (for example, to pin a different release or point at a local compiler), declare a `blood_toolchain_download` or `blood_toolchain` target and set `[blood] toolchain` to its cell-qualified label in the root `.buckconfig`:

```starlark
# toolchains/BUCK
load("@rules_blood//buck2:toolchain.bzl", "blood_toolchain_download")

blood_toolchain_download(name = "blood", version = "0.0.22")
```

```ini
[blood]
toolchain = toolchains//:blood
```

A `blood_wasm` target has one output, the `.wasm` file, so it can be used wherever a rule takes a source file. There is no Buck2 version of `blood_wasm_dev_server`.

## Development

Run the tests in both build systems:

```sh
bazel test //...
buck2 build //... && buck2 test //...
```
