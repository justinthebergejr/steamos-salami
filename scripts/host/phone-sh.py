#!/usr/bin/env python3
"""Run one shell command on the SalamiOS RAM shell (BusyBox telnetd, 192.168.77.2:2323).

Host-side helper. Usage: phone-sh.py 'command' [timeout_seconds]
Prints the command's output between unique markers; strips telnet negotiation.
"""
import socket, sys, time, uuid

HOST, PORT = "192.168.77.2", 2323

def strip_iac(data: bytes) -> bytes:
    out, i = bytearray(), 0
    while i < len(data):
        if data[i] == 255 and i + 1 < len(data):
            i += 3 if data[i + 1] in (251, 252, 253, 254) else 2
            continue
        out.append(data[i]); i += 1
    return bytes(out)

def run(cmd: str, timeout: float = 60) -> str:
    tag = uuid.uuid4().hex[:8]
    s = socket.create_connection((HOST, PORT), timeout=10)
    s.settimeout(0.5)
    time.sleep(0.5)
    try: s.recv(65536)
    except socket.timeout: pass
    s.sendall(f"stty -echo 2>/dev/null; echo B''{tag}; {{ {cmd} ; }} 2>&1; echo E''{tag}\n".encode())
    buf, end = b"", time.time() + timeout
    while time.time() < end:
        try:
            chunk = s.recv(65536)
            if not chunk: break
            buf += chunk
            if f"E{tag}".encode() in strip_iac(buf).split(f"B{tag}".encode(), 1)[-1]: break
        except socket.timeout: continue
    s.close()
    text = strip_iac(buf).decode(errors="replace").replace("\r", "")
    body = text.split(f"B{tag}\n", 1)[-1]
    return body.split(f"E{tag}", 1)[0]

if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    sys.stdout.write(run(sys.argv[1], float(sys.argv[2]) if len(sys.argv) > 2 else 60))
