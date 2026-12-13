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
	m_pLCDBuffered (0),
	m_nLCDWrites (0),
	m_nLCDChunk (100),
	m_nLCDQueued (0)
{
	m_nEventDevice = CLuaAPI::RegisterDevice ("ui");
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
	if (strcmp (pDisplay, "none") != 0)
	{
		unsigned i2caddr = m_pConfig->GetLCDI2CAddress ();
		if (strcmp (pDisplay, "ssd1306") == 0) {
			m_pSSD1306 = new CSSD1306Device (m_pConfig->GetSSD1306LCDWidth (), m_pConfig->GetSSD1306LCDHeight (),
											 m_pI2CMaster, m_pConfig->GetSSD1306LCDI2CAddress (),
											 m_pConfig->GetSSD1306LCDRotate (), m_pConfig->GetSSD1306LCDMirror ());
			if (!m_pSSD1306->Initialize ())
			{
				LOGDBG("LCD: SSD1306 initialization failed");
				return false;
			}
			LOGDBG ("LCD: SSD1306");
			m_pLCD = m_pSSD1306;
		}
		else if (strcmp (pDisplay, "st7789") == 0)
		{
			if (m_pSPIMaster == nullptr)
			{
				LOGDBG("LCD: ST7789 Enabled but SPI Initialisation Failed");
				return false;
			}

			unsigned long nSPIClock = 1000 * m_pConfig->GetSPIClockKHz();
			unsigned nSPIMode = m_pConfig->GetSPIMode();
			unsigned nCPHA = (nSPIMode & 1) ? 1 : 0;
			unsigned nCPOL = (nSPIMode & 2) ? 1 : 0;
			LOGDBG("SPI: CPOL=%u; CPHA=%u; CLK=%u",nCPOL,nCPHA,nSPIClock);
			m_pST7789Display = new CST7789Display (m_pSPIMaster,
							m_pConfig->GetST7789Data(),
							m_pConfig->GetST7789Reset(),
							m_pConfig->GetST7789Backlight(),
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
					LOGDBG ("LCD: Failed to initalize ST7789 character device");
					delete (m_pST7789);
					delete (m_pST7789Display);
					m_pST7789 = nullptr;
					m_pST7789Display = nullptr;
					return false;
				}
			}
			else
			{
				LOGDBG ("LCD: Failed to initialize ST7789 display");
				delete (m_pST7789Display);
				m_pST7789Display = nullptr;
				return false;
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
				LOGDBG("LCD: HD44780 initialization failed");
				return false;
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
				LOGDBG("LCD: HD44780 (I2C) initialization failed");
				return false;
			}
			LOGDBG ("LCD: HD44780 I2C");
			m_pLCD = m_pHD44780;
		}
		assert (m_pLCD);

		m_pLCDBuffered = new CWriteBufferDevice (m_pLCD);
		assert (m_pLCDBuffered);
		if (m_pLCD == m_pHD44780)
		{
			m_nLCDChunk = 8;
		}

		LOGDBG ("LCD initialized");
	}

	// The boot screen: lua/display.lua, else the default
	CLuaAPI::SetUserInterface (this);
	if (!CLuaAPI::CallHook ("display", "boot"))
	{
		LCDWrite ("\x1B[H\x1B[J");		// cursor home and clear screen
		LCDWrite ("\x1B[?25l\x1B""d+");	// cursor off, autopage mode
		LCDWrite ("MiniDexed\nLoading...");
	}
	if (m_pLCDBuffered)
	{
		LCDFlush (MaxLCDChunk);			// the boot screen at once
	}

	CControlEncoder::Initialize (m_pGPIOManager, m_nEventDevice);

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
