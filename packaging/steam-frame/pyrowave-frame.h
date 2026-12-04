#pragma once

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MlxrPyroWave MlxrPyroWave;

// The caller must consume or copy all three YUV420P planes during this call.
typedef void (*MlxrPyroWaveOutput)(void* context, const uint8_t* const planes[3], const int strides[3]);

// Test the actual Vulkan decode path with two known frames before offering the
// codec. Returns 0 on success, -1 on failure. Run before creating a decoder.
int mlxr_pyrowave_probe(void);

// Single-owner API. Serialize all decoder calls, including the initial probe.
MlxrPyroWave* mlxr_pyrowave_create(int width, int height);
// Accept one complete, uncompressed PyroWave access unit. Returns 0 after
// output() has run or -1 when the caller must discard the frame.
int mlxr_pyrowave_decode(MlxrPyroWave* decoder, const uint8_t* data, size_t size,
                         MlxrPyroWaveOutput output, void* context);
void mlxr_pyrowave_destroy(MlxrPyroWave* decoder);

#ifdef __cplusplus
}
#endif
