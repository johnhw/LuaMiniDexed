// For what includes NimBLE's headers alone: an assert that fails there ends Bluetooth, not the synth (ble_port_failed never
// returns: src/ble/npl.h)
#undef assert
#ifdef __cplusplus
extern "C"
#endif
void ble_port_failed (const char *file, int line) __attribute__ ((noreturn));
#define assert(expr)	((expr) ? (void) 0 : ble_port_failed (__FILE__, __LINE__))
#ifndef __cplusplus
#undef static_assert
#define static_assert	_Static_assert
#endif
