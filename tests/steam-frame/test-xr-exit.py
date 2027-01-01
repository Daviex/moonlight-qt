"""Exercise the patched XR worker without a headset. Pass the patched player source directory."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

src = Path(sys.argv[1]).resolve()
main = (src / "app/main.c").read_text(encoding="utf8")
# Compile the actual worker branches with the native reconnect implementation.
# Only the UI, clock and network operations are stubbed.
start = main.index("static void streamEnded(")
end = main.index("\n}", start) + 2
drop = main.index("int code = stream_termination_code();", end)
poll = main.index("mlxr_reconnect_poll(&g_rc", drop)
done = main.index("}", poll) + 1
test = r"""
#include <assert.h>
#include <stdio.h>
#include <stdatomic.h>
#include "reconnect.h"
static atomic_int g_sleptAtLaunch, g_streamSlept;
static int g_leaveWhy, slept, g_goneCode, g_goneLast, g_rcAnswered;
// No user response to a lower-rate offer in a headless session.
#define offerLowerRate(n) 0
#define mlxr_crash_slept_seconds() slept
#define MLOG_I(...) ((void)0)
#define MLXR_HOSTAPP_WHY_RATE 1
#define MLXR_HOSTAPP_TEXT_ENDED_RATE "ended after rate change"
typedef struct { int streamPc, streamApp; } Net;
static struct { int exitToCaller, file; } g_args = {1, 0};
static struct { char notice[128]; } g_launch;
static int g_endedSay, result, reason, now, retry;
static MlxrReconnect g_rc;
static MlxrReconnectOps g_rcOps;
enum { EXIT_OK = 0, EXIT_STREAM_ENDED = 10, LAUNCH_STREAMING = 1 };
#define MLXR_HOSTAPP_TEXT_ENDED "ended"
#define stopStream(n, quit) ((void)0)
#define pthread_mutex_lock(m) ((void)0)
#define pthread_mutex_unlock(m) ((void)0)
#define launcher_stream_ended(l, h) ((void)0)
#define teardownForRetry(n, why) (++retry)
#define monoMs() now
#define stream_termination_code() reason
static void endForCaller(int code, const char *fmt, ...) {
    assert((code == EXIT_OK) == (fmt == NULL));
    result = code;
}
""" + main[start:end] + """
static void tick(int failed) {
    int state = LAUNCH_STREAMING;
    Net host = {0, 1}, *n = &host;
    if (failed) {
""" + main[drop:done] + """
}
int main(void) {
    int codes[] = {0, -103, -104, -1, -102, MLXR_TERM_DECODER_FAILED};
    for (unsigned i = 0; i < sizeof(codes)/sizeof(*codes); i++) {
        mlxr_reconnect_init(&g_rc);
        reason = codes[i];
        result = -1;
        now = retry = 0;
        tick(1);
        if (reason == -1 || reason == -102 || reason == MLXR_TERM_DECODER_FAILED) {
            assert(retry == 1 && result == -1);
            now += MLXR_RECONNECT_DELAY1_MS;
            tick(0);
            assert(result == -1);
            now += MLXR_RECONNECT_DELAY2_MS;
            tick(0);
        } else assert(!retry);
        assert(result == (reason == 0 ? EXIT_OK : EXIT_STREAM_ENDED));
    }
    assert(!atomic_load(&g_streamSlept));
    slept = 3;
    reason = 0;
    tick(1);
    assert(atomic_load(&g_streamSlept) && result == EXIT_OK);
}
"""
with tempfile.TemporaryDirectory() as tmp:
    binary = Path(tmp) / ("exit-test.exe" if os.name == "nt" else "exit-test")
    flags = ["-DEHOSTDOWN=10064"] if os.name == "nt" else []
    subprocess.run([os.environ.get("CC", "gcc"), "-std=c11", *flags, "-I", str(src / "stream"),
                    str(src / "stream/reconnect.c"), "-x", "c", "-", "-o", str(binary)],
                   input=test, text=True, check=True)
    subprocess.run([str(binary)], check=True)
print("XR clean exit, fatal errors and exhausted reconnects passed")
