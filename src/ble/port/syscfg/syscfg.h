// NimBLE's settings, ours first: what is not said here is as NimBLE's own syscfg.h has it (each is an #ifndef there)
#ifndef _ble_syscfg_h
#define _ble_syscfg_h

// One connection, and only as the one that is connected to (BLE_CENTRAL: also as the one that connects)
#define MYNEWT_VAL_BLE_MAX_CONNECTIONS 1
#ifndef BLE_CENTRAL
#define MYNEWT_VAL_BLE_ROLE_CENTRAL 0
#define MYNEWT_VAL_BLE_ROLE_OBSERVER 0
#endif
#define MYNEWT_VAL_BLE_WHITELIST 0

// No pairing: a request for one is answered "not supported" by the host itself. BLE_PAIRING is for measuring its size
#ifdef BLE_PAIRING
#define MYNEWT_VAL_BLE_SM_LEGACY 0
#define MYNEWT_VAL_BLE_SM_SC 1
#else
#define MYNEWT_VAL_BLE_SM_LEGACY 0
#define MYNEWT_VAL_BLE_SM_SC 0
#endif

// The controller is ours to reach (h4.h), not a socket or NimBLE's own
#define MYNEWT_VAL_BLE_TRANSPORT_LL__custom 1
#define MYNEWT_VAL_BLE_TRANSPORT_LL__socket 0
#define MYNEWT_VAL_BLE_CONTROLLER 0
#define MYNEWT_VAL_BLE_TRANSPORT_ISO_COUNT 0
#define MYNEWT_VAL_BLE_TRANSPORT_ISO_FROM_HS_COUNT 0
#define MYNEWT_VAL_BLE_TRANSPORT_ISO_FROM_LL_COUNT 0
#define MYNEWT_VAL_BLE_TRANSPORT_EVT_SIZE 257	// (the whole of any event: Read Local Supported Commands has 70)
#define MYNEWT_VAL_BLE_TRANSPORT_EVT_DISCARDABLE_COUNT 4

#define MYNEWT_VAL_BLE_ATT_SVR_QUEUED_WRITE 0	// (nobody writes more than a packet here: less to attack)
#define MYNEWT_VAL_BLE_ATT_SVR_SIGNED_WRITE 0
#define MYNEWT_VAL_BLE_SVC_GAP_DEVICE_NAME "MiniDexed"

#include_next <syscfg/syscfg.h>

#endif
