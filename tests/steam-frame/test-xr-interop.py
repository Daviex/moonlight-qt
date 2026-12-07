#!/usr/bin/env python3
"""Run with python3 tests/steam-frame/test-xr-interop.py /path/to/Vibepollo.

Linux dependencies: C11 and C++20 compilers, patch, pkg-config, libpulse-dev
and libopus-dev. No headset, network, physical microphone or audio sink is used.
The two repositories stay untouched. The fixtures use the production SDP
helpers, packet sender and receiver, with the ENet transport mocked at its
send boundary. The guard checks complement rather than exercise encryption.
"""
import argparse
import os
from pathlib import Path
import re
import shlex
import subprocess
import tempfile


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
PACKAGE = ROOT / "packaging/steam-frame"
COMMON = ROOT / "moonlight-common-c/moonlight-common-c/src"


def between(source, start, end):
    pos = source.index(start)
    return source[pos:source.index(end, pos)]


def build_fixture(tmp, host):
    # Apply the same patch to isolated copies of the pinned common-c files.
    src = tmp / "src"
    src.mkdir()
    for name in ("RtspConnection.c", "SdpGenerator.c", "Limelight-internal.h", "ControlStream.c"):
        (src / name).write_text((COMMON / name).read_text())
    subprocess.run(["patch", "--batch", "--fuzz=0", "-p1"], cwd=tmp, check=True,
                   input=(PACKAGE / "uplink-common.patch").read_text(), text=True)
    rtsp = (src / "RtspConnection.c").read_text()
    sdp = (src / "SdpGenerator.c").read_text()
    internal = (src / "Limelight-internal.h").read_text()
    bridge = between((PACKAGE / "uplink-player.patch").read_text(),
                     "+unsigned int mlxrNegotiatedUplink(", "--- a/")
    parts = {
        "client-helpers.inc": "\n".join(line for line in internal.splitlines()
            if line.startswith(("#define SS_ENC_CONTROL_V2 ", "#define CTRL_CHANNEL_GENERIC ")))
            + "\n" + between(rtsp, "unsigned int xrOffered,", "static SOCKET sock")
            + between(sdp, "#define MAX_OPTION_NAME_LEN", "static int addGen3Options"),
        "client-offer.inc": between(rtsp, "xrOffered = xrNegotiated = 0;", "CaptureTimingEnabled = captureTimingSupportedBySdp"),
        "client-answer.inc": between(sdp, "xrNegotiated = 0;", "// If video encryption is supported"),
        "client-bridge.inc": "\n".join(line[1:] for line in bridge.splitlines() if line.startswith("+")),
        "client-feedback.inc": between((src / "ControlStream.c").read_text(),
                                        "if (ctlHdr->type == 0x5512", "if (CaptureTimingEnabled && encryptedControlStream && ctlHdr->type == CAPTURE_CLOCK_REPLY)"),
        "host-parse.inc": between((host / "rtsp.cpp").read_text().split("bool cmd_announce(", 1)[1],
                                  "std::vector<std::string_view> lines;", "// Initialize any omitted parameters"),
    }
    for name, text in parts.items():
        (tmp / name).write_text(text + "\n")


def check_transport(host):
    rtsp = (host / "rtsp.cpp").read_text()
    control = (host / "stream.cpp").read_text()
    checks = [
        (COMMON / "SdpGenerator.c", r'"x-nv-general.useReliableUdp", "13"'),
        (COMMON / "ControlStream.c", r'encryptedControlStream = APP_VERSION_AT_LEAST\(7, 1, 431\)'),
        (host / "rtsp.cpp", r'controlProtocolType\s*==\s*13.*?SS_ENC_CONTROL_V2'),
        (host / "stream.cpp", r'call\(\*type, session, next_payload, true\)'),
    ]
    for path, pattern in checks:
        if not re.search(pattern, path.read_text(), re.S):
            raise AssertionError(f"Review encrypted control transport in {path}: {pattern}")
    for ns in ("xr_gaze", "xr_mic"):
        for term in (f"{ns}::attribute", f"{ns}::negotiated"):
            if term not in rtsp:
                raise AssertionError(f"Missing host SDP integration: {term}")
        branch = control.split(f"type == {ns}::packet_type", 1)
        if len(branch) != 2 or "reinjected" not in branch[1].split("return;", 1)[0]:
            raise AssertionError(f"Missing decrypted-only dispatch for {ns}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("host", type=Path, help="Vibepollo checkout containing src/xr_gaze.h and src/xr_microphone.h")
    host = parser.parse_args().host.resolve() / "src"
    with tempfile.TemporaryDirectory(prefix="moonlight xr interop ") as folder:
        tmp = Path(folder)
        build_fixture(tmp, host)
        flags = shlex.split(subprocess.check_output(["pkg-config", "--cflags", "--libs", "opus", "libpulse"], text=True))
        subprocess.run([os.getenv("CC", "cc"), "-std=gnu11", "-I", tmp, "-I", PACKAGE, "-I", COMMON,
                        "-c", HERE / "xr-interop-client.c", "-o", tmp / "client.o", *flags], check=True)
        subprocess.run([os.getenv("CXX", "c++"), "-std=c++20", "-I", tmp, "-I", host,
                        HERE / "xr-interop-host.cpp", tmp / "client.o", "-pthread", *flags, "-o", tmp / "interop"], check=True)
        subprocess.run([tmp / "interop"], check=True, timeout=10)
        check_transport(host)
        print("XR interop passed: SDP, encrypted-channel guards, gaze ROI, encoded feedback and mono Opus")


if __name__ == "__main__":
    main()
