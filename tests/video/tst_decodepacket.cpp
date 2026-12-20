#include "streaming/video/decodepacket.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <vector>

#define CHECK(test) do { if (!(test)) { std::fprintf(stderr, "%s failed at line %d\n", #test, __LINE__); std::exit(1); } } while (false)

static void checkPacket()
{
    AVPacket* packet = av_packet_alloc();
    AVPacket* retained = av_packet_alloc();
    CHECK(packet && retained);
    CHECK(!DecodePacket::prepare(packet, -1, 16));
    CHECK(!DecodePacket::prepare(packet, INT_MAX, 16));

    // Simulate the unowned test frame used for decoder probing.
    uint8_t sample[] = {1, 2, 3};
    packet->data = sample;
    packet->size = sizeof(sample);
    CHECK(DecodePacket::prepare(packet, 4096, 16));
    CHECK(packet->buf && packet->data != sample);
    auto* data = packet->data;
    std::memset(data, 0xab, 4096);
    DecodePacket::finish(packet, 4096);
    CHECK(DecodePacket::prepare(packet, 128, 16));
    CHECK(packet->data == data);
    DecodePacket::finish(packet, 132); // SPS grew by four bytes.
    CHECK(packet->size == 132);
    for (int i = 0; i < AV_INPUT_BUFFER_PADDING_SIZE; ++i) CHECK(data[132 + i] == 0);

    // This is the ownership operation used by avcodec_send_packet().
    CHECK(av_packet_ref(retained, packet) == 0);
    CHECK(retained->data == data);
    CHECK(DecodePacket::prepare(packet, 64, 0));
    CHECK(packet->data != data);
    std::memset(packet->data, 0xcd, 64);
    DecodePacket::finish(packet, 64);
    CHECK(DecodePacket::prepare(packet, 2 * 1024 * 1024, 0));
    CHECK(packet->buf->size >= 2 * 1024 * 1024 + AV_INPUT_BUFFER_PADDING_SIZE);
    av_packet_free(&packet);
    CHECK(retained->size == 132);
    for (int i = 0; i < retained->size; ++i) CHECK(retained->data[i] == 0xab);
    av_packet_free(&retained);
}

// Compares fragment assembly plus FFmpeg packet retention, excluding decode,
// rendering, and the rest of the streaming pipeline. No timing pass threshold.
static double benchmark(int bytes, bool owned, bool delayed)
{
    AVPacket* packet = av_packet_alloc();
    AVPacket* refs[] = {av_packet_alloc(), av_packet_alloc()};
    CHECK(packet && refs[0] && refs[1]);
    std::vector<uint8_t> source(2 * bytes, 0xaa);
    std::vector<uint8_t> borrowed(2 * bytes + AV_INPUT_BUFFER_PADDING_SIZE);
    constexpr int count = 5000;
    const auto start = std::chrono::steady_clock::now();
    for (int i = 0; i < count; ++i) {
        const int length = bytes / 2 + (7919 * i) % bytes;
        if (owned) {
            CHECK(DecodePacket::prepare(packet, length, 0));
        }
        else {
            packet->data = borrowed.data();
            packet->size = length;
        }
        for (int j = 0; j < length; j += 1400) {
            std::memcpy(packet->data + j, source.data() + j, std::min(1400, length - j));
        }
        if (owned) DecodePacket::finish(packet, length);
        CHECK(av_packet_ref(refs[i % 2], packet) == 0);
        av_packet_unref(refs[(i + int(delayed)) % 2]);
    }
    const auto elapsed = std::chrono::steady_clock::now() - start;
    for (auto& ref : refs) av_packet_free(&ref);
    av_packet_free(&packet);
    return std::chrono::duration<double, std::micro>(elapsed).count() / count;
}

int main(int argc, char** argv)
{
    checkPacket();
    if (argc == 2 && std::strcmp(argv[1], "--benchmark") == 0) {
        for (int bytes : {83333, 208333, 666666}) {
            for (bool delayed : {false, true}) {
                const double before = benchmark(bytes, false, delayed);
                const double after = benchmark(bytes, true, delayed);
                std::printf("%d bytes, retain %d, borrowed %.3f us, owned %.3f us\n",
                            bytes, int(delayed), before, after);
            }
        }
    }
}
