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
