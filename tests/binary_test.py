#!/usr/bin/env python3
"""Verifies that a native `blood_binary` target compiles and runs cleanly."""

from __future__ import annotations

import subprocess
import unittest
from pathlib import Path


class BloodBinaryTest(unittest.TestCase):
    def test_native_binary_executes_successfully(self) -> None:
        binary = Path("tests/hello_bin").resolve()
        self.assertTrue(binary.is_file(), f"Missing compiled binary at {binary}")
        result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
