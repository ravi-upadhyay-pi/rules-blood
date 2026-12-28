#!/usr/bin/env python3
"""Tests how `tools/runner.sh` stages sources and finds `wasm-ld`, using a stub `blood`."""

from __future__ import annotations

import glob
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

RUNNER = Path("tools/runner.sh").resolve()
SYSTEM_LLD = "/usr/lib/llvm*/bin/*lld", "/opt/homebrew/opt/ll*/bin/wasm-ld", "/usr/local/opt/ll*/bin/wasm-ld"


def write_executable(path: Path, body: str = "exit 0") -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(f"#!/bin/sh\n{body}\n", encoding="utf-8")
    path.chmod(0o755)
    return path


class RunnerWasmLdTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = Path(tempfile.mkdtemp(prefix="blood_runner_test_"))
        self.addCleanup(lambda: shutil.rmtree(self.tmp, ignore_errors=True))
        self.home = self.tmp / "home"
        self.home.mkdir()
        self.blood = write_executable(self.tmp / "blood", 'echo "ld=${BLOOD_WASM_LD:-unset}"')
        self.spec = self.tmp / "stage.tsv"
        self.spec.write_text("", encoding="utf-8")

        # A PATH with only the tools the runner needs, so the host's own LLD stays hidden.
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        for tool in ("cat", "chmod", "cmp", "cp", "dirname", "id", "ln", "mkdir", "mktemp", "rm"):
            (self.bin / tool).symlink_to(shutil.which(tool))

    def run_build(self, target: str = "wasm32-unknown-unknown", **env: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [
                "/bin/sh",
                str(RUNNER),
                str(self.blood),
                str(self.tmp / "sysroot.k2"),
                str(self.spec),
                "build",
                str(self.tmp / "out.wasm"),
                "--",
                "app",
                "--target",
                target,
            ],
            env={"HOME": str(self.home), "PATH": str(self.bin), "TMPDIR": str(self.tmp)} | env,
            capture_output=True,
            text=True,
            timeout=30,
        )

    def rustup_bin(self) -> Path:
        return self.home / ".rustup/toolchains/stable-host/lib/rustlib/host/bin"

    def test_stages_directories_and_unterminated_last_line(self) -> None:
        sources = self.tmp / "sources"
        (sources / "nested").mkdir(parents=True)
        (sources / "nested/vec.blood").write_text("vec", encoding="utf-8")
        last = self.tmp / "last.blood"
        last.write_text("last", encoding="utf-8")
        self.spec.write_text(f"{sources}\tmath/sources\n{last}\tapp/last.blood", encoding="utf-8")
        write_executable(self.blood, "cat math/nested/vec.blood app/last.blood")
        result = self.run_build(target="x86_64-unknown-linux-gnu")
        self.assertEqual(result.stdout, "veclast", result.stderr)

    def test_explicit_linker_wins_over_path(self) -> None:
        write_executable(self.bin / "wasm-ld")
        explicit = write_executable(self.tmp / "custom" / "wasm-ld")
        result = self.run_build(BLOOD_WASM_LD=str(explicit))
        self.assertEqual(result.stdout.strip(), f"ld={explicit}", result.stderr)

    def test_invalid_explicit_linker_fails(self) -> None:
        result = self.run_build(BLOOD_WASM_LD="/missing/wasm-ld")
        self.assertEqual(result.returncode, 1)
        self.assertIn("BLOOD_WASM_LD=/missing/wasm-ld is not an executable", result.stderr)

    def test_path_wins_over_rustup(self) -> None:
        on_path = write_executable(self.bin / "wasm-ld")
        write_executable(self.rustup_bin() / "gcc-ld" / "wasm-ld")
        result = self.run_build()
        self.assertEqual(result.stdout.strip(), f"ld={on_path}", result.stderr)

    def test_finds_rustup_linker(self) -> None:
        rustup = write_executable(self.rustup_bin() / "gcc-ld" / "wasm-ld")
        result = self.run_build()
        self.assertEqual(result.stdout.strip(), f"ld={rustup}", result.stderr)

    def test_native_builds_do_not_need_wasm_ld(self) -> None:
        result = self.run_build(target="x86_64-unknown-linux-gnu")
        self.assertEqual(result.stdout.strip(), "ld=unset", result.stderr)

    @unittest.skipIf(any(glob.glob(p) for p in SYSTEM_LLD), "the host has a system LLD")
    def test_links_wasm_ld_to_generic_lld(self) -> None:
        write_executable(self.bin / "lld")
        result = self.run_build()
        self.assertRegex(result.stdout, r"^ld=.*/rules_blood\.\w+/bin/wasm-ld\n$", result.stderr)

    @unittest.skipIf(any(glob.glob(p) for p in SYSTEM_LLD), "the host has a system LLD")
    def test_missing_linker_prints_install_hint(self) -> None:
        result = self.run_build()
        self.assertEqual(result.returncode, 1)
        self.assertIn("sudo apt install lld", result.stderr)
        self.assertIn("--action_env=BLOOD_WASM_LD", result.stderr)
        self.assertIn("wasm_ld = /path/to/wasm-ld", result.stderr)


class RunnerLintFixTest(unittest.TestCase):
    """Unit tests for `runner.sh`'s `lint-fix` writeback isolation, `--dry-run`, and exit-code preservation."""

    def setUp(self) -> None:
        self.tmp = Path(tempfile.mkdtemp(prefix="blood_lint_fix_runner_"))
        self.addCleanup(lambda: shutil.rmtree(self.tmp, ignore_errors=True))
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        for tool in ("cat", "chmod", "cmp", "cp", "dirname", "mkdir", "mktemp", "rm"):
            (self.bin / tool).symlink_to(shutil.which(tool))

        self.ws_dest = self.tmp / "workspace"
        (self.ws_dest / "app").mkdir(parents=True)
        (self.ws_dest / "dep").mkdir(parents=True)
        self.app_file = self.ws_dest / "app/main.blood"
        self.unchanged_file = self.ws_dest / "app/unchanged.blood"
        self.dep_file = self.ws_dest / "dep/dep.blood"
        self.app_file.write_text("old_app\n", encoding="utf-8")
        self.unchanged_file.write_text("same\n", encoding="utf-8")
        self.dep_file.write_text("old_dep\n", encoding="utf-8")

        manifest = self.tmp / "package.blood"
        manifest.write_text('Package { name: "app" }\n', encoding="utf-8")

        self.spec = self.tmp / "stage.tsv"
        self.spec.write_text(
            f"{manifest}\tapp/package.blood\n"
            f"{self.app_file}\tapp/main.blood\n"
            f"{self.unchanged_file}\tapp/unchanged.blood\n"
            f"{self.dep_file}\tdep/dep.blood\n",
            encoding="utf-8",
        )
        self.writeback = self.tmp / "writeback.tsv"
        self.writeback.write_text(
            "app/main.blood\tapp/main.blood\n"
            "app/unchanged.blood\tapp/unchanged.blood\n",
            encoding="utf-8",
        )
        self.blood = write_executable(
            self.tmp / "blood",
            'printf "fixed_app\\n" > app/main.blood\n'
            'printf "mutated_dep\\n" > dep/dep.blood\n'
            'exit "${STUB_RC:-0}"',
        )

    def run_lint_fix(self, *extra_args: str, cwd: Path | None = None, **env: str) -> subprocess.CompletedProcess[str]:
        base_env = {"PATH": str(self.bin), "TMPDIR": str(self.tmp)}
        return subprocess.run(
            [
                "/bin/sh",
                str(RUNNER),
                str(self.blood),
                str(self.tmp / "sysroot.k2"),
                str(self.spec),
                "lint-fix",
                str(self.writeback),
                "--",
                "--fix",
                "app",
                *extra_args,
            ],
            cwd=cwd,
            env=base_env | env,
            capture_output=True,
            text=True,
            timeout=30,
        )

    def test_writeback_updates_only_writeback_tsv_and_preserves_exit_code(self) -> None:
        old_mtime = self.unchanged_file.stat().st_mtime_ns - 10_000_000_000
        os.utime(self.unchanged_file, ns=(old_mtime, old_mtime))

        result = self.run_lint_fix(BUILD_WORKSPACE_DIRECTORY=str(self.ws_dest), STUB_RC="1")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(self.app_file.read_text(encoding="utf-8"), "fixed_app\n")
        self.assertEqual(self.dep_file.read_text(encoding="utf-8"), "old_dep\n")
        self.assertFalse((self.ws_dest / "app/package.blood").exists())
        self.assertEqual(self.unchanged_file.stat().st_mtime_ns, old_mtime)

    def test_dry_run_skips_writeback(self) -> None:
        result = self.run_lint_fix("--dry-run", BUILD_WORKSPACE_DIRECTORY=str(self.ws_dest))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.app_file.read_text(encoding="utf-8"), "old_app\n")
        self.assertEqual(self.dep_file.read_text(encoding="utf-8"), "old_dep\n")

    def test_writeback_resolves_relative_to_cwd_without_build_workspace_dir(self) -> None:
        result = self.run_lint_fix(cwd=self.ws_dest)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.app_file.read_text(encoding="utf-8"), "fixed_app\n")
        self.assertEqual(self.dep_file.read_text(encoding="utf-8"), "old_dep\n")


if __name__ == "__main__":
    unittest.main()
