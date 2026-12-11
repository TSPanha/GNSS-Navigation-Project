#!/usr/bin/env python3
"""Quick test: read raw bytes from a serial device for N seconds and show a sample.

Usage (Ubuntu/WSL):
    python3 read_serial_linux.py /dev/ttyACM0 6
"""
import sys
import time

import serial


def main():
    device = sys.argv[1] if len(sys.argv) > 1 else "/dev/ttyACM0"
    seconds = float(sys.argv[2]) if len(sys.argv) > 2 else 6.0

    ser = serial.Serial()
    ser.port = device
    ser.baudrate = 115200
    ser.timeout = 0.5
    ser.dtr = True   # assert DTR: some USB-CDC firmware only streams when the host
    ser.rts = True   # signals an open terminal, which plain `cat` does not do
    ser.open()
    ser.reset_input_buffer()

    data = bytearray()
    end = time.time() + seconds
    while time.time() < end:
        chunk = ser.read(4096)
        if chunk:
            data.extend(chunk)
    ser.close()

    print(f"device : {device}")
    print(f"seconds: {seconds}")
    print(f"bytes  : {len(data)}")
    if data:
        print("sample (NMEA text visible between binary UBX frames):")
        text = bytes(data[:600]).decode("ascii", errors="replace")
        print(text)
        print("UBX frames in sample:", bytes(data).count(b"\xb5\x62"))
    else:
        print("No data received. Try pressing RESET on the XIAO and run again.")


if __name__ == "__main__":
    main()
