//
// userinterface.h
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
#ifndef _userinterface_h
#define _userinterface_h

#include "luaapi.h"
#include <display/hd44780device.h>
#include <display/ssd1306device.h>
#include <display/st7789device.h>
#include <circle/gpiomanager.h>
#include <circle/writebuffer.h>
#include <circle/i2cmaster.h>
#include <circle/spimaster.h>

// The display; it sets the controls' encoders up (encoder.h: the "ui"
// event device they send their detents to). The controls and the menus
// are Lua's (lua/ui.lua, lua/menu.lua).
class CUserInterface
{
public:
	CUserInterface (CGPIOManager *pGPIOManager, CI2CMaster *pI2CMaster, CSPIMaster *pSPIMaster);
	~CUserInterface (void);

	// The boot screen: Lua opens the display and draws on it
	// (lua/display.lua's boot)
	void Initialize (void);

	void Process (void);

	// md_display_open (luaapi.h): 1, or < 0 and no display is open
	int OpenDisplay (const md_display_spec *pSpec);

	// Writes to the display device, if there is one (traced as "display")
	void LCDWrite (const char *pData, size_t nLength);
	unsigned GetLCDWrites (void) const	{ return m_nLCDWrites; }
	bool HasLCDFailed (void) const		{ return m_pLCD != 0 && m_pLCD->HasFailed (); }
	unsigned GetLCDQueued (void) const	{ return m_nLCDQueued; }	// not sent yet

	// The bytes sent to the display device per main-loop pass: a slow
	// display (HD44780: about 0.3 ms a character on I2C) then holds up the
	// notes for less. 100 until Lua sets it (display.lua's Chunk, by the
	// display's type). Sets it if nBytes > 0 (at most MaxLCDChunk);
	// returns the previous value.
	unsigned SetLCDChunk (unsigned nBytes);
	static const unsigned MaxLCDChunk = 256;

	// The buses, for Lua (md_i2c_*, md_spi_transfer); the SPI one is 0 if
	// the spi settings name none
	CI2CMaster *GetI2CMaster (void) const	{ return m_pI2CMaster; }
	CSPIMaster *GetSPIMaster (void) const	{ return m_pSPIMaster; }

private:
	void CloseDisplay (void);
	int StartST7789 (const md_display_spec &S);
	// The display's device, started by its own type: Circle's
	// CCharDevice::Initialize is not virtual, so that called through m_pLCD
	// left out the display's start sequence
	template <class TDevice> bool StartDevice (TDevice *pDevice)
	{
		m_pLCD = pDevice;
		return pDevice->Initialize ();
	}
	void LCDFlush (unsigned nMaxBytes);

private:
	CI2CMaster *m_pI2CMaster;
	CSPIMaster *m_pSPIMaster;

	CCharDevice *m_pLCD;			// the display open (0: none)
	CST7789Display *m_pST7789Display;	// (under m_pLCD, if it is one)
	CWriteBufferDevice *m_pLCDBuffered;

	unsigned m_nLCDWrites;
	unsigned m_nLCDChunk;
	unsigned m_nLCDQueued;
};

#endif
