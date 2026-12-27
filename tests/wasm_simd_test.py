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

"""Checks which WebAssembly modules use SIMD: `wasm_simd_test.py WITH_SIMD WITHOUT_SIMD`."""

from __future__ import annotations

import sys
from pathlib import Path

CODE_SECTION = 10
V128 = 0x7B
SIMD_PREFIX = 0xFD

# Number of LEB128 immediates after each opcode that has any and is not handled in `uses_simd`.
IMMEDIATES = (
    dict.fromkeys([0x02, 0x03, 0x04, 0x0C, 0x0D, 0x10, 0x12, *range(0x20, 0x27), 0x3F, 0x40, 0x41, 0x42, 0xD0, 0xD2], 1)
    | dict.fromkeys([0x11, 0x13, *range(0x28, 0x3F)], 2)
)
# The same for the opcodes after the 0xFC prefix; saturating conversions (0 to 7) have none.
BULK_IMMEDIATES = {8: 2, 9: 1, 10: 2, 11: 1, 12: 2, 13: 1, 14: 2, 15: 1, 16: 1, 17: 1}


class Reader:
    def __init__(self, data: bytes) -> None:
        self.data = data
        self.pos = 0

    def byte(self) -> int:
        self.pos += 1
        return self.data[self.pos - 1]

    def leb(self) -> int:
        value = shift = 0
        while True:
            byte = self.byte()
            value |= (byte & 0x7F) << shift
            shift += 7
            if byte < 0x80:
                return value


def uses_simd(module: bytes) -> bool:
    """Returns whether any function has a SIMD instruction or a `v128` local."""
    assert module[:4] == b"\0asm", "not a WebAssembly module"
    reader = Reader(module)
    reader.pos = 8
    while reader.byte() != CODE_SECTION:
        size = reader.leb()
        reader.pos += size
    reader.leb()  # Section size.
    for _ in range(reader.leb()):
        size = reader.leb()
        end = reader.pos + size
        for _ in range(reader.leb()):
            reader.leb()
            if reader.byte() == V128:
                return True
        while reader.pos < end:
            opcode = reader.byte()
            if opcode == SIMD_PREFIX:
                return True
            if opcode == 0x0E:  # br_table: a list of labels, then the default.
                count = reader.leb() + 1
            elif opcode == 0x1C:  # select with a list of types.
                count = reader.leb()
            elif opcode == 0xFC:
                count = BULK_IMMEDIATES.get(reader.leb(), 0)
            else:
                count = IMMEDIATES.get(opcode, 0)
                reader.pos += {0x43: 4, 0x44: 8}.get(opcode, 0)  # f32.const and f64.const.
            for _ in range(count):
                reader.leb()
        assert reader.pos == end, "misread an instruction"
    return False


if __name__ == "__main__":
    with_simd, without_simd = (Path(path).read_bytes() for path in sys.argv[1:])
    # The first check shows that the second one can fail.
    assert uses_simd(with_simd), f"{sys.argv[1]} should use SIMD"
    assert not uses_simd(without_simd), f"{sys.argv[2]} should not use SIMD"
