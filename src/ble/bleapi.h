//
// bleapi.h: what Bluetooth gives to Lua (lua/bluetooth.lua; lua_support/luaapi.h takes these in, with make BLE=1 only)
//
#ifndef _bleapi_h
#define _bleapi_h

#define BLE_TYPES								\
	/* The Bluetooth chip and BLE MIDI (md_ble_state; ble/bluetooth.h) */ \
	typedef struct md_ble_info					\
	{								\
		uint32_t state;		/* CBluetooth::TState */	\
		char why[96];		/* stopped: the reason; "": it was asked to */ \
		char chip[48];		/* what it calls itself */	\
		uint32_t subversion;	/* by which its firmware is known (the LMP's) */ \
		uint32_t version;	/* of HCI: 6 is Bluetooth 4.0 */ \
		uint8_t address[6];	/* lowest byte first */		\
		uint32_t clock;		/* kHz, the core's; 0: not known */ \
		uint32_t links;		/* how often somebody has connected */ \
		uint32_t interval;	/* us, the connection's */	\
		uint32_t received, sent, bytes;	/* MIDI packets; bytes that came */ \
		uint32_t gaps[8];	/* how far apart they came: under 5, 10, 15, */ \
					/* 20, 30, 50, 100 ms, longer */ \
		uint32_t interrupts, lost;	/* the serial line's; how often bytes were lost */ \
		uint32_t worst;		/* us, the task's longest pass */ \
	} md_ble_info;

#define BLE_FUNCTIONS(X)						\
	/* The chip started (nSteps 3), advertising as pName; or only asked */ \
	/* what it is (1), or given its firmware as well (2). 0: it runs, or */ \
	/* cannot run again before the next start of the Pi */		\
	X (int, md_ble_start, (const char *pName, unsigned nSteps))	\
	/* The file it waits for (state 2). 0: that is no firmware */	\
	X (int, md_ble_firmware, (const uint8_t *pData, unsigned nLength)) \
	/* Silent again, for this reason ("": none) */			\
	X (void, md_ble_stop, (const char *pWhy))			\
	X (void, md_ble_state, (md_ble_info *pInfo))			\
	/* A last word to the chip, at once: the Pi restarts */		\
	X (void, md_ble_goodbye, (void))

#endif
