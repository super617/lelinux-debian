#!/usr/bin/env python3
"""Scan ramdump DDR segments for SBL1/PON reset reasons and PMIC OCP evidence.

Works on a directory (DDRCS*.BIN) or individual .BIN files. Read-only, bounded
output. Exit status is 0 whether or not OCP lines are found.
"""

import argparse
import glob
import mmap
import os
import re
import sys

# Literal anchors searched with bytes.find (fast on multi-GB dumps); each hit
# is expanded to its printable log line and classified below.
ANCHORS = [
    b"SBL1, Start",
    b"SBL1 BUILD",
    b"Format: Log Type",
    b"QC_IMAGE_VERSION_STRING=",
    b"PM: ",
    b"OCP Occ",
    b"OCP-ed",
    b"LDO:",
]
RESET_RE = re.compile(r"^PM: (?:Reset by|Reset Type:|Warm reset count:|PON)")
LDO_RE = re.compile(r"LDO:\s*[0-9]+")
SECTIONS = ("sbl1", "reset", "ocp", "ldo")
RAW_SEGMENTS = ("RST_STAT.BIN", "PMIC_PON.BIN", "PMON_HIS.BIN",
                "sbl_pmic_dump.bin")


def collect_files(paths):
    files = []
    for p in paths:
        if os.path.isdir(p):
            files.extend(sorted(glob.glob(os.path.join(p, "DDRCS*.BIN"))))
        elif os.path.isfile(p):
            files.append(p)
        else:
            print("warning: not found: %s" % p, file=sys.stderr)
    return files


def read_line(mm, off, limit):
    end = off
    size = len(mm)
    max_end = min(size, off + limit)
    while end < max_end and 0x20 <= mm[end] <= 0x7e:
        end += 1
    return mm[off:end].decode("ascii", "replace").strip()


def classify(line):
    tags = []
    if line.startswith(("SBL1, Start", "SBL1 BUILD", "Format: Log Type",
                        "QC_IMAGE_VERSION_STRING=")):
        tags.append("sbl1")
    if "OCP Occ" in line or line.startswith("OCP-ed") or "OCP-ed" in line:
        tags.append("ocp")
    if line.startswith("PM: ") and "OCP" in line:
        if "ocp" not in tags:
            tags.append("ocp")
    if line.startswith("PM: ") and RESET_RE.match(line):
        tags.append("reset")
    if LDO_RE.search(line):
        tags.append("ldo")
    return tags


def scan_file(path, max_unique, scan_limit):
    totals = {s: 0 for s in SECTIONS}
    unique = {s: {} for s in SECTIONS}
    with open(path, "rb") as f:
        size = os.fstat(f.fileno()).st_size
        if size == 0:
            return size, totals, unique
        with mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as mm:
            for anchor in ANCHORS:
                pos = 0
                while True:
                    off = mm.find(anchor, pos)
                    if off < 0:
                        break
                    line = read_line(mm, off, scan_limit)
                    pos = off + len(anchor)
                    for tag in classify(line):
                        totals[tag] += 1
                        bucket = unique[tag]
                        if line in bucket:
                            bucket[line][1] += 1
                        elif len(bucket) < max_unique:
                            bucket[line] = [off, 1]
    return size, totals, unique


def print_raw_segments(paths, max_bytes=32):
    """Print the first bytes of the small PMIC/PON register segments."""
    for p in paths:
        if os.path.isdir(p):
            for name in RAW_SEGMENTS:
                f = os.path.join(p, name)
                if not os.path.isfile(f):
                    continue
                size = os.path.getsize(f)
                with open(f, "rb") as fh:
                    head = fh.read(max_bytes)
                print("Raw: %s (%d bytes, first %d: %s)" %
                      (name, size, len(head), head.hex()))


def main():
    ap = argparse.ArgumentParser(
        description="Extract SBL1/PON reset and PMIC OCP/LDO lines from ramdump DDR segments.")
    ap.add_argument("paths", nargs="+",
                    help="ramdump directory (scans DDRCS*.BIN) or .BIN files")
    ap.add_argument("--max-unique", type=int, default=8,
                    help="max unique lines printed per pattern per file (default: 8)")
    ap.add_argument("--max-line", type=int, default=140,
                    help="truncate printed lines to this many characters (default: 140)")
    args = ap.parse_args()

    files = collect_files(args.paths)
    print_raw_segments(args.paths)
    if not files:
        print("No DDRCS*.BIN or input files found.")
        return 0

    g_ocp = 0
    for path in files:
        size, totals, unique = scan_file(path, args.max_unique, args.max_line)
        print("File: %s (%d bytes)" % (path, size))
        for name in SECTIONS:
            if name == "ocp":
                g_ocp += totals[name]
            print("  [%s] matches=%d unique=%d" %
                  (name, totals[name], len(unique[name])))
            for text, (off, count) in unique[name].items():
                suffix = " (x%d)" % count if count > 1 else ""
                print("    0x%x %s%s" % (off, text[:args.max_line], suffix))
    if g_ocp:
        print("PMIC OCP evidence: FOUND (%d match(es))" % g_ocp)
    else:
        print("PMIC OCP evidence: NOT FOUND (no OCP lines in scanned segments)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
