// SPDX-License-Identifier: GPL-3.0-or-later
#include "xr-uplink.h"
#include <pthread.h>
#include <time.h>

atomic_int xrUplinkAllowed, xrUplinkFeatures, xrShowRoi;
atomic_uint_fast64_t xrLatestUv;

// The control receiver and session teardown publish one bounded snapshot.
// The render thread never waits for either of them.
static pthread_mutex_t feedbackLock = PTHREAD_MUTEX_INITIALIZER;
static struct {
    XrRoiFeedback sample;
    uint64_t receivedMs;
    uint16_t sequence;
} feedback;

static uint64_t feedbackMs(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static uint16_t readRoi16(const uint8_t* p) {
    return (uint16_t)(p[0] | p[1] << 8);
}

static uint32_t readRoi32(const uint8_t* p) {
    return readRoi16(p) | ((uint32_t)readRoi16(p + 2) << 16);
}

void xrResetRoiFeedback(void) {
    pthread_mutex_lock(&feedbackLock);
    feedback.sample = (XrRoiFeedback){0};
    feedback.receivedMs = 0;
    feedback.sequence = 0;
    pthread_mutex_unlock(&feedbackLock);
}

void xrReceiveRoiFeedback(const uint8_t* data, unsigned size) {
    if (!data || size != 16) return;
    uint16_t seq = readRoi16(data), flags = readRoi16(data + 2);
    uint32_t active = readRoi32(data + 8), total = readRoi32(data + 12);
    if (flags > 1 || !total || active > total || (flags && !active)) return;
    pthread_mutex_lock(&feedbackLock);
    uint64_t now = feedbackMs();
    uint16_t delta = (uint16_t)(seq - feedback.sequence);
    const int required = XR_ROI | XR_ROI_FEEDBACK;
    if ((atomic_load(&xrUplinkFeatures) & required) == required &&
        (!feedback.receivedMs || now - feedback.receivedMs >= 2000 || (delta && delta < 32768))) {
        feedback.sequence = seq;
        feedback.receivedMs = now;
        feedback.sample.activeFrames = active;
        feedback.sample.totalFrames = total;
        feedback.sample.active = flags && atomic_load(&xrUplinkAllowed);
        feedback.sample.x = feedback.sample.active ? readRoi16(data + 4) : 0;
        feedback.sample.y = feedback.sample.active ? readRoi16(data + 6) : 0;
    }
    pthread_mutex_unlock(&feedbackLock);
}

XrRoiFeedback xrRoiFeedback(void) {
    XrRoiFeedback out = {0};
    int features = atomic_load(&xrUplinkFeatures);
    int allowed = atomic_load(&xrUplinkAllowed);
    int negotiated = (features & XR_ROI_FEEDBACK) && (features & XR_ROI);
    if (negotiated && pthread_mutex_trylock(&feedbackLock) == 0) {
        out = feedback.sample;
        out.fresh = feedback.receivedMs && feedbackMs() - feedback.receivedMs < 350;
        pthread_mutex_unlock(&feedbackLock);
    }
    out.enabled = (features & XR_ROI) != 0;
    out.negotiated = negotiated;
    if (!allowed || !out.fresh) {
        out.active = 0;
        out.x = out.y = 0;
    }
    uint64_t uv = atomic_load(&xrLatestUv);
    if (allowed && uv && (uint32_t)(feedbackMs() - (uv >> 32)) < 100) {
        out.tracking = 1;
        out.localX = (uint16_t)(uv >> 16);
        out.localY = (uint16_t)uv;
    }
    return out;
}
