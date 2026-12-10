"""One systemd socket lease for the current Steam Frame wlan0 network."""
import json
import os
from pathlib import Path
import re
import signal
import socket
import time

WPA = "fi.w1.wpa_supplicant1"
BASE = "/fi/w1/wpa_supplicant1"
PROPS = "org.freedesktop.DBus.Properties"
STATE = Path("/run/moonlight-frame-bgscan/restore.json")
POLICY = re.compile(r"simple:[0-9]+:-?[0-9]+:[0-9]+")
stopping = False


class Supplicant:
    def __init__(self):
        import dbus
        self.dbus = dbus
        self.bus = dbus.SystemBus()

    def owner(self):
        return str(self.bus.get_name_owner(WPA))

    def get(self, owner, path, kind, key):
        return self.bus.call_blocking(owner, path, PROPS, "Get", "ss",
                                      (WPA + "." + kind if kind else WPA, key), timeout=2)

    def active(self):
        owner = self.owner()
        iface = self.bus.call_blocking(owner, BASE, WPA, "GetInterface", "s",
                                       ("wlan0",), timeout=2)
        if self.get(owner, iface, "Interface", "State") != "completed":
            return None
        network = str(self.get(owner, iface, "Interface", "CurrentNetwork"))
        if re.fullmatch(re.escape(iface) + r"/Networks/[0-9]+", network):
            return owner, network
        return None

    def exists(self, owner, network):
        if self.owner() != owner:
            return False
        iface = network.rsplit("/Networks/", 1)[0]
        if iface not in self.get(owner, BASE, "", "Interfaces"):
            return False
        return network in self.get(owner, iface, "Interface", "Networks")

    def read(self, owner, network):
        # The getter returns wpa_supplicant config syntax, including quotes.
        value = self.get(owner, network, "Network", "Properties").get("bgscan")
        if value is not None and len(value) >= 2 and value[0] == value[-1] == '"':
            return str(value[1:-1])
        return None

    def write(self, owner, network, value):
        # The setter adds its own quotes. Never save the network configuration.
        changes = self.dbus.Dictionary({"bgscan": self.dbus.String(value)},
                                       signature="sv", variant_level=1)
        self.bus.call_blocking(owner, network, PROPS, "Set", "ssv",
                               (WPA + ".Network", "Properties", changes), timeout=2)


def restore(api, state):
    if not state.exists():
        return
    owner, network, policy = json.loads(state.read_text())
    if not POLICY.fullmatch(policy):
        raise ValueError("Invalid recovery policy")
    # Only undo our own empty override on the original daemon and network.
    if api.exists(owner, network) and api.read(owner, network) == "":
        api.write(owner, network, policy)
        if api.read(owner, network) != policy:
            raise RuntimeError("Restore verification failed")
        print("Restored background Wi-Fi scans", flush=True)
    else:
        print("Original override no longer present", flush=True)
    state.unlink()


def pause(api, state):
    target = api.active()
    if not target:
        return None
    policy = api.read(*target)
    if not POLICY.fullmatch(policy or "") or api.active() != target:
        return None
    tmp = state.with_suffix(".tmp")
    tmp.write_text(json.dumps([*target, policy]))
    tmp.replace(state)
    api.write(*target, "")
    if api.read(*target) != "" or api.active() != target:
        raise RuntimeError("Pause verification failed")
    print("Paused background Wi-Fi scans", flush=True)
    return target


def serve(client, api, state):
    try:
        client.settimeout(2)
        request = b""
        deadline = time.monotonic() + 2
        while len(request) < 6 and not stopping:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                return
            client.settimeout(remaining)
            part = client.recv(6 - len(request))
            if not part:
                return
            request += part
        if request != b"pause\n" or stopping:
            return
        try:
            target = pause(api, state)
        except Exception:
            print("Cannot pause background Wi-Fi scans", flush=True)
            client.sendall(b"unavailable\n")
            return
        if not target:
            client.sendall(b"unchanged\n")
            return
        client.sendall(b"paused\n")
        client.settimeout(0.5)
        check = time.monotonic() + 5
        while not stopping:
            try:
                client.recv(1)  # EOF or any extra request ends this lease.
                break
            except socket.timeout:
                if time.monotonic() >= check:
                    if api.active() != target:
                        break
                    check = time.monotonic() + 5
    except OSError:
        pass  # Includes disconnects before the acknowledgement.
    finally:
        restore(api, state)


def stop(*_):
    global stopping
    stopping = True


def main():
    if os.getenv("LISTEN_PID") != str(os.getpid()) or os.getenv("LISTEN_FDS") != "1":
        raise RuntimeError("Expected systemd socket activation")
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    api = Supplicant()
    restore(api, STATE)
    with socket.socket(fileno=3) as listener:
        listener.settimeout(1)
        try:
            client, _ = listener.accept()
        except socket.timeout:
            return  # Recovery after a crash without a new client.
        with client:
            serve(client, api, STATE)


if __name__ == "__main__":
    try:
        main()
    except Exception:
        # Never put D-Bus payloads or network properties in the journal.
        raise SystemExit("Wi-Fi guard failed. Retrying recovery via systemd.") from None
