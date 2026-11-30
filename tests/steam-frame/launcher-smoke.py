#!/usr/bin/env python3
"""Exercise the Linux launcher with a loopback GameStream host and a mock XR player.

Run with the path to the built launcher. Requires its Qt runtime and openssl.
"""
import argparse
import json
import os
from pathlib import Path
import shutil
import ssl
import subprocess
import tempfile
import threading
from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit


HOST = "12345678-9abc-4def-8123-456789abcdef"
PLAYER = """#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
directory = Path(os.environ["MLXR_CONFIG_DIR"])
record = {"arguments": sys.argv[1:], "id": (directory / "uniqueid").read_text().strip(),
          "config": str(directory)}
Path(os.environ["XR_SMOKE_RESULT"]).write_text(json.dumps(record))
print("MLXR_STREAMING", flush=True)
sys.exit(11)
"""


def start_server(stack, handler, tls=None):
    server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    if tls:
        server.socket = tls.wrap_socket(server.socket, server_side=True)
    stack.callback(server.server_close)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    stack.callback(thread.join)
    stack.callback(server.shutdown)
    return server.server_port


def identity(root, name):
    cert, key = root / f"{name}.pem", root / f"{name}.key"
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                    "-subj", f"/CN={name}", "-keyout", key, "-out", cert],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return cert, key


def ini_pem(path):
    data = path.read_text().replace("\n", r"\n")
    return f'"@ByteArray({data})"'


def exercise(launcher, root):
    home = root / "home"
    settings = home / ".config" / "Moonlight Game Streaming Project" / "Moonlight.conf"
    settings.parent.mkdir(parents=True)
    player = root / "moonlight-xr"
    player.write_text(PLAYER)
    player.chmod(0o700)
    executable = root / "moonlight"
    shutil.copy2(launcher, executable)
    for name in ("lib", "plugins", "qml", "qt.conf", "assets"):
        bundled = launcher.parent / name
        if bundled.exists():
            (root / name).symlink_to(bundled, target_is_directory=bundled.is_dir())
    cert, key = identity(root, "localhost")
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain(cert, key)
    requests = []

    class Host(BaseHTTPRequestHandler):
        def do_GET(self):
            route = urlsplit(self.path).path
            requests.append(route)
            if route == "/serverinfo":
                body = (f"<hostname>smoke-pc</hostname><uniqueid>{HOST}</uniqueid>"
                        f"<HttpsPort>{https_port}</HttpsPort><LocalIP>127.0.0.1</LocalIP>"
                        "<PairStatus>1</PairStatus><appversion>7.1.431.0</appversion>"
                        "<GfeVersion>3.23.0.74</GfeVersion><state>SUNSHINE_SERVER_FREE</state>"
                        "<currentgame>0</currentgame><ServerCodecModeSupport>1</ServerCodecModeSupport>")
            elif route == "/applist":
                body = "<App><AppTitle>Desktop</AppTitle><ID>42</ID></App>"
            else:
                self.send_error(404)
                return
            data = f'<root status_code="200">{body}</root>'.encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *args):
            pass

    with ExitStack() as stack:
        https_port = start_server(stack, Host, tls)
        http_port = start_server(stack, Host)
        profiles = [("classic", "0123456789abcdef", 1280, 800, 42, 17000),
                    ("console", "fedcba9876543210", 1920, 1080, 60, 24000)]
        lines = ["[profilemanager]", "defaultProfile=classic", r"profiles\size=2"]
        for i, (name, *_) in enumerate(profiles, start=1):
            lines.extend([fr"profiles\{i}\id={name}", fr"profiles\{i}\name={name}"])
        lines.append("[profiles]")
        for name, uid, width, height, fps, bitrate in profiles:
            client_cert, client_key = identity(root, name)
            values = {"uniqueid": uid, "mdns": "false", "confwarnings": "false",
                      "certificate": ini_pem(client_cert), "key": ini_pem(client_key),
                      r"hosts\size": 1, r"hosts\1\uuid": HOST, r"hosts\1\hostname": "smoke-pc",
                      r"hosts\1\manualaddress": "127.0.0.1", r"hosts\1\manualport": http_port,
                      r"hosts\1\srvcert": ini_pem(cert)}
            overrides = {"width": width, "height": height, "fps": fps, "bitrate": bitrate,
                         "autoadjustbitrate": "false"}
            values.update({fr"gameStreamingSettings\{HOST}\42\{k}": v for k, v in overrides.items()})
            lines.extend(fr"{name}\{k}={v}" for k, v in values.items())
        settings.write_text("\n".join(lines) + "\n")
        for name, uid, width, height, fps, bitrate in profiles:
            result = root / f"{name}.json"
            runtime = root / "runtime"
            runtime.mkdir(mode=0o700, exist_ok=True)
            env = dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(home / ".config"),
                       XDG_CACHE_HOME=str(home / ".cache"), XDG_DATA_HOME=str(home / ".local/share"),
                       XDG_RUNTIME_DIR=str(runtime), XR_SMOKE_RESULT=str(result),
                       QT_QPA_PLATFORM=os.getenv("XR_SMOKE_QPA", "offscreen"), QT_QUICK_BACKEND="software",
                       MOONLIGHT_STEAM_FRAME_XR="1", MOONLIGHT_CONSOLE_UI=str(int(name == "console")))
            command = [executable, "stream", "--profile", name, "smoke-pc", "Desktop"]
            subprocess.run(command, cwd=root, env=env, timeout=50, check=True)
            record = json.loads(result.read_text())
            args = record["arguments"]
            assert "--qt-handoff-v1" in args and "--exit-to-caller" in args, args
            for flag, value in [("--host", HOST), ("--app", "42"), ("--mode", f"{width}x{height}x{fps}"),
                                ("--bitrate", str(bitrate))]:
                assert args[args.index(flag) + 1] == value, (flag, args)
            assert record["id"] == uid
            assert not Path(record["config"]).exists(), "temporary pairing files survived disconnect"
            print(f"{name}: profile, game overrides and disconnect passed", flush=True)
        assert "/serverinfo" in requests and "/applist" in requests, requests
        assert set(requests).isdisjoint({"/launch", "/resume", "/cancel"}), requests


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("launcher", type=Path)
    with tempfile.TemporaryDirectory(prefix="moonlight-xr-smoke-") as directory:
        exercise(parser.parse_args().launcher.resolve(strict=True), Path(directory))
