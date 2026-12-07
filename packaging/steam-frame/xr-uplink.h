// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <stdint.h>
#include <stdatomic.h>

enum { XR_ROI = 1, XR_MIC = 2, XR_ROI_FEEDBACK = 4 };
extern atomic_int xrUplinkAllowed, xrUplinkFeatures, xrShowRoi;
extern atomic_uint_fast64_t xrLatestUv;
// Local tracking and the most recent encoded region are independent.
// All coordinates are unsigned normalized video UVs, never stored in a profile.
typedef struct {
    int negotiated, fresh, active, tracking, enabled;
    uint16_t x, y, localX, localY;
    uint32_t activeFrames, totalFrames;
} XrRoiFeedback;
XrRoiFeedback xrRoiFeedback(void);
void xrReceiveRoiFeedback(const uint8_t* data, unsigned size);
void xrResetRoiFeedback(void);
void xrUplinkStart(void);
void xrUplinkStop(void);
unsigned int mlxrNegotiatedUplink(void);
int mlxrSendUplink(unsigned int type, const uint8_t* bytes, unsigned int size);

// Zero denotes no sample. Never wrap an invalid coordinate onto the video.
static inline uint64_t xrPackUv(float u, float v, uint64_t ms) {
    if (!(u >= 0 && v >= 0 && u <= 1 && v <= 1)) return 0;
    return (ms << 32) | ((uint64_t)(u * 65535 + 0.5f) << 16) | (uint16_t)(v * 65535 + 0.5f);
}

static inline void xrPut16(uint8_t* p, uint16_t v) {
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
}

static inline int xrRoiPacket(uint8_t* p, uint16_t seq, uint64_t uv, uint32_t ms) {
    int valid = uv && (uint32_t)(ms - (uint32_t)(uv >> 32)) < 100;
    xrPut16(p, seq);
    xrPut16(p + 2, (uint16_t)valid);
    xrPut16(p + 4, valid ? (uint16_t)(uv >> 16) : 0);
    xrPut16(p + 6, valid ? (uint16_t)uv : 0);
    return valid;
}
