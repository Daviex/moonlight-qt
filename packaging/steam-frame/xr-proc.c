// SPDX-License-Identifier: GPL-3.0-only
// Poll /proc away from xrWaitFrame. A late reading is less useful than an
// explicit gap, especially when comparing receive drops to a loss burst.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "xr-proc.h"
#include "netdiag.h"
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t wake = PTHREAD_COND_INITIALIZER;
static pthread_t thread;
static void (*gpuReader)(char*, size_t, double);
static int running, quit, pending, ready;
static unsigned generation;
static struct timespec due;
static char iface[16], gpu[256];
static mlxr_rx_misc previous, sampled;
static double sampledAt;

static double seconds(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

static void* pollCounters(void* unused) {
    (void)unused;
    double last = seconds();
    pthread_mutex_lock(&lock);
    while (!quit) {
        while (!pending && !quit) pthread_cond_wait(&wake, &lock);
        if (quit) break;
        // Arm at the start of the window. An idle headset may have no render
        // tick at all in the last 100 ms before the next diagnostics line.
        const struct timespec deadline = due;
        int rc = pthread_cond_clockwait(&wake, &lock, CLOCK_MONOTONIC, &deadline);
        if (!rc) continue; // stop, rearm or a spurious wake
        pending = 0;
        if (rc != ETIMEDOUT) continue;
        unsigned request = generation;
        char device[sizeof(iface)];
        memcpy(device, iface, sizeof(device));
        pthread_mutex_unlock(&lock);

        // Keep filesystem I/O and driver calls outside the lock.
        char line[sizeof(gpu)] = {0};
        mlxr_rx_misc rx;
        double now = seconds();
        gpuReader(line, sizeof(line), now - last);
        last = now;
        mlxr_rx_misc_read("/proc", device, &rx);

        pthread_mutex_lock(&lock);
        if (request == generation) {
            sampledAt = now;
            memcpy(gpu, line, sizeof(gpu));
            sampled = rx;
            ready = 1;
        }
    }
    pthread_mutex_unlock(&lock);
    return NULL;
}

void xrProcStart(void (*readGpu)(char*, size_t, double)) {
    pthread_mutex_lock(&lock);
    gpuReader = readGpu;
    quit = pending = ready = 0;
    running = pthread_create(&thread, NULL, pollCounters, NULL) == 0;
    pthread_mutex_unlock(&lock);
}

void xrProcNetwork(const char* ifname) {
    mlxr_rx_misc baseline;
    mlxr_rx_misc_read("/proc", ifname, &baseline);
    pthread_mutex_lock(&lock);
    ++generation;
    ready = 0; // keep the next scheduled poll, now with the new interface
    snprintf(iface, sizeof(iface), "%s", ifname);
    previous = baseline;
    pthread_mutex_unlock(&lock);
}

void xrProcRequest(unsigned delayMs) {
    if (!running) return;
    pthread_mutex_lock(&lock);
    clock_gettime(CLOCK_MONOTONIC, &due);
    due.tv_nsec += (delayMs % 1000) * 1000000L;
    due.tv_sec += delayMs / 1000 + due.tv_nsec / 1000000000L;
    due.tv_nsec %= 1000000000L;
    ++generation;
    ready = 0;
    pending = 1;
    pthread_cond_signal(&wake);
    pthread_mutex_unlock(&lock);
}

void xrProcGpu(char* text, size_t size) {
    pthread_mutex_lock(&lock);
    // Seal the window. A late result must not be used by the receive line
    // below or leak into the next window after a pause or presenter switch.
    ++generation;
    pending = 0;
    if (ready && seconds() - sampledAt > 0.25) ready = 0;
    snprintf(text, size, "%s", ready ? gpu : "unavailable");
    pthread_mutex_unlock(&lock);
}

void xrProcRx(char* text, size_t size) {
    mlxr_rx_misc before, after;
    pthread_mutex_lock(&lock);
    if (!running && !gpuReader) {
        // The separate flat presenter has no XR frame loop to prefetch from.
        char device[sizeof(iface)];
        memcpy(device, iface, sizeof(device));
        unsigned epoch = generation;
        pthread_mutex_unlock(&lock);
        mlxr_rx_misc_read("/proc", device, &after);
        pthread_mutex_lock(&lock);
        if (epoch == generation) {
            sampled = after;
            ready = 1;
        }
    }
    int valid = ready;
    before = previous;
    if (valid) previous = after = sampled;
    else memset(&previous, 0, sizeof(previous));
    ready = 0;
    pthread_mutex_unlock(&lock);
    if (valid && (before.if_valid || before.udp_valid || before.sock_valid))
        mlxr_rx_misc_delta_text(&before, &after, text, size);
    else
        snprintf(text, size, "rx drop misc unavailable");
}

void xrProcStop(void) {
    if (running) {
        pthread_mutex_lock(&lock);
        quit = 1;
        pthread_cond_signal(&wake);
        pthread_mutex_unlock(&lock);
        pthread_join(thread, NULL);
    }
    pthread_mutex_lock(&lock);
    ready = pending = running = 0;
    gpuReader = NULL;
    pthread_mutex_unlock(&lock);
}
