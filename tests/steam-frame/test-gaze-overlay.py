#!/usr/bin/env python3
"""GPU check for the Steam Frame gaze overlay, without a headset or a live stream.

Run after building the patched native player, using its generated SPIR-V:
  python3 tests/steam-frame/test-gaze-overlay.py build/steam-frame/player-build/1.4.0
Requires a native GCC-compatible CC, Vulkan SDK/driver and OpenXR headers.
Use --include DIR for extra SDK headers, e.g. with a cross-built player.
"""

import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile


CHECKS = r"""
static void testGaze(void) {
    const uint32_t W = 1280, H = 720;
    Video flat;
    Target t;
    videoMake(&flat, W, H, fillGrey);
    targetMake(&t, W, H, UNORM);
    // Expand the same grey frame to the two-plane 10-bit path introduced in 1.4.
    Video10 ten = {W, H, malloc((size_t)W * H * 2), malloc((size_t)W * H)};
    for (size_t i = 0; i < (size_t)W * H; ++i) ten.Y[i] = flat.Y[i] * 4;
    for (size_t i = 0; i < (size_t)W * H / 4; ++i) {
        ten.C[2 * i] = flat.U[i] * 4;
        ten.C[2 * i + 1] = flat.V[i] * 4;
    }
    if (video10Upload(&ten, 0, 0)) {
        check(0, "P010 upload");
        return;
    }
    for (int kind = 0; kind < 3; ++kind) {
        if (kind == 1 && !nv12Ok) continue;
        MlxrWarpParams w = warpDefaults(kind == 2 ? &ten.v : kind ? &flat.nv : &flat.yuv);
        uint8_t* base = runWarp(&t, &w);
        w.gazeDot = 1;
        w.gazeU = .25f;
        w.gazeV = .375f;
        uint8_t* a = runWarp(&t, &w);
        int dot = 4 * (270 * W + 320);
        check(a[dot] < 15 && a[dot+1] > 190 && a[dot+2] > 240, "cyan local marker");
        // Host center (640, 360), radius 0.23 * 720 = 165.6 source pixels.
        int rim = 4 * (360 * W + 805);
        check(!memcmp(a + rim, base + rim, 4), "local marker has no encoder rim");
        w.gazeRing = 1;
        w.hostU = w.hostV = .5f;
        uint8_t* b = runWarp(&t, &w);
        check(b[rim+1] > 235 && b[rim+2] < 130, "green host rim at expected radius");
        check(!memcmp(b + dot, a + dot, 4), "local marker remains independent");
        w.gazeDot = 0;
        w.zoomSize = .5f;
        w.zoomX = w.zoomY = .25f;
        uint8_t* z = runWarp(&t, &w);
        int zoom = 4 * (360 * W + 971);
        check(z[zoom+1] > 230 && z[zoom+2] < 130, "zoom maps video UV");
        check(!memcmp(z + rim, base + rim, 4), "old rim removed");
        w.gazeRing = 0;
        uint8_t* off = runWarp(&t, &w);
        check(!memcmp(off, base, (size_t)W * H * 4), "hiding all marks restores the flat image");
        free(off);
        free(z);
        free(b);
        free(a);
        free(base);
    }
    video10Free(&ten);
    videoFree(&flat);
    targetFree(&t);
    if (!nv12Ok) printf("NV12 unavailable, tested planar YUV and P010\n");
}
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build", type=Path)
    parser.add_argument("--include", type=Path, action="append", default=[])
    args = parser.parse_args()
    src = args.build.resolve() / "src"
    shaders = args.build.resolve() / "obj" / "shaders"
    tests = src / "tests" / "shaders"
    core = src / "xr" / "core"
    # Reuse the pinned player's test driver and image readback, without editing its checkout.
    driver = (tests / "test_shaders.c").read_text(encoding="utf-8")
    start, table = "static void testSharpen(void)", "void (*fn)(void);\n    } tests[] = "
    if driver.count(start) != 1 or driver.count(table) != 1:
        raise RuntimeError("Player shader fixture changed; refresh the gaze test hooks")
    # Only register the two groups we run. Other groups pull in the player's
    # POSIX settings storage, which cannot be compiled by a native Windows CC.
    prefix, rest = driver.replace(start, CHECKS + start).split(table)
    driver = prefix + table + '{{"gaze", testGaze}, {"warp_identity", testWarpIdentity}};' + rest.split(";", 1)[1]
    for name in ("warp.frag.inc", "warp.nv12.frag.inc", "warp.p010.frag.inc"):
        if not (shaders / name).is_file():
            raise RuntimeError(f"Build the player first. Missing {shaders / name}")
    includes = [src / "shaders", shaders, tests, core, src / "ui", src / "ui" / "third_party",
                src / "third_party" / "OpenXR-SDK" / "include", *args.include]
    with tempfile.TemporaryDirectory() as directory:
        test = Path(directory) / "test.c"
        test.write_text(driver, encoding="utf-8")
        exe = test.with_suffix(".exe" if os.name == "nt" else ".bin")
        subprocess.run([os.environ.get("CC", "cc"), "-std=gnu11", "-O1",
                        '-DMLXR_TEXT_FONT="NotoSans-Regular.ttf"', *[f"-I{x}" for x in includes],
                        test, tests / "vkh.c", tests / "text_scene.c", src / "shaders" / "passes.c",
                        core / "xr_grade.c", core / "xr_math.c", core / "xr_glow.c",
                        "-lvulkan-1" if os.name == "nt" else "-lvulkan", "-lm", "-o", exe], check=True)
        for group in ("gaze", "warp_identity"):
            status = subprocess.run([exe, group], cwd=directory).returncode
            if status:
                return status  # 77 means no Vulkan device
    return 0


if __name__ == "__main__":
    sys.exit(main())
