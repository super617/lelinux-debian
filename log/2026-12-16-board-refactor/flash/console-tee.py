#!/usr/bin/env python3
"""Console tee for the board UART: log everything, send lines from a FIFO.

Usage: console-tee.py <tty> <logfile> <fifo>
Writes raw console bytes to <logfile>; any text written to <fifo> is sent to
the port (a newline appended). Nothing is filtered, so the log is the evidence.
"""
import os
import select
import sys
import time

import serial

tty, logfile, fifo = sys.argv[1], sys.argv[2], sys.argv[3]
if not os.path.exists(fifo):
    os.mkfifo(fifo)

port = serial.Serial(tty, 115200, timeout=0.2)
log = open(logfile, "ab", buffering=0)
tx = os.open(fifo, os.O_RDONLY | os.O_NONBLOCK)

while True:
    if select.select([tx], [], [], 0)[0]:
        data = os.read(tx, 4096)
        if data:
            for line in data.replace(b"\r", b"").split(b"\n"):
                if not line.strip():
                    continue
                log.write(b"\n<<<SENT " + line + b">>>\n")
                port.write(line + b"\r")
                port.flush()
    chunk = port.read(4096)
    if chunk:
        log.write(chunk)
