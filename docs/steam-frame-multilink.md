# Steam Frame network paths for 2D streaming

## Decision

Use one selected connection for normal play. The Qt launcher exposes the
native player's automatic choice, home network, 6 GHz adapter and USB cable.
Automatic failover is optional and off by default. It reconnects the same
stream on a different link, which can briefly interrupt playback. Avoid it
on hosts that close the game when the client disconnects.

Valve documents its [wireless adapter and Multi-Link](https://help.steampowered.com/en/faqs/view/5409-A07D-2566-290C)
for different uses. The dedicated adapter works for flat and VR streams.
Valve currently limits simultaneous Multi-Link streaming to PC VR. Moonlight's
flat game in an OpenXR scene uses its own transport. No Steam setting turns
that connection into a Valve Multi-Link stream.

## What the current clients and host do

* In the [pinned XR player](https://github.com/simplysanatori/moonlight-xr-steam-frame/tree/009ae4726eb02c46e579348759db831d0539d678),
  `app/main.c::connectChosen` probes candidate addresses, verifies the paired
  PC on the selected route and retains one server connection. The network
  policy in `backend/netpath.c` compares latency, jitter, failed probes and
  available loss history. `stream/failover.c` can schedule a reconnect.
  Starting again also evaluates the new route's configured bitrate.
* The Qt handoff creates a private directory for each session. The native
  player's `netpath-history.ini` contains numeric measurements for home,
  adapter and USB, separate from the configured per-link bitrates. The
  native format combines Ethernet and Wi-Fi in its home history and does
  not distinguish Wi-Fi networks. Reusing it across different PCs or
  unrelated networks would bias future route choices.
* In this fork's `moonlight-common-c/src/VideoStream.c`, one UDP video socket
  feeds one RTP queue. Vibepollo's `src/stream.cpp` associates the session
  with one video peer and one audio peer. Its video send loop and PyroWave
  pacing use that route. A second normal launch would create a separate
  session instead of providing redundancy for one encoded picture.

## Proposed experiment for both repositories

1. Negotiate a versioned, optional video redundancy capability with a
   paired host. Keep one RTSP session, encoder, control channel and audio
   path. Legacy peers continue on one link. Confirm that both routes lead
   to the same paired host and are physically distinct before enabling a
   second video path.
2. Start with redundant copies of a bounded fraction of video packets.
   Send the same encoded packet on each path, preserve frame and sequence
   identity, and feed only the first valid copy to the shared reorder and
   recovery queue. Never wait for a late duplicate. Keep the existing
   video protection and session lifetime rules on both routes.
3. Limit extra traffic per route. If the secondary link is unavailable,
   its queue is full or its packets consistently arrive too late, stop
   copying without delaying the primary. Defer splitting unique packets
   across links until duplicate handling and recovery are proven.
4. Validate with repeatable loss, delay, out-of-order delivery, sequence
   wrap, USB removal, headset standby and reconnect cases. Confirm one
   decode per frame, no duplicate input or audio, bounded memory, and
   continued operation when either connection disappears. Run conventional
   codecs and PyroWave separately.

Compare Wi-Fi alone, adapter alone and simultaneous redundancy at the same
encoded bitrate and source workload. Measure useful recoveries before
deadline, late duplicates, unrecoverable pictures, network bytes per path,
decode latency, display cadence and headset power. Correlate frame IDs and
host timestamps before classifying a missed frame. An idle desktop can
legitimately generate fewer frames. Optical quality and comfort need a
headset trial. Until those checks pass, simultaneous transport remains a
proposal and should not be advertised as an available mode.
