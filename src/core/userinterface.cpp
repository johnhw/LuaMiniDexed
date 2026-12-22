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
#include "minidexed.h"
#include "trace.h"
#include "luaapi.h"
#include "encoder.h"
#include <circle/logger.h>
#include <circle/string.h>
#include <string.h>
#include <assert.h>

LOGMODULE ("ui");

CUserInterface::CUserInterface (CMiniDexed *pMiniDexed, CGPIOManager *pGPIOManager, CI2CMaster *pI2CMaster, CSPIMaster *pSPIMaster, CConfig *pConfig)
:	m_pGPIOManager (pGPIOManager),
	m_pI2CMaster (pI2CMaster),
	m_pSPIMaster (pSPIMaster),
	m_pConfig (pConfig),
	m_pLCD (0),
	m_pHD44780 (0),
	m_pSSD1306 (0),
	m_pST7789Display (0),
	m_pST7789 (0),
	m_pLCDBuffered (0),
	m_nLCDWrites (0),
	m_nLCDChunk (100),
	m_nLCDQueued (0)
{
	CControlEncoder::Initialize (m_pGPIOManager);
}

CUserInterface::~CUserInterface (void)
{
	delete m_pLCDBuffered;
	delete m_pLCD;
}

bool CUserInterface::Initialize (void)
{
	assert (m_pConfig);

	// display.type: none, hd44780, ssd1306 or st7789
	const char *pDisplay = m_pConfig->GetDisplayType ();
	// A display that is not there, or fails, is logged, and MiniDexed goes
	// on without one (no display is better than no sound)
	if (strcmp (pDisplay, "none") != 0)
	do
	{
		unsigned i2caddr = m_pConfig->GetLCDI2CAddress ();
		if (strcmp (pDisplay, "ssd1306") == 0) {
			m_pSSD1306 = new CSSD1306Device (m_pConfig->GetSSD1306LCDWidth (), m_pConfig->GetSSD1306LCDHeight (),
											 m_pI2CMaster, m_pConfig->GetSSD1306LCDI2CAddress (),
											 m_pConfig->GetSSD1306LCDRotate (), m_pConfig->GetSSD1306LCDMirror ());
			if (!m_pSSD1306->Initialize ())
			{
				LOGERR ("SSD1306 display: not found");
				break;
			}
			LOGDBG ("LCD: SSD1306");
			m_pLCD = m_pSSD1306;
		}
		else if (strcmp (pDisplay, "st7789") == 0)
		{
			if (m_pSPIMaster == nullptr)
			{
				LOGERR ("ST7789 display: no SPI");
				break;
			}

			unsigned long nSPIClock = 1000 * m_pConfig->GetSPIClockKHz();
			unsigned nCPOL = m_pConfig->GetSPICPOL ();
			unsigned nCPHA = m_pConfig->GetSPICPHA ();
			LOGDBG("SPI: CPOL=%u; CPHA=%u; CLK=%lu",nCPOL,nCPHA,nSPIClock);
			// (0: not set; GPIO 0 is the HAT EEPROM's ID_SD, never
			// a display's: was driven as reset and backlight)
			unsigned nReset = m_pConfig->GetST7789Reset ();
			unsigned nBacklight = m_pConfig->GetST7789Backlight ();
			m_pST7789Display = new CST7789Display (m_pSPIMaster,
							m_pConfig->GetST7789Data(),
							nReset != 0 ? nReset : CST7789Display::None,
							nBacklight != 0 ? nBacklight : CST7789Display::None,
							m_pConfig->GetST7789Width(),
							m_pConfig->GetST7789Height(),
							nCPOL, nCPHA, nSPIClock,
							m_pConfig->GetST7789Select());
			if (m_pST7789Display->Initialize())
			{
				m_pST7789Display->SetRotation (m_pConfig->GetST7789Rotation());
				bool bLargeFont = !(m_pConfig->GetST7789SmallFont());
				m_pST7789 = new CST7789Device (m_pSPIMaster, m_pST7789Display, m_pConfig->GetLCDColumns (), m_pConfig->GetLCDRows (), Font8x16, bLargeFont, bLargeFont);
				if (m_pST7789->Initialize())
				{
					LOGDBG ("LCD: ST7789");
					m_pLCD = m_pST7789;
				}
				else
				{
					LOGERR ("ST7789 display: its character device failed");
					delete (m_pST7789);
					delete (m_pST7789Display);
					m_pST7789 = nullptr;
					m_pST7789Display = nullptr;
					break;
				}
			}
			else
			{
				LOGERR ("ST7789 display: not found");
				delete (m_pST7789Display);
				m_pST7789Display = nullptr;
				break;
			}
		}
		else if (i2caddr == 0)
		{
			m_pHD44780 = new CHD44780Device (m_pConfig->GetLCDColumns (), m_pConfig->GetLCDRows (),
							 m_pConfig->GetLCDPinData4 (),
							 m_pConfig->GetLCDPinData5 (),
							 m_pConfig->GetLCDPinData6 (),
							 m_pConfig->GetLCDPinData7 (),
							 m_pConfig->GetLCDPinEnable (),
							 m_pConfig->GetLCDPinRegisterSelect (),
							 m_pConfig->GetLCDPinReadWrite ());
			if (!m_pHD44780->Initialize ())
			{
				LOGERR ("HD44780 display: not found");
				break;
			}
			LOGDBG ("LCD: HD44780");
			m_pLCD = m_pHD44780;
		}
		else
		{
			m_pHD44780 = new CHD44780Device (m_pI2CMaster, i2caddr,
							m_pConfig->GetLCDColumns (), m_pConfig->GetLCDRows ());
			if (!m_pHD44780->Initialize ())
			{
				LOGERR ("HD44780 display (I2C): not found");
				break;
			}
			LOGDBG ("LCD: HD44780 I2C");
			m_pLCD = m_pHD44780;
		}
		assert (m_pLCD);

		m_pLCDBuffered = new CWriteBufferDevice (m_pLCD);
		assert (m_pLCDBuffered);
		LOGDBG ("LCD initialized");
	}
	while (0);
	if (strcmp (pDisplay, "none") != 0 && m_pLCD == 0)
	{
		delete m_pSSD1306;
		delete m_pHD44780;
		m_pSSD1306 = 0;
		m_pHD44780 = 0;
		LOGERR ("display.type %s: going on without a display", pDisplay);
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
