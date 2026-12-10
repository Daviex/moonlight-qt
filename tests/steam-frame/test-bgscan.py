"""Run with python3 -B tests/steam-frame/test-bgscan.py. No root or radio needed."""
import importlib.util
from pathlib import Path
import socket
import tempfile
import threading
import unittest

source = Path(__file__).resolve().parents[2] / "packaging/steam-frame/bgscan/guard.py"
spec = importlib.util.spec_from_file_location("guard", source)
guard = importlib.util.module_from_spec(spec)
spec.loader.exec_module(guard)

ORIGINAL = "simple:30:-65:300"


class Fake:
    target = (":1.24", "/fi/w1/wpa_supplicant1/Interfaces/0/Networks/1")
    value = ORIGINAL
    fail_after_write = False

    def active(self):
        return self.target

    def exists(self, *target):
        return self.target == target

    def read(self, *target):
        assert self.exists(*target)
        return self.value

    def write(self, *args):
        assert self.exists(*args[:-1])
        self.value = args[-1]
        if self.fail_after_write:
            self.fail_after_write = False
            raise TimeoutError()


class Tests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.state = Path(tmp.name) / "restore.json"
        self.api = Fake()

    def request(self, command, expected):
        server, peer = socket.socketpair()
        with server, peer:
            peer.settimeout(3)
            worker = threading.Thread(target=guard.serve, args=(server, self.api, self.state))
            worker.start()
            peer.sendall(command)
            if expected:
                self.assertEqual(peer.recv(40), expected)
            if expected == b"paused\n":
                self.assertTrue(self.state.exists())
                self.assertEqual(self.api.value, "")
            peer.close()
            worker.join(3)
            self.assertFalse(worker.is_alive())
        self.assertFalse(self.state.exists())

    def test_disconnect(self):
        self.request(b"pause\n", b"paused\n")
        self.assertEqual(self.api.value, ORIGINAL)

    def test_write_timeout(self):
        self.api.fail_after_write = True
        self.request(b"pause\n", b"unavailable\n")
        self.assertEqual(self.api.value, ORIGINAL)

    def test_recover_after_kill(self):
        guard.pause(self.api, self.state)
        self.assertEqual(self.api.value, "")
        guard.restore(self.api, self.state)
        self.assertEqual(self.api.value, ORIGINAL)
        self.assertFalse(self.state.exists())

    def test_admin_override(self):
        guard.pause(self.api, self.state)
        self.api.value = "simple:40:-50:500"
        guard.restore(self.api, self.state)
        self.assertEqual(self.api.value, "simple:40:-50:500")

    def test_replaced_daemon(self):
        guard.pause(self.api, self.state)
        self.api.target = (":1.98", self.api.target[1])
        guard.restore(self.api, self.state)
        self.assertEqual(self.api.value, "")
        self.assertFalse(self.state.exists())

    def test_unrecognized_policy(self):
        for value in (None, "", "learn:30:-65:300", "simple:30:-65:300\n"):
            self.api.value = value
            self.request(b"pause\n", b"unchanged\n")
            self.assertEqual(self.api.value, value)

    def test_invalid_request(self):
        self.request(b"other\n", None)
        self.assertEqual(self.api.value, ORIGINAL)

    def test_getter_syntax(self):
        api = guard.Supplicant.__new__(guard.Supplicant)
        for raw, expected in (('""', ""), ('"' + ORIGINAL + '"', ORIGINAL), (None, None)):
            api.get = lambda *_: {"bgscan": raw}
            self.assertEqual(api.read(*self.api.target), expected)


if __name__ == "__main__":
    unittest.main()
