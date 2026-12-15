#!/usr/bin/env python3
"""Stream an HTTP download straight to a `nc -l` listener on the phone (no host disk use).

Usage: stream-to-phone.py URL PORT
Prints byte count, SHA-256 of the stream and throughput.
"""
import hashlib, socket, sys, time, urllib.request

url, port = sys.argv[1], int(sys.argv[2])
req = urllib.request.Request(url, headers={"User-Agent": "salamios-fetch/1.0"})
h, n, t = hashlib.sha256(), 0, time.time()
with urllib.request.urlopen(req, timeout=60) as r, socket.create_connection(("192.168.77.2", port)) as s:
    total = int(r.headers.get("Content-Length", 0))
    while chunk := r.read(1 << 20):
        s.sendall(chunk); h.update(chunk); n += len(chunk)
        if n % (512 << 20) < (1 << 20):
            print(f"{n >> 20} / {total >> 20} MiB", flush=True)
    s.shutdown(socket.SHUT_WR)
print(f"bytes={n} expected={total} sha256={h.hexdigest()} {n / (time.time() - t) / 1e6:.1f} MB/s")
