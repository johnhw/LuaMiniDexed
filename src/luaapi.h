//
// luaapi.h
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//
// The C functions and types that Lua calls through the FFI.
//
// Each function is listed once, in LUAAPI_FUNCTIONS below. The list declares
// the C prototypes and builds the table that Lua's "native" module
// (lua/native.lua) turns into FFI function pointers, so the C and Lua sides
// cannot disagree. Types shared with Lua are declared with LUAAPI_TYPE, which
// both defines them for C++ and passes their text to ffi.cdef().
//
// All functions are called on core 0 from the main loop (never from an IRQ),
// unless their comment says otherwise.
//
#ifndef _luaapi_h
#define _luaapi_h

#include <stdint.h>
#include <stddef.h>

struct lua_State;
class CDevice;
class CMiniDexed;
class CLuaEngine;
class CUserInterface;

#define LUAAPI_STR_(...)	#__VA_ARGS__
#define LUAAPI_STR(...)		LUAAPI_STR_(__VA_ARGS__)

// Types shared with Lua
#define LUAAPI_TYPES							\
	/* An input event: a MIDI message from a device (see md_ev_*) */	\
	typedef struct md_event						\
	{								\
		uint32_t time;		/* CTimer clock ticks (us) */	\
		uint16_t length;	/* message length in bytes */	\
		uint8_t device;		/* md_ev_device_name() */	\
		uint8_t cable;						\
		uint8_t data[4];	/* bytes 0..3; longer messages: */	\
					/* read them with md_ev_read_long() */	\
		uint8_t routed;		/* 1: Lua handles it, C++ did not */	\
					/* (see md_midi_route) */		\
		uint8_t kind;		/* MD_EV_MIDI: a MIDI message; */	\
					/* else raw input to parse (D2) */	\
	} md_event;							\
									\
	enum								\
	{								\
		MD_EV_MIDI = 0,		/* a complete MIDI message */	\
		MD_EV_BYTES = 1,	/* MIDI bytes (serial, UDP): C++ */	\
					/* parses them, not queued */	\
		MD_EV_KEYS = 2,		/* USB keyboard report: modifiers, */	\
					/* 6 key codes */			\
		MD_EV_UI = 3,		/* UI input (device "ui"): */		\
		MD_UI_ENCODER = 1,	/*   1, CKY040::TEvent, hold seconds */	\
		MD_ROUTE_RAW = 0x10000,	/* md_midi_route: Lua parses the */	\
					/* device's raw input */		\
		MD_ROUTE_MENU = 0x20000,/* "ui": the menus are Lua's */	\
		MD_MENU_UPDATE = 1,	/* md_menu_pending: redraw */	\
		MD_MENU_UPDATE_PARAMETER = 2 /* a parameter changed */	\
	};								\
									\
	/* A file or directory (see md_fs_*) */				\
	typedef struct md_fileinfo					\
	{								\
		uint32_t size;						\
		uint16_t date;		/* FAT date and time */		\
		uint16_t time;						\
		uint8_t attrib;		/* FAT attributes, 0x10: directory */	\
		char name[256];						\
		char altname[13];	/* 8.3 name, if different */	\
	} md_fileinfo;

extern "C"
{
	LUAAPI_TYPES
}

// The TG setters: Y (X, name, CMiniDexed method, value type). Each is
// void name (unsigned nTG, int nValue).
#define LUAAPI_TG_SETTER_LIST(Y, X)					\
	Y (X, md_volume,		SetVolume,		unsigned)	\
	Y (X, md_pan,		SetPan,			unsigned)	\
	Y (X, md_expression,	SetExpression,		unsigned)	\
	Y (X, md_reverb_send,	SetReverbSend,		unsigned)	\
	Y (X, md_master_tune,	SetMasterTune,		int)		\
	Y (X, md_cutoff,		SetCutoff,		int)		\
	Y (X, md_resonance,	SetResonance,		int)		\
	Y (X, md_midi_channel,	SetMIDIChannel,		uint8_t)	\
	Y (X, md_mono,		setMonoMode,		uint8_t)	\
	Y (X, md_pb_range,		setPitchbendRange,	uint8_t)	\
	Y (X, md_pb_step,		setPitchbendStep,	uint8_t)	\
	Y (X, md_porta_mode,	setPortamentoMode,	uint8_t)	\
	Y (X, md_porta_gliss,	setPortamentoGlissando,	uint8_t)	\
	Y (X, md_porta_time,	setPortamentoTime,	uint8_t)	\
	Y (X, md_mw_range,		setModWheelRange,	uint8_t)	\
	Y (X, md_mw_target,	setModWheelTarget,	uint8_t)	\
	Y (X, md_fc_range,		setFootControllerRange,	uint8_t)	\
	Y (X, md_fc_target,	setFootControllerTarget, uint8_t)	\
	Y (X, md_bc_range,		setBreathControllerRange, uint8_t)	\
	Y (X, md_bc_target,	setBreathControllerTarget, uint8_t)	\
	Y (X, md_at_range,		setAftertouchRange,	uint8_t)	\
	Y (X, md_at_target,	setAftertouchTarget,	uint8_t)

#define LUAAPI_TG_SETTER_DECL(X, name, method, type)	\
	X (void, name, (unsigned nTG, int nValue))

// X (return type, name, (parameters))
#define LUAAPI_FUNCTIONS(X)						\
	/* Events (luaapi.cpp) */					\
	X (int, md_ev_pop, (md_event *pEvent))				\
	X (unsigned, md_ev_read_long, (uint8_t *pBuffer, unsigned nSize)) \
	X (const char *, md_ev_device_name, (unsigned nDevice))		\
	X (unsigned, md_ev_dropped, (void))				\
									\
	/* Serial console (luaapi.cpp) */				\
	X (int, md_con_read, (uint8_t *pBuffer, unsigned nSize))	\
	/* Input given back before a full reset: the new Lua state */	\
	/* reads it first (up to 4 KB) */				\
	X (void, md_con_unread, (const char *pText, unsigned nLength))	\
									\
	/* Tracing (luaapi.cpp, see trace.h) */				\
	X (void, md_trace_set_mask, (unsigned nMask))			\
	X (unsigned, md_trace_get_mask, (void))				\
	X (void, md_trace_write, (const char *pText))			\
	X (void, md_trace_flush, (void))				\
									\
	/* Time and system (luaapi.cpp) */				\
	X (uint64_t, md_clock_us, (void))				\
	X (void, md_exit, (int nCode))					\
									\
	/* Files and directories (luaapi.cpp), paths like "SD:/dir" */	\
	X (int, md_fs_dir_open, (const char *pPath))			\
	X (int, md_fs_dir_next, (int nHandle, md_fileinfo *pInfo))	\
	X (void, md_fs_dir_close, (int nHandle))			\
	X (int, md_fs_stat, (const char *pPath, md_fileinfo *pInfo))	\
	X (int, md_fs_mkdir, (const char *pPath))			\
	X (int, md_fs_unlink, (const char *pPath))			\
	X (int, md_fs_rename, (const char *pOld, const char *pNew))	\
									\
	/* MIDI (synthapi.cpp; md_midi_route in luaapi.cpp) */		\
	X (int, md_midi_inject, (const char *pDevice, const uint8_t *pMessage, \
				 unsigned nLength, unsigned nCable))	\
	X (int, md_midi_send, (const char *pDevice, const uint8_t *pMessage, \
			       unsigned nLength, unsigned nCable))	\
	X (int, md_midi_route, (const char *pDevice, unsigned nMask))	\
	X (int, md_midi_inject_raw, (const char *pDevice, const uint8_t *pData, \
				     unsigned nLength))			\
	X (int, md_midi_inject_packet, (const char *pDevice, const uint8_t *pData, \
					unsigned nLength, unsigned nCable)) \
	X (int, md_midi_fallback, (const char *pDevice, const uint8_t *pData, \
				   unsigned nLength, int bRaw))		\
									\
	/* Synthesizer (synthapi.cpp) */				\
	X (unsigned, md_tg_count, (void))				\
	X (unsigned, md_tg_max, (void))		/* CConfig::AllToneGenerators */ \
	X (void, md_keydown, (unsigned nTG, int nNote, unsigned nVelocity)) \
	X (void, md_keyup, (unsigned nTG, int nNote))			\
	X (void, md_sustain, (unsigned nTG, int bOn))			\
	X (void, md_sostenuto, (unsigned nTG, int bOn))			\
	X (void, md_hold, (unsigned nTG, int bOn))			\
	X (void, md_panic, (unsigned nTG, unsigned nValue))		\
	X (void, md_notes_off, (unsigned nTG, unsigned nValue))		\
	X (void, md_pitchbend, (unsigned nTG, int nValue))		\
	X (void, md_modwheel, (unsigned nTG, unsigned nValue))		\
	X (void, md_breath, (unsigned nTG, unsigned nValue))		\
	X (void, md_foot, (unsigned nTG, unsigned nValue))		\
	X (void, md_aftertouch, (unsigned nTG, unsigned nValue))	\
	X (void, md_tg_set, (unsigned nTG, unsigned nParameter, int nValue)) \
	X (void, md_global_set, (unsigned nParameter, int nValue))	\
	X (void, md_master_volume, (float fVolume))			\
	X (void, md_controllers_refresh, (unsigned nTG))		\
	/* Setters of one TG value. Unlike md_tg_set, these call the */	\
	/* CMiniDexed method directly, as the C++ MIDI handler does. */	\
	/* nTG < md_tg_max(); inactive TGs are ignored by the synth. */	\
	LUAAPI_TG_SETTER_LIST (LUAAPI_TG_SETTER_DECL, X)		\
	X (void, md_op_mask, (unsigned nTG, unsigned nMask))		\
	/* Voice SysEx: md_sysex_check returns Dexed's checkSystemExclusive */ \
	/* code; md_voice_dump writes a 163-byte single voice dump */	\
	X (int, md_sysex_check, (unsigned nTG, const uint8_t *pMessage, unsigned nLength)) \
	X (void, md_voice_load, (unsigned nTG, const uint8_t *pMessage)) \
	X (void, md_voice_data, (unsigned nTG, unsigned nOffset, unsigned nValue)) \
	X (void, md_voice_dump, (unsigned nTG, uint8_t *pBuffer))	\
	/* User interface (synthapi.cpp) */				\
	X (int, md_gpio_read, (unsigned nPin))	/* input, pull-up; -1: bad pin */ \
	X (void, md_reboot, (void))					\
	/* A full reset after this tick (a new Lua state); bSafe: */	\
	/* without the user's Lua files (luaengine.h) */		\
	X (void, md_system_reset, (int bSafe))				\
	/* Turns the Lua watchdog off (0) and on; returns the old */	\
	/* state */							\
	X (int, md_watchdog_enable, (int bEnable))			\
	/* Starts the watchdog's time again: for a run of separate */	\
	/* jobs in one pass (the console's commands) */			\
	X (void, md_watchdog_kick, (void))				\
	X (int, md_safe_mode, (void))					\
	/* Curves (src/curves.h, lua/curves.lua): slots 0..15; nTarget, */ \
	/* nInterp as CCurves::TTarget, TInterp. md_curve_start: 1 if */ \
	/* started; md_curve_stop: 1 if it ran (bRestore: apply the */	\
	/* setting again); md_curve_state: 0 none, 1 running, 2 ended; */ \
	/* md_curve_target: the setting, or the value applied now (NAN */ \
	/* if unknown), in the curve's range */				\
	X (int, md_curve_start, (unsigned nSlot, unsigned nTarget, unsigned nTG, \
				 unsigned nInterp, int bLoop, unsigned nPoints, \
				 const float *pTimes, const float *pValues))	\
	X (int, md_curve_stop, (unsigned nSlot, int bRestore))		\
	X (int, md_curve_state, (unsigned nSlot, float *pValue, float *pTime)) \
	X (float, md_curve_eval, (unsigned nInterp, int bLoop, unsigned nPoints, \
				  const float *pTimes, const float *pValues, float fTime)) \
	X (float, md_curve_target, (unsigned nTarget, unsigned nTG, int bApplied)) \
	/* Display (lua/display.lua): bytes for the display's */	\
	/* character device, escape sequences included. Traced as "display". */ \
	X (void, md_lcd_write, (const char *pData, size_t nLength))	\
	/* Writes so far, by anyone (display.lua redraws all if another */ \
	/* wrote); bytes written but not yet sent to the device; the */ \
	/* bytes sent to the device per main-loop pass (set if */	\
	/* nBytes > 0; returns the previous value) */			\
	X (unsigned, md_lcd_writes, (void))				\
	X (unsigned, md_lcd_queued, (void))				\
	X (unsigned, md_lcd_chunk, (unsigned nBytes))			\
	X (unsigned, md_menu_pending, (void))	/* MD_MENU_*, cleared */ \
	X (int, md_voice_param_get, (unsigned nTG, unsigned nOP, unsigned nOffset)) \
	X (void, md_voice_param_set, (unsigned nTG, unsigned nOP, unsigned nOffset, \
				      unsigned nValue))		\
	X (unsigned, md_voice_name, (unsigned nTG, char *pBuffer, unsigned nSize)) \
	X (void, md_voice_name_set, (unsigned nTG, const char *pName))	\
	/* A TG's controller in the engine only (synth.boot): */	\
	/* kind 0 pitch bend (range, step), 1 mod wheel, 2 foot, 3 breath, */ \
	/* 4 aftertouch (range, assignment, mode) */			\
	X (void, md_tg_controller, (unsigned nTG, unsigned nKind, unsigned nRange, \
				    unsigned nAssign, unsigned nMode))	\
	/* Network bring-up (lua/net.lua). IP addresses are */		\
	/* uint32_t, the first byte lowest; 0 is none (DHCP for nIP). */ \
	/* md_net_start returns -1 if this build has no network. */	\
	X (int, md_net_start, (const char *pType, const char *pHostname,	\
			       uint32_t nIP, uint32_t nMask, uint32_t nGateway, \
			       uint32_t nDNS, const char *pFirmwarePath,	\
			       const char *pWPAConfig))			\
	X (int, md_net_running, (void))					\
	/* bit 0: started, 1: services started, 2: ready (it */	\
	/* outlives a Lua restart) */					\
	X (unsigned, md_net_state, (void))				\
	X (uint32_t, md_net_ip, (void))					\
	X (void, md_net_udpmidi, (void))				\
	X (int, md_net_ftp, (const char *pUser, const char *pPassword))	\
	X (int, md_net_publish, (const char *pName, const char *pType,	\
				 unsigned nPort, const char *pText))	\
	X (void, md_net_unpublish, (const char *pName))		\
	X (void, md_net_syslog, (uint32_t nServer, unsigned nPort))	\
	X (void, md_net_ready, (int bInit, int bReady))		\
	X (void, md_net_test_link, (int nState))	/* tests: 0 down, 1 up, -1 real */ \
	X (unsigned, md_master_volume_get, (void))	/* 0..127 */	\
	X (void, md_master_volume_change, (int nDelta))		\
	/* Performances (lua/performance.lua) */			\
	X (void, md_note_limits, (unsigned nTG, unsigned nLow, unsigned nHigh, \
				  int nShift))				\
	X (void, md_perf_voice_load, (unsigned nTG, const uint8_t *pVoice)) \
	X (void, md_tg_voice, (unsigned nTG, uint8_t *pVoice))	/* 156 bytes */ \
	X (void, md_parameter_changed, (void))	/* the UI redraws */	\
	X (void, md_display_changed, (void))				\
									\
	/* Tests */							\
	X (void, md_test_engine, (int nTG, char *pDump, unsigned nSize))	/* TG < 0: effects */ \
	X (int, md_test_midi_gen, (const char *pDevice, unsigned nPeriodMs, unsigned nCount)) \
	X (void, md_test_encoder, (unsigned nEvent, unsigned nHoldSeconds))

extern "C"
{
#define LUAAPI_PROTOTYPE(type, name, params)	type name params;
	LUAAPI_FUNCTIONS (LUAAPI_PROTOTYPE)
#undef LUAAPI_PROTOTYPE
}

// C++ side
class CLuaAPI
{
public:
	// Stores the table _NATIVE { cdef = "...", { name, pointer, "type" }, ... }
	// in the Lua state, for lua/native.lua
	static void Register (lua_State *L);

	// The device md_con_read() reads from (the debug UART), or 0
	static void SetConsole (CDevice *pDevice);

	// The synthesizer the md_* synthesizer functions control (synthapi.cpp)
	static void SetSynthesizer (CMiniDexed *pSynthesizer);

	// The display md_lcd_write() writes to; set before the synthesizer is,
	// so that the boot screen can be drawn by Lua
	static void SetUserInterface (CUserInterface *pUI);

	// Calls MODULE.FUNCTION() in Lua with no arguments, for C++ hooks that
	// run outside Lua (never from a function Lua has called). False if
	// there is no engine, or the call failed (the error is logged).
	static void SetEngine (CLuaEngine *pEngine);
	static bool CallHook (const char *pModule, const char *pFunction);

	// Event queue producers. RegisterDevice runs at task level; PushMIDI
	// may be called from IRQ handlers on core 0. PushMIDI returns true if
	// Lua will handle the message (it is routed to Lua, see md_midi_route,
	// and was queued): the caller must not handle it then.
	static unsigned RegisterDevice (const char *pName);	// returns the device id
	static bool PushMIDI (unsigned nDevice, const uint8_t *pMessage,
			      size_t nLength, unsigned nCable);

	// Raw input of a transport (nKind: MD_EV_KEYS), for Lua to parse. Returns false (the caller parses it) unless the device is
	// routed with MD_ROUTE_RAW and the event was queued. IRQ safe.
	static bool PushRaw (unsigned nDevice, unsigned nKind,
			     const uint8_t *pData, size_t nLength);

	// Whether all of the bits of nMask are routed for the device
	static bool IsRouted (unsigned nDevice, unsigned nMask);

	// Routes all MIDI back to C++ (when Lua has stopped)
	static void ResetRoutes (void);

	// While suspended (Lua is stuck, see the watchdog in luaengine.cpp),
	// nothing is queued: C++ handles every message. IRQ safe.
	static void Suspend (bool bSuspend);

	// After a suspension: the note ons still queued are too late, Lua
	// skips them (their note offs, and all else, it still handles)
	static void DropQueuedNoteOns (void);

	// Empties the queue (before the Lua state is made again)
	static void ClearQueue (void);

private:
	static bool Push (unsigned nDevice, unsigned nKind, const uint8_t *pMessage,
			  size_t nLength, unsigned nCable);
};

#endif
