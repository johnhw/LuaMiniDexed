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

#include "config.h"
#include <sensor/ky040.h>
#include <display/hd44780device.h>
#include <display/ssd1306device.h>
#include <display/st7789device.h>
#include <circle/gpiomanager.h>
#include <circle/writebuffer.h>
#include <circle/i2cmaster.h>
#include <circle/spimaster.h>

class CMiniDexed;

// The display and the rotary encoder. The menus, the buttons (polled by
// Lua through md_gpio_read) and the MIDI buttons are Lua's (lua/ui.lua,
// lua/menu.lua): the encoder's events and the MIDI button messages go to
// the "ui" event device.
class CUserInterface
{
public:
	CUserInterface (CMiniDexed *pMiniDexed, CGPIOManager *pGPIOManager, CI2CMaster *pI2CMaster, CSPIMaster *pSPIMaster, CConfig *pConfig);
	~CUserInterface (void);

	bool Initialize (void);

	void Process (void);

	// The menus redraw (lua/menu.lua reads these: md_menu_pending)
	void ParameterChanged (void);
	void DisplayChanged (void);
	unsigned GetMenuPending (void);	// MD_MENU_*, cleared

	// Writes to the display device, if there is one (traced as "display")
	void LCDWrite (const char *pData, size_t nLength);

	// A message on a MIDI button channel, from the MIDI handler
	void UIMIDICmdHandler (unsigned nMidiCh, unsigned nMidiType, unsigned nMidiData1, unsigned nMidiData2);

	// An encoder event, as if the encoder had sent it (for tests)
	void InjectEncoderEvent (unsigned nEvent, unsigned nHoldSeconds);

private:
	void LCDWrite (const char *pString);

	void EncoderEventHandler (CKY040::TEvent Event);
	static void EncoderEventStub (CKY040::TEvent Event, void *pParam);

private:
	CGPIOManager *m_pGPIOManager;
	CI2CMaster *m_pI2CMaster;
	CSPIMaster *m_pSPIMaster;
	CConfig *m_pConfig;

	CCharDevice    *m_pLCD;
	CHD44780Device *m_pHD44780;
	CSSD1306Device *m_pSSD1306;
	CST7789Display *m_pST7789Display;
	CST7789Device  *m_pST7789;
	CWriteBufferDevice *m_pLCDBuffered;

	CKY040 *m_pRotaryEncoder;

	unsigned m_nEventDevice;	// "ui"
	unsigned m_nInjectedHoldSeconds;
	volatile unsigned m_nMenuPending;
};

#endif
