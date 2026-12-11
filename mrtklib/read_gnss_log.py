#!/usr/bin/env python3
"""
read_gnss_log.py -- beginner-friendly reader for MRTKLIB raw receiver logs (.ubx).

The file is NOT pure binary: it is the exact byte stream that came out of the
ZED-F9P, so human-readable NMEA text lines and binary UBX frames are mixed
together. This script walks the stream, decodes both kinds, prints a summary
and can export every GGA position fix to CSV.

Usage (Windows, WSL or Linux, Python 3.8+, no extra packages):
    python read_gnss_log.py path/to/rovr_333k.ubx
    python read_gnss_log.py path/to/rovr_333k.ubx --csv positions.csv
"""

import argparse
import csv
import struct
import sys
from collections import Counter
from datetime import datetime, timezone

# u-blox class/id numbers we care about (class, id) -> name
UBX_NAMES = {
    (0x02, 0x15): "RXM-RAWX (pseudorange + carrier phase + Doppler, per satellite)",
    (0x02, 0x13): "RXM-SFRBX (raw navigation subframes -> ephemeris)",
    (0x02, 0x32): "RXM-RTCM (RTCM correction status)",
    (0x01, 0x07): "NAV-PVT (position, velocity, time)",
    (0x01, 0x35): "NAV-SAT (satellite information)",
    (0x01, 0x12): "NAV-VELNED (velocity north/east/down)",
    (0x0A, 0x02): "INF-NOTICE (receiver information text)",
}

GGA_QUALITY = {
    0: "0 no fix",
    1: "1 single point (SPS) - metre level",
    2: "2 DGPS / SBAS - sub-metre",
    3: "3 dead reckoning",
    4: "4 RTK FIXED - centimetre level",
    5: "5 RTK FLOAT - decimetre level, not yet converged",
    6: "6 estimated / PPP",
}


def dm_to_deg(value, hemisphere):
    """NMEA ddmm.mmmm / dddmm.mmmm -> decimal degrees."""
    if not value:
        return None
    dot = value.find(".")
    head = value[: dot - 2]
    minutes = value[dot - 2:]
    deg = int(head) + float(minutes) / 60.0
    if hemisphere in ("S", "W"):
        deg = -deg
    return deg


def parse_gga(parts):
    """$GxGGA fields -> dict, or None if the sentence is empty/invalid."""
    if len(parts) < 15 or not parts[2]:
        return None
    try:
        lat = dm_to_deg(parts[2], parts[3])
        lon = dm_to_deg(parts[4], parts[5])
        quality = int(parts[6]) if parts[6] else 0
        sats = int(parts[7]) if parts[7] else 0
        hdop = float(parts[8]) if parts[8] else None
        msl = float(parts[9]) if parts[9] else None
        geoid = float(parts[11]) if parts[11] else None
    except (ValueError, IndexError):
        return None
    t = parts[1]  # hhmmss.ss UTC
    utc = None
    if len(t) >= 6:
        utc = f"{t[0:2]}:{t[2:4]}:{t[4:]}"
    ellipsoid = None
    if msl is not None and geoid is not None:
        ellipsoid = msl + geoid  # h = H + N
    return {
        "utc": utc,
        "lat_deg": f"{lat:.8f}" if lat is not None else "",
        "lon_deg": f"{lon:.8f}" if lon is not None else "",
        "quality": quality,
        "quality_text": GGA_QUALITY.get(quality, str(quality)),
        "sats_used": sats,
        "hdop": hdop if hdop is not None else "",
        "msl_alt_m": msl if msl is not None else "",
        "geoid_sep_m": geoid if geoid is not None else "",
        "ellipsoid_h_m": f"{ellipsoid:.3f}" if ellipsoid is not None else "",
    }


def nmea_checksum_ok(line):
    if "*" not in line:
        return False
    body, _, check = line[1:].partition("*")
    try:
        want = int(check[:2], 16)
    except ValueError:
        return False
    got = 0
    for ch in body:
        got ^= ord(ch)
    return got == want


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("logfile", help="raw .ubx / .log file recorded by MRTKLIB")
    ap.add_argument("--csv", help="write GGA fixes to this CSV file")
    args = ap.parse_args()

    with open(args.logfile, "rb") as fh:
        data = fh.read()

    nmea_counts = Counter()
    ubx_counts = Counter()
    bad_nmea = 0
    fixes = []
    first_rawx = None

    i = 0
    n = len(data)
    while i < n:
        b = data[i]
        if b == 0x24:  # '$' -> NMEA sentence, ends with \r\n
            end = data.find(b"\n", i)
            if end < 0:
                break
            raw = data[i:end].strip()
            i = end + 1
            try:
                line = raw.decode("ascii")
            except UnicodeDecodeError:
                continue
            if not line.startswith("$"):
                continue
            name = line[1:6]
            if not nmea_checksum_ok(line):
                bad_nmea += 1
                continue
            nmea_counts[name] += 1
            if name.endswith("GGA"):
                fix = parse_gga(line.split("*")[0].split(","))
                if fix:
                    fixes.append(fix)
        elif b == 0xB5 and i + 1 < n and data[i + 1] == 0x62:  # UBX sync chars
            if i + 6 > n:
                break
            length = data[i + 4] | (data[i + 5] << 8)
            end = i + 6 + length + 2
            if end > n:
                break  # truncated frame at end of file (still recording)
            cls, mid = data[i + 2], data[i + 3]
            ck_a = ck_b = 0
            for byte in data[i + 2: end - 2]:
                ck_a = (ck_a + byte) & 0xFF
                ck_b = (ck_b + ck_a) & 0xFF
            if ck_a == data[end - 2] and ck_b == data[end - 1]:
                ubx_counts[(cls, mid)] += 1
                if (cls, mid) == (0x02, 0x15) and first_rawx is None and length >= 16:
                    # payload starts right after sync(2) + class(1) + id(1) + length(2)
                    tow, week = struct.unpack_from("<dH", data, i + 6)
                    first_rawx = (tow, week)
            i = end
        else:
            i += 1  # resynchronise on the next byte

    print("=" * 72)
    print(f"FILE          : {args.logfile}")
    print(f"SIZE          : {len(data):,} bytes ({len(data)/1024/1024:.2f} MiB)")
    print("=" * 72)

    print("\nNMEA sentences (ASCII text, one line per message)")
    print("-" * 72)
    for name, count in nmea_counts.most_common():
        print(f"  {name:<8} {count:>8,}")
    if bad_nmea:
        print(f"  (skipped {bad_nmea} lines with bad checksum)")

    print("\nUBX binary frames (start with bytes B5 62)")
    print("-" * 72)
    for (cls, mid), count in ubx_counts.most_common():
        label = UBX_NAMES.get((cls, mid), f"class 0x{cls:02X} id 0x{mid:02X}")
        print(f"  {count:>8,}  {label}")
    if first_rawx:
        print(f"\n  First RXM-RAWX epoch: GPS week {first_rawx[1]}, "
              f"time of week {first_rawx[0]:.3f} s")

    print("\nPositions decoded from GGA")
    print("-" * 72)
    if not fixes:
        print("  No GGA fixes found.")
    else:
        print(f"  {len(fixes):,} fixes, first {fixes[0]['utc']} UTC, last {fixes[-1]['utc']} UTC")
        print(f"  First fix: {fixes[0]['lat_deg']}, {fixes[0]['lon_deg']}  "
              f"{fixes[0]['quality_text']}")
        print(f"  Last fix : {fixes[-1]['lat_deg']}, {fixes[-1]['lon_deg']}  "
              f"{fixes[-1]['quality_text']}")
        print("\n  Sample rows (every ~10th fix):")
        print(f"  {'UTC':<12}{'lat':>14}{'lon':>15}{'Q':>3}{'sats':>6}"
              f"{'HDOP':>7}{'MSL m':>9}{'ellips m':>10}")
        for fix in fixes[:: max(1, len(fixes) // 10)]:
            print(f"  {str(fix['utc']):<12}{fix['lat_deg']:>14}{fix['lon_deg']:>15}"
                  f"{fix['quality']:>3}{fix['sats_used']:>6}{str(fix['hdop']):>7}"
                  f"{str(fix['msl_alt_m']):>9}{str(fix['ellipsoid_h_m']):>10}")

    if args.csv and fixes:
        with open(args.csv, "w", newline="", encoding="utf-8") as fh:
            writer = csv.DictWriter(fh, fieldnames=list(fixes[0].keys()))
            writer.writeheader()
            writer.writerows(fixes)
        print(f"\nCSV written: {args.csv} ({len(fixes)} rows)")
    print("\nDone at " + datetime.now(timezone.utc).isoformat(timespec="seconds"))


if __name__ == "__main__":
    sys.exit(main())
