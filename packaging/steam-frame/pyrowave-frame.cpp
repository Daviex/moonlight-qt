// Vulkan decoding on an independent device, followed by synchronous readback
// for the player's planar video mailbox. No Qt or FFmpeg runtime dependency.
#include "pyrowave-frame.h"
#include "pyrowaveframing.h"
#include <volk.h>
#include <pyrowave.h>

#include <algorithm>
#include <array>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <exception>
#include <memory>
#include <vector>

struct MlxrPyroWave {
    pyrowave_device device = nullptr;
    pyrowave_decoder decoder = nullptr;
    PyroWaveFraming::Frame frame;
    std::array<std::vector<uint8_t>, 3> storage;
    pyrowave_cpu_buffer output{};
    int strides[3]{};

    ~MlxrPyroWave()
    {
        if (decoder) pyrowave_decoder_destroy(decoder);
        if (device) pyrowave_device_destroy(device);
    }
};

namespace {
constexpr int Width = 256;
constexpr int Height = 256;

void appendWord(std::vector<uint8_t>& bytes, uint32_t word)
{
    for (unsigned i = 0; i < 32; i += 8)
        bytes.push_back(static_cast<uint8_t>(word >> i));
}

// See pyrowave/pyrowave/bitstream/bitstream.md. At 256x256 each LL4 plane
// is exactly 8x8 coefficients. Send one occupied 8x8 tile in blocks 0, 4 and
// 8. One bit per coefficient, magnitude 1, zero detail bands. This fixture
// needs no encoder, which has stronger hardware requirements than the decoder.
std::vector<uint8_t> knownFrame(unsigned sequence)
{
    std::vector<uint8_t> data;
    appendWord(data, 0x80000000u | (sequence << 28) | ((Height - 1) << 14) | (Width - 1));
    appendWord(data, 3);
    for (unsigned plane = 0; plane < 3; ++plane) {
        appendWord(data, (sequence << 28) | (7u << 16) | 1);
        appendWord(data, (plane * 4u << 8) | (40u + 8u * plane));
        data.insert(data.end(), {0x55, 0x55, 0}); // 8 one-bit subblocks, QScale = 0
        data.insert(data.end(), 8, 0xff);
        data.insert(data.end(), 8, (plane + sequence) % 2 ? 0xff : 0);
        data.push_back(0); // word alignment
    }
    return data;
}

void reportGpu(pyrowave_device device)
{
    VkPhysicalDevice physical = VK_NULL_HANDLE;
    pyrowave_device_get_vk_device_handles(device, nullptr, &physical, nullptr);
    VkPhysicalDeviceVulkan13Properties props13{};
    props13.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_PROPERTIES;
    VkPhysicalDeviceVulkan11Properties props11{};
    props11.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_PROPERTIES;
    props11.pNext = &props13;
    VkPhysicalDeviceProperties2 props{};
    props.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2;
    props.pNext = &props11;
    vkGetPhysicalDeviceProperties2(physical, &props);
    VkPhysicalDeviceVulkan13Features vk13{};
    vk13.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES;
    VkPhysicalDeviceVulkan12Features vk12{};
    vk12.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES;
    vk12.pNext = &vk13;
    VkPhysicalDeviceFeatures2 features{};
    features.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2;
    features.pNext = &vk12;
    vkGetPhysicalDeviceFeatures2(physical, &features);
    const auto& gpu = props.properties;
    std::printf("Vulkan device=%s api=%u.%u.%u software=%u driver=0x%x\n",
                gpu.deviceName, VK_API_VERSION_MAJOR(gpu.apiVersion), VK_API_VERSION_MINOR(gpu.apiVersion),
                VK_API_VERSION_PATCH(gpu.apiVersion), unsigned(gpu.deviceType == VK_PHYSICAL_DEVICE_TYPE_CPU),
                gpu.driverVersion);
    std::printf("subgroupOperations=0x%x subgroupSize=%u..%u subgroupSizeControl=%u "
                "computeFullSubgroups=%u storageBuffer8BitAccess=%u timelineSemaphore=%u\n",
                props11.subgroupSupportedOperations, props13.minSubgroupSize, props13.maxSubgroupSize,
                vk13.subgroupSizeControl, vk13.computeFullSubgroups, vk12.storageBuffer8BitAccess,
                vk12.timelineSemaphore);
}

struct Check {
    unsigned sequence;
    bool valid = false;
};

void checkPixels(void* context, const uint8_t* const planes[3], const int strides[3])
{
    auto& check = *static_cast<Check*>(context);
    check.valid = true;
    for (unsigned i = 0; i < 3; ++i) {
        const int scale = i == 0 ? 1 : 2;
        uint8_t low = 255, high = 0;
        for (int y = 0; y < Height / scale; ++y) {
            const auto row = planes[i] + y * strides[i];
            const auto samples = std::minmax_element(row, row + Width / scale);
            low = std::min(low, *samples.first);
            high = std::max(high, *samples.second);
        }
        // Coarse coefficient 1.5 * 0.25 * (0.5 / 2^plane), shifted by 0.5.
        // Allow UNORM and intermediate floating-point rounding.
        const int magnitude = 48 >> i;
        const int expected = 128 + ((i + check.sequence) % 2 ? -magnitude : magnitude);
        std::printf("frame=%u plane=%u min=%d max=%d expected=%d\n",
                    check.sequence, i, low, high, expected);
        check.valid &= low >= expected - 2 && high <= expected + 2;
    }
}
}

MlxrPyroWave* mlxr_pyrowave_create(int width, int height)
try {
    if (width < 1 || width > 16384 || height < 1 || height > 16384 || ((width | height) & 1))
        return nullptr;
    auto codec = std::make_unique<MlxrPyroWave>();
    auto result = pyrowave_create_default_device(&codec->device);
    if (result != PYROWAVE_SUCCESS) {
        std::fprintf(stderr, "FAIL PyroWave Vulkan device initialization result=%d\n", result);
        return nullptr;
    }
    reportGpu(codec->device);
    pyrowave_decoder_create_info info{};
    info.device = codec->device;
    info.width = width;
    info.height = height;
    info.chroma = PYROWAVE_CHROMA_SUBSAMPLING_420;
    info.fragment_path = pyrowave_decoder_device_prefers_fragment_path(codec->device);
    if (const char* path = std::getenv("MLXR_PYROWAVE_PATH")) {
        if (!std::strcmp(path, "compute")) info.fragment_path = false;
        if (!std::strcmp(path, "fragment")) info.fragment_path = true;
    }
    std::printf("PyroWave path=%s size=%dx%d format=YUV420P\n",
                info.fragment_path ? "fragment" : "compute", width, height);
    result = pyrowave_decoder_create(&info, &codec->decoder);
    if (result != PYROWAVE_SUCCESS) {
        std::fprintf(stderr, "FAIL PyroWave decoder initialization result=%d\n", result);
        return nullptr;
    }
    codec->output.width = width;
    codec->output.height = height;
    codec->output.format = PYROWAVE_CPU_BUFFER_FORMAT_YUV420P;
    for (int i = 0; i < 3; ++i) {
        const int scale = i == 0 ? 1 : 2;
        codec->storage[i].resize((width / scale) * (height / scale));
        codec->output.data[i] = codec->storage[i].data();
        codec->output.plane_size_in_bytes[i] = codec->storage[i].size();
        codec->output.row_stride_in_bytes[i] = codec->strides[i] = width / scale;
    }
    return codec.release();
}
catch (const std::exception& error) {
    std::fprintf(stderr, "PyroWave create: %s\n", error.what());
    return nullptr;
}

int mlxr_pyrowave_decode(MlxrPyroWave* codec, const uint8_t* data, size_t size,
                         MlxrPyroWaveOutput output, void* context)
try {
    if (!codec || !data || !size || !output) return -1;
    const PyroWaveFraming::StreamGeometry geometry{codec->output.width, codec->output.height, false};
    std::string error;
    if (!PyroWaveFraming::parse(data, size, geometry, codec->frame, error)) {
        std::fprintf(stderr, "PyroWave framing: %s\n", error.c_str());
        return -1;
    }
    pyrowave_decoder_clear(codec->decoder);
    for (const auto& span : codec->frame.spans) {
        if (pyrowave_decoder_push_packet(codec->decoder, data + span.offset, span.size) != PYROWAVE_SUCCESS) {
            std::fprintf(stderr, "PyroWave rejected a record\n");
            return -1;
        }
    }
    if (!pyrowave_decoder_decode_is_ready(codec->decoder, false)) {
        std::fprintf(stderr, "PyroWave incomplete frame\n");
        return -1;
    }
    const auto result = pyrowave_decoder_decode_cpu_buffer_synchronous(codec->decoder, &codec->output);
    if (result != PYROWAVE_SUCCESS) {
        std::fprintf(stderr, "PyroWave synchronous GPU decode result=%d\n", result);
        return -1;
    }
    const uint8_t* planes[] = {codec->storage[0].data(), codec->storage[1].data(), codec->storage[2].data()};
    output(context, planes, codec->strides);
    return 0;
}
catch (const std::exception& error) {
    std::fprintf(stderr, "PyroWave decode: %s\n", error.what());
    return -1;
}

void mlxr_pyrowave_destroy(MlxrPyroWave* codec)
{
    delete codec;
}

int mlxr_pyrowave_probe(void)
try {
    std::unique_ptr<MlxrPyroWave> codec(mlxr_pyrowave_create(Width, Height));
    if (!codec) return -1;
    // An accepted device and a successfully submitted decode can still produce
    // corrupt pixels. Check each plane, then invert signs to detect stale data.
    for (unsigned sequence = 0; sequence < 2; ++sequence) {
        const auto input = knownFrame(sequence);
        Check check{sequence};
        if (mlxr_pyrowave_decode(codec.get(), input.data(), input.size(), checkPixels, &check) ||
            !check.valid) {
            std::fprintf(stderr, "FAIL PyroWave known-frame decode or pixel check\n");
            return -1;
        }
    }
    std::puts("PASS PyroWave known-frame Vulkan decode and readback");
    return 0;
}
catch (const std::exception& error) {
    std::fprintf(stderr, "FAIL PyroWave probe: %s\n", error.what());
    return -1;
}
