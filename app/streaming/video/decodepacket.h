#pragma once

#include <climits>
#include <cstring>

extern "C" {
#include <libavcodec/avcodec.h>
}

namespace DecodePacket {
// Assemble fragments straight into reference-counted storage. FFmpeg can
// retain the payload on send instead of copying a borrowed byte array.
inline bool prepare(AVPacket* packet, int length, int extra)
{
    if (!packet || length <= 0 || extra < 0 ||
            length >= INT_MAX - AV_INPUT_BUFFER_PADDING_SIZE - extra) {
        return false;
    }

    const int capacity = length + extra;
    if (packet->buf &&
            packet->buf->size >= static_cast<size_t>(capacity + AV_INPUT_BUFFER_PADDING_SIZE) &&
            av_buffer_is_writable(packet->buf)) {
        packet->size = capacity;
        return true;
    }

    // A previous packet may still be in the decoder. Drop only our reference.
    av_packet_unref(packet);
    return av_new_packet(packet, capacity) == 0;
}

inline void finish(AVPacket* packet, int length)
{
    // On reuse, the tail may still contain bytes of a larger frame. Use the
    // final length after SPS fixup, not the original allocation size.
    packet->size = length;
    std::memset(packet->data + length, 0, AV_INPUT_BUFFER_PADDING_SIZE);
}
} // namespace DecodePacket
