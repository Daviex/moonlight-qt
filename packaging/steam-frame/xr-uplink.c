// SPDX-License-Identifier: GPL-3.0-or-later
// Only the stream worker touches the transport. No I/O on the OpenXR thread.
#include "xr-uplink.h"
#include <opus/opus.h>
#include <pulse/pulseaudio.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static atomic_int stop;
static pthread_t thread;
static int started;

static uint64_t millis(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

typedef struct {
    pa_mainloop* loop;
    pa_context* context;
    pa_stream* stream;
    OpusEncoder* encoder;
    int16_t samples[960];
    size_t used;
} Capture;

static void closeMic(Capture* c) {
    if (c->stream) {
        pa_stream_disconnect(c->stream);
        pa_stream_unref(c->stream);
    }
    if (c->context) {
        pa_context_disconnect(c->context);
        pa_context_unref(c->context);
    }
    if (c->loop) pa_mainloop_free(c->loop);
    if (c->encoder) opus_encoder_destroy(c->encoder);
    memset(c, 0, sizeof(*c));
}

// Non-blocking, so loss of focus and disconnect never wait for a capture read.
static int pollMic(Capture* c, uint16_t* seq) {
    if (!c->loop) {
        c->loop = pa_mainloop_new();
        if (!c->loop) return 0;
        c->context = pa_context_new(pa_mainloop_get_api(c->loop), "Moonlight XR microphone");
        if (!c->context || pa_context_connect(c->context, NULL, PA_CONTEXT_NOAUTOSPAWN, NULL) < 0) return 0;
    }
    if (pa_mainloop_iterate(c->loop, 0, NULL) < 0) return 0;
    pa_context_state_t state = pa_context_get_state(c->context);
    if (state != PA_CONTEXT_READY) return PA_CONTEXT_IS_GOOD(state);
    if (!c->stream) {
        const pa_sample_spec spec = { PA_SAMPLE_S16NE, 48000, 1 };
        const pa_buffer_attr attr = { 7680, UINT32_MAX, UINT32_MAX, UINT32_MAX, 1920 };
        c->encoder = opus_encoder_create(48000, 1, OPUS_APPLICATION_VOIP, NULL);
        if (!c->encoder) return 0;
        opus_encoder_ctl(c->encoder, OPUS_SET_BITRATE(32000));
        c->stream = pa_stream_new(c->context, "Microphone to paired PC", &spec, NULL);
        return c->stream && pa_stream_connect_record(c->stream, NULL, &attr, PA_STREAM_ADJUST_LATENCY) >= 0;
    }
    pa_stream_state_t s = pa_stream_get_state(c->stream);
    if (s != PA_STREAM_READY) return PA_STREAM_IS_GOOD(s);
    const char* device = pa_stream_get_device_name(c->stream);
    if (!device || strstr(device, ".monitor")) return 0;
    const void* data;
    size_t size;
    if (pa_stream_peek(c->stream, &data, &size) < 0) return 0;
    if (!size) return 1;
    if (!data) c->used = 0;
    const uint8_t* src = data;
    while (src && size && atomic_load(&xrUplinkAllowed) && !atomic_load(&stop)) {
        size_t take = sizeof(c->samples) - c->used;
        if (take > size) take = size;
        memcpy((uint8_t*)c->samples + c->used, src, take);
        src += take;
        size -= take;
        c->used += take;
        if (c->used == sizeof(c->samples)) {
            uint8_t packet[402];
            int n = opus_encode(c->encoder, c->samples, 960, packet + 2, 400);
            if (n > 0 && atomic_load(&xrUplinkAllowed) && !atomic_load(&stop)) {
                xrPut16(packet, (*seq)++);
                mlxrSendUplink(XR_MIC, packet, (unsigned int)n + 2);
            }
            c->used = 0;
        }
    }
    return pa_stream_drop(c->stream) >= 0;
}

static void* run(void* unused) {
    (void)unused;
    Capture mic = {0};
    uint16_t roiSeq = 0, micSeq = 0;
    uint64_t next = 0, retry = 0;
    int havePoint = 0;
    const int features = atomic_load(&xrUplinkFeatures);
    while (!atomic_load(&stop)) {
        uint64_t now = millis();
        int allowed = atomic_load(&xrUplinkAllowed);
        if ((features & XR_ROI) && now >= next) {
            uint8_t packet[8];
            uint64_t uv = allowed ? atomic_load(&xrLatestUv) : 0;
            int valid = xrRoiPacket(packet, roiSeq, uv, (uint32_t)now);
            if ((valid || havePoint) && (!valid || atomic_load(&xrUplinkAllowed))) {
                mlxrSendUplink(XR_ROI, packet, sizeof(packet));
                ++roiSeq;
            }
            havePoint = valid;
            next = now + 34;
        }
        if (!allowed && mic.loop) closeMic(&mic);
        if (allowed && (features & XR_MIC) && now >= retry && !pollMic(&mic, &micSeq)) {
            closeMic(&mic);
            fprintf(stderr, "XR microphone unavailable, retrying in 5 seconds\n");
            retry = now + 5000;
        }
        struct timespec delay = {0, mic.loop ? 3000000 : 6000000};
        nanosleep(&delay, NULL);
    }
    closeMic(&mic);
    return NULL;
}

void xrUplinkStart(void) {
    int features = (int)mlxrNegotiatedUplink();
    if (!features || started) return;
    atomic_store(&xrLatestUv, 0);
    atomic_store(&stop, 0);
    atomic_store(&xrUplinkFeatures, features);
    started = pthread_create(&thread, NULL, run, NULL) == 0;
    if (!started) atomic_store(&xrUplinkFeatures, 0);
}

void xrUplinkStop(void) {
    atomic_store(&stop, 1);
    if (started) pthread_join(thread, NULL);
    started = 0;
    atomic_store(&xrUplinkFeatures, 0);
    atomic_store(&xrLatestUv, 0);
    xrResetRoiFeedback();
}
