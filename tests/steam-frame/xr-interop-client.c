// SPDX-License-Identifier: GPL-3.0-or-later
// Compiled by test-xr-interop.py from the same package sources as the player.
#include <assert.h>
#include <math.h>
#include <pulse/pulseaudio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "Limelight.h"
#include "xr-uplink-state.c"

// Inject a synthetic waveform at the PulseAudio read boundary.
static int16_t pcm[960];
static const char* source;
#define pa_mainloop_iterate(...) 0
#define pa_context_get_state(...) PA_CONTEXT_READY
#define pa_stream_get_state(...) PA_STREAM_READY
#define pa_stream_get_device_name(...) source
#define pa_stream_peek(stream, data, size) (*(data) = pcm, *(size) = sizeof(pcm), 0)
#define pa_stream_drop(stream) 0
#include "xr-uplink.c"

#define LC_ASSERT assert
#define PltSafeStrcpy(dst, len, src) ((size_t)snprintf(dst, len, "%s", src) < (len))
#include "client-helpers.inc"

static int sunshine, encryptedControlStream, EncryptionFeaturesEnabled;
static int client = 1, peer = 1;
#define IS_SUNSHINE() sunshine
extern int receivePacket(uint16_t type, unsigned size, const void* data);
static int sendMessageAndForget(uint16_t type, unsigned size, const void* data, uint8_t channel,
                                unsigned flags, bool moreData) {
    assert(channel == CTRL_CHANNEL_GENERIC && flags == 0 && !moreData);
    return receivePacket(type, size, data);
}
#include "client-bridge.inc"

// Reproduce the host V2 to V1 conversion after authenticated decryption.
static void feedbackDispatch(const uint8_t* packet, unsigned size) {
    struct Header { uint16_t type; } *ctlHdr = malloc(size - 2);
    ctlHdr->type = readRoi16(packet);
    memcpy(ctlHdr + 1, packet + 4, size - 4);
    int packetLength = (int)size - 2;
    do {
        #include "client-feedback.inc"
        free(ctlHdr);
    } while (0);
}

void checkFeedback(const uint8_t* packet, const uint8_t* cleared) {
    atomic_store(&xrUplinkAllowed, 1);
    atomic_store(&xrLatestUv, xrPackUv(.5f, .25f, feedbackMs()));
    // Local-only tracking never grants permission for the network uplink.
    XrRoiFeedback f = xrRoiFeedback();
    assert(f.tracking && !f.enabled && !f.negotiated && !f.active && f.localX == 32768 && f.localY == 16384);
    atomic_store(&xrUplinkFeatures, mlxrNegotiatedUplink());
    assert(xrRoiFeedback().negotiated);
    encryptedControlStream = 0;
    feedbackDispatch(packet, 20);
    encryptedControlStream = 1;
    feedbackDispatch(packet, 19);
    assert(!xrRoiFeedback().fresh);
    feedbackDispatch(packet, 20);
    f = xrRoiFeedback();
    assert(f.active && f.fresh && f.activeFrames == 1 && f.totalFrames == 1 && f.x == 1234 && f.y == 54321);
    feedbackDispatch(cleared, 20);
    feedbackDispatch(packet, 20);  // late delivery must not resurrect the old gaze
    f = xrRoiFeedback();
    assert(!f.active && f.fresh && f.activeFrames == 1 && f.totalFrames == 2 && !f.x && !f.y);
    xrResetRoiFeedback();
    uint8_t wrapped[20];
    memcpy(wrapped, packet, 20);
    xrPut16(wrapped + 4, 65535);
    xrPut16(wrapped + 6, 2);
    feedbackDispatch(wrapped, 20);
    assert(!xrRoiFeedback().fresh);
    xrPut16(wrapped + 6, 1);
    feedbackDispatch(wrapped, 20);
    assert(xrRoiFeedback().active);
    feedbackDispatch(packet, 20);
    assert(feedback.sequence == 0);
    feedback.receivedMs -= 350;
    atomic_store(&xrLatestUv, xrPackUv(.5f, .5f, feedbackMs() - 100));
    f = xrRoiFeedback();
    assert(!f.fresh && !f.active && !f.tracking && !f.x && !f.y);
    xrUplinkStop();
    assert(!xrRoiFeedback().negotiated && !feedback.sample.totalFrames);
    // The next fixture calls pollMic directly, bypassing xrUplinkStart.
    atomic_store(&stop, 0);
}

const char* announce(const char* offer, unsigned allowed, int host, int encryptedRtspEnabled,
                     int encryptedControl, int v2, int format) {
    struct { const char* payload; } response = { offer };
    setenv("MLXR_ALLOW_ROI", allowed & XR_ROI ? "1" : "0", 1);
    setenv("MLXR_ALLOW_MIC", allowed & XR_MIC ? "1" : "0", 1);
    sunshine = host;
    encryptedControlStream = encryptedControl;
    EncryptionFeaturesEnabled = v2 ? SS_ENC_CONTROL_V2 : 0;
    int NegotiatedVideoFormat = format == 0 ? VIDEO_FORMAT_H264 : format == 1 ? VIDEO_FORMAT_H265 : VIDEO_FORMAT_AV1_MAIN8;
    #include "client-offer.inc"
    int err = 0;
    PSDP_OPTION optionHead = NULL;
    #include "client-answer.inc"
    static char result[512];
    int n = getSerializedAttributeListSize(optionHead);
    assert(!err && n < (int)sizeof(result));
    result[fillSerializedAttributeList(result, n, optionHead)] = 0;
    freeAttributeList(optionHead);
    return result;
}

int gaze(uint16_t seq, float u, float v, uint32_t sampleTime, uint32_t now) {
    uint8_t packet[8];
    xrRoiPacket(packet, seq, xrPackUv(u, v, sampleTime), now);
    return mlxrSendUplink(XR_ROI, packet, sizeof(packet));
}

int microphone(uint16_t seq, int allowed, int monitor) {
    for (int i = 0; i < 960; i++) pcm[i] = (int16_t)(12000 * sin(i * 0.0575958653));
    Capture c = {0};
    c.loop = (pa_mainloop*)&c;
    c.stream = (pa_stream*)&c;
    c.context = (pa_context*)&c;
    source = monitor ? "output.monitor" : "test";
    c.encoder = opus_encoder_create(48000, 1, OPUS_APPLICATION_VOIP, NULL);
    assert(c.encoder && opus_encoder_ctl(c.encoder, OPUS_SET_BITRATE(32000)) == OPUS_OK);
    atomic_store(&xrUplinkAllowed, allowed);
    int ok = pollMic(&c, &seq);
    opus_encoder_destroy(c.encoder);
    return ok;
}
