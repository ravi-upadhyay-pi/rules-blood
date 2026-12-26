#!/usr/bin/env python3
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

"""Verifies `starlark/*.bzl` purity and syntax across Bazel and Buck2 adapters."""

from __future__ import annotations

import ast
import unittest
from pathlib import Path

STARLARK_CORE_FILES = [
    Path("starlark/dev_server.bzl"),
    Path("starlark/package.bzl"),
    Path("starlark/pkgs.bzl"),
    Path("starlark/targets.bzl"),
    Path("starlark/toolchain.bzl"),
]

BAZEL_ADAPTER_FILES = [
    Path("blood/defs.bzl"),
    Path("blood/extensions.bzl"),
    Path("blood/pkgs.bzl"),
    Path("blood/toolchain.bzl"),
]

BUCK2_ADAPTER_FILES = [
    Path("buck2/defs.bzl"),
    Path("buck2/toolchain.bzl"),
]

# Globals specific to Bazel or Buck2 that must never appear in `starlark/`.
FORBIDDEN_CORE_GLOBALS = frozenset({
    "DefaultInfo",
    "ExternalRunnerTestInfo",
    "Label",
    "OutputGroupInfo",
    "RunInfo",
    "attr",
    "attrs",
    "cmd_args",
    "depset",
    "json",
    "module_extension",
    "native",
    "platform_common",
    "provider",
    "repository_rule",
    "rule",
    "struct",
    "tag_class",
    "transitive_set",
})


def load_sources(tree: ast.AST) -> list[str]:
    sources: list[str] = []
    for node in ast.walk(tree):
        if (
            isinstance(node, ast.Call)
            and isinstance(node.func, ast.Name)
            and node.func.id == "load"
            and node.args
            and isinstance(node.args[0], ast.Constant)
            and isinstance(node.args[0].value, str)
        ):
            sources.append(node.args[0].value)
    return sources


class StarlarkArchitectureTest(unittest.TestCase):
    def test_starlark_core_has_zero_build_system_globals(self) -> None:
        for path in STARLARK_CORE_FILES:
            tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
            used_names = {
                node.id
                for node in ast.walk(tree)
                if isinstance(node, ast.Name) and isinstance(node.ctx, ast.Load)
            }
            leaked = sorted(used_names & FORBIDDEN_CORE_GLOBALS)
            self.assertEqual(leaked, [], f"{path} referenced build-system globals: {leaked}")
            for src in load_sources(tree):
                self.assertTrue(
                    src.startswith((":", "//starlark:")),
                    f"{path} must only load from starlark/, got {src!r}",
                )

    def test_bazel_and_buck2_adapters_parse_and_reuse_starlark_core(self) -> None:
        for path in BAZEL_ADAPTER_FILES + BUCK2_ADAPTER_FILES:
            tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
            loads = load_sources(tree)
            self.assertTrue(
                any(src.startswith("//starlark:") for src in loads),
                f"{path} should reuse //starlark core modules; loads={loads}",
            )


if __name__ == "__main__":
    unittest.main()
