// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include <stddef.h>

// The stream worker resets the receive baseline, including on reconnect.
// All other calls come from the single active presenter.
void xrProcNetwork(const char* ifname);
void xrProcStart(void);
void xrProcRequest(unsigned delayMs);
// Finish the diagnostic window before the latency hook consumes its receive sample.
void xrProcSeal(void);
void xrProcRx(char* text, size_t size);
void xrProcStop(void);
