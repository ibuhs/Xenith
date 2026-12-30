#!/usr/bin/env python3
"""Backs saves up to small SMB and FTP servers on this Mac that go away, fill up and lose files (needs `pip install impacket pyftpdlib`).
backup_test.py <the program of backup_test.mm> <an empty folder> [smb|ftp] [a port]
backup_test.py --serve smb|ftp <folder to share> <port>   only the server; a file FULL next to the folder makes it full,
a file SLOW makes it slow. Both print nothing. User player, password secret, share GAMES."""
import json, os, pathlib, random, shutil, subprocess, sys, time, zipfile

if sys.argv[1] == "--serve":
    kind, shared, port = sys.argv[2], pathlib.Path(sys.argv[3]).resolve(), int(sys.argv[4])
    full, slow = shared.parent / "FULL", shared.parent / "SLOW"
    if kind == "smb":
        from impacket import smb, smbserver
        from impacket.ntlm import compute_lmhash, compute_nthash
        plain = smbserver.smb2.SMB2Packet.getData
        def get_data(self):  # as in net_drive_test.py: errors with the protocol's error reply
            if self["Flags"] & 1 and self["Status"] >> 28 == 0xC and self["Status"] != 0xC0000016:
                self["Data"] = b"\x09\0\0\0\0\0\0\0\0"
            return plain(self)
        smbserver.smb2.SMB2Packet.getData = get_data
        write = smbserver.SMB2Commands.smb2Write
        def smb2_write(conn, server, packet):
            if slow.exists(): time.sleep(0.05)
            if full.exists():
                return [smbserver.smb2.SMB2Error()], None, 0xC000007F  # STATUS_DISK_FULL
            return write(conn, server, packet)
        smbserver.SMB2Commands.smb2Write = staticmethod(smb2_write)
        server = smbserver.SimpleSMBServer(listenAddress="0.0.0.0", listenPort=port)
        server.addShare("GAMES", str(shared), "Games")
        server.setSMB2Support(True)
        server.addCredential("player", 0, compute_lmhash("secret"), compute_nthash("secret"))
        server.setLogFile("/dev/null")
        server.start()
    else:
        import logging
        from pyftpdlib.authorizers import DummyAuthorizer
        from pyftpdlib.handlers import DTPHandler, FTPHandler
        from pyftpdlib.servers import FTPServer
        logging.basicConfig(level=logging.CRITICAL)
        class Data(DTPHandler):
            def recv(self, size):
                if slow.exists(): time.sleep(0.05)
                if full.exists():
                    self._resp = ("552 No room left.", logging.CRITICAL)
                    self.close()
                    return b""
                return super().recv(size)
        class Handler(FTPHandler):
            dtp_handler = Data
            use_sendfile = False
            auth_failed_timeout = 0
            max_login_attempts = 100
        Handler.authorizer = DummyAuthorizer()
        Handler.authorizer.add_user("player", "secret", str(shared), perm="elradfmwMT")
        FTPServer(("0.0.0.0", port), Handler).serve_forever()
    sys.exit()

program, work = sys.argv[1], pathlib.Path(sys.argv[2]).resolve()
kind = sys.argv[3] if len(sys.argv) > 3 else "smb"
port = int(sys.argv[4]) if len(sys.argv) > 4 else 4760
work = work / kind
shutil.rmtree(work, ignore_errors=True)
failed = 0

class Server:
    def __init__(self, name, port):
        self.shared, self.port = work / name / "shared", port
        self.shared.mkdir(parents=True)
        self.start()
    def start(self):
        self.run = subprocess.Popen([sys.executable, __file__, "--serve", kind, str(self.shared), str(self.port)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        import socket
        for _ in range(100):
            try: socket.create_connection(("127.0.0.1", self.port), 1).close(); return
            except OSError: time.sleep(0.1)
    def stop(self): self.run.kill(); self.run.wait()
    def flag(self, name, on):
        (self.shared.parent / name).touch() if on else (self.shared.parent / name).unlink(missing_ok=True)

def command(server, phone, args, limit=0):
    return [program, ("ftp://" if kind == "ftp" else "") + f"127.0.0.1:{server.port}", "Files" if kind == "ftp" else "GAMES", "Xenith Backup", str(phone), str(limit), *map(str, args)]
def step(server, phone, *args, limit=0):
    run = subprocess.run(command(server, phone, args, limit), capture_output=True, text=True, timeout=120)
    if run.returncode: print("CRASH", args, run.returncode, run.stderr[-500:])
    return json.loads(run.stdout.splitlines()[-1])
def check(good, what, more=""):
    global failed
    if not good: failed += 1
    print("ok     " if good else "FAILED ", what, "" if good else more, flush=True)
def tree(server): return {str(p.relative_to(server.shared)): p.read_bytes() for p in server.shared.rglob("*") if p.is_file()}
def zips(server): return sorted(k for k in tree(server) if k.endswith(".zip") and k.startswith("Xenith Backup/Saves"))
UNREACHABLE, CHANGED, FULL, STOPPED = 1, 5, 7, 8
clock = 1_790_000_000
def save(server, phone, saves, keep=5, limit=0, unit="halo", title="Halo: Reach", extra=(), tick=True):
    global clock
    clock += 60 if tick else 0
    return step(server, phone, "save", unit, title, "Xbox 360", saves, keep, clock, *extra, limit=limit)
def content(server, path): 
    with zipfile.ZipFile(server.shared / path) as z: return {n: z.read(n) for n in z.namelist()}
def wait(test, seconds=20):
    end = time.time() + seconds
    while time.time() < end:
        if test(): return True
        time.sleep(0.02)
    return False

try:
    a, b = Server("a", port), Server("b", port + 1)
    phone, saves = work / "phone", work / "saves"
    saves.mkdir(); (saves / "slot1.sav").write_bytes(random.randbytes(200_000)); (saves / "é.dat").write_bytes(b"one")
    theirs = {"Holiday.jpg": b"theirs", "Xenith Backup/Saves/Xbox 360/Halo Reach/2020-01-01 00.00.00.zip": b"not Xenith's", "Xenith Backup/Saves/readme.txt": b"mine"}
    for name, data in theirs.items():
        (a.shared / name).parent.mkdir(parents=True, exist_ok=True); (a.shared / name).write_bytes(data)
    def untouched(): return all(tree(a).get(k) == v for k, v in theirs.items())
    own = lambda server=a: [z for z in zips(server) if z not in theirs]

    r = save(a, phone, saves); check(r["sent"] and len(own()) == 1, "the first saves are sent", r)
    folder = own() and own()[0].rsplit("/", 1)[0]
    check(folder and content(a, own()[0])["slot1.sav"] == (saves / "slot1.sav").read_bytes(), "the archive holds them")
    r = save(a, phone, saves); check(not r["due"] and len(own()) == 1, "nothing changed, nothing sent", r)
    os.utime(saves / "slot1.sav"); r = save(a, phone, saves); check(not r["due"], "a new date alone is no change", r)
    for i in range(6):
        (saves / "slot1.sav").write_bytes(random.randbytes(200_000 + i)); r = save(a, phone, saves, keep=3)
    check(len(own()) == 3 and r["removed"] == 1 and content(a, own()[-1])["slot1.sav"] == (saves / "slot1.sav").read_bytes(), "the last three are kept", (own(), r))
    check(untouched(), "files of others are untouched")

    victim = own()[0]; (a.shared / victim).write_bytes(b"edited by somebody")
    (saves / "slot1.sav").write_bytes(b"next"); r = save(a, phone, saves, keep=3)
    check((a.shared / victim).read_bytes() == b"edited by somebody" and len(own()) == 4, "an old archive somebody changed is left alone", (own(), r))
    (saves / "slot1.sav").write_bytes(b"next 2"); r = save(a, phone, saves, keep=3); check(r["sent"] and (a.shared / victim).exists() and len(own()) == 4, "and stays left alone", (own(), r))

    r = save(a, phone, saves, extra=["slot1.sav"]); check(not r["due"], "unchanged saves are not packed")
    (saves / "slot1.sav").write_bytes(b"while"); n = len(own())
    r = save(a, phone, saves, keep=9, extra=["slot1.sav"]); check(r["changing"] and not r["sent"] and len(own()) == n, "a save that changes while it is packed is not sent", r)
    r = save(a, phone, saves, keep=9); check(r["sent"] and content(a, own()[-1])["slot1.sav"] == b"whilemore", "it is sent once it rests", r)

    # Killed in the middle, and opened again.
    big = random.randbytes(12_000_000); (saves / "slot1.sav").write_bytes(big); a.flag("SLOW", True); n = len(own())
    clock += 60
    run = subprocess.Popen(command(a, phone, ["save", "halo", "Halo: Reach", "Xbox 360", saves, 9, clock]), stdout=subprocess.DEVNULL)
    parts = lambda: [p for p in a.shared.rglob("*.xenith") if p.stat().st_size > 1_000_000]
    check(wait(parts), "an upload is under way"); run.kill(); run.wait(); a.flag("SLOW", False)
    check(len(own()) == n and parts(), "killed: only an unfinished file is there")
    r = save(a, phone, saves, keep=9); check(r["sent"] and len(own()) == n + 1 and not list(a.shared.rglob("*.xenith")) and content(a, own()[-1])["slot1.sav"] == big, "opened again: it is finished, once", (r, own()))
    check(not save(a, phone, saves, keep=9)["due"], "and not sent twice")
    # Killed, and the packed file is gone as well.
    (saves / "slot1.sav").write_bytes(random.randbytes(12_000_000)); a.flag("SLOW", True); clock += 60
    run = subprocess.Popen(command(a, phone, ["save", "halo", "Halo: Reach", "Xbox 360", saves, 9, clock]), stdout=subprocess.DEVNULL)
    wait(parts); run.kill(); run.wait(); a.flag("SLOW", False); shutil.rmtree(phone / "outgoing"); (saves / "slot1.sav").write_bytes(b"small")
    r = save(a, phone, saves, keep=9); check(r["sent"] and len(own()) == n + 2 and not list(a.shared.rglob("*.xenith")), "its leftover is cleared when it cannot go on", (r, own()))

    # The drive goes away in the middle.
    (saves / "slot1.sav").write_bytes(big[::-1]); a.flag("SLOW", True); clock += 60; n = len(own())
    run = subprocess.Popen(command(a, phone, ["save", "halo", "Halo: Reach", "Xbox 360", saves, 9, clock]), stdout=subprocess.PIPE, text=True)
    wait(parts); a.stop(); r = json.loads(run.communicate(timeout=100)[0]); a.flag("SLOW", False)
    check(r["problem"] == UNREACHABLE and not r["sent"], "the drive disappears: that is said", r)
    r = save(a, phone, saves, keep=9); check(r["problem"] == UNREACHABLE and r["due"], "still away: still due", r)
    listed = json.dumps([{"path": z, "size": 1} for z in ["x"]]); (work / "one.json").write_text(listed)
    check(step(a, phone, "check", work / "one.json", 0, "")["found"] == "unreachable", "a drive that is away is not a missing file")
    a.start(); r = save(a, phone, saves, keep=9); check(r["sent"] and len(own()) == n + 1 and content(a, own()[-1])["slot1.sav"] == big[::-1], "back again: it goes on", r)

    # A full drive.
    (saves / "slot1.sav").write_bytes(random.randbytes(3_000_000)); n = len(own()); before = own(); a.flag("FULL", True)
    r = save(a, phone, saves, keep=2); check(r["problem"] == FULL and own() == before, "a full drive: said, and no old archive goes", (r, own()))
    a.flag("FULL", False); r = save(a, phone, saves, keep=9); check(r["sent"] and not list(a.shared.rglob("*.xenith")), "room again: sent", r)

    # The newest is lost on the drive: old ones stay, and it is made again.
    (a.shared / own()[-1]).unlink(); before = own()
    r = save(a, phone, saves, keep=2); check(r["removed"] == 0 and own() == before, "the newest is gone: nothing older is deleted", (r, own()))
    r = save(a, phone, saves, keep=2); check(r["sent"] and own()[-1] != before[-1] and r["removed"] > 0, "it is sent anew, then the old ones go", (r, own()))
    check(untouched(), "files of others are still untouched")

    # Two drives.
    r = save(b, phone, saves); check(r["sent"] and len(own(b)) == 1, "a second drive gets its own", r)
    check(not save(b, phone, saves)["due"] and not save(a, phone, saves, keep=9)["due"], "neither is sent twice")

    # Lists on the drive, and a phone without its own.
    for _ in range(3): r = step(a, phone, "manifest")
    check(r["problem"] == 0 and len(list((a.shared / "Xenith Backup/Xenith Lists").iterdir())) == 1, "one list for a device on the drive", r)
    r = step(a, work / "phone2", "list"); known = [s for s in r["saves"] if s["unit"] == "halo"]
    check(r["lists"] == 1 and len(known) == 2 and not known[0]["own"] and len(r["saves"]) == 4, "another phone finds them", r)
    newest = r["saves"][0]
    r = step(a, work / "phone2", "restore", newest["title"], 0, work / "back.zip")
    with zipfile.ZipFile(work / "back.zip") as z: check(r["problem"] == 0 and z.read("slot1.sav") == (saves / "slot1.sav").read_bytes(), "a restore brings them back", r)
    data = bytearray((a.shared / newest["path"]).read_bytes()); data[len(data) // 2] ^= 1; (a.shared / newest["path"]).write_bytes(data)
    r = step(a, work / "phone2", "restore", newest["title"], 0, work / "back.zip"); check(r["problem"] == CHANGED and not (work / "back.zip").exists(), "a changed archive is not restored", r)

    # Shaders: a folder of their own, found from the game's own path, by another phone too.
    os.environ["TOP"] = "Shaders"; kept = zips(a); shaders = work / "shaders"; shaders.mkdir(); (shaders / "one.xsh").write_bytes(b"recorded")
    r = save(a, phone, shaders, keep=2, unit="shaders:halo"); sent = [k for k in tree(a) if k.startswith("Xenith Backup/Shaders/Xbox 360/Halo Reach/")]
    check(r["sent"] and len(sent) == 1 and zips(a) == kept, "shaders go to a folder of their own", (r, sent))
    check(not save(a, phone, shaders, keep=2, unit="shaders:halo")["due"], "and are not sent twice")
    del os.environ["TOP"]
    check(not any("Shaders" in s["path"] for s in step(a, phone, "list")["saves"]), "they are not among the saves to restore")
    find = lambda near, title="Halo: Reach": step(a, work / "phone3", "shaders", "Xbox 360", title, near, work / "shaders.zip")
    for near in ("Xenith Backup/Games/Xbox 360/Halo Reach", "Xenith Backup/Games/Xbox 360", "Xenith Backup"):
        (work / "shaders.zip").unlink(missing_ok=True); r = find(near); check(r["found"] == sent and (work / "shaders.zip").exists(), "found from " + near, r)
    with zipfile.ZipFile(work / "shaders.zip") as z: check(z.read("one.xsh") == b"recorded", "and they are whole")
    r = find("Xenith Backup/Games/Xbox 360", "Another"); check(r["problem"] == 0 and not r["found"], "a game without any: nothing, and no error", r)

    # Checking games of one file, several files and folders.
    games = a.shared / "Xenith Backup/Games"; here = work / "games"; here.mkdir()
    names = {"Twin Disc.cue": b"FILE x", "Twin Disc.bin": random.randbytes(5_000_000), "é.bin": random.randbytes(70_000)}
    for name, data in names.items():
        for base in (games / "PlayStation" / "Twin Disc", here):
            base.mkdir(parents=True, exist_ok=True); (base / name).write_bytes(data)
    files = [{"path": f"Xenith Backup/Games/PlayStation/Twin Disc/{n}", "size": len(d)} for n, d in names.items()]
    def look(thorough, local="", which=None):
        (work / "files.json").write_text(json.dumps(which or files)); return step(a, phone, "check", work / "files.json", thorough, local)
    r = look(0); check(r["found"] == "fine", "fast check: fine", r)
    r = look(1, here); good = r["files"]; check(r["found"] == "fine" and all(f.get("sha256") for f in good), "thorough check: fine, hashes kept", r)
    target = games / "PlayStation/Twin Disc/Twin Disc.bin"; data = bytearray(names["Twin Disc.bin"]); data[4_000_000] ^= 1; target.write_bytes(data)
    check(look(0)["found"] == "fine", "one changed byte: the fast check cannot see it")
    r = look(1, "", good); check(r["found"] == "different" and "Twin Disc.bin" in r["detail"], "the thorough one does, without the phone's copy", r)
    target.write_bytes(data[:-5]); check(look(0)["found"] == "different", "another size: different")
    target.unlink(); r = look(0); check(r["found"] == "missing" and "Twin Disc.bin" in r["detail"], "deleted: missing", r)
    target.write_bytes(names["Twin Disc.bin"])
    renamed = [here / n for n in names]
    renamed = [p.rename(here / ("New " + p.name)) for p in renamed]
    (work / "files.json").write_text(json.dumps(good))
    r = step(a, phone, "same", work / "files.json", *renamed); check(len(r["there"]) == 3, "a renamed game is recognised", r)
    whole = sum(one.stat().st_size for one in renamed)
    r = step(a, phone, "same-of-many", work / "files.json", 10, *renamed)
    check(len(r["there"]) == 3 and r["which"] == 10 and r["read"] == whole and not r["none"] and r["again"] == 0, "ten others of its size: the game is read once", r)
    renamed[1].write_bytes(random.randbytes(5_000_000)); r = step(a, phone, "same", work / "files.json", *renamed); check(not r["there"], "another game of the same size is not", r)
    r = save(a, phone, saves, limit=0.001); (saves / "slot1.sav").write_bytes(b"last"); r = save(a, phone, saves, limit=0.001)
    check(r["problem"] == STOPPED and not r["sent"], "a stop is a stop", r); check(save(a, phone, saves)["sent"], "and later it goes on")
    check(untouched(), "nothing of others was touched in all of this")
finally:
    for server in [v for v in (globals().get("a"), globals().get("b")) if v]: server.stop()
print("FAILED" if failed else "ALL GOOD", kind, failed)
sys.exit(bool(failed))
