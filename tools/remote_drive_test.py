#!/usr/bin/env python3
"""The same test as net_drive_test.py for FTP and WebDAV (needs `pip install pyftpdlib pyopenssl wsgidav cheroot`).
remote_drive_test.py <the test program> <an empty folder> ftp|ftp-old|ftps|http|https <a free port> [--serve]
"ftp-old" does not know MLSD. The port after it serves the same over a line that keeps breaking."""
import logging, os, pathlib, random, socket, subprocess, sys, threading, time

work, kind, port = pathlib.Path(sys.argv[2]).resolve() / sys.argv[3], sys.argv[3], int(sys.argv[4])
serve = "--serve" in sys.argv
listen = "0.0.0.0" if serve else "127.0.0.1"
shared, here = work / "shared", work / "here"
for folder in (shared / "Sub Folder" / "Déjà", here):
    folder.mkdir(parents=True, exist_ok=True)
for name, size in {"big.iso": 40_000_123, "empty.bin": 0, "small.nes": 24_592, "Sub Folder/Déjà/a.gba": 1_048_576}.items():
    if not (shared / name).exists():
        (shared / name).write_bytes(random.randbytes(size))
both = work / "both.pem"
if kind in ("ftps", "https"):
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "30", "-subj", "/CN=127.0.0.1", "-addext", "subjectAltName=IP:127.0.0.1",
                    "-keyout", str(work / "key.pem"), "-out", str(work / "cert.pem")], check=True, capture_output=True)
    both.write_text((work / "key.pem").read_text() + (work / "cert.pem").read_text())

def ftp(at, breaks):
    from pyftpdlib.authorizers import DummyAuthorizer
    from pyftpdlib.handlers import DTPHandler, FTPHandler, TLS_DTPHandler, TLS_FTPHandler
    from pyftpdlib.ioloop import IOLoop
    from pyftpdlib.servers import FTPServer, ThreadedFTPServer
    authorizer = DummyAuthorizer()
    authorizer.add_user("player", "secret", str(shared), perm="elradfmwMT")
    plain = TLS_DTPHandler if kind == "ftps" else DTPHandler
    class Data(plain):
        def __init__(self, *a, **k):
            super().__init__(*a, **k)
            self.left = random.randrange(3_000_000, 12_000_000) if breaks else 1 << 60
        def count(self, n):
            self.left -= n
            if self.left < 0 and not self._closed:
                self.cmd_channel.close(); self.close()
        def send(self, data):
            n = super().send(data); self.count(n); return n
        def recv(self, size):
            data = super().recv(size); self.count(len(data)); return data
    class Handler(TLS_FTPHandler if kind == "ftps" else FTPHandler):
        dtp_handler = Data
        use_sendfile = False
        auth_failed_timeout = 0
    Handler.authorizer = authorizer
    Handler.max_login_attempts = 100
    if kind == "ftps":
        Handler.certfile = str(both); Handler.tls_control_required = Handler.tls_data_required = True
    if kind == "ftp-old":
        Handler.proto_cmds = {k: v for k, v in FTPHandler.proto_cmds.items() if k not in ("MLSD", "MLST", "EPSV")}
        Handler._extra_feats = []
    if "--threads" in sys.argv:
        ThreadedFTPServer((listen, at), Handler).serve_forever()
    # One thread for each server: with more, pyftpdlib's threads now and then send an answer twice.
    FTPServer((listen, at), Handler, ioloop=IOLoop()).serve_forever()

def web(at):
    from cheroot import wsgi
    from cheroot.ssl.builtin import BuiltinSSLAdapter
    from wsgidav.wsgidav_app import WsgiDAVApp
    app = WsgiDAVApp({"provider_mapping": {"/dav": str(shared)}, "simple_dc": {"user_mapping": {"*": {"player": {"password": "secret"}}}}, "verbose": 0, "logging": {"enable": False},
                      "http_authenticator": {"accept_basic": True, "accept_digest": True, "default_to_digest": True}})
    server = wsgi.Server((listen, at), app, numthreads=8)
    if kind == "https":
        server.ssl_adapter = BuiltinSSLAdapter(str(work / "cert.pem"), str(work / "key.pem"))
    server.start()

def breaking(at, to, slow=False):
    listener = socket.create_server(("127.0.0.1", at))
    def pump(a, b, limit):
        passed = 0
        try:
            while data := a.recv(65536):
                b.sendall(data); passed += len(data)
                if slow: time.sleep(len(data) / 25_000_000)
                if passed > limit: break
        except OSError: pass
        for one in (a, b):
            try: one.shutdown(socket.SHUT_RDWR)
            except OSError: pass
    while True:
        a, _ = listener.accept(); b = socket.create_connection(("127.0.0.1", to))
        threading.Thread(target=pump, args=(a, b, 1 << 60), daemon=True).start()
        threading.Thread(target=pump, args=(b, a, 1 << 60 if slow else random.randrange(3_000_000, 12_000_000)), daemon=True).start()

logging.disable(logging.CRITICAL)
start = lambda f, *a: threading.Thread(target=f, args=a, daemon=True).start()
if kind.startswith("ftp"):
    start(ftp, port, False)
    if not serve: start(ftp, port + 1, True)
else:
    start(web, port)
    if not serve: start(breaking, port + 1, port); start(breaking, port + 2, port, True)
if serve:
    while True: time.sleep(60)
time.sleep(2)
front = {"ftp": "ftp://", "ftp-old": "ftp://", "ftps": "ftps://", "http": "http://", "https": "https://"}[kind]
code = subprocess.run([sys.argv[1], str(port), str(port + 1), str(shared), str(here), front], timeout=100).returncode
os._exit(code)
