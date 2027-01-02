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
// cannot disagree. Types shared with Lua are declared in LUAAPI_TYPES (and
// the HDMI console's in SCREENINFO_TYPES, core/screeninfo.h), which both
// define them for C++ and pass their text to ffi.cdef().
//
// All functions are called on core 0 from the main loop (never from an IRQ),
// unless their comment says otherwise.
//
#ifndef _luaapi_h
#define _luaapi_h

#include "screeninfo.h"
#include <stdint.h>
#include <stddef.h>

struct lua_State;
class CDevice;
class CMiniDexed;
class CLuaEngine;
class CUserInterface;
class CScreenConsole;

#include "cores/cores.h"	// (CORE_FUNCTIONS, CORE_TEST_FUNCTIONS)

// The optional parts' own (notes/optional-parts.md), in a kernel that has any
#ifdef FEATURES
#include "optionalapi.h"
#else
#define FEATURE_TYPES
#define FEATURE_FUNCTIONS(X)
#endif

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
		uint8_t late;		/* 1: a note on that waited too */	\
					/* long for Lua (lua.late_note): */	\
					/* skip it */			\
		uint8_t kind;		/* MD_EV_MIDI: a MIDI message; */	\
					/* else raw input to parse */	\
	} md_event;							\
									\
	enum								\
	{								\
		MD_EV_MIDI = 0,		/* a complete MIDI message */	\
		MD_EV_KEYS = 2,		/* USB keyboard report: modifiers, */	\
					/* 6 key codes */			\
		MD_EV_LOST = 4,		/* messages that end sound were lost */ \
					/* (a queue was full): every note is */ \
					/* to be let go (lua/midi.lua) */	\
		MD_EV_UI = 3,		/* UI input (device "ui"): */		\
		MD_UI_CONTROL = 2,	/*   2, controls encoder slot (from 1), steps */ \
					/*   (signed: +1 or -1) */		\
		MD_UI_STORM = 3		/*   3, slot: its pins changed too often */ \
					/*   and it is off (md_control_storm) */ \
	};								\
									\
	/* A file or directory (see md_fs_*) */				\
	typedef struct md_fileinfo					\
	{								\
		double size;		/* (exFAT: may be over 4 GB) */	\
		uint16_t date;		/* FAT date and time */		\
		uint16_t time;						\
		uint8_t attrib;		/* FAT attributes, 0x10: directory */	\
		char name[256];						\
		char altname[13];	/* 8.3 name, if different */	\
	} md_fileinfo;							\
									\
	/* Recording's state (md_record_status, core/recording.h) */	\
	typedef struct md_record_info					\
	{								\
		uint32_t state;		/* 0 idle, 1 recording, 2 full, */	\
					/* 3 stopped (CRecorder's) */	\
		uint32_t loop;						\
		uint32_t channels;					\
		uint32_t rate;		/* the output's */		\
		double capacity;	/* frames the memory holds */	\
		double limit;		/* frames: once, the most; loop, */	\
					/* the length */		\
		double frames;		/* held */			\
		double total;		/* recorded since the start */	\
		uint32_t clips;		/* samples over full scale */	\
		float peak;						\
		uint32_t save;		/* 0 none, 1 running, 2 done, */	\
					/* 3 failed, 4 aborted */	\
		int32_t save_error;	/* -FRESULT, or -100 nothing, */	\
					/* -101 busy, -102 format, */	\
					/* -103 memory, -104 write */	\
		double save_done;	/* bytes written */		\
		double save_total;	/* bytes to write */		\
		uint32_t save_clips;	/* 16-bit: samples clipped */	\
		uint32_t save_runs;	/* 0: written with f_write */	\
		uint32_t save_us;	/* the last save's time */	\
		double save_reserved;	/* bytes of the file's space */	\
					/* reserved (first, then written) */ \
		double held_start;	/* not recording: what is held */ \
					/* began, on the session's clock */ \
					/* (frames since the boot) */	\
		double clock;		/* the session's clock: frames */ \
					/* through the recorder so far */ \
		uint32_t take;		/* 1: save and its fields are of */ \
					/* md_record_take (save_total 0 while */ \
					/* it has no end), 2: md_record_mend */ \
		double take_from;	/* the take's first frame, */	\
		double take_frames;	/* how many are written, */	\
		double take_good;	/* and how many its file plays, */ \
		uint32_t take_rate;	/* at this rate: a mended file's own */ \
					/* (0: there is none) */	\
	} md_record_info;						\
									\
	/* What a TG was given, kept while recording (md_record_tg_log_read, */ \
	/* audio/eventlog.h): kind 0 key up (a: the key), 1 key down (a, */ \
	/* b: the velocity), 2 control (a: md_tg_control's, b: the value), */ \
	/* 3 parameter (a: md_tg_param's, b: the value) */		\
	typedef struct md_tg_logged					\
	{								\
		double frame;		/* on the session's clock */	\
		uint8_t kind;						\
		uint8_t tg;		/* from 0 */			\
		uint8_t a;						\
		uint8_t pad;						\
		int32_t b;						\
	} md_tg_logged;							\
									\
	/* A USB game controller's state (md_pad_read, midi/gamepad.h) */	\
	enum { MD_PAD_AXES = 16, MD_PAD_HATS = 6 };			\
	typedef struct md_pad_state					\
	{								\
		uint32_t changes;	/* reports that changed it */	\
		uint32_t buttons;	/* held: TGamePadButton bits */	\
		uint32_t pressed;	/* since the last read */	\
		uint32_t released;	/* since the last read */	\
		uint32_t properties;	/* TGamePadProperty bits */	\
		uint16_t vendor;					\
		uint16_t product;					\
		int32_t nbuttons;					\
		int32_t naxes;						\
		int32_t nhats;						\
		int32_t axis[16];	/* value, from axis_min to */	\
		int32_t axis_min[16];	/* axis_max */			\
		int32_t axis_max[16];					\
		int32_t hats[6];					\
	} md_pad_state;							\
									\
	/* A TG parameter (core/tgparam.h, md_tg_param_info) */	\
	typedef struct md_param_info					\
	{								\
		const char *name;	/* lua/synth.lua: md_<name> */	\
		int min, max, def;					\
		int setting;		/* 0: a controller, not kept */	\
	} md_param_info;						\
									\
	/* A curve target (audio/curves.h, md_curve_target_info): its */ \
	/* range in the curve's units, and whether it is a TG's */ \
	typedef struct md_target_info				\
	{								\
		const char *name;	/* lua/curves.lua's */		\
		float min, max;						\
		int per_tg;						\
	} md_target_info;						\
									\
	/* An effect parameter (audio/effect_param.h, md_fx_param_info) */ \
	typedef struct md_fx_param					\
	{								\
		const char *name;					\
		float min, max, def;					\
		float step;		/* log: a ratio */		\
		const char *unit;	/* "ms", "Hz", "dB" or "" */	\
		const char *choices;	/* "a,b,c" or NULL */		\
		unsigned flags;		/* 2: log steps */		\
	} md_fx_param;							\
									\
	/* A TG's voice (md_tg_voice_info) */				\
	typedef struct md_voice						\
	{								\
		int note;		/* -1: not in use */		\
		int down;		/* 1: its key is down */	\
		int sustained;		/* 1: by sustain, sostenuto or hold */ \
		int sounding;		/* 1: not yet silent */		\
		float level;		/* log2, 0 silent (1 step: 6 dB) */ \
		float gain;		/* its own (md_tg_note_gain), 1: none */ \
		float pitch;		/* its own (md_tg_note_pitch), semitones */ \
	} md_voice;							\
									\
	/* A display (md_display_open): what it is on, and its size */	\
	enum								\
	{								\
		MD_DISPLAY_HD44780 = 1,					\
		MD_DISPLAY_SSD1306 = 2,		/* or an SSD1305, 132 wide */ \
		MD_DISPLAY_ST7789 = 3					\
	};								\
									\
	typedef struct md_display_spec					\
	{								\
		uint8_t kind;		/* MD_DISPLAY_... */		\
		uint8_t columns, rows;	/* characters (not an SSD1306's: 20 x height / 16) */ \
		uint8_t i2c_address;	/* 0: an HD44780 on the pins below */ \
		uint8_t data[4];	/* an HD44780's GPIO pins 4 to 7 */ \
		uint8_t enable, register_select;			\
		uint8_t read_write;	/* 0: not connected */		\
		uint8_t rotate, mirror;	/* an SSD1306's: 0 or 1 */	\
		uint8_t sh1106;		/* 1: that is an SH1106 */	\
		uint8_t dc, reset, backlight; /* an ST7789's pins (0: none) */ \
		uint8_t select;		/* its chip select, 0 or 1 */	\
		uint8_t small_font;	/* 8x16, else twice that */	\
		uint8_t spi_mode;	/* 0 to 3 */			\
		uint16_t width, height;	/* pixels */			\
		uint16_t rotation;	/* an ST7789's, degrees: 0, 90, 180, 270 */ \
		uint32_t spi_khz;					\
	} md_display_spec;						\
									\
	/* An event of the black box (md_box_events, support/blackbox.h) */ \
	typedef struct md_box_event					\
	{								\
		uint32_t time;		/* ms since the start */	\
		uint32_t count;		/* of these, together */	\
		uint32_t kind;		/* md_box_kind's number */	\
		int32_t a, b;						\
	} md_box_event;							\
									\
	/* The main loop's times (md_loop_stats) since the last reset */ \
	typedef struct md_loop_info					\
	{								\
		uint32_t passes;	/* main loop passes */		\
		uint32_t pass_worst;	/* us, the longest pass */	\
		uint32_t synth_worst;	/* us: CMiniDexed::Process */	\
		uint32_t lua_worst;	/* us: the Lua tick */		\
	} md_loop_info;							\
									\
	/* A second sound output, HDMI or a USB audio interface */	\
	/* (md_audio_hdmi, md_audio_usb; core/secondoutput.h) */	\
	typedef struct md_output_info					\
	{								\
		uint32_t running;	/* 1: it runs */		\
		uint32_t queue;		/* its queue's frames */	\
		uint32_t fill;		/* the frames in it at the last write */ \
		uint32_t fill_avg;	/* their average, kept near a target */ \
		int32_t ppm;		/* the rate's correction */	\
		uint32_t dry;		/* times it ran dry (filled with silence) */ \
		uint32_t refused;	/* writes it had no room for */	\
	} md_output_info;						\
									\
	/* The USB audio interface (md_audio_usb; audio/usbsound.h). */	\
	/* The first six are of the last one seen, the others of the */	\
	/* one that plays, but for rate, which one refused may have too */ \
	typedef struct md_usb_audio_info				\
	{								\
		uint32_t wanted;	/* 1: sound.also_usb is on */	\
		uint32_t events;	/* times one came, went or was refused */ \
		uint32_t vendor;	/* its USB ID */		\
		uint32_t product;					\
		uint32_t high_speed;	/* 0: 12 Mbit/s */		\
		const char *why;	/* it is not used, and why; else nil */ \
		uint32_t rate;		/* what it says it runs at, Hz (0: nothing) */ \
		uint32_t version;	/* of its Audio Class, 1 or 2 */ \
		uint32_t channels;					\
		uint32_t bits;		/* of a sample, in so many */	\
		uint32_t bytes;						\
		uint32_t sync;		/* 0 none, 1 asynchronous, 2 adaptive, 3 synchronous */ \
		uint32_t feedback;	/* 1: it says how fast it runs */ \
		int32_t feedback_ppm;	/* ... beside the sample rate */ \
		uint32_t feedback_bad;	/* times it said nonsense, or nothing */ \
		uint32_t errors;	/* transfers that failed */	\
		uint32_t failing;	/* 1: ten and more in a row, up to now */ \
		uint32_t stalls;	/* times nothing came back, and all was made again */ \
	} md_usb_audio_info;						\
									\
	/* How the network came up so far (md_net_info) */		\
	typedef struct md_net_status					\
	{								\
		int32_t wifi;		/* the supplicant's state: -1 it does not run */ \
					/* (not Wi-Fi, or its file could not be read), */ \
					/* 0-2 not looking, 3 scanning, 4-6 joining, */ \
					/* 7-8 the password's exchange, 9 connected */ \
		uint32_t networks;	/* those in its file */		\
		uint32_t refused;	/* times in a row that one refused it, the */ \
					/* most of any (the password, mostly) */ \
		uint32_t heard;		/* networks heard (md_net_heard) */ \
		char country[4];	/* its file's; "" none */	\
		int32_t link;		/* 1: the cable's or the Wi-Fi's link is up */ \
		int32_t dhcp;		/* -1 not used, 0 not begun, 1 asking, 2 has an */ \
					/* address */			\
		uint32_t asked;		/* DHCP requests sent */	\
		uint32_t offers;	/* offers taken */		\
		uint32_t refusals;	/* requests refused (NAK) */	\
		uint32_t server;	/* who gave the address (as md_net_ip) */ \
		uint32_t mask, gateway;	/* what it said */		\
	} md_net_status;						\
									\
	/* A Wi-Fi network heard (md_net_heard) */			\
	typedef struct md_wifi_network					\
	{								\
		char ssid[33];		/* "" hidden */			\
		uint8_t wanted;		/* 1: it is in the file */	\
		uint8_t security;	/* 0 open, 1 WEP, 2 WPA, 3 WPA2, 4 WPA3 only, */ \
					/* 5 a user name too (802.1X) */ \
		int32_t level;		/* dBm */			\
		int32_t freq;		/* MHz */			\
	} md_wifi_network;

extern "C"
{
	LUAAPI_TYPES
	FEATURE_TYPES
}

// X (return type, name, (parameters))
// (CORE_FUNCTIONS, CORE_TEST_FUNCTIONS: the synth cores' own, each one's coreapi.h)
#define LUAAPI_FUNCTIONS(X)						\
	CORE_FUNCTIONS (X)							\
	FEATURE_FUNCTIONS (X)							\
	/* Events (luaapi.cpp) */					\
	X (int, md_ev_pop, (md_event *pEvent))				\
	X (unsigned, md_ev_read_long, (uint8_t *pBuffer, unsigned nSize)) \
	X (const char *, md_ev_device_name, (unsigned nDevice))		\
	/* what a USB MIDI device calls itself, as it was plugged in last; "": it does not say, or is no such device */ \
	X (const char *, md_ev_device_product, (unsigned nDevice))	\
	/* Messages lost: the event queue's (it was full), and the TGs' */ \
	/* notes and controls their queues had no room for */		\
	X (unsigned, md_ev_dropped, (void))				\
									\
	/* Serial console (luaapi.cpp) */				\
	X (int, md_con_read, (uint8_t *pBuffer, unsigned nSize))	\
	/* Where md_con_read's last bytes came from: 1 telnet, 0 serial */ \
	X (int, md_con_source, (void))					\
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
	X (double, md_clock_us, (void))					\
	X (void, md_exit, (int nCode))					\
									\
	/* Files and directories (luaapi.cpp), paths like "SD:/dir" */	\
	X (int, md_fs_dir_open, (const char *pPath))			\
	/* md_fs_dir_next: 1, 0 at the folder's end, or -FRESULT (it cannot */ \
	/* be read to its end) */					\
	X (int, md_fs_dir_next, (int nHandle, md_fileinfo *pInfo))	\
	X (void, md_fs_dir_close, (int nHandle))			\
	/* md_fs_stat: 1, 0 there is none, or -FRESULT: it is not known */ \
	X (int, md_fs_stat, (const char *pPath, md_fileinfo *pInfo))	\
	/* What was deflated (a file in a zip: lua/zipfile.lua) into pOut: */ \
	/* the bytes written, or -1: damaged, or over nOutSize */	\
	X (int, md_inflate, (void *pOut, unsigned nOutSize, const void *pIn, unsigned nInSize)) \
	/* A USB drive's volume ("USB:", "USB2:", "USB3:": umsd1-3) mounted */ \
	/* (bMount; 1 if it is already) or let go (after it is taken out): */ \
	/* 1, or -FRESULT (-16, FR_LOCKED: a task is using it: try again) */ \
	X (int, md_fs_mount, (const char *pVolume, int bMount)) \
	/* A mounted volume's name (its label) into pName, 36 bytes at least: 1; 0, it has none; or -FRESULT */ \
	X (int, md_fs_label, (const char *pVolume, char *pName)) \
	/* The SD card's bus clock in MHz: 50 with cmdline.txt's sdfast=1 and */ \
	/* a card that can, else 25; 0: no card */ \
	X (unsigned, md_card_mhz, (void)) \
	/* mkdir, unlink: 1, or < 0: FatFs's error (FRESULT), negated */ \
	/* md_fs_free_kb: what a volume ("SD:", "USB:") has free, as FatFs counts it: at once, with no look at the */ \
	/* card and no wait for whoever writes there. -1: it does not know (exFAT and FAT16, until lfs.count_free), or there is no such volume */ \
	X (double, md_fs_free_kb, (const char *pVolume))		\
	X (int, md_fs_mkdir, (const char *pPath))			\
	X (int, md_fs_unlink, (const char *pPath))			\
	/* The file pTemp, whole and closed, in place of pPath (or of none): */ \
	/* a power cut leaves pPath the old one or the new. 1, or -FRESULT */ \
	X (int, md_fs_replace, (const char *pTemp, const char *pPath))	\
	/* The same, and whole files, by a task beside the main loop (fileapi.cpp; lua/files.lua, whose alone they are). */ \
	/* md_file_ask: nWork (native.constants.files) to pPath; write: the nSize bytes at pData, by way of the file */ \
	/* pOther; copy: the file named there, of any size, the same way; replace: pOther in its place; read: no more than nSize bytes. All is copied. 1: begun; 0: the one */ \
	/* before is still under way; or an error. md_file_result: 0 as it goes on, then 1, or -FRESULT, or the names' */ \
	/* Full and Large, negated; and with it md_file_data, md_file_size: what was read, or the entries */ \
	/* (md_fileinfo), there until md_file_drop or the next ask. md_file_finish: the rest of it now, waited for. */ \
	/* md_loop_pass: which pass of the main loop this is */ \
	X (int, md_file_ask, (int nWork, const char *pPath, const char *pOther, const void *pData, unsigned nSize)) \
	X (int, md_file_result, (void)) \
	X (const void *, md_file_data, (void)) \
	X (unsigned, md_file_size, (void)) \
	X (void, md_file_drop, (void)) \
	X (void, md_file_finish, (void)) \
	X (unsigned, md_loop_pass, (void)) \
	/* Files written ('w') or deleted ('d') by another part of the */ \
	/* system (the FTP server; a rename is both): md_fs_note queues */ \
	/* one, md_fs_changed takes the oldest (0: none), its path in */ \
	/* pPath (as FatFs has it, "SD:lua/x.lua" say) */		\
	X (void, md_fs_note, (int nOp, const char *pPath))		\
	X (int, md_fs_changed, (char *pPath, unsigned nSize))		\
									\
	/* MIDI (synthapi.cpp) */					\
	X (int, md_midi_inject, (const char *pDevice, const uint8_t *pMessage, \
				 unsigned nLength, unsigned nCable))	\
	/* MIDI thru (CMIDIDevice::SetThru): route 1 to 32 (CMIDIDevice::ThruRoutes) from one device */ \
	/* to another, as the messages arrive; "" turns it off */ \
	X (void, md_midi_thru, (unsigned nRoute, const char *pFrom, const char *pTo, \
				unsigned nIgnore))	/* 1: the clock, 2: active sensing */ \
	/* The panics (CMiniDexed::Panic): FF, or CC 120, 121 or 123 */	\
	X (void, md_midi_panic, (const uint8_t *pMessage, unsigned nLength)) \
	X (void, md_midi_ignore_all_notes_off, (int bIgnore))		\
	/* md_midi_panic leaves All Notes Off alone for a TG that */ \
	/* hears some inputs only (midi.notes_off_by_device): Lua's */ \
	X (void, md_tg_notes_off_apart, (unsigned nTG, int bApart))	\
	/* The notes and pedals this input holds let go, and what it moved */ \
	/* at rest, as when it is unplugged (its link is down): 0: no such */ \
	/* device */							\
	X (int, md_midi_release, (const char *pDevice))			\
	/* The reset SysEx from network MIDI (rtp, udp): taken or not */	\
	X (void, md_midi_network_reset, (int bAllow))			\
	X (void, md_tg_reset_controllers, (unsigned nTG))			\
	X (int, md_midi_send, (const char *pDevice, const uint8_t *pMessage, \
			       unsigned nLength, unsigned nCable))	\
	X (int, md_midi_inject_raw, (const char *pDevice, const uint8_t *pData, \
				     unsigned nLength))			\
	X (int, md_midi_inject_packet, (const char *pDevice, const uint8_t *pData, \
					unsigned nLength, unsigned nCable)) \
									\
	/* Synthesizer (synthapi.cpp). nTG: 1 to md_tg_max(), as Lua counts them (synthapi.cpp makes it the engine's 0-based index). For a TG past md_tg_count () nothing is done; */ \
	/* md_tg_param, md_tg_midi_channel and md_tg_tuning are traced all the same */ \
	X (unsigned, md_tg_count, (void)) \
	X (unsigned, md_tg_max, (void))		/* CConfig::AllToneGenerators */ \
	X (void, md_tg_keydown, (unsigned nTG, int nNote, unsigned nVelocity)) \
	X (void, md_tg_keyup, (unsigned nTG, int nNote)) \
	/* A performance control: nControl as CTG::TControl (lua/midi.lua: */ \
	/* sustain, sostenuto, hold (0/1), panic, notes off (on 0), mod wheel, */ \
	/* breath, foot, aftertouch (0..127), refresh) */ \
	X (void, md_tg_control, (unsigned nTG, unsigned nControl, unsigned nValue)) \
	/* Control n's name ("sustain"), NULL past the last (lua/midi.lua) */ \
	X (const char *, md_tg_control_name, (unsigned nControl)) \
	/* Keys nDelayUs later (after the start of the TG's next chunk, to the */ \
	/* nearest 64-frame block: 1.3 ms at 48 kHz; a panic or notes off drops */ \
	/* the note ons still waiting): nCount of { TG (from 1), note, velocity */ \
	/* (0: a key up), gain (32767: 1; a soft layer's, lua/layers.lua) }. Several start in the same chunk, so the TGs' */ \
	/* oscillators stay in step (lua/midi.lua: a note that several TGs */ \
	/* play; the TG setting phase, "sync"). */ \
	X (void, md_tg_keys, (const int16_t *pKeys, unsigned nCount, unsigned nDelayUs)) \
	/* One note's own gain (1: as played; it ramps over 64 frames) and pitch */ \
	/* offset (semitones), for the voices playing the key (down, or still */ \
	/* sounding), until they take a new note: poly aftertouch, per-note bends */ \
	X (void, md_tg_note_gain, (unsigned nTG, int nNote, float fGain)) \
	X (void, md_tg_note_pitch, (unsigned nTG, int nNote, float fSemitones)) \
	/* The beat, for a voice's LFOs that keep to it (audio/notemod.h, CBeat): the tempo, */ \
	/* and where it is, if nFollow; else it runs on (lua/tempo.lua) */ \
	X (void, md_beat, (float fBPM, double fBeats, int nFollow)) \
	/* How hard its key is pressed, 0..127: for a voice's routes (audio/notemod.h) */ \
	X (void, md_tg_note_pressure, (unsigned nTG, int nNote, unsigned nValue)) \
	/* A controller's response (0 wheel, 1 foot, 2 breath, 3 aftertouch): 128 */ \
	/* values 0..127 for its values (copied); NULL: none (lua/response.lua) */ \
	X (void, md_tg_response, (unsigned nTG, unsigned nSource, const uint8_t *pTable)) \
	/* The TG parameters (core/tgparam.h): md_tg_param sets one (clamped); */ \
	/* info: 0 if there is no parameter nParam; its default is core nCore's (from 1) */ \
	X (void, md_tg_param, (unsigned nTG, unsigned nParam, int nValue)) \
	/* TG nTG not heard (lua/mutesolo.lua): its volume stays, and what it has in the effects rings out */ \
	X (void, md_tg_silent, (unsigned nTG, int bSilent)) \
	X (int, md_tg_param_info, (unsigned nCore, unsigned nParam, md_param_info *pInfo)) \
	X (void, md_tg_midi_channel, (unsigned nTG, int nValue)) \
	/* Notes outside nLow..nHigh are not played; nShift moves the rest */ \
	X (void, md_tg_note_limits, (unsigned nTG, unsigned nLow, unsigned nHigh, int nShift)) \
	/* Microtuning (lua/tuning.lua): a TG's 128 note frequencies (Hz, */ \
	/* ascending; NULL: equal temperament); the offset of every TG (cents) */ \
	X (void, md_tg_tuning, (unsigned nTG, const double *pHz)) \
	/* The notes that play take the TG's tuning and the offset as they are now (the DX7's have theirs from the key down) */ \
	X (void, md_tg_retune, (unsigned nTG)) \
	X (void, md_tune_offset, (float fCents)) \
	/* The master volume: 0..1 (squared for loudness) */ \
	X (void, md_master_volume, (float fVolume)) \
	/* The effects (core/effects.h): each effect's name and settings */ \
	/* section, its kind (md_fx_kind: 1 in the route, 2 an insert, */ \
	/* which goes from a bus to the same bus), its parameters by number */ \
	/* (0 if none), set (clamped) in */ \
	/* their own units; the buses; the route as (effect, from, */ \
	/* to) triples, returning 0 if it is wrong (then nothing changes); */ \
	/* md_fx_route_get returns the steps (writing up to nMax) */ \
	X (const char *, md_fx_name, (unsigned nEffect)) \
	X (const char *, md_fx_section, (unsigned nEffect)) \
	X (int, md_fx_kind, (unsigned nEffect)) \
	X (int, md_fx_param_info, (unsigned nEffect, unsigned nParam, md_fx_param *pInfo)) \
	X (void, md_fx_set, (unsigned nEffect, unsigned nParam, float fValue)) \
	/* The tempo the delay's synced times are at (beats a minute) */ \
	X (void, md_fx_tempo, (float fBPM)) \
	X (const char *, md_fx_bus_name, (unsigned nBus)) \
	X (int, md_fx_route_set, (const uint8_t *pSteps, unsigned nSteps)) \
	X (unsigned, md_fx_route_get, (uint8_t *pSteps, unsigned nMax)) \
	/* The venue EQ (audio/venue_eq.h): a parameter of the eq's, by its */ \
	/* number there */ \
	X (void, md_venue_eq_set, (unsigned nParam, float fValue)) \
	/* A beep in the output that no recording has (audio/click.h): 0 if it */ \
	/* cannot be, or there are too many */ \
	X (int, md_click, (float fHz, float fLevel, float fMs, unsigned nDelayUs)) \
	/* Silence the effects' tails: the reverb's and the delay's; with the output faded out, every effect's */ \
	X (void, md_fx_clear, (void)) \
	/* The chunks in which an effect, or a TG's filter, was cleared, given */ \
	/* a sound that is not a number (since power on; lua/fx.lua says so) */ \
	X (unsigned, md_fx_not_finite, (void)) \
	/* The boot's steps (support/bootmark.h): a step of Lua's; all of */ \
	/* them as text, "name microseconds-since-reset" lines */ \
	X (void, md_boot_mark, (const char *pName)) \
	X (unsigned, md_boot_marks, (char *pBuffer, unsigned nSize)) \
	/* The output's fade (CSynthEngine::SetFade): to fTarget (0..1) over */ \
	/* fMs; read: the gain the last buffer ended at. A full reset sets */ \
	/* it to 1. The same of the TGs alone, before the effects (their */ \
	/* tails ring on) */ \
	X (void, md_fade_set, (float fTarget, float fMs)) \
	X (float, md_fade_get, (void)) \
	X (void, md_notes_fade_set, (float fTarget, float fMs)) \
	X (float, md_notes_fade_get, (void)) \
	/* The output muted (1) or not (0). A full reset unmutes. */ \
	X (void, md_mute_set, (int bOn)) \
	X (int, md_mute_get, (void)) \
	/* Curves (audio/curves.h, lua/curves.lua): slots from 1; nTarget, nInterp */ \
	/* as CCurves::TTarget, TInterp; nTG from 1 for a TG's target (0: */ \
	/* none), nArg a TG parameter's id, an effect parameter's (effect * */ \
	/* 256 + parameter), else 0. md_curve_start: 1 if started; */ \
	/* md_curve_stop: 1 if it ran (bRestore: apply the setting again); */ \
	/* md_curve_state: 0 none, 1 running, 2 ended; md_curve_target: the */ \
	/* setting, or the value applied now (NAN if unknown), in the curve's range */ \
	X (int, md_curve_start, (unsigned nSlot, unsigned nTarget, unsigned nTG, unsigned nArg, unsigned nInterp, int bLoop, unsigned nPoints, const float *pTimes, const float *pValues)) \
	X (int, md_curve_stop, (unsigned nSlot, int bRestore)) \
	X (int, md_curve_state, (unsigned nSlot, float *pValue, float *pTime)) \
	X (float, md_curve_eval, (unsigned nInterp, int bLoop, unsigned nPoints, const float *pTimes, const float *pValues, float fTime)) \
	X (float, md_curve_target, (unsigned nTarget, unsigned nTG, unsigned nArg, int bApplied)) \
	/* Target n (from 1): 1, or 0 past the last (lua/curves.lua) */ \
	X (int, md_curve_target_info, (unsigned nTarget, md_target_info *pInfo)) \
									\
	/* The synth cores (cores/README.md), from 1: a name (NULL: no more); */ \
	/* and the one a TG plays from now on (CSynthEngine::SetCore), its */ \
	/* voice then to be given: 1, or 0: there is no memory for it */ \
	X (const char *, md_core_name, (unsigned nCore))		\
	/* 1: it has a TG's filter and compressor (audio/tgtone.h) */	\
	X (int, md_core_tone, (unsigned nCore))			\
	X (int, md_tg_core_set, (unsigned nTG, unsigned nCore))		\
	/* The parameters of a voice, numbered from 0 in its core's own */ \
	/* order (audio/tgbase.h, synthapi.cpp): the name of one (NULL: */ \
	/* no more); one of a TG's voice set; all of them, as many as there */ \
	/* are names, at once */					\
	X (const char *, md_voice_param_name, (unsigned nCore, unsigned nParam)) \
	X (void, md_tg_voice_param, (unsigned nTG, unsigned nParam, float fValue)) \
	X (void, md_tg_voice_params, (unsigned nTG, const float *pValues)) \
	/* The longest audio chunk so far (us); nMode 1: start again; 2: */ \
	/* instead the longest since the last such call (the CPU guard's); */ \
	/* 3: the same for debug.profile, as each has its own */ \
	X (unsigned, md_audio_chunk_max, (int nMode)) \
	/* Chunks the sound device had to fill with silence (underruns: */ \
	/* the audio was late), since the first chunk (a caller wanting */ \
	/* those since some time takes the difference) */ \
	X (unsigned, md_audio_underruns, (void)) \
	/* Chunks the sound device had no room for (lost: written early) */ \
	X (unsigned, md_audio_dropped, (void)) \
	/* How the chunks' times are spread (CMiniDexed::GetChunkTimes): how */ \
	/* many took under 1/10, 2/10... 10/10 of a chunk's time, under 1.5 of */ \
	/* it, and more; returns how many bins there are */ \
	X (unsigned, md_audio_chunk_times, (uint32_t *pBins, unsigned nMax)) \
	/* The DAC as the sound started: -1 not I2S, 0 none answered on */ \
	/* I2C (or one with no I2C, a PCM5102A), 1 one did (PCM512x, WM8960) */ \
	X (int, md_audio_dac, (void)) \
	/* 1: the sound device (sound.device) did not start: no sound */ \
	X (int, md_audio_failed, (void)) \
	/* The second output, HDMI (sound.also_hdmi; core/driftresampler.h) */ \
	X (void, md_audio_hdmi, (md_output_info *pInfo)) \
	/* ... or a USB audio interface (sound.also_usb; audio/usbsound.h), */ \
	/* and its device and configuration descriptors: up to nSize bytes, */ \
	/* returns how many there are */ \
	X (void, md_audio_usb, (md_output_info *pOutput, md_usb_audio_info *pInfo)) \
	X (unsigned, md_audio_usb_descriptors, (void *pBuffer, unsigned nSize)) \
	/* The main loop's times since the last reset (bReset: then start */ \
	/* again) */ \
	X (void, md_loop_stats, (md_loop_info *pStats, int bReset)) \
	/* The SoC's temperature (degrees C) and the CPU clock as measured, */ \
	/* or (bMax) the most each can be: socmaxtemp (cmdline.txt), above */ \
	/* which Circle drops the clock to its least, and MHz. 0 if unknown */ \
	X (unsigned, md_cpu_temperature, (int bMax)) \
	X (unsigned, md_cpu_clock, (int bMax)) \
	/* 1 if the supply's voltage has been too low since the start (the */ \
	/* firmware's word; about 1 ms), 0 if not or unknown */ \
	X (int, md_power_low, (void)) \
	/* The board's serial number (the firmware's, set at the factory) */ \
	/* as 16 hex digits into pBuffer (17 bytes at least): 16; 0 if */ \
	/* unknown */ \
	X (int, md_board_serial, (char *pBuffer, unsigned nSize)) \
	/* The session: 64 random bits drawn once a boot (the hardware's */ \
	/* random number generator), the same across Lua resets, as 16 hex */ \
	/* digits into pBuffer (17 bytes at least): 16 */ \
	X (int, md_session_id, (char *pBuffer, unsigned nSize)) \
	/* The cap on the voices of every TG (the CPU guard), 1 to 64 (notes */ \
	/* on voices given up stop; 0 changes nothing) */ \
	/* md_tg_voices: the voices a TG plays (its polyphony, capped) */ \
	X (void, md_voices_set, (unsigned nVoices)) \
	X (unsigned, md_tg_voices, (unsigned nTG)) \
	/* A TG's voices: how many sound (not yet silent), and in *pDown how many */ \
	/* have their key down, with the key downs sent and not yet applied (they */ \
	/* start at the next chunk, or later); md_tg_voice_info: voice i (1 to md_tg_voices(nTG)); */ \
	/* 0 if there is no such voice */ \
	X (unsigned, md_tg_voice_count, (unsigned nTG, unsigned *pDown, unsigned *pPedals)) \
	X (int, md_tg_voice_info, (unsigned nTG, unsigned nVoice, md_voice *pInfo)) \
	/* A TG's notes merged into pState[128] and pLevel[128] (pLevel may */ \
	/* be NULL), each kept at the most of what is there and the TG's */ \
	/* (the caller zeroes them first; several TGs merge into one): state */ \
	/* 3 key down, 2 held by a pedal, 1 sounding after its key came up; */ \
	/* level md_voice's * 16 (0-255). Returns 1, or 0 if no such TG (or */ \
	/* pState NULL): nothing merged */ \
	X (int, md_tg_notes, (unsigned nTG, uint8_t *pState, uint8_t *pLevel)) \
	/* The peak of a TG's last chunk (0..1 and more: before the mixer), a meter */ \
	X (float, md_tg_peak, (unsigned nTG)) \
	/* The output's peak in a channel (1: left, 2: right; 1 to 8 with */ \
	/* quad_dac_8chan), the loudest sample since the last read with bReset */ \
	/* (0..1, more: clipped; after the effects and master gain; 0 before */ \
	/* the first chunk); -1: no such channel. For one reader: another */ \
	/* reading with bReset takes the peaks from it */ \
	X (float, md_audio_peak, (unsigned nChannel, int bReset)) \
	\
	/* Hardware (sysapi.cpp). GPIO (support/gpio.h): read: an input with */ \
	/* pull-up (an output reads back its level), -1: bad pin; write: makes */ \
	/* it an output, 1, or 0: bad pin, or a shorted one (md_gpio_shorted) */ \
	X (int, md_gpio_read, (unsigned nPin)) \
	X (int, md_gpio_write, (unsigned nPin, int bHigh)) \
	/* No longer an output: the next read sets it up as an input again, */ \
	/* whatever had it meanwhile (a display's driver) */ \
	X (void, md_gpio_input, (unsigned nPin)) \
	/* To test the wiring (lua/pinguard.lua, lua/pinsafe.lua; */ \
	/* support/gpio.h). levels: GPIO 0 to 27, a bit each, whatever has */ \
	/* them. pull: an input pulled up (1), down (-1) or not (0). try: */ \
	/* driven for nMicros (20 at most), the levels then into *pLevels. */ \
	/* watch: adds to pChanges[28] how often each changes in nMicros (5000 */ \
	/* at most); the times read. pull and try: 1, or 0 for a pin that is */ \
	/* an output, or not 0 to 27. Not for the pins of a device that runs */ \
	X (uint32_t, md_gpio_levels, (void)) \
	X (int, md_gpio_pull, (unsigned nPin, int nPull)) \
	X (int, md_gpio_try, (unsigned nPin, int bHigh, unsigned nMicros, uint32_t *pLevels)) \
	X (unsigned, md_gpio_watch, (unsigned nMicros, uint32_t *pChanges)) \
	/* These pins (GPIO 0 to 27, a bit each) are shorted: C++ drives none of */ \
	/* them until the next start (md_gpio_write gives 0, md_midi_led none). */ \
	/* All that are, also those told before a Lua reset (0: only asked) */ \
	X (uint32_t, md_gpio_shorted, (uint32_t nPins)) \
	/* I2C by hand on any two pins, slowly: 1 a device answers at nAddress, */ \
	/* 0 none does, -1 the lines are not both high at rest. md_i2c_recover: */ \
	/* the bus's own pins (GPIO 2, 3), a device that holds SDA clocked until */ \
	/* it lets go: bits 1 SDA was low, 2 SCL was; 4 SDA still is, 8 SCL is */ \
	X (int, md_i2c_probe, (unsigned nSDA, unsigned nSCL, unsigned nAddress)) \
	X (unsigned, md_i2c_recover, (void)) \
	/* The Pi's own green LED: 1 lit, 0 dark, whatever MIDI comes, until -1 */ \
	/* gives it back. md_act_led_midi: whether it flashes with the MIDI LED */ \
	X (void, md_act_led, (int nLit)) \
	X (void, md_act_led_midi, (int bOn)) \
	/* The serial MIDI input since the start: its bytes, and its line errors */ \
	/* (noise, a wrong baud rate, wired upside down); 0: there is none */ \
	X (int, md_serial_received, (uint32_t *pBytes, uint32_t *pErrors)) \
	/* What the firmware says of a property (its mailbox: only those that */ \
	/* ask, a list in sysapi.cpp: the displays, the board): the */ \
	/* first nRequest of pWords[nWords] sent, all of them filled. 1, or 0 if */ \
	/* it does not know it */ \
	X (int, md_firmware_get, (unsigned nTag, uint32_t *pWords, unsigned nRequest, unsigned nWords)) \
	/* The LED that the MIDI handler flashes (nPin 0: none) */ \
	X (void, md_midi_led, (unsigned nPin, unsigned nFlashMs, int bActiveLow)) \
	/* Lua caught an error: the fault LED (fault_led) is lit a while */ \
	X (void, md_fault_led, (void)) \
	/* Controls encoder slot nIndex (1 to CControlEncoder::MaxEncoders, 16) on these GPIO pins; nClock 0: */ \
	/* none. nTransitions: 4 full step, 2 half, 1 quarter. Its detents are */ \
	/* MD_UI_CONTROL events. 1, or 0 if it cannot be. */ \
	X (int, md_control_encoder, (unsigned nIndex, unsigned nClock, unsigned nData, unsigned nTransitions)) \
	/* An encoder whose pins change more than nEdges times in nMs is off */ \
	/* until it is set again (an MD_UI_STORM event says so); 0: never */ \
	X (void, md_control_storm, (unsigned nEdges, unsigned nMs)) \
	/* Starts this display in place of the one open (NULL: none; the */ \
	/* same is started again). 1, or none is open: -1 it was not */ \
	/* found, -2 there is no SPI bus (spi.bus is read at boot), -3 a */ \
	/* pin, size or address is wrong, -4 a pin is the reset button's or */ \
	/* the fault LED's (from the boot on). An ST7789 takes 0.6 s */ \
	X (int, md_display_open, (const md_display_spec *pSpec)) \
	/* Display (lua/display.lua): bytes for the display's character */ \
	/* device, escape sequences included. Traced as "display". */ \
	X (void, md_lcd_write, (const char *pData, size_t nLength)) \
	/* Writes so far, by anyone (display.lua redraws all if another wrote); */ \
	/* bytes written but not yet sent to the device; the bytes sent to the */ \
	/* device per main-loop pass (0 changes nothing) */ \
	X (unsigned, md_lcd_writes, (void)) \
	X (unsigned, md_lcd_queued, (void)) \
	/* 1: the display (on I2C) did not take something sent since it was */ \
	/* opened: open it again, and write all of it */ \
	X (int, md_lcd_failed, (void)) \
	X (void, md_lcd_chunk_set, (unsigned nBytes)) \
	X (unsigned, md_lcd_chunk_get, (void)) \
	/* I2C (the bus the displays and DAC use, 400 kHz) and SPI (the spi */ \
	/* settings' bus; none if not set): lua/i2c.lua, lua/spi.lua. Each */ \
	/* returns the bytes moved, or < 0: an error (I2C: -1 bad parameter, */ \
	/* -2 no answer (NACK), -3 clock stretch timeout, -4 data left, -5 */ \
	/* timeout (the bus is stuck: for a second after, every transfer fails */ \
	/* at once), -6 bus busy, -7 no I2C; SPI: -7 no SPI bus (QEMU too), */ \
	/* else < 0). */ \
	/* md_i2c_write_read: writes, then reads after a repeated start (a stop on a Pi 5). */ \
	/* md_spi_transfer: nCount bytes out of pWrite and into pRead at */ \
	/* once, at nClockHz in mode nMode (0-3: CPOL * 2 + CPHA), chip */ \
	/* select nChipSelect (0, 1; 2: none); -1 for a clock outside 4 kHz to */ \
	/* 125 MHz, over 65535 bytes or over a second. Both run from the main loop, */ \
	/* as the display does: nothing else uses the bus meanwhile. */ \
	X (int, md_i2c_write, (unsigned nAddress, const uint8_t *pData, unsigned nCount)) \
	X (int, md_i2c_read, (unsigned nAddress, uint8_t *pData, unsigned nCount)) \
	X (int, md_i2c_write_read, (unsigned nAddress, const uint8_t *pWrite, unsigned nWrite, \
				    uint8_t *pRead, unsigned nRead)) \
	X (int, md_spi_transfer, (unsigned nChipSelect, unsigned nClockHz, unsigned nMode, \
				  const uint8_t *pWrite, uint8_t *pRead, unsigned nCount)) \
	\
	/* System (sysapi.cpp) */ \
	X (void, md_reboot, (void)) \
	/* The boot's mode (boot.mode), its place in lua/bootmodes.lua's */ \
	/* table from 0 (normal). md_reboot_as: a reboot into a mode, that */ \
	/* boot only, which reboots by itself after nMinutes (0: it does */ \
	/* not); 0: no such mode, or too long. md_card_locked: 1 if nothing can write to the SD card */ \
	/* (its files in RAM can be written all the same); */ \
	/* md_card_busy: 1 while another */ \
	/* task is in a read or a write of it (a card may pause for seconds in one) */ \
	X (unsigned, md_boot_mode, (void)) \
	X (int, md_reboot_as, (unsigned nMode, unsigned nMinutes)) \
	X (int, md_card_locked, (void)) \
	X (int, md_card_busy, (void)) \
	/* The card in RAM (support/ramcard.h, driven by lua/sdram.lua). md_sdram_state: 0 off, 1 loading, 2 on: */ \
	/* the card is let go, and all its files are in RAM. md_sdram_begin, md_sdram_let_go and md_sdram_sync: 0, or */ \
	/* why not. md_sdram_hold: the folder or file to load next ("": the file system's own, first): its size in KB */ \
	/* or a FatFs error, negative; then md_sdram_step reads up to so many sectors of it: how many, 0 it is all */ \
	/* there, -1 the card failed, -2 no memory. md_sdram_holds: 0 for a file that was left out. In KB: what it */ \
	/* takes (0), can still take (1), what the card has not yet (2). md_sdram_sync holds the main loop up */ \
	X (int, md_sdram_state, (void)) \
	X (const char *, md_sdram_begin, (void)) \
	X (int, md_sdram_hold, (const char *pPath)) \
	X (int, md_sdram_step, (unsigned nSectors)) \
	X (const char *, md_sdram_let_go, (void)) \
	X (void, md_sdram_give_up, (void)) \
	X (int, md_sdram_holds, (const char *pPath)) \
	X (unsigned, md_sdram_kb, (unsigned nWhat)) \
	X (const char *, md_sdram_sync, (void)) \
	/* As md_reboot, the next boot only from tryboot.txt (the firmware's */ \
	/* one-shot flag: a kernel on trial; any later reset boots */ \
	/* config.txt's again). 0 if the firmware refused the flag (no */ \
	/* reboot then) */ \
	X (int, md_tryboot, (void)) \
	/* The boot-loop guard (bootguard.h): this boot's safe level (0: */ \
	/* normal), why the last boot ended ("" if it went well), 1 if the */ \
	/* reset button was held */ \
	X (unsigned, md_boot_level, (void)) \
	X (const char *, md_boot_reason, (void)) \
	X (int, md_boot_button, (void)) \
	/* The black box (support/blackbox.h; lua/blackbox.lua): an event of */ \
	/* a kind, by its name (one it does not know: nothing); the kinds' */ \
	/* names (NULL: no more); the events and the log's end, of the last */ \
	/* boot (bLast) or this one: how many; and how the boot ended whose */ \
	/* box that is: "cut" (none is left), "well", "crashed", "hung", */ \
	/* "power dip", "unsaid" (support/blackbox.h's TBootEnd) */ \
	X (void, md_box_add, (const char *pKind, int nA, int nB)) \
	X (const char *, md_box_kind, (unsigned nKind)) \
	X (unsigned, md_box_events, (int bLast, md_box_event *pOut, unsigned nMax)) \
	X (unsigned, md_box_log, (int bLast, char *pBuffer, unsigned nSize)) \
	X (const char *, md_box_last_end, (void)) \
	/* The log. md_log: a line at nSeverity (1 error, 2 warning, 3 */ \
	/* notice, 4 debug: Circle's TLogSeverity), written if the level */ \
	/* allows it (Lua's print is a notice). md_log_level_set: 0 off (nothing */ \
	/* is written, C++'s lines neither), 1-4: Lua's lines up to that */ \
	/* severity (C++'s: up to loglevel= in cmdline.txt). */ \
	X (void, md_log, (unsigned nSeverity, const char *pText)) \
	X (void, md_log_level_set, (unsigned nLevel)) \
	X (unsigned, md_log_level_get, (void)) \
	/* The log's recent text (Circle's ring of the last 16 KB), oldest */ \
	/* first, up to nMax bytes; returns the bytes copied */ \
	X (unsigned, md_log_read, (char *pBuffer, unsigned nMax)) \
	/* The C heap's untouched space in KB (freed blocks, which are */ \
	/* reused, not counted): for finding leaks, as it only goes down */ \
	X (unsigned, md_heap_free, (void)) \
	/* 1: Lua was refused memory since it started, and is nearly as full now (a script's garbage, say) */ \
	X (int, md_lua_needs_collecting, (void)) \
	/* 1: one of Lua's jobs (a save) is running, and may have 16 MB of the heap that is kept for C++; 0: no longer */ \
	X (void, md_lua_job, (int bJob)) \
	/* Recording (core/recording.h, notes/recording.md). The memory: */ \
	/* nSeconds at the output's rate and channels, leaving nReserveMB */ \
	/* free; the seconds given (less if there is not the room; a */ \
	/* block set aside before is used again if it is large enough). Below */ \
	/* 0: a third of what is free is left for others (a small Pi) */ \
	X (double, md_record_alloc, (double nSeconds, int nReserveMB)) \
	/* bLoop: keep the last nSeconds, or stop after them (0: all the */ \
	/* memory); what was held is forgotten. 1, or 0 while recording */ \
	X (int, md_record_configure, (int bLoop, double nSeconds)) \
	/* From empty: 1, or 0 if there is no memory */ \
	X (int, md_record_start, (void)) \
	X (void, md_record_stop, (void)) \
	X (void, md_record_clear, (void)) \
	X (void, md_record_status, (md_record_info *pInfo)) \
	/* Writes what is held to pPath (stopped first), b16: 16-bit, */ \
	/* else float; the output muted until it is done. With a Broadcast */ \
	/* WAV bext chunk: its description and originator reference, each may */ \
	/* be "" (the originator is MiniDexed; the time reference, the first */ \
	/* sample in samples since the boot). 0, or an error as */ \
	/* md_record_info's save_error */ \
	X (int, md_record_save, (const char *pPath, int b16, const char *pDescription, const char *pReference)) \
	/* In the background: the recorder's frames fFrom to fTo (below 0: */ \
	/* until md_record_take_end) written to pPath by a task, while the */ \
	/* recorder, a loop, goes on and nothing is muted; frames as */ \
	/* md_record_info's total counts them. 0, or an error as for */ \
	/* md_record_save; how it goes: md_record_info. Done with a save_error: */ \
	/* it ended early, -7 no room, -105 too slow, -106 4 GB. Aborted with */ \
	/* one (md_record_save's too): its file could not be removed. */ \
	/* md_record_mark: total, where a take begins; its peak and clips from 0 */ \
	X (int, md_record_take, (const char *pPath, int b16, const char *pDescription, const char *pReference, \
				 double fFrom, double fTo)) \
	X (void, md_record_take_end, (double fTo)) \
	X (double, md_record_mark, (void)) \
	/* The take that was being written on a volume ("SD:") as the power */ \
	/* went is cut to the sound it has, by the same task: save 2, and */ \
	/* save_file, take_good and take_rate say of what; 0 if there was none, */ \
	/* 3 if the card failed (a new take there is refused till one is done: */ \
	/* save_error -107). 0 once it has begun, or an error */ \
	X (int, md_record_mend, (const char *pVolume)) \
	/* The file being saved, or mended last ("" if none is) */ \
	X (const char *, md_record_save_file, (void)) \
	X (void, md_record_abort, (void)) \
	/* A panic message (CC 120 or 123, System Reset) aborts a save */ \
	X (void, md_record_abort_on_panic, (int bAbort)) \
	/* The recorder's source: 1 dry (the TGs' mix before the effects, */ \
	/* at the master volume), 0 the output; whether dry is recorded */ \
	/* (the stereo output only) */ \
	X (int, md_record_dry, (int bDry)) \
	/* A time on md_event's clock (CTimer ticks, us) as a frame on the */ \
	/* session's clock (md_record_info's clock, held_start): MIDI timed */ \
	/* to the recording. -1 before the sound's first chunk. */ \
	X (double, md_record_clock_at, (uint32_t nMicros)) \
	/* What the TGs are given (each key down and up, control and */ \
	/* parameter change, as the engine takes it: after Lua), kept with */ \
	/* its frame: nMode 1 from empty (room for nEvents, the oldest */ \
	/* going when it is full; 0 if there is no memory), 0 no more kept. */ \
	/* md_record_tg_log_read: up to nMax of what is kept, the oldest */ \
	/* first: how many. */ \
	X (int, md_record_tg_log, (int nMode, unsigned nEvents)) \
	X (unsigned, md_record_tg_log_count, (void)) \
	X (unsigned, md_record_tg_log_read, (md_tg_logged *pOut, unsigned nMax)) \
	/* A full reset after this tick (a new Lua state); bSafe: without the */ \
	/* user's Lua files (luaengine.h) */ \
	X (void, md_system_reset, (int bSafe)) \
	/* Starts USB after this tick, if it is not started (it takes a */ \
	/* second or so: the kernel starts it 2 s after Lua at the latest) */ \
	X (void, md_usb_start, (void)) \
	/* 1: started; 0: not yet; -1: it will not (it failed, or a safe */ \
	/* boot of level 3) */ \
	X (int, md_usb_started, (void)) \
	/* 1 if Circle has a device of this name ("umidi1", "ukbd1", */ \
	/* "upad1", ...): plugged in and found */ \
	X (int, md_device_present, (const char *pName)) \
	/* USB game controller nPad (from 0, upadN+1; midi/gamepad.h): its */ \
	/* state, 0 if there is none; rumble (0 off, 1 low, 2 high) and LEDs */ \
	/* (0 off, 1-10): 1 if done */ \
	X (int, md_pad_read, (unsigned nPad, md_pad_state *pState)) \
	X (int, md_pad_rumble, (unsigned nPad, unsigned nMode)) \
	X (int, md_pad_led, (unsigned nPad, unsigned nMode)) \
	/* Turns the Lua watchdog off (0) and on; returns the old state */ \
	X (int, md_watchdog_enable, (int bEnable)) \
	/* Starts the watchdog's time again: for a run of separate jobs in one */ \
	/* pass (the console's commands) */ \
	X (void, md_watchdog_kick, (void)) \
	/* as kick, and the hard stop (one pass's limit) counts from now: */ \
	/* the console's next command (not if past it already) */ \
	X (void, md_watchdog_pass, (void)) \
	/* The built-in Lua modules (luaengine.cpp): the name of the nIndex-th */ \
	/* (NULL after the last); its source as a copy for the card has it (its */ \
	/* last line says which), inflated into pBuffer if nSize is enough, */ \
	/* returns its size (-1: corrupt or none) */ \
	X (const char *, md_lua_builtin_name, (unsigned nIndex)) \
	X (int, md_lua_builtin_source, (unsigned nIndex, char *pBuffer, unsigned nSize)) \
	\
	/* Network (netapi.cpp, lua/net.lua). IP addresses are uint32_t, the */ \
	/* first byte lowest; 0 is none (DHCP for nIP). md_net_start returns -1 */ \
	/* if this build has no network. bLocalOnly: nothing is sent beyond our */ \
	/* own network, nor taken from there (md_net_reachable: 0 for an */ \
	/* address there) */ \
	X (int, md_net_start, (const char *pType, const char *pHostname, uint32_t nIP, uint32_t nMask, uint32_t nGateway, uint32_t nDNS, int bLocalOnly, const char *pFirmwarePath, const char *pWPAConfig)) \
	X (int, md_net_reachable, (uint32_t nIP)) \
	X (int, md_net_running, (void)) \
	/* 1: the device is started (it outlives a Lua restart) */ \
	X (unsigned, md_net_state, (void)) \
	X (uint32_t, md_net_ip, (void)) \
	/* the WLAN's SSID while connected, into pBuffer (cut to nSize): */ \
	/* its length; -1 if not connected (or not WLAN) */ \
	X (int, md_net_ssid, (char *pBuffer, unsigned nSize)) \
	/* How it came up, or why not yet (lua/pinsafe.lua), 1, or 0 with no */ \
	/* network started; and the Wi-Fi networks heard, from 0: 0 after the last */ \
	X (int, md_net_info, (md_net_status *pInfo)) \
	X (int, md_net_heard, (unsigned nIndex, md_wifi_network *pNetwork)) \
	/* RTP-MIDI (AppleMIDI, UDP nPort and nPort + 1) under session name */ \
	/* pName, the device "rtp"; MIDI over UDP received on nPort, sent to */ \
	/* nSendIP at nPort (0xFFFFFFFF: broadcast, 0: not sent), the device */ \
	/* "udp"; MIDI for a page in a browser on TCP nPort, the device "web", */ \
	/* for pages of pOrigins (net/websocket.h); FTP on TCP nPort, its transfers on nPassiveFirst to */ \
	/* nPassiveLast. 1 if it listens. */ \
	X (int, md_net_rtpmidi, (const char *pName, unsigned nPort)) \
	X (int, md_net_udpmidi, (unsigned nPort, uint32_t nSendIP)) \
	X (int, md_net_webmidi, (unsigned nPort, const char *pOrigins)) \
	X (int, md_net_ftp, (const char *pUser, const char *pPassword, unsigned nPort, \
			     unsigned nPassiveFirst, unsigned nPassiveLast)) \
	X (void, md_net_syslog, (uint32_t nServer, unsigned nPort)) \
	/* The console over telnet (net/telnet.h) on nPort; 1 if it listens */ \
	X (int, md_net_telnet, (unsigned nPort)) \
	/* How many are connected to a service now: 0 RTP-MIDI (a session), */ \
	/* 1 FTP, 2 telnet, 3 a page (CNetwork::TService) */ \
	X (unsigned, md_net_clients, (unsigned nService)) \
	X (void, md_net_ready, (int bInit, int bReady)) \
	/* UDP for Lua (lua/osc.lua, lua/mdns.lua, any protocol a script */ \
	/* speaks): a socket bound to nPort, read without waiting (from the */ \
	/* main loop), closed at a full reset; opening a port open already */ \
	/* gives its handle again. -1: no network yet, no socket free. */ \
	/* md_udp_join: it takes what is sent to a multicast group too: 1 */ \
	X (int, md_udp_open, (unsigned nPort)) \
	X (int, md_udp_join, (int nHandle, uint32_t nGroup)) \
	/* The next datagram: its length (0: none waiting; < 0: an error), */ \
	/* its sender's address (as md_net_ip) and port */ \
	X (int, md_udp_recv, (int nHandle, uint8_t *pBuffer, unsigned nSize, \
			      uint32_t *pIP, uint16_t *pPort)) \
	/* Sends a datagram from the socket's port: its length, < 0: an error */ \
	X (int, md_udp_send, (int nHandle, uint32_t nIP, unsigned nPort, \
			      const uint8_t *pData, unsigned nLength)) \
	X (void, md_udp_close, (int nHandle)) \
	/* The HDMI console's counts since the last reset (bReset: then */ \
	/* start again); all 0 if the console does not run (screen.enabled */ \
	/* false, or no screen) */ \
	X (void, md_screen_stats, (md_screen_info *pStats, int bReset)) \
	/* Its frame rate (1-60 a second) and budget (200-30000 us a frame), */ \
	/* clamped (screen.fps, screen.budget_us) */ \
	X (void, md_screen_rate, (unsigned nFPS, unsigned nBudgetMicros)) \
	/* The panes (nCount of them, at most MaxPanes, config.lua's */ \
	/* platform limit; 0: none, the background only, pSpecs may be */ \
	/* NULL). Every cell is cleared; log panes show the lines they take */ \
	/* from the recent log, and those printed to the pane in their */ \
	/* place (the same rectangle and kind) before. Returns 0, or why */ \
	/* the layout was refused (the old one stays): reason << 8 | the pane */ \
	/* (from 1); reasons 1 too many, 2 not a kind (pane 1: pSpecs NULL */ \
	/* with nCount > 0), 3 empty or off the screen, 4 overlaps a pane */ \
	/* before it */ \
	X (int, md_screen_layout, (const md_pane_spec *pSpecs, unsigned nCount)) \
	/* Palette place nIndex (0-255) as 0xRRGGBB, or (0xFFFFFFFF) its own */ \
	/* colour, as at the start (every cell drawn again) */ \
	X (void, md_screen_palette, (unsigned nIndex, uint32_t nRGB)) \
	/* The log panes' colours (pAttrs[nCount], in order; those not given */ \
	/* stay): a panic's (fg | bg << 8), then the foregrounds of an */ \
	/* error, a warning, a notice (0: in the pane's own colours) and a */ \
	/* debug line, then the time and source's (log panes written again) */ \
	X (void, md_screen_log_colours, (const uint16_t *pAttrs, unsigned nCount)) \
	/* As at the start: one log pane, the whole screen, and the */ \
	/* palette's and the log's own colours (a full reset does this */ \
	/* before Lua starts) */ \
	X (void, md_screen_reset, (void)) \
	/* The screen held for nMillis (at most 10000; 0: let go now) once */ \
	/* all of it is drawn, as the frames draw it (within their budget; */ \
	/* not drawn within 2 s: let go): what changes behind it shows when */ \
	/* it ends (screen.splash). pCodes, pAttrs: these cells held, row by */ \
	/* row, nCells of them, all of the screen's (else what is on it) */ \
	/* (a code: a character of code page 437, or a fine tile) */ \
	X (void, md_screen_freeze, (unsigned nMillis, const uint16_t *pCodes, const uint16_t *pAttrs, unsigned nCells)) \
	/* Text (UTF-8, nBytes) as the screen's cells (code page 437), nSize */ \
	/* at most: how many. nMissing: the cell of a character it has not */ \
	X (unsigned, md_cells, (const char *pText, unsigned nBytes, char *pCells, unsigned nSize, int nMissing)) \
	/* The screen black (bBlank 1: drawn black and sent out once, then */ \
	/* nothing drawn or sent; the cells and the log change as ever */ \
	/* behind it, and no freeze holds it) or shown again (0: every cell */ \
	/* drawn again, sent out once all are) */ \
	X (void, md_screen_blank, (int bBlank)) \
	/* At boot only, until the boot's splash has run (1 if it ran, 0 */ \
	/* if not): the cells faded in from white over nFadeMillis (eased: */ \
	/* t to the power nEaseMilli / 1000, at most 8), then held */ \
	/* nHoldMillis (each at most 10000); returns when done. For the */ \
	/* boot's splash, before the sound starts: nothing else runs */ \
	/* meanwhile */ \
	X (int, md_screen_fade, (unsigned nFadeMillis, unsigned nHoldMillis, unsigned nEaseMilli, unsigned nWhiteMillis)) \
	/* Panes: 0 is the background (every cell no pane has; its */ \
	/* places are the screen's), 1 on the layout's. md_pane_put: */ \
	/* nLength bytes as cells from (nCol, nRow) of the pane, cut at */ \
	/* its edge; their attributes pAttrs (one a cell: the foreground's */ \
	/* palette place | the background's << 8) or, if NULL, */ \
	/* nAttr. md_pane_read: what is there (into pChars and pAttrs, */ \
	/* either NULL), the cells read. md_pane_print: a line into a log */ \
	/* pane in nAttr (in order with the log's), 0 if not a log pane; */ \
	/* nKey (not 0) the same as the pane's last line's: in its place */ \
	/* md_pane_clear: its cells to nAttr, which becomes its own (a log */ \
	/* pane forgets its lines). md_pane_scroll: a log pane paged back */ \
	/* nRows (< 0: forward), returns the rows it is back (0: */ \
	/* following the log) */ \
	X (void, md_pane_put, (unsigned nPane, unsigned nCol, unsigned nRow, const char *pChars, unsigned nLength, const uint16_t *pAttrs, unsigned nAttr)) \
	X (unsigned, md_pane_read, (unsigned nPane, unsigned nCol, unsigned nRow, char *pChars, uint16_t *pAttrs, unsigned nLength)) \
	/* Pane cells as CP437 or fine tile codes (screenfont). */ \
	X (void, md_pane_put_codes, (unsigned nPane, unsigned nCol, unsigned nRow, const uint16_t *pCodes, unsigned nLength, const uint16_t *pAttrs, unsigned nAttr)) \
	X (unsigned, md_pane_read_codes, (unsigned nPane, unsigned nCol, unsigned nRow, uint16_t *pCodes, uint16_t *pAttrs, unsigned nLength)) \
	X (int, md_pane_print, (unsigned nPane, const char *pText, unsigned nAttr, uint32_t nKey)) \
	X (void, md_pane_clear, (unsigned nPane, unsigned nAttr)) \
	X (int, md_pane_scroll, (unsigned nPane, int nRows))

// The functions only tests and the console's debug commands use: Lua has
// them apart, as native.test (lua/native.lua)
#define LUAAPI_TEST_FUNCTIONS(X)					\
	CORE_TEST_FUNCTIONS (X)							\
	X (void, md_test_device_product, (const char *pName, const char *pProduct))	/* as if a device of it came */ \
	X (void, md_test_net_link, (int nState))	/* 0 down, 1 up, -1 real */ \
	/* A Circle task that panics (0), or runs out of stack (1): a halt, */ \
	/* its hook followed by 3 s of Yields (as the card's driver, waiting) */ \
	X (void, md_test_task_fail, (int bStack)) \
	/* The heap below 1 GB used up for good, but for nLeaveKB. Returns the KB left */ \
	X (unsigned, md_test_use_memory, (unsigned nLeaveKB)) \
	/* A Circle task that reads the USB drive "umsd1" until that fails, */ \
	/* as FTP's does a file there: 1 if there is one */ \
	X (int, md_test_usb_reader, (void)) \
	/* The cap on the voices (md_voices_set); the blocks written to the SD card since the boot */ \
	X (unsigned, md_voices_get, (void)) \
	X (unsigned, md_card_writes, (void)) \
	/* The boots before this one that did not finish (bootguard.h) */ \
	X (unsigned, md_test_boot_unfinished, (void)) \
	/* The parts of md_audio_chunk_max's chunk (us): core 1's TGs, core 2's, */ \
	/* core 3's, the mixing and effects (pMicros[4]; 0 for a part not taken) */ \
	X (void, md_test_audio_chunk_parts, (unsigned *pMicros)) \
	/* A note's logfreq as played ((1 << 24) * log2 (Hz)) */ \
	X (int, md_test_tg_note_logfreq, (unsigned nTG, unsigned nNote)) \
	/* A game controller's state as if pad nPad sent it (0: unplugged) */ \
	X (void, md_test_pad_push, (unsigned nPad, const md_pad_state *pState)) \
	X (void, md_test_engine, (int nTG, char *pDump, unsigned nSize))	/* TG 0: effects */ \
	/* A TG's last notes and controls applied, two words each (CTGEvents:: */ \
	/* GetApplied): the event, and the frame it applied at. Returns how many */ \
	/* were applied in all. */ \
	X (unsigned, md_test_tg_applied, (unsigned nTG, uint32_t *pOut, unsigned nMax)) \
	/* The modulation a TG's controllers give, as last refreshed: pitch << 16 | */ \
	/* amplitude << 8 | EG bias (0..127 each) */ \
	X (unsigned, md_test_tg_modulation, (unsigned nTG)) \
	/* A slice of a recording's save, as the main loop runs it (a test */ \
	/* waits for the save inside one Lua call): 1 while it runs */ \
	X (int, md_test_record_slice, (void)) \
	/* The loops over samples, both kinds (audio/dsp/selftest.h): 1, or 0 */ \
	/* and what is wrong with one */ \
	X (int, md_test_dsp, (char *pWhy, unsigned nSize)) \
	X (int, md_test_midi_gen, (const char *pDevice, unsigned nPeriodMs, unsigned nCount)) \
	/* Clock and data levels to a controls encoder, as its pins would */ \
	X (void, md_test_control_encoder, (unsigned nIndex, unsigned nClock, unsigned nData)) \
	/* The HDMI console in tests: bHold 1 keeps the log's lines off the */ \
	/* panes (only md_test_screen_line's reach them), 0 lets them in */ \
	/* again; md_test_screen_line: a log line (nSeverity 0 panic .. 4 */ \
	/* debug); md_test_screen_clear: every pane, the background and the */ \
	/* recent log emptied; md_test_screen_run: after nStallMillis with */ \
	/* no Update (a stalled main loop), the main loop's Update called */ \
	/* for nMillis, returns the frames drawn; md_test_screen_pixels: */ \
	/* every cell drawn, then a hash of the off-screen pixels; */ \
	/* md_test_screen_verify: the cells whose pixels are not their */ \
	/* glyph, off-screen or (bScreen) in the framebuffer (draws nothing); */ \
	/* md_test_screen_panic: what a panic draws (everything waiting, */ \
	/* copied by the CPU), without the halt; */ \
	/* md_test_screen_hash: a hash of the cells (characters and attributes); */ \
	/* md_test_screen_boot: bOn 1 lets md_screen_fade run again, as at */ \
	/* boot (0: not) */ \
	X (uint32_t, md_test_screen_hash, (void)) \
	X (void, md_test_screen_boot, (int bOn)) \
	X (void, md_test_screen_hold, (int bHold)) \
	X (unsigned, md_test_screen_run, (unsigned nMillis, unsigned nStallMillis)) \
	X (uint32_t, md_test_screen_pixels, (void)) \
	X (void, md_test_screen_line, (unsigned nSeverity, const char *pTime, const char *pSource, const char *pText)) \
	X (void, md_test_screen_clear, (void)) \
	X (unsigned, md_test_screen_verify, (int bScreen)) \
	X (void, md_test_screen_panic, (void))

extern "C"
{
#define LUAAPI_PROTOTYPE(type, name, params)	type name params;
	LUAAPI_FUNCTIONS (LUAAPI_PROTOTYPE)
	LUAAPI_TEST_FUNCTIONS (LUAAPI_PROTOTYPE)
#undef LUAAPI_PROTOTYPE
}

// The numbers Lua must agree with C++ on, by name: native.constants, with .trace (the trace categories, support/trace.h)
// and .files (md_file_ask's nWork, and the results that are not FatFs's: lua/files.lua). The host tests' made-up Pis
// have them from here too (tests/host/world/api.cpp). The most that calls take: LogSize md_log_read, BoxEvents
// md_box_events and md_box_log; RebootLatest: s, card.lua's RebootWait is within it; BlockFrames: a TG renders whole ones
#define LUAAPI_CONSTANTS(X)						\
	X (LogSize, LOGGER_BUFSIZE) \
	X (LongBufferSize, CLuaAPI::LongBufferSize) \
	X (BoxEvents, CBlackBox::Events + CBlackBox::AudioEvents) \
	X (BoxLogSize, CBlackBox::LogSize) \
	X (RebootLatest, CLuaEngine::RebootLatestSeconds) \
	X (MaxSysEx, CMIDIParser::MaxSysEx) \
	X (ChannelOmni, CMiniDexed::OmniMode) \
	X (ChannelDisabled, CMiniDexed::Disabled) \
	X (CurveStep, CCurves::InterpStep) \
	X (CurveLinear, CCurves::InterpLinear) \
	X (CurveCubic, CCurves::InterpCubic) \
	X (CurveMaxPoints, CCurves::MaxPoints) \
	X (CurveSlots, CCurves::MaxCurves) \
	X (FXFlagLog, TEffectParameter::FlagLog) \
	X (FXFlagWhole, TEffectParameter::FlagWhole) \
	X (BlockFrames, CTG::BlockFrames) \
	X (MaxPads, CGamePad::MaxPads) \
	X (PaletteSize, CScreenConsole::Colours) \
	X (ScreenMaxText, CScreenConsole::MaxText) \
	X (ScreenSourceWidth, CScreenConsole::DefaultSourceWidth)
#define LUAAPI_TRACE_CONSTANTS(X)					\
	X (synth, TraceSynth) \
	X (midi, TraceMIDI) \
	X (lcd, TraceLCD) \
	X (menu, TraceMenu) \
	X (event, TraceEvent) \
	X (display, TraceDisplay) \
	X (net, TraceNet) \
	X (gpio, TraceGPIO)
#define LUAAPI_FILE_CONSTANTS(X)					\
	X (write, CFileWork::WorkWrite) \
	X (read, CFileWork::WorkRead) \
	X (list, CFileWork::WorkList) \
	X (stat, CFileWork::WorkStat) \
	X (mkdir, CFileWork::WorkMakeDir) \
	X (remove, CFileWork::WorkRemove) \
	X (replace, CFileWork::WorkReplace) \
	X (copy, CFileWork::WorkCopy) \
	X (space, CFileWork::WorkSpace) \
	X (Full, -CFileWork::ErrorFull) \
	X (Large, -CFileWork::ErrorLarge)

// C++ side
class CLuaAPI
{
public:
	static const unsigned LongBufferSize = 16384;	// the longest message queued (SysEx), and the ring for them; power of 2

	// Stores the table _NATIVE { cdef = "...", { name, pointer, "type" },
	// ..., test = { the test functions, the same way }, constants = {
	// name = number, ... } } in the Lua state, for lua/native.lua
	static void Register (lua_State *L);

	// The device md_con_read() reads from (the debug UART), or 0
	static void SetConsole (CDevice *pDevice);

	// The synthesizer the md_* synthesizer functions control (synthapi.cpp)
	static void SetSynthesizer (CMiniDexed *pSynthesizer);
	static CMiniDexed *GetSynthesizer (void);	// (0 before it is set)
	static unsigned GetTGEventsDropped (void);	// (md_ev_dropped's)
	static volatile bool &TGEndLost (void);		// (CTGEvents::EndLost)

	// The display md_lcd_write() writes to; set before the synthesizer is,
	// so that the boot screen can be drawn by Lua
	static void SetUserInterface (CUserInterface *pUI);

	// Calls MODULE.FUNCTION() in Lua with no arguments, for C++ hooks that
	// run outside Lua (never from a function Lua has called). False if
	// there is no engine, or the call failed (the error is logged).
	static void SetEngine (CLuaEngine *pEngine);
	static bool CallHook (const char *pModule, const char *pFunction);

	// md_loop_stats: the main loop's times, which the kernel updates each
	// pass (cleared by md_loop_stats (p, 1)); md_screen_*: the HDMI console
	static void SetLoopStats (md_loop_info *pStats);
	static void SetScreenConsole (CScreenConsole *pConsole);

	// md_usb_start: asked for (the kernel's main loop); the kernel says
	// when it has started, or that it will not
	static bool USBRequested (void);
	static void SetUSBStarted (bool bStarted);

	// Before a full reset: the old state's UDP sockets (md_udp_open)
	// closed, as the new one does not know them (netapi.cpp)
	static void CloseUDPSockets (void);

	// Event queue producers. RegisterDevice runs at task level; PushMIDI
	// may be called from IRQ handlers on core 0. PushMIDI returns false
	// if the queue was full (the message is lost; md_ev_dropped counts).
	static unsigned RegisterDevice (const char *pName);	// returns the device id
	static void SetDeviceProduct (const char *pName, const char *pProduct);	// (from the main loop, as Lua is)
	static bool PushMIDI (unsigned nDevice, const uint8_t *pMessage,
			      size_t nLength, unsigned nCable);

	// Raw input of a transport (nKind: MD_EV_KEYS, MD_EV_UI), for Lua to
	// parse. False if the queue was full. IRQ safe.
	static bool PushRaw (unsigned nDevice, unsigned nKind,
			     const uint8_t *pData, size_t nLength);

	// Marks the note ons that have waited in the queue for longer than
	// nMaxAgeUs (Lua was busy): Lua skips them, as they would sound late.
	// Their note offs, and all else, it still handles.
	static void MarkLateNoteOns (unsigned nMaxAgeUs);

	// Empties the queue (before the Lua state is made again)
	static void ClearQueue (void);

private:
	static bool Push (unsigned nDevice, unsigned nKind, const uint8_t *pMessage,
			  size_t nLength, unsigned nCable);
};

#endif
