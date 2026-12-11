//
// config.h
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// Original author of this class:
//	R. Stange <rsta2@o2online.de>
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
#ifndef _config_h
#define _config_h

#include <circle/net/ipaddress.h>
#include <fatfs/ff.h>
#include <circle/sysconfig.h>
#include <string>

class CLuaEngine;
struct lua_State;

#define SPI_INACTIVE	255
#define SPI_DEF_CLOCK	15000	// kHz
#define SPI_DEF_MODE	0		// Default mode (0,1,2,3)

class CConfig		// Configuration for MiniDexed
{
public:
// Set maximum, minimum and default numbers of tone generators, depending on Pi version.
// Actual number in can be changed via config settings for some Pis.
#ifndef ARM_ALLOW_MULTI_CORE
	// Pi V1 or Zero (single core)
	static const unsigned MinToneGenerators = 1;
	static const unsigned AllToneGenerators = 1;
	static const unsigned DefToneGenerators = AllToneGenerators;
#else
#if (RASPPI==4 || RASPPI==5)
	// Pi 4 and 5 quad core
	// These are max values, default is to support 8 in total with optional 16 TGs
	static const unsigned TGsCore1 = 2;		// process 2 TGs on core 1
	static const unsigned TGsCore23 = 3;		// process 3 TGs on core 2 and 3 each
	static const unsigned TGsCore1Opt = 2;		// process optional additional 2 TGs on core 1
	static const unsigned TGsCore23Opt = 3;		// process optional additional 3 TGs on core 2 and 3 each
	static const unsigned MinToneGenerators = TGsCore1 + 2*TGsCore23;
	static const unsigned AllToneGenerators = TGsCore1 + TGsCore1Opt + 2*TGsCore23 + 2*TGsCore23Opt;
	static const unsigned DefToneGenerators = MinToneGenerators;
#else
	// Pi 2 or 3 quad core
	static const unsigned TGsCore1 = 2;		// process 2 TGs on core 1
	static const unsigned TGsCore23 = 3;		// process 3 TGs on core 2 and 3 each
	static const unsigned TGsCore1Opt = 0;
	static const unsigned TGsCore23Opt = 0;
	static const unsigned MinToneGenerators = TGsCore1 + 2*TGsCore23;
	static const unsigned AllToneGenerators = MinToneGenerators;
	static const unsigned DefToneGenerators = AllToneGenerators;
#endif
#endif
	
// Set maximum polyphony, depending on PI version.  This can be changed via config settings
#if RASPPI == 1
	static const unsigned MaxNotes = 8;
	static const unsigned DefaultNotes = 8;
#elif RASPPI == 4
	static const unsigned MaxNotes = 32;
	static const unsigned DefaultNotes = 24;
#elif RASPPI == 5
	static const unsigned MaxNotes = 32;
	static const unsigned DefaultNotes = 32;
#else
	static const unsigned MaxNotes = 16;
	static const unsigned DefaultNotes = 16;
#endif

	static const unsigned MaxChunkSize = 4096;

#if RASPPI <= 3
	static const unsigned MaxUSBMIDIDevices = 2;
#else
	static const unsigned MaxUSBMIDIDevices = 4;
#endif

// The settings the C++ code reads, with their defaults (used if Lua cannot
// load minidexed.lua). lua/config.lua reads the file, and reads, checks
// and derives every setting, those of the Lua modules too. The defaults
// are config.lua's.
// N: unsigned, B: bool, S: string, IP: IP address (unset by default). Each
// field: its C++ name, its path in config.load's table, its default.
#ifdef ARM_ALLOW_MULTI_CORE
#define CONFIG_DEF_CHUNKSIZE	256
#else
#define CONFIG_DEF_CHUNKSIZE	1024
#endif
#define CONFIG_FIELDS(N, B, S, IP)						\
	N  (ToneGenerators,               "engine.tone_generators",           DefToneGenerators) \
	N  (Polyphony,                    "engine.polyphony",                 DefaultNotes) \
	B  (USBGadget,                    "usb.gadget",                       false) \
	N  (USBGadgetPin,                 "usb.gadget_pin",                   0) \
	S  (SoundDevice,                  "sound.device",                     "pwm") \
	N  (SampleRate,                   "sound.sample_rate",                48000) \
	N  (ChunkSize,                    "sound.chunk_size",                 CONFIG_DEF_CHUNKSIZE) \
	N  (DACI2CAddress,                "sound.dac_i2c_address",            0)	/* 0: probe */ \
	B  (ChannelsSwapped,              "sound.channels_swapped",           false) \
	S  (EngineType,                   "engine.type",                      "msfa") \
	B  (QuadDAC8Chan,                 "sound.quad_dac_8chan",             false) \
	N  (MIDIBaudRate,                 "midi.baud_rate",                   31250) \
	S  (MIDIThruIn,                   "midi.thru.from",                   "") \
	S  (MIDIThruOut,                  "midi.thru.to",                     "") \
	S  (MIDIThru2In,                  "midi.thru2.from",                  "") \
	S  (MIDIThru2Out,                 "midi.thru2.to",                    "") \
	B  (MIDIThruIgnoreClock,          "midi.thru_ignore_clock",           false) \
	B  (MIDIThruIgnoreActiveSensing,  "midi.thru_ignore_active_sensing",  false) \
	B  (IgnoreAllNotesOff,            "midi.ignore_all_notes_off",        false)	/* the panics */ \
	B  (LCDEnabled,                   "hd44780.enabled",                  true) \
	N  (LCDPinEnable,                 "hd44780.pin_enable",               17)	/* GPIO chip numbers */ \
	N  (LCDPinRegisterSelect,         "hd44780.pin_register_select",      4) \
	N  (LCDPinReadWrite,              "hd44780.pin_read_write",           0)	/* 0: not connected */ \
	N  (LCDPinData4,                  "hd44780.pin_data4",                22) \
	N  (LCDPinData5,                  "hd44780.pin_data5",                23) \
	N  (LCDPinData6,                  "hd44780.pin_data6",                24) \
	N  (LCDPinData7,                  "hd44780.pin_data7",                25) \
	N  (LCDI2CAddress,                "hd44780.i2c_address",              0) \
	N  (SSD1306LCDI2CAddress,         "ssd1306.i2c_address",              0) \
	N  (SSD1306LCDWidth,              "ssd1306.width",                    128) \
	N  (SSD1306LCDHeight,             "ssd1306.height",                   32) \
	B  (SSD1306LCDRotate,             "ssd1306.rotate",                   false) \
	B  (SSD1306LCDMirror,             "ssd1306.mirror",                   false) \
	N  (SPIBus,                       "spi.bus",                          SPI_INACTIVE) \
	N  (SPIMode,                      "spi.mode",                         SPI_DEF_MODE) \
	N  (SPIClockKHz,                  "spi.clock_khz",                    SPI_DEF_CLOCK) \
	B  (ST7789Enabled,                "st7789.enabled",                   false) \
	N  (ST7789Data,                   "st7789.data",                      0) \
	N  (ST7789Select,                 "st7789.select",                    0) \
	N  (ST7789Reset,                  "st7789.reset",                     0) \
	N  (ST7789Backlight,              "st7789.backlight",                 0) \
	N  (ST7789Width,                  "st7789.width",                     240) \
	N  (ST7789Height,                 "st7789.height",                    240) \
	N  (ST7789Rotation,               "st7789.rotation",                  0) \
	B  (ST7789SmallFont,              "st7789.small_font",                false) \
	N  (LCDColumns,                   "display.columns",                  16) \
	N  (LCDRows,                      "display.rows",                     2) \
	S  (NetworkHostname,              "network.hostname",                 "MiniDexed") \
	B  (UDPMIDIEnabled,               "network.udp_midi",                 false) \
	IP (UDPMIDIIPAddress,             "network.udp_midi_address") \
	N  (MasterVolume,                 "sound.master_volume",              64) \
	N  (LuaLateNote,                  "lua.late_note",                    100)	/* ms, 0: never */ \
	N  (LuaWatchdogStop,              "lua.watchdog_stop",                1000)	/* ms, 0: never */ \
	N  (LuaWatchdogReboot,            "lua.watchdog_reboot",              0)	/* s, 0: never */ \
	N  (ResetButtonPin,               "reset_button.pin",                 0) \
	N  (ResetButtonHold,              "reset_button.hold",                3000)	/* ms */ \
	N  (FaultLEDPin,                  "fault_led.pin",                    0) \
	N  (FaultLEDHold,                 "fault_led.hold",                   2000)	/* ms, 0: until a reset */ \
	B  (FaultLEDActiveLow,            "fault_led.active_low",             false)

public:
	CConfig (FATFS *pFileSystem, const char *pFileName = "minidexed.lua");
	~CConfig (void);

	// Loads the settings with lua/config.lua. If that fails (a broken
	// SD:/lua/config.lua, say), tries the built-in config.lua; if that
	// fails too, every setting has its default. Returns false then.
	bool Load (CLuaEngine *pLua);

	// Runs config.load in a new Lua state (after a restart) so that Lua has
	// the settings, but keeps the values read at boot here
	bool Reload (CLuaEngine *pLua);

#define CONFIG_GET_N(name, path, def)	unsigned Get##name (void) const { return m_n##name; }
#define CONFIG_GET_B(name, path, def)	bool Get##name (void) const { return m_b##name; }
#define CONFIG_GET_S(name, path, def)	const char *Get##name (void) const { return m_##name.c_str (); }
#define CONFIG_GET_IP(name, path)	const CIPAddress &Get##name (void) const { return m_I##name; }
	CONFIG_FIELDS (CONFIG_GET_N, CONFIG_GET_B, CONFIG_GET_S, CONFIG_GET_IP)
#undef CONFIG_GET_N
#undef CONFIG_GET_B
#undef CONFIG_GET_S
#undef CONFIG_GET_IP

	// engine.type as Synth_Dexed's engine number: 0 msfa, 1 mki, 2 opl
	unsigned GetEngineTypeId (void) const;

	// The TGs each core processes (multi-core)
	unsigned GetTGsCore1 (void) const;
	unsigned GetTGsCore23 (void) const;

	// USB gadget mode, as decided from USBGadget and USBGadgetPin
	bool GetUSBGadgetMode (void) const { return m_bUSBGadgetMode; }
	void SetUSBGadgetMode (bool bUSBGadgetMode) { m_bUSBGadgetMode = bUSBGadgetMode; }

private:
	bool CallLoad (CLuaEngine *pLua);	// leaves config.load's table
	bool ReadLuaTable (lua_State *L);
	bool LoadBuiltIn (CLuaEngine *pLua);

private:
	FATFS *m_pFileSystem;
	std::string m_FileName;
	bool m_bUSBGadgetMode;

#define CONFIG_MEMBER_N(name, path, def)	unsigned m_n##name;
#define CONFIG_MEMBER_B(name, path, def)	bool m_b##name;
#define CONFIG_MEMBER_S(name, path, def)	std::string m_##name;
#define CONFIG_MEMBER_IP(name, path)		CIPAddress m_I##name;
	CONFIG_FIELDS (CONFIG_MEMBER_N, CONFIG_MEMBER_B, CONFIG_MEMBER_S, CONFIG_MEMBER_IP)
#undef CONFIG_MEMBER_N
#undef CONFIG_MEMBER_B
#undef CONFIG_MEMBER_S
#undef CONFIG_MEMBER_IP
};

#endif
