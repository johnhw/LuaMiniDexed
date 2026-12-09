//
// config.cpp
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
#include "config.h"
#include "luaengine.h"
#include "../Synth_Dexed/src/dexed.h"
#include <circle/logger.h>
#include <assert.h>

extern "C"
{
#include <lua.h>
#include <lauxlib.h>
}

LOGMODULE ("config");

CConfig::CConfig (FATFS *pFileSystem, const char *pFileName)
:	m_FileName (pFileName),
	m_Properties (pFileName, pFileSystem)
{
}

CConfig::~CConfig (void)
{
}

void CConfig::LoadNative (void)
{
	m_Properties.Load ();
	
	// Number of Tone Generators and Polyphony
	m_nToneGenerators = m_Properties.GetNumber ("ToneGenerators", DefToneGenerators);
	m_nPolyphony = m_Properties.GetNumber ("Polyphony", DefaultNotes);
	// At present there are only two options for tone generators: min or max
	// and for the Pi 1,2,3 these are the same anyway.
	if ((m_nToneGenerators != MinToneGenerators) && (m_nToneGenerators != AllToneGenerators))
	{
		m_nToneGenerators = DefToneGenerators;
	}
	if (m_nPolyphony > MaxNotes)
	{
		m_nPolyphony = DefaultNotes;
	}
	
	m_bUSBGadget = m_Properties.GetNumber ("USBGadget", 0) != 0;
	m_nUSBGadgetPin = m_Properties.GetNumber ("USBGadgetPin", 0); // Default OFF
	SetUSBGadgetMode(m_bUSBGadget); // Might get overriden later by USBGadgetPin state

	m_SoundDevice = m_Properties.GetString ("SoundDevice", "pwm");

	m_nSampleRate = m_Properties.GetNumber ("SampleRate", 48000);
	m_bQuadDAC8Chan = m_Properties.GetNumber ("QuadDAC8Chan", 0) != 0;
	if (m_SoundDevice == "hdmi") {
		m_nChunkSize = m_Properties.GetNumber ("ChunkSize", 384*6);
	}
	else
	{
#ifdef ARM_ALLOW_MULTI_CORE
		m_nChunkSize = m_Properties.GetNumber ("ChunkSize", m_bQuadDAC8Chan ? 1024 : 256);  // 128 per channel
#else
		m_nChunkSize = m_Properties.GetNumber ("ChunkSize", 1024);
#endif
	}
	m_nDACI2CAddress = m_Properties.GetNumber ("DACI2CAddress", 0);
	m_bChannelsSwapped = m_Properties.GetNumber ("ChannelsSwapped", 0) != 0;

	unsigned newEngineType = m_Properties.GetNumber ("EngineType", 1);
	if (newEngineType == 2) {
  		m_EngineType = MKI;
	} else if (newEngineType == 3) {
  		m_EngineType = OPL;
	} else {
  		m_EngineType = MSFA;
	}

	m_nMIDIBaudRate = m_Properties.GetNumber ("MIDIBaudRate", 31250);

	const char *pMIDIThru = m_Properties.GetString ("MIDIThru");
	if (pMIDIThru)
	{
		std::string Arg (pMIDIThru);

		size_t nPos = Arg.find (',');
		if (nPos != std::string::npos)
		{
			m_MIDIThruIn = Arg.substr (0, nPos);
			m_MIDIThruOut = Arg.substr (nPos+1);

			if (   m_MIDIThruIn.empty ()
			    || m_MIDIThruOut.empty ())
			{
				m_MIDIThruIn.clear ();
				m_MIDIThruOut.clear ();
			}
		}
	}
	
	const char *pMIDIThru2 = m_Properties.GetString ("MIDIThru2");
	if (pMIDIThru2)
	{
		std::string Arg (pMIDIThru2);

		size_t nPos = Arg.find (',');
		if (nPos != std::string::npos)
		{
			m_MIDIThru2In = Arg.substr (0, nPos);
			m_MIDIThru2Out = Arg.substr (nPos+1);

			if (   m_MIDIThru2In.empty ()
			    || m_MIDIThru2Out.empty ())
			{
				m_MIDIThru2In.clear ();
				m_MIDIThru2Out.clear ();
			}
		}
	}

	m_bMIDIThruIgnoreClock = m_Properties.GetNumber ("MIDIThruIgnoreClock", 0) != 0;
	m_bMIDIThruIgnoreActiveSensing = m_Properties.GetNumber ("MIDIThruIgnoreActiveSensing", 0) != 0;

	m_bMIDIRXProgramChange = m_Properties.GetNumber ("MIDIRXProgramChange", 1) != 0;
	m_bIgnoreAllNotesOff = m_Properties.GetNumber ("IgnoreAllNotesOff", 0) != 0;
	m_bMIDIAutoVoiceDumpOnPC = m_Properties.GetNumber ("MIDIAutoVoiceDumpOnPC", 0) != 0;
	m_bHeaderlessSysExVoices = m_Properties.GetNumber ("HeaderlessSysExVoices", 0) != 0;
	m_bExpandPCAcrossBanks = m_Properties.GetNumber ("ExpandPCAcrossBanks", 1) != 0;
	m_bLuaSynth = m_Properties.GetNumber ("LuaSynth", 0) != 0;
	
	m_nMIDISystemCCVol = m_Properties.GetNumber ("MIDISystemCCVol", 0);
	m_nMIDISystemCCPan = m_Properties.GetNumber ("MIDISystemCCPan", 0);
	m_nMIDISystemCCDetune = m_Properties.GetNumber ("MIDISystemCCDetune", 0);
	m_nMIDIGlobalExpression = m_Properties.GetNumber ("MIDIGlobalExpression", 0);

	m_bLCDEnabled = m_Properties.GetNumber ("LCDEnabled", 0) != 0;
	m_nLCDPinEnable = m_Properties.GetNumber ("LCDPinEnable", 4);
	m_nLCDPinRegisterSelect = m_Properties.GetNumber ("LCDPinRegisterSelect", 27);
	m_nLCDPinReadWrite = m_Properties.GetNumber ("LCDPinReadWrite", 0);
	m_nLCDPinData4 = m_Properties.GetNumber ("LCDPinData4", 22);
	m_nLCDPinData5 = m_Properties.GetNumber ("LCDPinData5", 23);
	m_nLCDPinData6 = m_Properties.GetNumber ("LCDPinData6", 24);
	m_nLCDPinData7 = m_Properties.GetNumber ("LCDPinData7", 25);
	m_nLCDI2CAddress = m_Properties.GetNumber ("LCDI2CAddress", 0);

	m_nSSD1306LCDI2CAddress = m_Properties.GetNumber ("SSD1306LCDI2CAddress", 0);
	m_nSSD1306LCDWidth = m_Properties.GetNumber ("SSD1306LCDWidth", 128);
	m_nSSD1306LCDHeight = m_Properties.GetNumber ("SSD1306LCDHeight", 32);
	m_bSSD1306LCDRotate = m_Properties.GetNumber ("SSD1306LCDRotate", 0) != 0;
	m_bSSD1306LCDMirror = m_Properties.GetNumber ("SSD1306LCDMirror", 0) != 0;

	m_nSPIBus = m_Properties.GetNumber ("SPIBus", SPI_INACTIVE);  // Disabled by default
	m_nSPIMode = m_Properties.GetNumber ("SPIMode", SPI_DEF_MODE);
	m_nSPIClockKHz = m_Properties.GetNumber ("SPIClockKHz", SPI_DEF_CLOCK);

	m_bST7789Enabled = m_Properties.GetNumber ("ST7789Enabled", 0) != 0;
	m_nST7789Data = m_Properties.GetNumber ("ST7789Data", 0);
	m_nST7789Select = m_Properties.GetNumber ("ST7789Select", 0);
	m_nST7789Reset = m_Properties.GetNumber ("ST7789Reset", 0);  // optional
	m_nST7789Backlight = m_Properties.GetNumber ("ST7789Backlight", 0);  // optional
	m_nST7789Width = m_Properties.GetNumber ("ST7789Width", 240);
	m_nST7789Height = m_Properties.GetNumber ("ST7789Height", 240);
	m_nST7789Rotation = m_Properties.GetNumber ("ST7789Rotation", 0);
	m_bST7789SmallFont = m_Properties.GetNumber ("ST7789SmallFont", 0) != 0;

	m_nLCDColumns = m_Properties.GetNumber ("LCDColumns", 16);
	m_nLCDRows = m_Properties.GetNumber ("LCDRows", 2);

	m_nButtonPinPrev = m_Properties.GetNumber ("ButtonPinPrev", 0);
	m_nButtonPinNext = m_Properties.GetNumber ("ButtonPinNext", 0);
	m_nButtonPinBack = m_Properties.GetNumber ("ButtonPinBack", 11);
	m_nButtonPinSelect = m_Properties.GetNumber ("ButtonPinSelect", 11);
	m_nButtonPinHome = m_Properties.GetNumber ("ButtonPinHome", 11);
	m_nButtonPinShortcut = m_Properties.GetNumber ("ButtonPinShortcut", 11);

	m_ButtonActionPrev = m_Properties.GetString ("ButtonActionPrev", "");
	m_ButtonActionNext = m_Properties.GetString ("ButtonActionNext", "");
	m_ButtonActionBack = m_Properties.GetString ("ButtonActionBack", "doubleclick");
	m_ButtonActionSelect = m_Properties.GetString ("ButtonActionSelect", "click");
	m_ButtonActionHome = m_Properties.GetString ("ButtonActionHome", "longpress");

	m_nDoubleClickTimeout = m_Properties.GetNumber ("DoubleClickTimeout", 400);
	m_nLongPressTimeout = m_Properties.GetNumber ("LongPressTimeout", 600);

	m_nButtonPinPgmUp = m_Properties.GetNumber ("ButtonPinPgmUp", 0);
	m_nButtonPinPgmDown = m_Properties.GetNumber ("ButtonPinPgmDown", 0);
	m_nButtonPinBankUp = m_Properties.GetNumber ("ButtonPinBankUp", 0);
	m_nButtonPinBankDown = m_Properties.GetNumber ("ButtonPinBankDown", 0);
	m_nButtonPinTGUp = m_Properties.GetNumber ("ButtonPinTGUp", 0);
	m_nButtonPinTGDown = m_Properties.GetNumber ("ButtonPinTGDown", 0);

	m_ButtonActionPgmUp = m_Properties.GetString ("ButtonActionPgmUp", "");
	m_ButtonActionPgmDown = m_Properties.GetString ("ButtonActionPgmDown", "");
	m_ButtonActionBankUp = m_Properties.GetString ("ButtonActionBankUp", "");
	m_ButtonActionBankDown = m_Properties.GetString ("ButtonActionBankDown", "");
	m_ButtonActionTGUp = m_Properties.GetString ("ButtonActionTGUp", "");
	m_ButtonActionTGDown = m_Properties.GetString ("ButtonActionTGDown", "");

	m_nMIDIButtonCh = m_Properties.GetNumber ("MIDIButtonCh", 0);
	m_nMIDIButtonNotes = m_Properties.GetNumber ("MIDIButtonNotes", 0);
	m_nMIDIButtonPrev = m_Properties.GetNumber ("MIDIButtonPrev", 0);
	m_nMIDIButtonNext = m_Properties.GetNumber ("MIDIButtonNext", 0);
	m_nMIDIButtonBack = m_Properties.GetNumber ("MIDIButtonBack", 0);
	m_nMIDIButtonSelect = m_Properties.GetNumber ("MIDIButtonSelect", 0);
	m_nMIDIButtonHome = m_Properties.GetNumber ("MIDIButtonHome", 0);

	m_nMIDIButtonPgmUp = m_Properties.GetNumber ("MIDIButtonPgmUp", 0);
	m_nMIDIButtonPgmDown = m_Properties.GetNumber ("MIDIButtonPgmDown", 0);
	m_nMIDIButtonBankUp = m_Properties.GetNumber ("MIDIButtonBankUp", 0);
	m_nMIDIButtonBankDown = m_Properties.GetNumber ("MIDIButtonBankDown", 0);
	m_nMIDIButtonTGUp = m_Properties.GetNumber ("MIDIButtonTGUp", 0);
	m_nMIDIButtonTGDown = m_Properties.GetNumber ("MIDIButtonTGDown", 0);
	
	m_bEncoderEnabled = m_Properties.GetNumber ("EncoderEnabled", 0) != 0;
	m_nEncoderPinClock = m_Properties.GetNumber ("EncoderPinClock", 10);
	m_nEncoderPinData = m_Properties.GetNumber ("EncoderPinData", 9);
	
	// Parse encoder resolution
	std::string EncoderResolution = m_Properties.GetString ("EncoderResolution", "full");
	if (EncoderResolution == "full")
	{
		m_nEncoderDetents = 4;
	}
	else if (EncoderResolution == "half")
	{
		m_nEncoderDetents = 2;
	}
	else if (EncoderResolution == "quarter")
	{
		m_nEncoderDetents = 1;
	}
	else
	{
		// Invalid value, use default
		m_nEncoderDetents = 4;
	}

	m_bMIDIDumpEnabled  = m_Properties.GetNumber ("MIDIDumpEnabled", 0) != 0;
	m_bProfileEnabled = m_Properties.GetNumber ("ProfileEnabled", 0) != 0;
	m_bPerformanceSelectToLoad = m_Properties.GetNumber ("PerformanceSelectToLoad", 0) != 0;
	m_bPerformanceSelectChannel = m_Properties.GetNumber ("PerformanceSelectChannel", 0);
	
	// Network
	m_bNetworkEnabled  = m_Properties.GetNumber ("NetworkEnabled", 0) != 0;
	m_bNetworkDHCP  = m_Properties.GetNumber ("NetworkDHCP", 0) != 0;
	m_NetworkType = m_Properties.GetString ("NetworkType", "wlan");
	m_NetworkHostname = m_Properties.GetString ("NetworkHostname", "MiniDexed");
	if (const u8 *pIP = m_Properties.GetIPAddress("NetworkIPAddress")) m_INetworkIPAddress.Set (pIP);
	if (const u8 *pIP = m_Properties.GetIPAddress("NetworkSubnetMask")) m_INetworkSubnetMask.Set (pIP);
	if (const u8 *pIP = m_Properties.GetIPAddress("NetworkDefaultGateway")) m_INetworkDefaultGateway.Set (pIP);
	m_bSyslogEnabled  = m_Properties.GetNumber ("NetworkSyslogEnabled", 0) != 0;
	if (const u8 *pIP = m_Properties.GetIPAddress("NetworkDNSServer")) m_INetworkDNSServer.Set (pIP);
	m_bNetworkFTPEnabled = m_Properties.GetNumber("NetworkFTPEnabled", 0) != 0;
	if (const u8 *pIP = m_Properties.GetIPAddress ("NetworkSyslogServerIPAddress")) m_INetworkSyslogServerIPAddress.Set (pIP);
	m_bUDPMIDIEnabled = m_Properties.GetNumber("UDPMIDIEnabled", 0) != 0;
	if (const u8 *pIP = m_Properties.GetIPAddress("UDPMIDIIPAddress")) m_IUDPMIDIIPAddress.Set (pIP);

	m_nMasterVolume = m_Properties.GetNumber ("MasterVolume", 64);
}

unsigned CConfig::GetToneGenerators (void) const
{
	return m_nToneGenerators;
}

unsigned CConfig::GetPolyphony (void) const
{
	return m_nPolyphony;
}

unsigned CConfig::GetTGsCore1 (void) const
{
#ifndef ARM_ALLOW_MULTI_CORE
	return 0;
#else
	if (m_nToneGenerators > MinToneGenerators)
	{
		return TGsCore1 + TGsCore1Opt;
	}
	else
	{
		return TGsCore1;
	}
#endif
}

unsigned CConfig::GetTGsCore23 (void) const
{
#ifndef ARM_ALLOW_MULTI_CORE
	return 0;
#else
	if (m_nToneGenerators > MinToneGenerators)
	{
		return TGsCore23 + TGsCore23Opt;
	}
	else
	{
		return TGsCore23;
	}
#endif
}

bool CConfig::GetUSBGadget (void) const
{
	return m_bUSBGadget;
}

unsigned CConfig::GetUSBGadgetPin (void) const
{
	return m_nUSBGadgetPin;
}

bool CConfig::GetUSBGadgetMode (void) const
{
	return m_bUSBGadgetMode;
}

void CConfig::SetUSBGadgetMode (bool USBGadgetMode)
{
	m_bUSBGadgetMode = USBGadgetMode;
}

const char *CConfig::GetSoundDevice (void) const
{
	return m_SoundDevice.c_str ();
}

unsigned CConfig::GetSampleRate (void) const
{
	return m_nSampleRate;
}

unsigned CConfig::GetChunkSize (void) const
{
	return m_nChunkSize;
}

unsigned CConfig::GetDACI2CAddress (void) const
{
	return m_nDACI2CAddress;
}

bool CConfig::GetChannelsSwapped (void) const
{
	return m_bChannelsSwapped;
}

unsigned CConfig::GetEngineType (void) const
{
	return m_EngineType;
}

bool CConfig::GetQuadDAC8Chan (void) const
{
	return m_bQuadDAC8Chan;
}

unsigned CConfig::GetMIDIBaudRate (void) const
{
	return m_nMIDIBaudRate;
}

const char *CConfig::GetMIDIThruIn (void) const
{
	return m_MIDIThruIn.c_str ();
}

const char *CConfig::GetMIDIThruOut (void) const
{
	return m_MIDIThruOut.c_str ();
}

const char *CConfig::GetMIDIThru2In (void) const
{
	return m_MIDIThru2In.c_str ();
}

const char *CConfig::GetMIDIThru2Out (void) const
{
	return m_MIDIThru2Out.c_str ();
}

bool CConfig::GetMIDIThruIgnoreClock (void) const
{
	return m_bMIDIThruIgnoreClock;
}

bool CConfig::GetMIDIThruIgnoreActiveSensing (void) const
{
	return m_bMIDIThruIgnoreActiveSensing;
}

bool CConfig::GetMIDIRXProgramChange (void) const
{
	return m_bMIDIRXProgramChange;
}

bool CConfig::GetIgnoreAllNotesOff (void) const
{
	return m_bIgnoreAllNotesOff;
}

bool CConfig::GetMIDIAutoVoiceDumpOnPC (void) const
{
	return m_bMIDIAutoVoiceDumpOnPC;
}

bool CConfig::GetHeaderlessSysExVoices (void) const
{
	return m_bHeaderlessSysExVoices;
}

bool CConfig::GetExpandPCAcrossBanks (void) const
{
	return m_bExpandPCAcrossBanks;
}

bool CConfig::GetLuaSynth (void) const
{
	return m_bLuaSynth;
}

unsigned CConfig::GetMIDISystemCCVol (void) const
{
	return m_nMIDISystemCCVol;
}

unsigned CConfig::GetMIDISystemCCPan (void) const
{
	return m_nMIDISystemCCPan;
}

unsigned CConfig::GetMIDISystemCCDetune (void) const
{
	return m_nMIDISystemCCDetune;
}

unsigned CConfig::GetMIDIGlobalExpression (void) const
{
	return m_nMIDIGlobalExpression;
}

bool CConfig::GetLCDEnabled (void) const
{
	return m_bLCDEnabled;
}

unsigned CConfig::GetLCDPinEnable (void) const
{
	return m_nLCDPinEnable;
}

unsigned CConfig::GetLCDPinRegisterSelect (void) const
{
	return m_nLCDPinRegisterSelect;
}

unsigned CConfig::GetLCDPinReadWrite (void) const
{
	return m_nLCDPinReadWrite;
}

unsigned CConfig::GetLCDPinData4 (void) const
{
	return m_nLCDPinData4;
}

unsigned CConfig::GetLCDPinData5 (void) const
{
	return m_nLCDPinData5;
}

unsigned CConfig::GetLCDPinData6 (void) const
{
	return m_nLCDPinData6;
}

unsigned CConfig::GetLCDPinData7 (void) const
{
	return m_nLCDPinData7;
}

unsigned CConfig::GetLCDI2CAddress (void) const
{
	return m_nLCDI2CAddress;
}

unsigned CConfig::GetSSD1306LCDI2CAddress (void) const
{
	return m_nSSD1306LCDI2CAddress;
}

unsigned CConfig::GetSSD1306LCDWidth (void) const
{
	return m_nSSD1306LCDWidth;
}

unsigned CConfig::GetSSD1306LCDHeight (void) const
{
	return m_nSSD1306LCDHeight;
}

bool CConfig::GetSSD1306LCDRotate (void) const
{
	return m_bSSD1306LCDRotate;
}

bool CConfig::GetSSD1306LCDMirror (void) const
{
	return m_bSSD1306LCDMirror;
}

unsigned CConfig::GetSPIBus (void) const
{
	return m_nSPIBus;
}

unsigned CConfig::GetSPIMode (void) const
{
	return m_nSPIMode;
}

unsigned CConfig::GetSPIClockKHz (void) const
{
	return m_nSPIClockKHz;
}

bool CConfig::GetST7789Enabled (void) const
{
	return m_bST7789Enabled;
}

unsigned CConfig::GetST7789Data (void) const
{
	return m_nST7789Data;
}

unsigned CConfig::GetST7789Select (void) const
{
	return m_nST7789Select;
}

unsigned CConfig::GetST7789Reset (void) const
{
	return m_nST7789Reset;
}

unsigned CConfig::GetST7789Backlight (void) const
{
	return m_nST7789Backlight;
}

unsigned CConfig::GetST7789Width (void) const
{
	return m_nST7789Width;
}

unsigned CConfig::GetST7789Height (void) const
{
	return m_nST7789Height;
}

unsigned CConfig::GetST7789Rotation (void) const
{
	return m_nST7789Rotation;
}

bool CConfig::GetST7789SmallFont (void) const
{
	return m_bST7789SmallFont;
}
unsigned CConfig::GetLCDColumns (void) const
{
	return m_nLCDColumns;
}

unsigned CConfig::GetLCDRows (void) const
{
	return m_nLCDRows;
}

unsigned CConfig::GetButtonPinPrev (void) const
{
	return m_nButtonPinPrev;
}

unsigned CConfig::GetButtonPinNext (void) const
{
	return m_nButtonPinNext;
}

unsigned CConfig::GetButtonPinBack (void) const
{
	return m_nButtonPinBack;
}

unsigned CConfig::GetButtonPinSelect (void) const
{
	return m_nButtonPinSelect;
}

unsigned CConfig::GetButtonPinHome (void) const
{
	return m_nButtonPinHome;
}

unsigned CConfig::GetButtonPinShortcut (void) const
{
	return m_nButtonPinShortcut;
}

const char *CConfig::GetButtonActionPrev (void) const
{
	return m_ButtonActionPrev.c_str();
}

const char *CConfig::GetButtonActionNext (void) const
{
	return m_ButtonActionNext.c_str();
}

const char *CConfig::GetButtonActionBack (void) const
{
	return m_ButtonActionBack.c_str();
}

const char *CConfig::GetButtonActionSelect (void) const
{
	return m_ButtonActionSelect.c_str();
}

const char *CConfig::GetButtonActionHome (void) const
{
	return m_ButtonActionHome.c_str();
}

unsigned CConfig::GetDoubleClickTimeout (void) const
{
	return m_nDoubleClickTimeout;
}

unsigned CConfig::GetLongPressTimeout (void) const
{
	return m_nLongPressTimeout;
}

unsigned CConfig::GetButtonPinPgmUp (void) const
{
	return m_nButtonPinPgmUp;
}

unsigned CConfig::GetButtonPinPgmDown (void) const
{
	return m_nButtonPinPgmDown;
}

unsigned CConfig::GetButtonPinBankUp (void) const
{
	return m_nButtonPinBankUp;
}

unsigned CConfig::GetButtonPinBankDown (void) const
{
	return m_nButtonPinBankDown;
}

unsigned CConfig::GetButtonPinTGUp (void) const
{
	return m_nButtonPinTGUp;
}

unsigned CConfig::GetButtonPinTGDown (void) const
{
	return m_nButtonPinTGDown;
}

const char *CConfig::GetButtonActionPgmUp (void) const
{
	return m_ButtonActionPgmUp.c_str();
}

const char *CConfig::GetButtonActionPgmDown (void) const
{
	return m_ButtonActionPgmDown.c_str();
}

const char *CConfig::GetButtonActionBankUp (void) const
{
	return m_ButtonActionBankUp.c_str();
}

const char *CConfig::GetButtonActionBankDown (void) const
{
	return m_ButtonActionBankDown.c_str();
}

const char *CConfig::GetButtonActionTGUp (void) const
{
	return m_ButtonActionTGUp.c_str();
}

const char *CConfig::GetButtonActionTGDown (void) const
{
	return m_ButtonActionTGDown.c_str();
}

unsigned CConfig::GetMIDIButtonCh (void) const
{
	return m_nMIDIButtonCh;
}

unsigned CConfig::GetMIDIButtonNotes (void) const
{
	return m_nMIDIButtonNotes;
}

unsigned CConfig::GetMIDIButtonPrev (void) const
{
	return m_nMIDIButtonPrev;
}

unsigned CConfig::GetMIDIButtonNext (void) const
{
	return m_nMIDIButtonNext;
}

unsigned CConfig::GetMIDIButtonBack (void) const
{
	return m_nMIDIButtonBack;
}

unsigned CConfig::GetMIDIButtonSelect (void) const
{
	return m_nMIDIButtonSelect;
}

unsigned CConfig::GetMIDIButtonHome (void) const
{
	return m_nMIDIButtonHome;
}

unsigned CConfig::GetMIDIButtonPgmUp (void) const
{
	return m_nMIDIButtonPgmUp;
}

unsigned CConfig::GetMIDIButtonPgmDown (void) const
{
	return m_nMIDIButtonPgmDown;
}

unsigned CConfig::GetMIDIButtonBankUp (void) const
{
	return m_nMIDIButtonBankUp;
}

unsigned CConfig::GetMIDIButtonBankDown (void) const
{
	return m_nMIDIButtonBankDown;
}

unsigned CConfig::GetMIDIButtonTGUp (void) const
{
	return m_nMIDIButtonTGUp;
}

unsigned CConfig::GetMIDIButtonTGDown (void) const
{
	return m_nMIDIButtonTGDown;
}

bool CConfig::GetEncoderEnabled (void) const
{
	return m_bEncoderEnabled;
}

unsigned CConfig::GetEncoderPinClock (void) const
{
	return m_nEncoderPinClock;
}

unsigned CConfig::GetEncoderPinData (void) const
{
	return m_nEncoderPinData;
}

unsigned CConfig::GetEncoderDetents (void) const
{
	return m_nEncoderDetents;
}

bool CConfig::GetMIDIDumpEnabled (void) const
{
	return m_bMIDIDumpEnabled;
}

bool CConfig::GetProfileEnabled (void) const
{
	return m_bProfileEnabled;
}

bool CConfig::GetPerformanceSelectToLoad (void) const
{
	return m_bPerformanceSelectToLoad;
}

unsigned CConfig::GetPerformanceSelectChannel (void) const
{
	return m_bPerformanceSelectChannel;
}

// Network
bool CConfig::GetNetworkEnabled (void) const
{
	return m_bNetworkEnabled;
}

bool CConfig::GetNetworkDHCP (void) const
{
	return m_bNetworkDHCP;
}

const char *CConfig::GetNetworkType (void) const
{
	return m_NetworkType.c_str();
}

const char *CConfig::GetNetworkHostname (void) const
{
	return m_NetworkHostname.c_str();
}

const CIPAddress& CConfig::GetNetworkIPAddress (void) const
{	
	return m_INetworkIPAddress;
}

const CIPAddress& CConfig::GetNetworkSubnetMask (void) const
{
	return m_INetworkSubnetMask;
}

const CIPAddress& CConfig::GetNetworkDefaultGateway (void) const
{
	return m_INetworkDefaultGateway;
}

const CIPAddress& CConfig::GetNetworkDNSServer (void) const
{
	return m_INetworkDNSServer;
}

bool CConfig::GetSyslogEnabled (void) const
{
	return m_bSyslogEnabled;
}

const CIPAddress& CConfig::GetNetworkSyslogServerIPAddress (void) const
{
	return m_INetworkSyslogServerIPAddress;
}

bool CConfig::GetNetworkFTPEnabled (void) const
{
	return m_bNetworkFTPEnabled;
}

bool CConfig::GetUDPMIDIEnabled (void) const
{
	return m_bUDPMIDIEnabled;
}

const CIPAddress& CConfig::GetUDPMIDIIPAddress (void) const
{
	return m_IUDPMIDIIPAddress;
}

//
// Loading with Lua (config.lua)
//
// Every value the C++ code reads from the configuration, by kind:
// N: unsigned number, B: boolean, S: string, IP: IP address (may be unset).
// The first argument is the key in the table returned by config.load().
//
#define CONFIG_FIELDS(N, B, S, IP)						\
	N (ToneGenerators,		m_nToneGenerators)			\
	N (Polyphony,			m_nPolyphony)				\
	B (USBGadget,			m_bUSBGadget)				\
	N (USBGadgetPin,		m_nUSBGadgetPin)			\
	B (USBGadgetMode,		m_bUSBGadgetMode)			\
	S (SoundDevice,			m_SoundDevice)				\
	N (SampleRate,			m_nSampleRate)				\
	N (ChunkSize,			m_nChunkSize)				\
	N (DACI2CAddress,		m_nDACI2CAddress)			\
	B (ChannelsSwapped,		m_bChannelsSwapped)			\
	N (EngineType,			m_EngineType)				\
	B (QuadDAC8Chan,		m_bQuadDAC8Chan)			\
	N (MIDIBaudRate,		m_nMIDIBaudRate)			\
	S (MIDIThruIn,			m_MIDIThruIn)				\
	S (MIDIThruOut,			m_MIDIThruOut)				\
	S (MIDIThru2In,			m_MIDIThru2In)				\
	S (MIDIThru2Out,		m_MIDIThru2Out)				\
	B (MIDIThruIgnoreClock,		m_bMIDIThruIgnoreClock)			\
	B (MIDIThruIgnoreActiveSensing,	m_bMIDIThruIgnoreActiveSensing)		\
	B (MIDIRXProgramChange,		m_bMIDIRXProgramChange)			\
	B (IgnoreAllNotesOff,		m_bIgnoreAllNotesOff)			\
	B (MIDIAutoVoiceDumpOnPC,	m_bMIDIAutoVoiceDumpOnPC)		\
	B (HeaderlessSysExVoices,	m_bHeaderlessSysExVoices)		\
	B (ExpandPCAcrossBanks,		m_bExpandPCAcrossBanks)			\
	B (LuaSynth,			m_bLuaSynth)				\
	N (MIDISystemCCVol,		m_nMIDISystemCCVol)			\
	N (MIDISystemCCPan,		m_nMIDISystemCCPan)			\
	N (MIDISystemCCDetune,		m_nMIDISystemCCDetune)			\
	N (MIDIGlobalExpression,	m_nMIDIGlobalExpression)		\
	B (LCDEnabled,			m_bLCDEnabled)				\
	N (LCDPinEnable,		m_nLCDPinEnable)			\
	N (LCDPinRegisterSelect,	m_nLCDPinRegisterSelect)		\
	N (LCDPinReadWrite,		m_nLCDPinReadWrite)			\
	N (LCDPinData4,			m_nLCDPinData4)				\
	N (LCDPinData5,			m_nLCDPinData5)				\
	N (LCDPinData6,			m_nLCDPinData6)				\
	N (LCDPinData7,			m_nLCDPinData7)				\
	N (LCDI2CAddress,		m_nLCDI2CAddress)			\
	N (SSD1306LCDI2CAddress,	m_nSSD1306LCDI2CAddress)		\
	N (SSD1306LCDWidth,		m_nSSD1306LCDWidth)			\
	N (SSD1306LCDHeight,		m_nSSD1306LCDHeight)			\
	B (SSD1306LCDRotate,		m_bSSD1306LCDRotate)			\
	B (SSD1306LCDMirror,		m_bSSD1306LCDMirror)			\
	N (SPIBus,			m_nSPIBus)				\
	N (SPIMode,			m_nSPIMode)				\
	N (SPIClockKHz,			m_nSPIClockKHz)				\
	B (ST7789Enabled,		m_bST7789Enabled)			\
	N (ST7789Data,			m_nST7789Data)				\
	N (ST7789Select,		m_nST7789Select)			\
	N (ST7789Reset,			m_nST7789Reset)				\
	N (ST7789Backlight,		m_nST7789Backlight)			\
	N (ST7789Width,			m_nST7789Width)				\
	N (ST7789Height,		m_nST7789Height)			\
	N (ST7789Rotation,		m_nST7789Rotation)			\
	B (ST7789SmallFont,		m_bST7789SmallFont)			\
	N (LCDColumns,			m_nLCDColumns)				\
	N (LCDRows,			m_nLCDRows)				\
	N (ButtonPinPrev,		m_nButtonPinPrev)			\
	N (ButtonPinNext,		m_nButtonPinNext)			\
	N (ButtonPinBack,		m_nButtonPinBack)			\
	N (ButtonPinSelect,		m_nButtonPinSelect)			\
	N (ButtonPinHome,		m_nButtonPinHome)			\
	N (ButtonPinShortcut,		m_nButtonPinShortcut)			\
	N (ButtonPinPgmUp,		m_nButtonPinPgmUp)			\
	N (ButtonPinPgmDown,		m_nButtonPinPgmDown)			\
	N (ButtonPinBankUp,		m_nButtonPinBankUp)			\
	N (ButtonPinBankDown,		m_nButtonPinBankDown)			\
	N (ButtonPinTGUp,		m_nButtonPinTGUp)			\
	N (ButtonPinTGDown,		m_nButtonPinTGDown)			\
	S (ButtonActionPrev,		m_ButtonActionPrev)			\
	S (ButtonActionNext,		m_ButtonActionNext)			\
	S (ButtonActionBack,		m_ButtonActionBack)			\
	S (ButtonActionSelect,		m_ButtonActionSelect)			\
	S (ButtonActionHome,		m_ButtonActionHome)			\
	S (ButtonActionPgmUp,		m_ButtonActionPgmUp)			\
	S (ButtonActionPgmDown,		m_ButtonActionPgmDown)			\
	S (ButtonActionBankUp,		m_ButtonActionBankUp)			\
	S (ButtonActionBankDown,	m_ButtonActionBankDown)			\
	S (ButtonActionTGUp,		m_ButtonActionTGUp)			\
	S (ButtonActionTGDown,		m_ButtonActionTGDown)			\
	N (DoubleClickTimeout,		m_nDoubleClickTimeout)			\
	N (LongPressTimeout,		m_nLongPressTimeout)			\
	N (MIDIButtonCh,		m_nMIDIButtonCh)			\
	N (MIDIButtonNotes,		m_nMIDIButtonNotes)			\
	N (MIDIButtonPrev,		m_nMIDIButtonPrev)			\
	N (MIDIButtonNext,		m_nMIDIButtonNext)			\
	N (MIDIButtonBack,		m_nMIDIButtonBack)			\
	N (MIDIButtonSelect,		m_nMIDIButtonSelect)			\
	N (MIDIButtonHome,		m_nMIDIButtonHome)			\
	N (MIDIButtonPgmUp,		m_nMIDIButtonPgmUp)			\
	N (MIDIButtonPgmDown,		m_nMIDIButtonPgmDown)			\
	N (MIDIButtonBankUp,		m_nMIDIButtonBankUp)			\
	N (MIDIButtonBankDown,		m_nMIDIButtonBankDown)			\
	N (MIDIButtonTGUp,		m_nMIDIButtonTGUp)			\
	N (MIDIButtonTGDown,		m_nMIDIButtonTGDown)			\
	B (EncoderEnabled,		m_bEncoderEnabled)			\
	N (EncoderPinClock,		m_nEncoderPinClock)			\
	N (EncoderPinData,		m_nEncoderPinData)			\
	N (EncoderDetents,		m_nEncoderDetents)			\
	B (MIDIDumpEnabled,		m_bMIDIDumpEnabled)			\
	B (ProfileEnabled,		m_bProfileEnabled)			\
	B (PerformanceSelectToLoad,	m_bPerformanceSelectToLoad)		\
	N (PerformanceSelectChannel,	m_bPerformanceSelectChannel)		\
	N (MasterVolume,		m_nMasterVolume)			\
	B (NetworkEnabled,		m_bNetworkEnabled)			\
	B (NetworkDHCP,			m_bNetworkDHCP)				\
	S (NetworkType,			m_NetworkType)				\
	S (NetworkHostname,		m_NetworkHostname)			\
	IP (NetworkIPAddress,		m_INetworkIPAddress)			\
	IP (NetworkSubnetMask,		m_INetworkSubnetMask)			\
	IP (NetworkDefaultGateway,	m_INetworkDefaultGateway)		\
	IP (NetworkDNSServer,		m_INetworkDNSServer)			\
	B (NetworkSyslogEnabled,	m_bSyslogEnabled)			\
	IP (NetworkSyslogServerIPAddress, m_INetworkSyslogServerIPAddress)	\
	B (NetworkFTPEnabled,		m_bNetworkFTPEnabled)			\
	B (UDPMIDIEnabled,		m_bUDPMIDIEnabled)			\
	IP (UDPMIDIIPAddress,		m_IUDPMIDIIPAddress)

// Readers for one field of the table on top of the Lua stack
static bool LuaGetField (lua_State *L, const char *pName, int nType)
{
	lua_getfield (L, -1, pName);
	if (lua_type (L, -1) != nType)
	{
		LOGERR ("config.lua: %s is a %s, expected a %s", pName,
			luaL_typename (L, -1), lua_typename (L, nType));
		lua_pop (L, 1);

		return false;
	}

	return true;
}

static bool LuaGet (lua_State *L, const char *pName, unsigned *pValue)
{
	if (!LuaGetField (L, pName, LUA_TNUMBER))
	{
		return false;
	}

	lua_Number Value = lua_tonumber (L, -1);
	lua_pop (L, 1);
	if (!(0 <= Value && Value <= 0xFFFFFFFFU) || Value != (lua_Number) (unsigned) Value)
	{
		LOGERR ("config.lua: %s is out of range", pName);

		return false;
	}

	*pValue = (unsigned) Value;

	return true;
}

static bool LuaGetBool (lua_State *L, const char *pName, bool *pValue)
{
	if (!LuaGetField (L, pName, LUA_TBOOLEAN))
	{
		return false;
	}

	*pValue = lua_toboolean (L, -1);
	lua_pop (L, 1);

	return true;
}

static bool LuaGetBool (lua_State *L, const char *pName, unsigned *pValue)
{
	bool bValue;
	if (!LuaGetBool (L, pName, &bValue))
	{
		return false;
	}

	*pValue = bValue ? 1 : 0;

	return true;
}

static bool LuaGet (lua_State *L, const char *pName, std::string *pValue)
{
	if (!LuaGetField (L, pName, LUA_TSTRING))
	{
		return false;
	}

	size_t nLength;
	const char *pString = lua_tolstring (L, -1, &nLength);
	pValue->assign (pString, nLength);
	lua_pop (L, 1);

	return true;
}

// An IP address is a table { a, b, c, d }, or nil if not set
static bool LuaGet (lua_State *L, const char *pName, CIPAddress *pValue)
{
	lua_getfield (L, -1, pName);
	if (lua_isnil (L, -1))
	{
		lua_pop (L, 1);

		return true;
	}

	u8 Address[4];
	bool bOK = lua_istable (L, -1);
	for (int i = 0; bOK && i < 4; i++)
	{
		lua_rawgeti (L, -1, i+1);
		lua_Number Value = lua_tonumber (L, -1);
		bOK = lua_isnumber (L, -1) && 0 <= Value && Value <= 255;
		Address[i] = (u8) Value;
		lua_pop (L, 1);
	}
	lua_pop (L, 1);

	if (!bOK)
	{
		LOGERR ("config.lua: %s is not a valid IP address", pName);

		return false;
	}

	pValue->Set (Address);

	return true;
}

bool CConfig::ReadLuaTable (lua_State *L)
{
	bool bOK = true;

#define READ_N(name, member)	bOK &= LuaGet (L, #name, &member);
#define READ_B(name, member)	bOK &= LuaGetBool (L, #name, &member);
	CONFIG_FIELDS (READ_N, READ_B, READ_N, READ_N)
#undef READ_N
#undef READ_B

	return bOK;
}

bool CConfig::LoadLua (CLuaEngine *pLua)
{
	assert (pLua != 0);
	lua_State *L = pLua->GetState ();
	assert (L != 0);
	int nTop = lua_gettop (L);

	// config.load (path, platform)
	std::string Path = "SD:/" + m_FileName;
	lua_pushstring (L, Path.c_str ());

	lua_createtable (L, 0, 6);
	lua_pushnumber (L, MinToneGenerators);	lua_setfield (L, -2, "MinToneGenerators");
	lua_pushnumber (L, AllToneGenerators);	lua_setfield (L, -2, "AllToneGenerators");
	lua_pushnumber (L, DefToneGenerators);	lua_setfield (L, -2, "DefToneGenerators");
	lua_pushnumber (L, MaxNotes);		lua_setfield (L, -2, "MaxNotes");
	lua_pushnumber (L, DefaultNotes);	lua_setfield (L, -2, "DefaultNotes");
#ifdef ARM_ALLOW_MULTI_CORE
	lua_pushboolean (L, 1);
#else
	lua_pushboolean (L, 0);
#endif
	lua_setfield (L, -2, "MultiCore");

	if (!pLua->CallFunction ("config", "load", 2, 2))
	{
		lua_settop (L, nTop);

		return false;
	}

	if (lua_isstring (L, -1))
	{
		LOGWARN ("%s: %s", m_FileName.c_str (), lua_tostring (L, -1));
	}
	lua_pop (L, 1);

	bool bOK = lua_istable (L, -1) && ReadLuaTable (L);
	lua_settop (L, nTop);

	return bOK;
}

void CConfig::Load (CLuaEngine *pLua)
{
	if (pLua != 0 && LoadLua (pLua))
	{
		return;
	}

	if (pLua != 0)
	{
		LOGERR ("Loading %s with Lua failed, using the C++ loader", m_FileName.c_str ());
	}

	LoadNative ();
}

unsigned CConfig::Compare (const CConfig &rOther) const
{
	unsigned nDiffs = 0;

#define CMP_N(name, member)							\
	if (member != rOther.member)						\
	{									\
		LOGWARN ("%s: " #name " is %u, expected %u", m_FileName.c_str (),\
			 (unsigned) member, (unsigned) rOther.member);		\
		nDiffs++;							\
	}
#define CMP_S(name, member)							\
	if (member != rOther.member)						\
	{									\
		LOGWARN ("%s: " #name " is \"%s\", expected \"%s\"",		\
			 m_FileName.c_str (), member.c_str (), rOther.member.c_str ());\
		nDiffs++;							\
	}
#define CMP_IP(name, member)							\
	if (   member.IsSet () != rOther.member.IsSet ()			\
	    || (member.IsSet () && (u32) member != (u32) rOther.member))	\
	{									\
		LOGWARN ("%s: " #name " differs (set: %d/%d)", m_FileName.c_str (),\
			 member.IsSet (), rOther.member.IsSet ());		\
		nDiffs++;							\
	}
	CONFIG_FIELDS (CMP_N, CMP_N, CMP_S, CMP_IP)
#undef CMP_N
#undef CMP_S
#undef CMP_IP

	return nDiffs;
}

// Equivalence test of the Lua and C++ loaders for one file
static bool VerifyFile (FATFS *pFileSystem, CLuaEngine *pLua, const char *pFileName)
{
	CConfig *pNative = new CConfig (pFileSystem, pFileName);
	CConfig *pLuaConfig = new CConfig (pFileSystem, pFileName);
	assert (pNative != 0 && pLuaConfig != 0);

	pNative->LoadNative ();
	bool bOK = pLuaConfig->LoadLua (pLua);
	if (bOK)
	{
		bOK = pLuaConfig->Compare (*pNative) == 0;
	}

	LOGNOTE ("%s: Lua loader %s", pFileName, bOK ? "matches" : "DIFFERS");

	delete pNative;
	delete pLuaConfig;

	return bOK;
}

unsigned CConfig::VerifyLua (FATFS *pFileSystem, CLuaEngine *pLua)
{
	unsigned nFailed = 0;
	unsigned nFiles = 1;

	if (!VerifyFile (pFileSystem, pLua, "minidexed.ini"))
	{
		nFailed++;
	}

	static const char TestDir[] = "test/config";
	DIR Directory;
	FILINFO FileInfo;
	if (f_findfirst (&Directory, &FileInfo, TestDir, "*.ini") == FR_OK)
	{
		while (FileInfo.fname[0] != '\0')
		{
			std::string FileName = std::string (TestDir) + "/" + FileInfo.fname;
			if (!VerifyFile (pFileSystem, pLua, FileName.c_str ()))
			{
				nFailed++;
			}
			nFiles++;

			if (f_findnext (&Directory, &FileInfo) != FR_OK)
			{
				break;
			}
		}

		f_closedir (&Directory);
	}

	LOGNOTE ("Config loader equivalence: %u of %u files match", nFiles - nFailed, nFiles);

	return nFailed;
}
