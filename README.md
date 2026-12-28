# rules-blood

Bazel and Buck2 build rules for the Blood programming language.

## North Star

`rules-blood` aims to make the Blood programming language a first-class citizen in hermetic, multi-language Bazel and Buck2 workspaces. By providing managed compiler toolchains and idiomatic build rules (`blood_library`, `blood_binary`, and `blood_test`), it enables reproducible, fine-grained, and aggressively cached builds for both native executables and WebAssembly targets.

To avoid duplicating compiler logic across build systems, the repository is designed around a shared, pure-Starlark core—handling compiler flags, target triples, module wiring, and toolchain metadata—backed by thin, idiomatic adapter layers for Bazel (Bzlmod) and Buck2. This allows Blood libraries, CLI tools, and browser-targeted WebAssembly applications to be built, tested, and composed seamlessly alongside Rust, TypeScript, and other targets in a single build graph.
