#include "pyrowave-frame.h"

#include <algorithm>
#include <array>
#include <charconv>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <exception>
#include <memory>
#include <vector>

namespace {
using Bytes = std::vector<uint8_t>;

int number(const char* text)
{
    int n = 0;
    const auto end = text + std::strlen(text);
    const auto parsed = std::from_chars(text, end, n);
    return parsed.ec == std::errc{} && parsed.ptr == end ? n : 0;
}

void word(Bytes& data, uint32_t value)
{
    for (unsigned shift = 0; shift < 32; shift += 8)
        data.push_back(static_cast<uint8_t>(value >> shift));
}

// Synthetic dense 4:2:0 records following pyrowave/bitstream/bitstream.md.
// Keep every tile busy with one-bit magnitudes. Only LL4 has appreciable
// amplitude. Detail bands use such fine quantization that their contribution
// is within the UNORM tolerance. Invert signs each frame to catch stale data.
Bytes fixture(int width, int height, unsigned sequence)
{
    Bytes bytes;
    word(bytes, 0x80000000u | (sequence << 28) | ((height - 1) << 14) | (width - 1));
    word(bytes, 0);
    uint32_t blocks = 0;
    for (int level = 4; level >= 0; --level) {
        const int w = std::max(128, (width + 31) & ~31) >> (level + 1);
        const int h = std::max(128, (height + 31) & ~31) >> (level + 1);
        for (int plane = 0; plane < (level ? 3 : 1); ++plane) {
            for (int band = level == 4 ? 0 : 1; band < 4; ++band) {
                for (int y = 0; y < h; y += 32) {
                    for (int x = 0; x < w; x += 32) {
                        unsigned mask = 0, tiles = 0;
                        for (int t = 0; t < 16; ++t) {
                            if (x + 8 * (t % 4) < w && y + 8 * (t / 4) < h) {
                                mask |= 1u << t;
                                ++tiles;
                            }
                        }
                        const unsigned words = (8 + tiles * 19 + 3) / 4;
                        word(bytes, (sequence << 28) | (words << 16) | mask);
                        word(bytes, (blocks++ << 8) | (band == 0 ? 40 + 8 * plane : 144));
                        bytes.insert(bytes.end(), 2 * tiles, 0x55); // subblock bit widths
                        bytes.insert(bytes.end(), tiles, 0);        // QScale
                        bytes.insert(bytes.end(), 8 * tiles, 0xff); // magnitudes
                        bytes.insert(bytes.end(), 8 * tiles, (plane + sequence) % 2 ? 0xff : 0);
                        bytes.resize((bytes.size() + 3) & ~size_t(3), 0);
                    }
                }
            }
        }
    }
    for (int i = 0; i < 3; ++i)
        bytes[4 + i] = uint8_t(blocks >> (8 * i));
    return bytes;
}

struct Plane {
    int width, height, pitch;
    Bytes data;
};
using Picture = std::array<Plane, 3>;

bool verify(const Picture& picture, int frame)
{
    for (int i = 0; i < 3; ++i) {
        const auto& p = picture[i];
        const int expected = 128 + ((i + frame) % 2 ? -1 : 1) * (48 >> i);
        for (int y = 0; y < p.height; ++y) {
            for (int x = 0; x < p.width; ++x) {
                const int value = p.data[y * p.pitch + x];
                if (value < expected - 2 || value > expected + 2) {
                    std::fprintf(stderr, "FAIL frame=%d plane=%d x=%d y=%d value=%d expected=%d\n",
                                 frame, i, x, y, value, expected);
                    return false;
                }
            }
        }
    }
    return true;
}
}

extern "C" int mlxr_pyrowave_benchmark(const char* widthArg, const char* heightArg, const char* framesArg)
try {
    const int width = number(widthArg), height = number(heightArg), frames = number(framesArg);
    if (width < 128 || width > 8192 || height < 128 || height > 8192 || ((width | height) & 1) ||
        frames < 1 || frames > 100000) {
        std::fprintf(stderr, "Expected even dimensions in 128..8192 and frame count in 1..100000\n");
        return 2;
    }
    constexpr int warmup = 5;
    std::printf("SYNTHETIC PyroWave backend=Vulkan resolution=%dx%d format=YUV420P samples=%d warmup=%d\n",
                width, height, frames, warmup);
    if (mlxr_pyrowave_probe()) return 1;
    std::unique_ptr<MlxrPyroWave, decltype(&mlxr_pyrowave_destroy)> codec(
        mlxr_pyrowave_create(width, height), mlxr_pyrowave_destroy);
    if (!codec) return 1;
    const Bytes inputs[] = {fixture(width, height, 0), fixture(width, height, 1)};
    Picture picture{};
    for (int i = 0; i < 3; ++i) {
        auto& p = picture[i];
        p.width = i ? width / 2 : width;
        p.height = i ? height / 2 : height;
        p.pitch = (p.width + 63) & ~63;
        p.data.resize(p.pitch * p.height);
    }
    uint8_t* planes[] = {picture[0].data.data(), picture[1].data.data(), picture[2].data.data()};
    const int strides[] = {picture[0].pitch, picture[1].pitch, picture[2].pitch};
    std::vector<double> ms;
    ms.reserve(frames);
    using Clock = std::chrono::steady_clock;
    for (int frame = 0; frame < frames + warmup; ++frame) {
        const auto& input = inputs[frame % 2];
        const auto start = Clock::now();
        const int rc = mlxr_pyrowave_decode(codec.get(), input.data(), input.size(), planes, strides);
        const auto stop = Clock::now();
        if (rc || !verify(picture, frame)) return 1;
        if (frame >= warmup)
            ms.push_back(std::chrono::duration<double, std::milli>(stop - start).count());
    }
    std::sort(ms.begin(), ms.end());
    const auto percentile = [&](size_t p) { return ms[(ms.size() * p + 99) / 100 - 1]; };
    std::printf("PASS SYNTHETIC Vulkan %dx%d samples=%d input_bytes=%zu output_bytes=%d "
                "scope=decode+direct-readback p50_ms=%.3f p95_ms=%.3f pixels=verified\n",
                width, height, frames, inputs[0].size(), width * height * 3 / 2, percentile(50), percentile(95));
    return 0;
}
catch (const std::exception& e) {
    std::fprintf(stderr, "FAIL synthetic PyroWave benchmark: %s\n", e.what());
    return 1;
}
