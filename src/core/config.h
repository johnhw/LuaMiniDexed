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

#include <circle/sysconfig.h>
#include <string>
#include "fromlua.h"		// (DEFAULT_...)

class CLuaEngine;
struct lua_State;

#define SPI_INACTIVE	255

class CConfig		// Configuration for MiniDexed
{
public:
// The most TGs and the most notes a TG can have: the sizes of the arrays,
// not limits of the CPU. lua/config.lua decides how many of them to use
// (its defaults for each Pi model: config.ModelDefaults).
#ifndef ARM_ALLOW_MULTI_CORE
	// Pi 1 or Zero (single core): ProcessSound plays TG 1 only
	static const unsigned AllToneGenerators = 1;
#else
	// Cores 1 to 3 play the TGs (each takes the next not yet taken:
	// CSynthEngine::RenderShare).
	// A slot not used costs memory only (about 96 KB: its 32 KB output
	// buffer and 64 KB delay line), not time
	static const unsigned AllToneGenerators = 64;
#endif
	static const unsigned MaxNotes = 64;	// (a synth core may have fewer: TCoreInfo::nMaxVoices)

	static const unsigned MaxChunkSize = 4096;

#if RASPPI <= 3
	static const unsigned MaxUSBMIDIDevices = 2;
#else
	static const unsigned MaxUSBMIDIDevices = 4;
#endif

// The settings the C++ code reads. N: unsigned, B: bool, S: string. Each: its C++ name and its path in
// config.load's table, which has it checked and derived. Its default, used only if no config.lua loads, is
// config.lua's own for this Pi (fromlua.h, made by tools/generate.lua). One that is nil (a pin, an I2C address,
// the SPI bus: none) keeps it: 0 or SPI_INACTIVE, which C++ reads as none.
#define CONFIG_FIELDS(N, B, S)							\
	N  (ToneGenerators,               "engine.tone_generators") \
	N  (Polyphony,                    "engine.polyphony") \
	N  (Oversampling,                 "engine.oversampling") \
	N  (BootModeId,                   "boot.mode_id")	/* boot.mode: CBootMode::TMode */ \
	N  (BootUSBSettle,                "boot.usb_settle")	/* s: without boot.has.usb_new */ \
	B  (BootUSBNew,                   "boot.has.usb_new")	/* what boot.mode has: lua/bootmodes.lua */ \
	B  (BootUSBOther,                 "boot.has.usb_other") \
	B  (BootSDRAM,                    "boot.sdram")	/* the card in RAM: lua/sdram.lua */ \
	B  (BootSysEx,                    "boot.has.sysex") \
	B  (BootScripts,                  "boot.has.scripts") \
	B  (BootControls,                 "boot.has.controls") \
	B  (BootConsole,                  "boot.has.console") \
	B  (USBGadget,                    "usb.gadget") \
	N  (USBGadgetPin,                 "usb.gadget_pin") \
	N  (USBGadgetVendor,              "usb.gadget_vendor") \
	N  (USBGadgetProduct,             "usb.gadget_product") \
	S  (USBGadgetMaker,               "usb.gadget_maker") \
	S  (USBGadgetName,                "usb.gadget_name") \
	S  (SoundDevice,                  "sound.device") \
	N  (SampleRate,                   "sound.sample_rate") \
	N  (ChunkSize,                    "sound.chunk_size") \
	N  (DACI2CAddress,                "sound.dac_i2c_address")	/* 0: probe */ \
	B  (ChannelsSwapped,              "sound.channels_swapped") \
	N  (EngineTypeId,                 "engine.type_id")	/* engine.type: 0 msfa, 1 mki, 2 opl */ \
	B  (QuadDAC8Chan,                 "sound.quad_dac_8chan") \
	B  (AlsoHDMI,                     "sound.also_hdmi")	/* as config.lua: the screen is on */ \
	B  (AlsoUSB,                      "sound.also_usb") \
	N  (USBTransfer,                  "sound.usb_transfer")	/* ms */ \
	N  (MIDIBaudRate,                 "midi.baud_rate") \
	N  (SPIBus,                       "spi.bus") \
	N  (SPIMode,                      "spi.mode") \
	N  (SPIClockKHz,                  "spi.clock_khz") \
	N  (LuaLateNote,                  "lua.late_note")	/* ms, 0: never */ \
	N  (LuaWatchdogStop,              "lua.watchdog_stop")	/* ms, 0: never */ \
	N  (LuaMemoryLimit,               "lua.memory_limit")	/* MB, 0: the heap but 64 MB */ \
	N  (LuaWatchdogReboot,            "lua.watchdog_reboot")	/* s, 0: never */ \
	N  (LuaWatchdogHardware,          "lua.watchdog_hardware")	/* s, 0: off; at most 15 */ \
	N  (ResetButtonPin,               "reset_button.pin") \
	N  (ResetButtonHold,              "reset_button.hold")	/* ms */ \
	N  (ResetButtonUnlockHold,        "reset_button.unlock_hold")	/* ms */ \
	N  (FaultLEDPin,                  "fault_led.pin") \
	N  (FaultLEDHold,                 "fault_led.hold")	/* ms, 0: until a reset */ \
	B  (FaultLEDActiveLow,            "fault_led.active_low") \
	B  (FaultLEDBoard,                "fault_led.board") \
	B  (ScreenEnabled,                "screen.enabled")

public:
	CConfig (const char *pFileName = "minidexed.lua");
	~CConfig (void);

	// Loads the settings with lua/config.lua. If that fails (a broken
	// SD:/lua/config.lua, say), tries the built-in config.lua; if that
	// fails too, every setting has its default. Returns false if the first failed.
	bool Load (CLuaEngine *pLua);
	// The same with the built-in Lua modules only (not those on the SD card)
	bool LoadBuiltIn (CLuaEngine *pLua);

	// Runs config.load in a new Lua state (after a restart) so that Lua has
	// the settings, but keeps the values read at boot here
	bool Reload (CLuaEngine *pLua);

#define CONFIG_GET_N(name, path)	unsigned Get##name (void) const { return m_n##name; }
#define CONFIG_GET_B(name, path)	bool Get##name (void) const { return m_b##name; }
#define CONFIG_GET_S(name, path)	const char *Get##name (void) const { return m_##name.c_str (); }
	CONFIG_FIELDS (CONFIG_GET_N, CONFIG_GET_B, CONFIG_GET_S)
#undef CONFIG_GET_N
#undef CONFIG_GET_B
#undef CONFIG_GET_S

	// spi.mode (0-3) as the clock's polarity and phase
	unsigned GetSPICPOL (void) const { return (m_nSPIMode & 2) ? 1 : 0; }
	unsigned GetSPICPHA (void) const { return (m_nSPIMode & 1) ? 1 : 0; }

private:
	// leaves config.load's table; bRunning: the hardware runs with these settings already
	bool CallLoad (CLuaEngine *pLua, bool bRunning = false);
	bool ReadLuaTable (lua_State *L);

private:
	std::string m_FileName;

#define CONFIG_MEMBER_N(name, path)	unsigned m_n##name;
#define CONFIG_MEMBER_B(name, path)	bool m_b##name;
#define CONFIG_MEMBER_S(name, path)	std::string m_##name;
	CONFIG_FIELDS (CONFIG_MEMBER_N, CONFIG_MEMBER_B, CONFIG_MEMBER_S)
#undef CONFIG_MEMBER_N
#undef CONFIG_MEMBER_B
#undef CONFIG_MEMBER_S
};

#endif
