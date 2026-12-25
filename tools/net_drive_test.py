#!/usr/bin/env python3
"""Runs net_drive_test against a small SMB server on this Mac (needs `pip install impacket`), once directly and once
through a line that breaks every few megabytes.  net_drive_test.py <the test program> <an empty folder> [--serve]
--serve only keeps the server running (port 4450, user player, password secret, share GAMES), for the simulator."""
import os, pathlib, random, socket, subprocess, sys, threading
from impacket import smbserver
from impacket.ntlm import compute_lmhash, compute_nthash

# This server answers an error with the body of a success. Real drives send the protocol's error reply, so do that here.
plain = smbserver.smb2.SMB2Packet.getData
def get_data(self):
    if self["Flags"] & 1 and self["Status"] >> 28 == 0xC and self["Status"] != 0xC0000016:
        self["Data"] = b"\x09\0\0\0\0\0\0\0\0"
    return plain(self)
smbserver.smb2.SMB2Packet.getData = get_data

work = pathlib.Path(sys.argv[2]).resolve()
shared, here = work / "shared", work / "here"
for folder in (shared / "Sub Folder" / "Déjà", here):
    folder.mkdir(parents=True, exist_ok=True)
for name, size in {"big.iso": 40_000_123, "empty.bin": 0, "small.nes": 24_592, "Sub Folder/Déjà/a.gba": 1_048_576}.items():
    if not (shared / name).exists():
        (shared / name).write_bytes(random.randbytes(size))

def serve(port):
    server = smbserver.SimpleSMBServer(listenAddress="0.0.0.0" if "--serve" in sys.argv else "127.0.0.1", listenPort=port)
    server.addShare("GAMES", str(shared), "Games")
    server.setSMB2Support(True)
    server.addCredential("player", 0, compute_lmhash("secret"), compute_nthash("secret"))
    server.setLogFile("/dev/null")
    server.start()

def breaking(port, to):
    listener = socket.create_server(("127.0.0.1", port))
    def pump(a, b, limit):
        passed = 0
        try:
            while data := a.recv(65536):
                b.sendall(data)
                passed += len(data)
                if passed > limit:
                    break
        except OSError:
            pass
        for one in (a, b):
            try: one.shutdown(socket.SHUT_RDWR)
            except OSError: pass
    while True:
        a, _ = listener.accept()
        b = socket.create_connection(("127.0.0.1", to))
        threading.Thread(target=pump, args=(a, b, random.randrange(8_000_000, 24_000_000)), daemon=True).start()
        threading.Thread(target=pump, args=(b, a, random.randrange(1_000_000, 9_000_000)), daemon=True).start()

if "--serve" in sys.argv:
    serve(4450)
threading.Thread(target=serve, args=(4451,), daemon=True).start()
threading.Thread(target=breaking, args=(4452, 4451), daemon=True).start()
import time; time.sleep(1.5)
sys.stdout.flush()
code = subprocess.run([sys.argv[1], "4451", "4452", str(shared), str(here), ""], timeout=75).returncode
os._exit(code)
