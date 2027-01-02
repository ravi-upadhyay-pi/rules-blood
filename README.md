# rules-blood

Native Weldlang build rules for the Blood programming language.

## Overview

`rules-blood` provides reproducible, cached Weld build rules (`blood_library`, `blood_binary`, `blood_wasm`, `blood_test`, `blood_lint`, `blood_lint_fix`, and `blood_check_test`) for Blood packages, including:

- Pinned Blood compiler toolchain downloads (`0.0.22` for Linux x86-64/arm64 and macOS arm64), reusing `BloodInfo` from `weld_rules` (`@weld_rules//rules/blood:defs.weld`).
- Sharded LLVM IR compilation via `ctx.actions.dynamic` for release native executables without FFI (and `emit: "ir"` with a `manifest` subtarget).
- Batched semantic-cone incremental tests via `ctx.actions.map`, while keeping `RunInfo` so tests also run via `weld run`.
- Lazy first-party Blood package targets (`@rules_blood//pkgs:<name>`) and the `bproto` code generator.

## Architecture

| Directory | Role |
|---|---|
| `rules/defs.weld` | Core rules (`blood_library`, `blood_binary`, `blood_wasm`, `blood_test`, `blood_lint`, `blood_lint_fix`, `blood_check_test`) and `compile_and_link_ir` dynamic callback |
| `rules/toolchain.weld` | Toolchain rules (`blood_toolchain`, `blood_toolchain_download`, `blood_runner`), wrapping `weld_rules`'s `BloodInfo` |
| `rules/package.weld` | Pure Weldlang manifest rendering (`package.blood`, `workspace.blood`) and staging helpers |
| `rules/targets.weld` | Pure Weldlang target/emit/compiler/runner flag builders |
| `rules/pkgs.weld`, `pkgs/` | First-party Blood package catalog (`@rules_blood//pkgs:<name>`) and `bproto` |
| `tools/runner.blood` | Workspace-staging runner and IR manifest parser (`ir-manifest` JSON mode) |

## Setup

Add `rules_blood` to your root `BUILD` (alias-form `load` works with Weld 0.3.0 and newer):

```text
repo(name: "my_app")

git_dep("rules_blood", "https://github.com/ravi-upadhyay-pi/rules-blood.git", branch: "main")
```

Load the rules in a package `BUILD`:

```text
load("@rules_blood//rules:defs.weld", blood)

blood.blood_library(
    name: "greeter",
    srcs: ["greeter.blood"],
)

blood.blood_binary(
    name: "hello",
    caps: ["Stdio"],
    srcs: ["hello.blood"],
    deps: [":greeter"],
)

blood.blood_test(
    name: "greeter_test",
    srcs: ["greeter_tests.blood"],
    deps: [":greeter"],
)
```

Each target defines one Blood package named after the target unless `package_name` is set. `blood_binary` invokes `<package_name>.main` unless `entry` is overridden.

### Configuration

Configure tool overrides under `config: { blood: { ... } }` in root `BUILD` (or `config({ blood: { ... } })` in `.weld.local`):

| Key | Purpose |
|---|---|
| `toolchain` | Override default toolchain target (defaults to `@rules_blood//rules:blood`) |
| `cc` / `cc_dep` | Explicit C compiler path or runnable target |
| `wasm_ld` / `wasm_ld_dep` | Explicit `wasm-ld` path or runnable target (only needed for WebAssembly builds) |

For local development against an uncommitted `weld` checkout:

```sh
weld --override weld_rules=/path/to/weld build //...
weld --override weld_rules=/path/to/weld test //...
```

## Rules

| Rule | Description |
|---|---|
| `blood_library` | Library package; runs `blood check` unless `check: false` (exposes `[check]` subtarget). |
| `blood_binary` | Native executable, or another artifact when `target` / `emit` is set (`emit: "ir"` exposes `[manifest]`). |
| `blood_wasm` | `wasm32-unknown-unknown` `cdylib` `.wasm` module exporting linear memory (`--export-memory`). |
| `blood_test` | Batched mapped test (`ctx.actions.map`) with `data`, `BLOOD_PACKAGE_ROOT`, and `RunInfo`. |
| `blood_lint` | Scoped `blood lint` (`dead`, `entries`). |
| `blood_lint_fix` | Runnable (`weld run`) applying `blood lint --fix` back to `srcs`. |
| `blood_check_test` | Runs `blood check` on a `blood_library` target (`pkg`) as a test. |

Shared attributes: `srcs`, `deps`, `package_name`, `caps`, `ffi_symbols`, `allow_ffi`, `ld_flags`.
Valid capabilities: `Clock`, `Db`, `Env`, `Fs`, `Net`, `Process`, `Random`, `Scheduler`, `Stdio`, `Tty`.

## First-Party Packages

Depend on Blood's first-party packages as `@rules_blood//pkgs:<name>` (`abi`, `audio`, `audio_sfx`, `bsqlite`, `color`, `grpc`, `http`, `image`, `lz4`, `materials`, `math`, `motion`, `noise`, `proto`, `proto_gen`, `schedule`, `shader`, `svg`, `timeline`, `tls`, `tls_io`, `ui`, `ui_authority`, `ui_doc`, `ui_handoff`, `ui_render_plan`, `ui_tokens`, `ui_web`, `verify`, `xml`) and `@rules_blood//pkgs:bproto`.

## Development

```sh
weld build //...
weld test //...
```
