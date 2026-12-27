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

"""Buck2 adapter for Blood compiler toolchains reusing `//starlark:toolchain.bzl`."""

load(
    "//starlark:toolchain.bzl",
    "COMPILER_RELPATH",
    "DEFAULT_BLOOD_REPO",
    "DEFAULT_BLOOD_VERSION",
    "SYSROOT_RELPATH",
    "resolve_toolchain_checksums",
    "toolchain_download_url",
)

BloodToolchainInfo = provider(
    doc = "Resolved Blood compiler toolchain artifacts for Buck2 actions.",
    fields = [
        "blood",
        "env",
        "std_store",
        "sysroot",
        "version",
    ],
)

def _blood_toolchain_impl(ctx):
    host_tools = {
        "BLOOD_CC": ctx.attrs.cc,
        "BLOOD_WASM_LD": ctx.attrs.wasm_ld,
    }
    return [
        DefaultInfo(),
        BloodToolchainInfo(
            blood = ctx.attrs.blood,
            env = {name: path for name, path in host_tools.items() if path},
            std_store = ctx.attrs.std_store,
            sysroot = ctx.attrs.sysroot,
            version = ctx.attrs.version,
        ),
    ]

blood_toolchain = rule(
    doc = "A Blood compiler, and the host's `clang` (`cc`) and `wasm-ld` if they are not to be searched for.",
    impl = _blood_toolchain_impl,
    attrs = {
        "blood": attrs.source(),
        "cc": attrs.string(default = read_root_config("blood", "cc", "")),
        "std_store": attrs.list(attrs.source(), default = []),
        "sysroot": attrs.source(),
        "version": attrs.string(default = DEFAULT_BLOOD_VERSION),
        "wasm_ld": attrs.string(default = read_root_config("blood", "wasm_ld", "")),
    },
    is_toolchain_rule = True,
)

def _host_platform():
    host = host_info()
    os = "linux" if host.os.is_linux else "macos" if host.os.is_macos else "unknown"
    cpu = "x86_64" if host.arch.is_x86_64 else "arm64" if host.arch.is_aarch64 else "unknown"
    return "{}-{}".format(os, cpu)

def blood_toolchain_download(
        name,
        platform = None,
        version = DEFAULT_BLOOD_VERSION,
        repo = DEFAULT_BLOOD_REPO,
        visibility = ["PUBLIC"]):
    """Declares a `blood_toolchain` from a Blood release, by default the one for this machine."""
    platform = platform or _host_platform()
    checksums = resolve_toolchain_checksums(version)
    if platform not in checksums:
        fail("Unsupported Blood platform {!r}; known platforms: {}".format(
            platform,
            sorted(checksums.keys()),
        ))
    archive_target = name + "_archive"
    native.http_archive(
        name = archive_target,
        urls = [toolchain_download_url(version, platform, repo = repo)],
        sha256 = checksums[platform],
        sub_targets = [
            COMPILER_RELPATH,
            SYSROOT_RELPATH,
            "std-store",
        ],
    )
    blood_toolchain(
        name = name,
        blood = ":{}[{}]".format(archive_target, COMPILER_RELPATH),
        sysroot = ":{}[{}]".format(archive_target, SYSROOT_RELPATH),
        std_store = [":{}[std-store]".format(archive_target)],
        version = version,
        visibility = visibility,
    )
