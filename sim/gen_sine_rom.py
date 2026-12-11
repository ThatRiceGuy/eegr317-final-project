"""gen_sine_rom.py - write rtl/sine_rom.hex for sine_rom.v

4096 entries, 16-bit two's complement, one 4-digit hex word per line:
    rom[i] = round(32767 * sin(2*pi*(i + 0.5) / 4096))

The half-step offset centres each entry in the phase interval the truncated
DDS phase covers, so truncation adds no average phase bias. Because 4096 is a
multiple of 4, cos(theta) is exactly rom[(i + 1024) mod 4096].

Run from the project root:  py sim/gen_sine_rom.py
"""
import math
import os

N = 4096
AMP = 32767


def table():
    return [round(AMP * math.sin(2 * math.pi * (i + 0.5) / N)) for i in range(N)]


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    path = os.path.join(root, "rtl", "sine_rom.hex")
    with open(path, "w", newline="\n") as f:
        for v in table():
            f.write(f"{v & 0xFFFF:04X}\n")
    print(f"wrote {path} ({N} entries)")


if __name__ == "__main__":
    main()
