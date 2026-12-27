//
// npl.h: what runs NimBLE's host, and what it is given to run on
//
#ifndef _ble_npl_h
#define _ble_npl_h

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Forgets all timers and events, then makes the host again from nothing
void ble_port_start (void);

// Runs what is due, and returns. Called again and again by the one task
void ble_port_poll (void);

// From whoever builds it in (the kernel's task, the host test):
uint32_t ble_port_ms (void);
void ble_port_wait (void);	// called while the host waits for the controller: reads what it sent (h4.h), lets others run

#ifdef __cplusplus
}
#endif

#endif
