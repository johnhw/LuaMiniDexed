//
// service.h: what the Pi offers over Bluetooth LE: MIDI, and a console on Nordic's UART service if it is asked for
//
#ifndef _ble_service_h
#define _ble_service_h

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// What comes from it, in the task that calls ble_port_poll
void ble_service_midi (const uint8_t *packet, size_t length);	// one packet (blemidi.h)
void ble_service_uart (const uint8_t *data, size_t length);
void ble_service_link (bool up);				// somebody connected, or is gone

// After ble_port_start and before the first ble_port_poll. It advertises as soon as the controller has answered.
bool ble_service_init (const char *name, bool uart);

bool ble_service_ready (void);		// the controller has answered, and it advertises or is connected
size_t ble_service_max (void);		// the longest packet to send now; 0: nobody listens
bool ble_service_send_midi (const uint8_t *packet, size_t length);
bool ble_service_send_uart (const uint8_t *data, size_t length);
unsigned ble_service_interval (void);	// the connection's, in us; 0: none

#ifdef __cplusplus
}
#endif

#endif
