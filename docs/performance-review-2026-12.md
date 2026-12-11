# Moonlight performance review, December 2026

The comparison starts at `087d1814` on `feature/steam-frame-xr`. The two
players have separate video pipelines. Qt improvements also benefit the
Frame launcher, while its native player owns the Vulkan and OpenXR work.

## Measurements

| Workload | Previous | Updated | What was timed |
| --- | ---: | ---: | --- |
| Frame, projected 1440p | 2.054 ms | 1.293 ms | GPU warp and mip generation |
| Frame, flat 1440p | 4.182 ms | 3.262 ms | GPU warp and Quality supersampling to 1120×630 |
| Frame, kernel diagnostics | 1,073 µs | 4.7 µs | Median time on the presenter for one five-second sample |
| Qt, 1,000 sorted titles | 266.68 ms | 0.022 ms | Populating the visible model from an existing catalogue |
| Qt, 1,000 titles in reverse order | 3.14 ms | 0.36 ms | Merging an unchanged host poll with local flags |
| Qt, 250 saved game layouts | 0.82 ms | 0.16 ms | Reading ten picture settings from a warm profile |
| Qt, 208 KB compressed frame | 8.00 µs | 4.49 µs | Fragment assembly and FFmpeg reference, delayed release |

These are separate microbenchmarks. Adding the savings together would mix
different hardware, pipeline stages and sampling frequencies. They do not
measure input-to-display latency, complete menu load time or game FPS.

### Steam Frame

The Adreno 750 ran synthetic 2560×1440 P010 BT.709 SDR with guided chroma.
Each result is the median of six rounds of 31 GPU timestamp measurements,
alternating order. Projection excludes eye composition, environment rendering
and the compositor. The flat case requires active supersampling. The largest
output difference was one 8-bit step, affecting 148 of 14,745,600 bytes in
projection and 41 of 2,822,400 in the flat comparison. HDR, wide-gamut inputs
and unsupported specializations keep the general path. The patched native
shader tests include the color range, gaze marks and a pixel comparison of
the original mip chain against a single level.

The diagnostic benchmark invoked the player's GPU-client and receive-counter
readers on the headset with 200 synthetic open files and eight UDP sockets.
Over 201 samples, p99 on the calling thread fell from 4,065 µs to 13 µs.
The worker still performs the scans. It sampled 30 ms ahead in the benchmark
and missed no deadlines. Production requests the sample about 100 ms ahead.
The stream's loss recovery and the thermal guard keep their own timing.
Run `tests/steam-frame/test-proc-sampler.c` with `xr-proc.c`, the player's
backend headers and pthreads to exercise a blocked worker, reconnect,
stale samples and shutdown.

### Qt

The model and settings tests ran on Debian x86-64 with Qt 6.4.2. The model
numbers are medians of seven synthetic runs, excluding network, artwork and
QML painting. The first insertion shares the prepared vector. The update
also preserves hidden and direct-launch flags across host reordering.
Use `tests/backend/applist.pro` for batch notification and index contracts,
and `tst_steamframehandoff readPictureSection` for the settings benchmark.
The packet benchmark used FFmpeg 59.37, five rounds of 5,000 iterations.
Build `tests/video/decodepacket.pro` and run `tst_decodepacket --benchmark`.
Ten bundled H.264, HEVC and AV1 fixtures produced matching software output.

## Remaining work in order of value

1. Measure the same game and scene with the same room, headset refresh,
   codec, source cadence and network path. Compare loss and decoder-queue
   counters alongside GPU and compositor timing. A lower host frame rate can
   produce repeats on a 90 Hz headset without a presentation failure.
2. Profile the double-width stereo allocation when 3D is off. Deferring it
   could reduce memory pressure, but switching modes and recovering after
   allocation failure need device coverage before changing ownership.
3. Trace duplicate cover downloads during rapid navigation. Coalesce only
   within the same profile and host and keep cancellation on profile changes.
4. Measure the desktop decoder's idle polling and audio backpressure on real
   devices. Changing the delays without measuring CPU occupancy and underruns
   risks trading power for no visible gain. No audio, VRR, Wi-Fi or frame
   pacing policy was changed in this review.
