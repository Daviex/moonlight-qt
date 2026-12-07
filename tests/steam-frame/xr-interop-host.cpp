// SPDX-License-Identifier: GPL-3.0-or-later
#include <cassert>
#include <cmath>
#include <opus/opus.h>
#include <string>
#include <unordered_map>
#include "xr_gaze.h"
#include "xr_microphone.h"

using namespace std::literals;
extern "C" {
const char* announce(const char*, unsigned, int, int, int, int, int);
unsigned mlxrNegotiatedUplink();
int mlxrSendUplink(unsigned, const uint8_t*, unsigned);
int gaze(uint16_t, float, float, uint32_t, uint32_t);
int microphone(uint16_t, int, int);
void checkFeedback(const uint8_t*, const uint8_t*);
}

static xr_gaze::state_t roi;
static xr_mic::queue_t mic;
static auto now = xr_gaze::clock::now();
static unsigned sent;

extern "C" int receivePacket(uint16_t type, unsigned size, const void* data) {
    ++sent;
    std::string_view bytes(static_cast<const char*>(data), size);
    if (type == xr_gaze::packet_type) return roi.receive(bytes, now);
    assert(type == xr_mic::packet_type);
    return mic.push(bytes, now);
}

static unsigned parse(std::string_view payload, int format) {
    // Directly use Vibepollo's ANNOUNCE parser, including its treatment of
    // Moonlight's space before CRLF in SDP attribute values.
    #include "host-parse.inc"
    return (xr_gaze::negotiated(true, args[xr_gaze::attribute], true, false, format) ? 1 : 0)
         | (args[xr_gaze::feedback_attribute] == "1" ? 4 : 0)
         | (xr_mic::negotiated(true, args[xr_mic::attribute], true, true, true) ? 2 : 0);
}

int main() {
    const auto offer = "v=0\na=" + std::string(xr_gaze::attribute) + ":1\na=" +
                       std::string(xr_mic::attribute) + ":1\n";
    const auto feedback = "a=" + std::string(xr_gaze::feedback_attribute) + ":1\n";
    assert(!parse(announce(feedback.c_str(), 1, 1, 1, 1, 1, 1), 1));
    for (int format : {0, 1, 2}) {
        for (unsigned allow = 0; allow <= 3; ++allow) {
            const auto expected = allow & (format == 2 ? 2u : 3u);
            assert(parse(announce(offer.c_str(), allow, 1, 1, 1, 1, format), format) == expected);
            assert(mlxrNegotiatedUplink() == expected);
            const auto extended = expected | (expected & 1 ? 4u : 0u);
            assert(parse(announce((offer + feedback).c_str(), allow, 1, 1, 1, 1, format), format) == extended);
            assert(mlxrNegotiatedUplink() == extended);
        }
    }
    for (const auto* invalid : {"", "a=x-ss-video[0].gazeRoi:10\n", "a=x-ss-audio[0].micOpus:0\n"}) {
        assert(!parse(announce(invalid, 3, 1, 1, 1, 1, 1), 1));
        assert(!mlxrNegotiatedUplink());
    }
    for (int missing = 0; missing < 4; ++missing) {
        announce((offer + feedback).c_str(), 3, missing != 0, missing != 1, missing != 2, missing != 3, 1);
        assert(!mlxrNegotiatedUplink());
        assert(!gaze(0, .5f, .5f, 1, 1));
        assert(microphone(0, 1, 0) && sent == 0);
    }
    assert(!xr_gaze::negotiated(true, "1", true, true, 1));
    assert(!xr_gaze::negotiated(true, "1", false, false, 1));
    assert(!xr_mic::negotiated(true, "1", true, true, false));
    assert(!xr_mic::negotiated(true, "1", true, false, true));
    assert(!xr_mic::negotiated(true, "1", false, true, true));
    assert(parse(announce((offer + feedback).c_str(), 1, 1, 1, 1, 1, 1), 1) == 5);
    xr_gaze::state_t encoder(true);
    encoder.encoded(xr_gaze::point_t{1234, 54321}, now);
    auto applied = encoder.take_feedback(now);
    encoder.encoded(std::nullopt, now + 100ms);
    auto cleared = encoder.take_feedback(now + 100ms);
    assert(applied && cleared);
    checkFeedback(applied->data(), cleared->data());
    assert(parse(announce(offer.c_str(), 3, 1, 1, 1, 1, 1), 1) == 3);
    uint8_t buffer[403] {};
    assert(!mlxrSendUplink(1, buffer, 7) && !mlxrSendUplink(1, buffer, 9));
    assert(!mlxrSendUplink(2, buffer, 2) && !mlxrSendUplink(2, buffer, 403));
    assert(sent == 0);

    assert(gaze(65535, .25f, .75f, 1000, 1099));
    auto p = roi.current(now);
    assert(p && p->x == 16384 && p->y == 49151);
    std::vector<int8_t> map;
    xr_gaze::fill_map(map, 2560, 1440, 1, p);
    assert(map.size() == 80 * 45 && map[33 * 80 + 20] == -5 && map.front() == 0);
    assert(!gaze(65535, 1, 1, 1001, 1001));
    assert(gaze(0, 1, 0, 1000, 1100) && !roi.current(now));
    assert(gaze(1, 1, 0, UINT32_MAX - 4, 3));
    assert(roi.current(now)->x == 65535 && roi.current(now)->y == 0);
    assert(!roi.current(now + 250ms));
    assert(gaze(2, NAN, .1f, 1010, 1011) && !roi.current(now));

    sent = 0;
    assert(microphone(0, 0, 0) && sent == 0);
    assert(!microphone(0, 1, 1) && sent == 0);
    auto* decoder = opus_decoder_create(xr_mic::sample_rate, 1, nullptr);
    assert(decoder);
    for (uint16_t seq : {65535, 0}) {
        assert(microphone(seq, 1, 0) && sent == 1);
        sent = 0;
        auto packet = mic.next();
        assert(packet && packet->size > 0 && packet->size <= 400);
        int16_t output[xr_mic::frame_samples] {};
        assert(opus_decode(decoder, packet->opus.data(), packet->size, output, xr_mic::frame_samples, 0)
               == xr_mic::frame_samples);
        assert(std::any_of(std::begin(output), std::end(output), [](auto s) { return std::abs(s) > 500; }));
    }
    opus_decoder_destroy(decoder);
    mic.close();
    assert(!mic.next());
}
