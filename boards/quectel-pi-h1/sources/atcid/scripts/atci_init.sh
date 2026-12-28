#!/bin/sh
# Wait for the USB ACM AT port created by the adbd gadget wrapper, then run atcid.
set -u

while [ ! -e /dev/ttyGS0 ]; do
    sleep 1
done

exec /usr/sbin/atcid
