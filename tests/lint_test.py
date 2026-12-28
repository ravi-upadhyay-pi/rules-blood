#!/usr/bin/env python3
"""End-to-end tests for `blood_lint` dead-code detection and `blood_lint_fix` writeback."""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def find_repo_tests_relpath(filename: str) -> Path:
    """Locates `tests/<filename>` from either a standalone repo root or a multi-cell workspace root."""
    direct = Path("tests") / filename
    if direct.is_file():
        return direct
    for child in sorted(Path(".").iterdir()):
        if child.is_dir() and not child.name.startswith("."):
            candidate = child / "tests" / filename
            if candidate.is_file():
                return candidate
    raise AssertionError(f"Could not locate tests/{filename} under {Path.cwd()}")


def run_fix_test(exe_path: str) -> None:
    """Runs a `blood_lint_fix` binary against a temporary workspace copy and verifies scoped writeback."""
    fixture_rel = find_repo_tests_relpath("lint_fix_fixture.blood")
    dirty_dep_rel = find_repo_tests_relpath("lint_dirty_dep.blood")
    orig_fixture = fixture_rel.read_text(encoding="utf-8")
    orig_dep = dirty_dep_rel.read_text(encoding="utf-8")
    assert "x.clone()" in orig_fixture
    assert "x.clone()" in orig_dep

    with tempfile.TemporaryDirectory(prefix="blood_lint_fix_e2e_") as tmp_dir:
        tmp_ws = Path(tmp_dir)
        tmp_fixture = tmp_ws / fixture_rel
        tmp_dep = tmp_ws / dirty_dep_rel
        tmp_fixture.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(fixture_rel, tmp_fixture)
        shutil.copyfile(dirty_dep_rel, tmp_dep)
        tmp_fixture.chmod(0o644)
        tmp_dep.chmod(0o644)

        # Point runner.sh at the temporary directory so the real repository fixtures stay clean.
        env = os.environ | {"BUILD_WORKSPACE_DIRECTORY": str(tmp_ws)}

        dry_run = subprocess.run([exe_path, "--dry-run"], env=env, capture_output=True, text=True, timeout=60)
        assert dry_run.returncode == 0, f"dry-run failed:\n{dry_run.stdout}\n{dry_run.stderr}"
        assert tmp_fixture.read_text(encoding="utf-8") == orig_fixture, "dry-run must not modify files"

        applied = subprocess.run([exe_path], env=env, capture_output=True, text=True, timeout=60)
        assert applied.returncode == 0, f"lint-fix failed:\n{applied.stdout}\n{applied.stderr}"
        fixed_text = tmp_fixture.read_text(encoding="utf-8")
        assert "x.clone()" not in fixed_text, f"expected x.clone() to be fixed:\n{fixed_text}"
        assert "let y: i32 = x\n" in fixed_text, f"unexpected fixed content:\n{fixed_text}"
        assert tmp_dep.read_text(encoding="utf-8") == orig_dep, "dirty dependency must remain untouched"

    assert fixture_rel.read_text(encoding="utf-8") == orig_fixture, "real fixture must remain untouched"


def run_expect_dead_test(expected_symbol: str, cmd: list[str]) -> None:
    """Asserts that `cmd` exits non-zero and reports `expected_symbol` as dead code."""
    result = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    combined = result.stdout + result.stderr
    assert result.returncode != 0, f"expected non-zero exit when {expected_symbol} is dead:\n{combined}"
    assert expected_symbol in combined, f"expected {expected_symbol!r} in lint output:\n{combined}"


def main() -> None:
    mode = sys.argv[1]
    if mode == "--fix":
        run_fix_test(sys.argv[2])
    elif mode == "--expect-dead":
        run_expect_dead_test(sys.argv[2], sys.argv[3:])
    else:
        raise AssertionError(f"Unknown mode {mode!r}")


if __name__ == "__main__":
    main()
