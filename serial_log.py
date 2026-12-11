"""serial_log.py - show the FPGA's UART lines and save them to a plain-text log

    py serial_log.py logs\\cp3\\bode_sweep_run1.log            (COM8, 115200)
    py serial_log.py logs\\run.log --port COM8 --baud 115200

Prints each line as it arrives and writes it to the file in plain ASCII, one
line each, ready for fpga_plot.py. Stop with Ctrl+C. Optional --stop-at-done
ends the log automatically after the first DONE line.
"""
import argparse
import os
import sys

import serial


def main():
    ap = argparse.ArgumentParser(description="Log the FPGA's UART output to a file.")
    ap.add_argument("logfile")
    ap.add_argument("--port", default="COM8")
    ap.add_argument("--baud", type=int, default=115200)
    ap.add_argument("--stop-at-done", action="store_true")
    a = ap.parse_args()

    folder = os.path.dirname(a.logfile)
    if folder:
        os.makedirs(folder, exist_ok=True)

    n = 0
    with serial.Serial(a.port, a.baud, timeout=0.5) as ser, \
         open(a.logfile, "w", encoding="ascii", errors="replace", newline="\n") as f:
        print(f"--- logging {a.port} @ {a.baud} to {a.logfile}  (Ctrl+C to stop) ---")
        try:
            while True:
                raw = ser.readline()
                if not raw:
                    continue
                line = raw.decode("ascii", errors="replace").strip()
                if not line:
                    continue
                print(line)
                f.write(line + "\n")
                f.flush()
                n += 1
                if a.stop_at_done and line == "DONE":
                    break
        except KeyboardInterrupt:
            pass
    print(f"--- saved {n} lines to {a.logfile} ---")


if __name__ == "__main__":
    sys.exit(main())
