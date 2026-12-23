//
// userinterface.cpp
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
#include "userinterface.h"
#include "trace.h"
#include "luaapi.h"
#include "encoder.h"
#include <circle/logger.h>
#include <circle/string.h>
#include <string.h>
#include <assert.h>

LOGMODULE ("ui");

CUserInterface::CUserInterface (CGPIOManager *pGPIOManager, CI2CMaster *pI2CMaster, CSPIMaster *pSPIMaster, CConfig *pConfig)
:	m_pI2CMaster (pI2CMaster),
	m_pSPIMaster (pSPIMaster),
	m_pConfig (pConfig),
	m_pLCD (0),
	m_pST7789Display (0),
	m_pLCDBuffered (0),
	m_nLCDWrites (0),
	m_nLCDChunk (100),
	m_nLCDQueued (0)
{
	CControlEncoder::Initialize (pGPIOManager);
}

CUserInterface::~CUserInterface (void)
{
	delete m_pLCDBuffered;
	delete m_pLCD;
	delete m_pST7789Display;
}

// A display's device started; 0 (and gone) if it does not answer
template <class T>
static CCharDevice *StartDevice (T *pDevice, const char *pName)
{
	if (!pDevice->Initialize ())
	{
		LOGERR ("%s display: not found", pName);
		delete pDevice;

		return 0;
	}
	LOGDBG ("LCD: %s", pName);

	return pDevice;
}

CCharDevice *CUserInterface::StartDisplay (const char *pType)
{
	const CConfig &C = *m_pConfig;
	if (strcmp (pType, "ssd1306") == 0)
	{
		return StartDevice (new CSSD1306Device (C.GetSSD1306LCDWidth (), C.GetSSD1306LCDHeight (),
							m_pI2CMaster, C.GetSSD1306LCDI2CAddress (),
							C.GetSSD1306LCDRotate (), C.GetSSD1306LCDMirror ()),
				    "SSD1306");
	}

	if (strcmp (pType, "st7789") == 0)
	{
		if (m_pSPIMaster == 0)
		{
			LOGERR ("ST7789 display: no SPI");

			return 0;
		}
		// (0: not set; GPIO 0 is the HAT EEPROM's ID_SD, never
		// a display's: was driven as reset and backlight)
		unsigned nReset = C.GetST7789Reset ();
		unsigned nBacklight = C.GetST7789Backlight ();
		m_pST7789Display = new CST7789Display (m_pSPIMaster, C.GetST7789Data (),
						       nReset != 0 ? nReset : CST7789Display::None,
						       nBacklight != 0 ? nBacklight : CST7789Display::None,
						       C.GetST7789Width (), C.GetST7789Height (),
						       C.GetSPICPOL (), C.GetSPICPHA (),
						       1000 * C.GetSPIClockKHz (), C.GetST7789Select ());
		CCharDevice *pLCD = 0;
		if (m_pST7789Display->Initialize ())
		{
			m_pST7789Display->SetRotation (C.GetST7789Rotation ());
			bool bLargeFont = !C.GetST7789SmallFont ();
			pLCD = StartDevice (new CST7789Device (m_pSPIMaster, m_pST7789Display,
							       C.GetLCDColumns (), C.GetLCDRows (),
							       Font8x16, bLargeFont, bLargeFont),
					    "ST7789");
		}
		else
		{
			LOGERR ("ST7789 display: not found");
		}
		if (pLCD == 0)
		{
			delete m_pST7789Display;
			m_pST7789Display = 0;
		}

		return pLCD;
	}

	if (C.GetLCDI2CAddress () != 0)
	{
		return StartDevice (new CHD44780Device (m_pI2CMaster, C.GetLCDI2CAddress (),
							C.GetLCDColumns (), C.GetLCDRows ()),
				    "HD44780 I2C");
	}

	return StartDevice (new CHD44780Device (C.GetLCDColumns (), C.GetLCDRows (),
						C.GetLCDPinData4 (), C.GetLCDPinData5 (),
						C.GetLCDPinData6 (), C.GetLCDPinData7 (),
						C.GetLCDPinEnable (), C.GetLCDPinRegisterSelect (),
						C.GetLCDPinReadWrite ()),
			    "HD44780");
}

bool CUserInterface::Initialize (void)
{
	assert (m_pConfig);

	// display.type: none, hd44780, ssd1306 or st7789. A display that is not
	// there, or fails, is logged, and MiniDexed goes on without one (no
	// display is better than no sound)
	const char *pDisplay = m_pConfig->GetDisplayType ();
	if (strcmp (pDisplay, "none") != 0)
	{
		m_pLCD = StartDisplay (pDisplay);
		if (m_pLCD != 0)
		{
			m_pLCDBuffered = new CWriteBufferDevice (m_pLCD);
			assert (m_pLCDBuffered);
		}
		else
		{
			LOGERR ("display.type %s: going on without a display", pDisplay);
		}
	}

	// The boot screen: lua/display.lua, else the default
	CLuaAPI::SetUserInterface (this);
	if (!CLuaAPI::CallHook ("display", "boot"))
	{
		LCDWrite ("\x1B[H\x1B[J");		// cursor home and clear screen
		LCDWrite ("\x1B[?25l\x1B""d+");	// cursor off, autopage mode
		LCDWrite ("LuaMiniDexed\nLoading...");
	}
	if (m_pLCDBuffered)
	{
		LCDFlush (MaxLCDChunk);			// the boot screen at once
	}

	return true;
}

void CUserInterface::Process (void)
{
	LCDFlush (m_nLCDChunk);
}

void CUserInterface::LCDFlush (unsigned nMaxBytes)
{
	unsigned nBytes = m_nLCDQueued < nMaxBytes ? m_nLCDQueued : nMaxBytes;
	if (m_pLCDBuffered && nBytes > 0)
	{
		m_pLCDBuffered->Update (nBytes);
		m_nLCDQueued -= nBytes;
	}
}

unsigned CUserInterface::SetLCDChunk (unsigned nBytes)
{
	unsigned nPrevious = m_nLCDChunk;
	if (nBytes > 0)
	{
		m_nLCDChunk = nBytes < MaxLCDChunk ? nBytes : MaxLCDChunk;
	}

	return nPrevious;
}

// For the trace: control characters and bytes above 126 as \xNN
static void TraceEscape (CString *pOut, const char *pText, size_t nLength)
{
	for (size_t i = 0; i < nLength; i++)
	{
		u8 c = (u8) pText[i];
		if (c < ' ' || c > '~' || c == '\\' || c == '|')
		{
			CString Hex;
			Hex.Format ("\\x%02X", (unsigned) c);
			pOut->Append (Hex);
		}
		else
		{
			char Char[2] = { (char) c, 0 };
			pOut->Append (Char);
		}
	}
}

void CUserInterface::LCDWrite (const char *pString)
{
	LCDWrite (pString, strlen (pString));
}

void CUserInterface::LCDWrite (const char *pData, size_t nLength)
{
	m_nLCDWrites++;

	if (g_nTraceMask & TraceDisplay)
	{
		CString Line;
		TraceEscape (&Line, pData, nLength);
		TraceWrite (TraceDisplay, "%s", (const char *) Line);
	}

	if (m_pLCDBuffered)
	{
		int nWritten = m_pLCDBuffered->Write (pData, nLength);
		if (nWritten > 0)
		{
			m_nLCDQueued += nWritten;
		}
	}
}
