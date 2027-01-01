// Compile against the player's backend/netdiag.h and the packaged xr-proc.c, with -pthread.
#include "netdiag.h"
#include "xr-proc.h"
#include <assert.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static pthread_mutex_t gate = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t cv = PTHREAD_COND_INITIALIZER;
static pthread_t presenter;
static int entered, release;
static atomic_uint drops;

void mlxr_rx_misc_read(const char* root, const char* iface, mlxr_rx_misc* out) {
    (void)root;
    memset(out, 0, sizeof(*out));
    snprintf(out->ifname, sizeof(out->ifname), "%s", iface);
    out->if_valid = 1;
    out->if_drop = ++drops;
    if (!pthread_equal(pthread_self(), presenter)) {
        pthread_mutex_lock(&gate);
        entered = 1;
        pthread_cond_signal(&cv);
        while (!release) pthread_cond_wait(&cv, &gate);
        pthread_mutex_unlock(&gate);
    }
}

void mlxr_rx_misc_delta_text(const mlxr_rx_misc* prev, const mlxr_rx_misc* cur, char* text, size_t size) {
    assert(!strcmp(prev->ifname, cur->ifname));
    snprintf(text, size, "%s +%d", cur->ifname, (int)(cur->if_drop - prev->if_drop));
}

int main(void) {
    alarm(5);
    presenter = pthread_self();
    char text[128];
    xrProcNetwork("wlan0");
    xrProcRx(text, sizeof(text));
    assert(!strcmp(text, "wlan0 +1"));
    xrProcStart();
    xrProcRequest(0);
    pthread_mutex_lock(&gate);
    while (!entered) pthread_cond_wait(&cv, &gate);
    // The presenter must finish even while the worker is blocked reading procfs.
    xrProcSeal();
    xrProcRx(text, sizeof(text));
    assert(strstr(text, "unavailable"));
    assert(drops == 3);
    xrProcNetwork("usb0");
    release = 1;
    pthread_cond_signal(&cv);
    pthread_mutex_unlock(&gate);
    usleep(30000);
    xrProcSeal();
    xrProcRx(text, sizeof(text));
    assert(strstr(text, "unavailable"));
    xrProcRequest(40);
    xrProcNetwork("usb0");
    usleep(80000);
    xrProcSeal();
    xrProcRx(text, sizeof(text));
    assert(!strcmp(text, "usb0 +1"));
    xrProcRequest(0);
    usleep(300000);
    xrProcSeal();
    xrProcRx(text, sizeof(text));
    assert(strstr(text, "unavailable"));
    xrProcStop();
    xrProcStart();
    xrProcSeal();
    xrProcRx(text, sizeof(text));
    assert(strstr(text, "unavailable"));
    xrProcRequest(10000);
    usleep(10000);
    xrProcStop();
    puts("PASS: delayed RX, network switch, scheduled poll, late sample, restart, cancellation, flat mode");
}
