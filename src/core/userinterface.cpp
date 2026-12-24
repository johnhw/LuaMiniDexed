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
#include <circle/string.h>
#include <string.h>
#include <assert.h>

CUserInterface::CUserInterface (CGPIOManager *pGPIOManager, CI2CMaster *pI2CMaster, CSPIMaster *pSPIMaster)
:	m_pI2CMaster (pI2CMaster),
	m_pSPIMaster (pSPIMaster),
	m_pLCD (0),
	m_pST7789Display (0),
	m_pLCDBuffered (0),
	m_nLCDWrites (0),
	m_nLCDChunk (100),
	m_nLCDQueued (0)
{
	memset (&m_Spec, 0, sizeof m_Spec);
	CControlEncoder::Initialize (pGPIOManager);
}

CUserInterface::~CUserInterface (void)
{
	CloseDisplay ();
}

void CUserInterface::Initialize (void)
{
	CLuaAPI::SetUserInterface (this);
	CLuaAPI::CallHook ("display", "boot");
	LCDFlush (MaxLCDChunk);			// the boot screen at once
}

void CUserInterface::CloseDisplay (void)
{
	delete m_pLCDBuffered;			// (what it still held is not sent)
	m_pLCDBuffered = 0;
	m_nLCDQueued = 0;
	delete m_pLCD;
	m_pLCD = 0;
	delete m_pST7789Display;
	m_pST7789Display = 0;
	memset (&m_Spec, 0, sizeof m_Spec);
}

static const int DisplayNotFound = -1, DisplayNoSPI = -2, DisplayWrong = -3;

static bool IsPin (unsigned nPin)	{ return nPin < GPIO_PINS; }	// (Circle asserts)

// (Circle's character devices assert a size over these)
static bool IsSize (const md_display_spec &S)
{
	return    1 <= S.columns && S.columns <= CHAR_MAX_COLUMNS
	       && 1 <= S.rows && S.rows <= CHAR_MAX_ROWS;
}

int CUserInterface::OpenDisplay (const md_display_spec *pSpec)
{
	if (pSpec != 0 && m_pLCD != 0 && memcmp (pSpec, &m_Spec, sizeof m_Spec) == 0)
	{
		return 1;
	}
	CloseDisplay ();
	if (pSpec == 0)
	{
		return 1;
	}

	const md_display_spec &S = *pSpec;
	switch (S.kind)
	{
	case MD_DISPLAY_HD44780:
		// (over 4 rows its driver halts)
		if (!IsSize (S) || S.rows > 4 || S.i2c_address > 0x7F)
		{
			return DisplayWrong;
		}
		if (S.i2c_address != 0)
		{
			m_pLCD = new CHD44780Device (m_pI2CMaster, S.i2c_address, S.columns, S.rows);
			break;
		}
		if (   !IsPin (S.data[0]) || !IsPin (S.data[1]) || !IsPin (S.data[2]) || !IsPin (S.data[3])
		    || !IsPin (S.enable) || !IsPin (S.register_select) || !IsPin (S.read_write))
		{
			return DisplayWrong;
		}
		m_pLCD = new CHD44780Device (S.columns, S.rows, S.data[0], S.data[1], S.data[2], S.data[3],
					     S.enable, S.register_select, S.read_write);
		break;

	case MD_DISPLAY_SSD1306:
		if ((S.width != 128 && S.width != 132) || (S.height != 32 && S.height != 64)
		    || S.i2c_address == 0 || S.i2c_address > 0x7F)
		{
			return DisplayWrong;
		}
		m_pLCD = new CSSD1306Device (S.width, S.height, m_pI2CMaster, S.i2c_address,
					     S.rotate != 0, S.mirror != 0);
		break;

	case MD_DISPLAY_ST7789: {
		int nResult = StartST7789 (S);
		if (nResult < 0)
		{
			CloseDisplay ();
			return nResult;
		}
		} break;

	default:
		return DisplayWrong;
	}

	if (!m_pLCD->Initialize ())
	{
		CloseDisplay ();
		return DisplayNotFound;
	}
	m_pLCDBuffered = new CWriteBufferDevice (m_pLCD);
	memcpy (&m_Spec, &S, sizeof m_Spec);	// (its padding too: compared whole)

	return 1;
}

// The SPI display, and the character device on it (OpenDisplay starts that)
int CUserInterface::StartST7789 (const md_display_spec &S)
{
	static const unsigned MaxPixels = 480;		// (a side; the driver takes w x h x 2 bytes)
	static const unsigned MinSPIkHz = 1000;		// (a clear is one call: at 100 kHz over 9 s, the hardware
							// watchdog's 15 before the display is up)
	if (   !IsSize (S) || S.dc == 0 || !IsPin (S.dc) || !IsPin (S.reset) || !IsPin (S.backlight)
	    || S.select > 1 || S.spi_mode > 3 || S.spi_khz < MinSPIkHz || S.spi_khz > 125000
	    || S.width == 0 || S.width > MaxPixels || S.height == 0 || S.height > MaxPixels)
	{
		return DisplayWrong;
	}
	if (m_pSPIMaster == 0)
	{
		return DisplayNoSPI;
	}
	m_pST7789Display = new CST7789Display (m_pSPIMaster, S.dc,
					       S.reset != 0 ? S.reset : CST7789Display::None,
					       S.backlight != 0 ? S.backlight : CST7789Display::None,
					       S.width, S.height, S.spi_mode >> 1, S.spi_mode & 1,
					       1000 * S.spi_khz, S.select);
	if (!m_pST7789Display->Initialize ())
	{
		return DisplayNotFound;
	}
	m_pST7789Display->SetRotation (S.rotation);
	bool bLargeFont = S.small_font == 0;
	m_pLCD = new CST7789Device (m_pSPIMaster, m_pST7789Display, S.columns, S.rows, Font8x16,
				    bLargeFont, bLargeFont);

	return 1;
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
