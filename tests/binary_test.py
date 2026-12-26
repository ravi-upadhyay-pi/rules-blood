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
