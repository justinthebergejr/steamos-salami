#!/usr/bin/env python3
"""Leave Qualcomm crash-dump mode (USB 05c6:900e) by Sahara RESET.

Host-side recovery helper. Answers the device's Sahara HELLO in the mode it
offers (memory debug) and asks it to reset; no memory is read and nothing is
written to the phone. Needs a WinUSB/libusb driver bound to 05c6:900e on
Windows (Device Manager > Update driver > WinUSB Device), pyusb and
libusb-package.
"""
import struct
import sys
import time

import libusb_package
import usb.backend.libusb1
import usb.core
import usb.util

VID, PID = 0x05C6, 0x900E
HELLO, HELLO_RESP, RESET, RESET_RESP = 0x01, 0x02, 0x07, 0x08
NAMES = {0x01: "HELLO", 0x03: "READ_DATA", 0x04: "END_IMAGE_TX", 0x08: "RESET_RESP",
         0x09: "MEMORY_DEBUG", 0x0B: "CMD_READY", 0x10: "MEMORY_DEBUG_64", 0x12: "READ_DATA_64"}

backend = usb.backend.libusb1.get_backend(find_library=libusb_package.find_library)
dev = None
for _ in range(60):
    dev = usb.core.find(idVendor=VID, idProduct=PID, backend=backend)
    if dev:
        break
    time.sleep(0.5)
if not dev:
    sys.exit("no 05c6:900e device (is the WinUSB driver bound?)")
try:
    dev.set_configuration()
except usb.core.USBError:
    pass
intf = dev.get_active_configuration()[(0, 0)]
ep_in = usb.util.find_descriptor(intf, custom_match=lambda e: usb.util.endpoint_direction(e.bEndpointAddress) == usb.util.ENDPOINT_IN)
ep_out = usb.util.find_descriptor(intf, custom_match=lambda e: usb.util.endpoint_direction(e.bEndpointAddress) == usb.util.ENDPOINT_OUT)


def recv(timeout=3000):
    data = bytes(ep_in.read(4096, timeout))
    cmd, length = struct.unpack("<II", data[:8])
    print(f"<- {NAMES.get(cmd, hex(cmd))} len={length}")
    return cmd, data


cmd, data = recv()
if cmd != HELLO:
    sys.exit("expected HELLO first; replug or force-reset the phone and retry")
version, compat, max_len, mode = struct.unpack("<IIII", data[8:24])
print(f"   sahara v{version} mode={mode}")
ep_out.write(struct.pack("<IIIIII", HELLO_RESP, 0x30, 2, 1, 0, mode) + b"\0" * 24)
try:
    recv()  # MEMORY_DEBUG table offer (ignored: no dump is collected)
except usb.core.USBError:
    pass
ep_out.write(struct.pack("<II", RESET, 8))
try:
    recv()
except usb.core.USBError:
    pass
print("reset requested")
