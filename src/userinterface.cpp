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
#include <circle/logger.h>
#include <circle/string.h>
#include <circle/startup.h>
#include <string.h>
#include <assert.h>

LOGMODULE ("ui");

CUserInterface::CUserInterface (CMiniDexed *pMiniDexed, CGPIOManager *pGPIOManager, CI2CMaster *pI2CMaster, CSPIMaster *pSPIMaster, CConfig *pConfig)
:	m_pMiniDexed (pMiniDexed),
	m_pGPIOManager (pGPIOManager),
	m_pI2CMaster (pI2CMaster),
	m_pSPIMaster (pSPIMaster),
	m_pConfig (pConfig),
	m_pLCD (0),
	m_pLCDBuffered (0),
	m_pUIButtons (0),
	m_pRotaryEncoder (0),
	m_bSwitchPressed (false),
	m_Menu (this, pMiniDexed, pConfig),
	m_nInjectedHoldSeconds (0),
	m_nMenuPending (0)
{
	m_nEventDevice = CLuaAPI::RegisterDevice ("ui");
}

CUserInterface::~CUserInterface (void)
{
	delete m_pRotaryEncoder;
	delete m_pUIButtons;
	delete m_pLCDBuffered;
	delete m_pLCD;
}

bool CUserInterface::Initialize (void)
{
	assert (m_pConfig);

	if (m_pConfig->GetLCDEnabled ())
	{
		unsigned i2caddr = m_pConfig->GetLCDI2CAddress ();
		unsigned ssd1306addr = m_pConfig->GetSSD1306LCDI2CAddress ();
		bool st7789 = m_pConfig->GetST7789Enabled ();
		if (ssd1306addr != 0) {
			m_pSSD1306 = new CSSD1306Device (m_pConfig->GetSSD1306LCDWidth (), m_pConfig->GetSSD1306LCDHeight (),
											 m_pI2CMaster, ssd1306addr,
											 m_pConfig->GetSSD1306LCDRotate (), m_pConfig->GetSSD1306LCDMirror ());
			if (!m_pSSD1306->Initialize ())
			{
				LOGDBG("LCD: SSD1306 initialization failed");
				return false;
			}
			LOGDBG ("LCD: SSD1306");
			m_pLCD = m_pSSD1306;
		}
		else if (st7789)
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
		m_pLCDBuffered->Update ();
	}

	m_pUIButtons = new CUIButtons (	m_pConfig );
	assert (m_pUIButtons);

	if (!m_pUIButtons->Initialize ())
	{
		return false;
	}

	m_pUIButtons->RegisterEventHandler (UIButtonsEventStub, this);
	UISetMIDIButtonChannel (m_pConfig->GetMIDIButtonCh ());

	LOGDBG ("Button User Interface initialized");

	if (m_pConfig->GetEncoderEnabled ())
	{
		m_pRotaryEncoder = new CKY040 (m_pConfig->GetEncoderPinClock (),
					       m_pConfig->GetEncoderPinData (),
					       m_pConfig->GetButtonPinShortcut (),
					       m_pGPIOManager,
					       m_pConfig->GetEncoderDetents ());
		assert (m_pRotaryEncoder);

		if (!m_pRotaryEncoder->Initialize ())
		{
			return false;
		}

		m_pRotaryEncoder->RegisterEventHandler (EncoderEventStub, this);

		LOGDBG ("Rotary encoder initialized");
	}

	m_Menu.EventHandler (CUIMenu::MenuEventUpdate);

	return true;
}

void CUserInterface::Process (void)
{
	if (m_pLCDBuffered)
	{
		m_pLCDBuffered->Update ();
	}
	// Unless Lua polls the buttons (lua/ui.lua)
	if (m_pUIButtons && !CLuaAPI::IsRouted (m_nEventDevice, MD_ROUTE_RAW))
	{
		m_pUIButtons->Update();
	}
}

// When the menus are Lua's, these are noted, and lua/menu.lua redraws when
// it next runs (md_menu_pending)
void CUserInterface::ParameterChanged (void)
{
	if (CLuaAPI::IsRouted (m_nEventDevice, MD_ROUTE_MENU))
	{
		m_nMenuPending |= MD_MENU_UPDATE_PARAMETER;
		return;
	}

	m_Menu.EventHandler (CUIMenu::MenuEventUpdateParameter);
}

void CUserInterface::DisplayChanged (void)
{
	if (CLuaAPI::IsRouted (m_nEventDevice, MD_ROUTE_MENU))
	{
		m_nMenuPending |= MD_MENU_UPDATE;
		return;
	}

	m_Menu.EventHandler (CUIMenu::MenuEventUpdate);
}

unsigned CUserInterface::GetMenuPending (void)
{
	unsigned nPending = m_nMenuPending;
	m_nMenuPending = 0;

	return nPending;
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

void CUserInterface::DisplayWrite (const char *pMenu, const char *pParam, const char *pValue,
				   bool bArrowDown, bool bArrowUp)
{
	assert (pMenu);
	assert (pParam);
	assert (pValue);

	if (g_nTraceMask & TraceLCD)
	{
		CString Line;
		TraceEscape (&Line, pMenu, strlen (pMenu));
		Line.Append ("|");
		TraceEscape (&Line, pParam, strlen (pParam));
		Line.Append ("|");
		TraceEscape (&Line, pValue, strlen (pValue));
		Line.Append (bArrowDown ? "|<" : "| ");
		Line.Append (bArrowUp ? ">" : " ");
		TraceWrite (TraceLCD, "%s", (const char *) Line);
	}

	CString Msg;
	FormatDisplay (&Msg, m_pConfig->GetLCDColumns (), pMenu, pParam, pValue,
		       bArrowDown, bArrowUp);
	LCDWrite (Msg);
}

void CUserInterface::FormatDisplay (CString *pMsg, unsigned nColumns,
				    const char *pMenu, const char *pParam, const char *pValue,
				    bool bArrowDown, bool bArrowUp)
{
	pMsg->Append ("\x1B[H\E[?25l");		// cursor home and off

	// first line
	pMsg->Append (pParam);

	size_t nLen = strlen (pParam) + strlen (pMenu);
	if (nLen < nColumns)
	{
		for (unsigned i = nColumns-nLen; i > 0; i--)
		{
			pMsg->Append (" ");
		}
	}

	pMsg->Append (pMenu);

	// second line
	CString Value (" ");
	if (bArrowDown)
	{
		Value = "<";			// arrow left character
	}

	Value.Append (pValue);

	if (bArrowUp)
	{
		if (Value.GetLength () < nColumns-1)
		{
			for (unsigned i = nColumns-Value.GetLength ()-1; i > 0; i--)
			{
				Value.Append (" ");
			}
		}

		Value.Append (">");		// arrow right character
	}

	pMsg->Append (Value);

	if (Value.GetLength () < nColumns)
	{
		pMsg->Append ("\x1B[K");		// clear end of line
	}
}

void CUserInterface::LCDWrite (const char *pString)
{
	LCDWrite (pString, strlen (pString));
}

void CUserInterface::LCDWrite (const char *pData, size_t nLength)
{
	if (g_nTraceMask & TraceDisplay)
	{
		CString Line;
		TraceEscape (&Line, pData, nLength);
		TraceWrite (TraceDisplay, "%s", (const char *) Line);
	}

	if (m_pLCDBuffered)
	{
		m_pLCDBuffered->Write (pData, nLength);
	}
}

void CUserInterface::EncoderEventHandler (CKY040::TEvent Event)
{
	unsigned nHold = m_nInjectedHoldSeconds;
	if (Event == CKY040::EventSwitchHold && m_pRotaryEncoder)
	{
		nHold = m_pRotaryEncoder->GetHoldSeconds ();
	}

	// To Lua, if it handles the UI
	u8 Data[] = { MD_UI_ENCODER, (u8) Event, (u8) (nHold > 255 ? 255 : nHold) };
	if (CLuaAPI::PushRaw (m_nEventDevice, MD_EV_UI, Data, sizeof Data))
	{
		return;
	}

	switch (Event)
	{
	case CKY040::EventSwitchDown:
		m_bSwitchPressed = true;
		break;

	case CKY040::EventSwitchUp:
		m_bSwitchPressed = false;
		break;

	case CKY040::EventClockwise:
		if (m_bSwitchPressed) {
			// We must reset the encoder switch button to prevent events from being
			// triggered after the encoder is rotated
			m_pUIButtons->ResetButton(m_pConfig->GetButtonPinShortcut());
			m_Menu.EventHandler(CUIMenu::MenuEventPressAndStepUp);

		}
		else {
			m_Menu.EventHandler(CUIMenu::MenuEventStepUp);
		}
		break;

	case CKY040::EventCounterclockwise:
		if (m_bSwitchPressed) {
			m_pUIButtons->ResetButton(m_pConfig->GetButtonPinShortcut());
			m_Menu.EventHandler(CUIMenu::MenuEventPressAndStepDown);
		}
		else {
			m_Menu.EventHandler(CUIMenu::MenuEventStepDown);
		}
		break;

	case CKY040::EventSwitchHold:
		if (nHold >= 120)
		{
			delete m_pLCD;		// reset LCD

			reboot ();
		}
		break;

	default:
		break;
	}
}

void CUserInterface::EncoderEventStub (CKY040::TEvent Event, void *pParam)
{
	CUserInterface *pThis = static_cast<CUserInterface *> (pParam);
	assert (pThis != 0);

	pThis->EncoderEventHandler (Event);
}

void CUserInterface::UIButtonsEventHandler (CUIButton::BtnEvent Event)
{
	switch (Event)
	{
	case CUIButton::BtnEventPrev:
		m_Menu.EventHandler (CUIMenu::MenuEventStepDown);
		break;

	case CUIButton::BtnEventNext:
		m_Menu.EventHandler (CUIMenu::MenuEventStepUp);
		break;

	case CUIButton::BtnEventBack:
		m_Menu.EventHandler (CUIMenu::MenuEventBack);
		break;

	case CUIButton::BtnEventSelect:
		m_Menu.EventHandler (CUIMenu::MenuEventSelect);
		break;

	case CUIButton::BtnEventHome:
		m_Menu.EventHandler (CUIMenu::MenuEventHome);
		break;

	case CUIButton::BtnEventPgmUp:
		m_Menu.EventHandler (CUIMenu::MenuEventPgmUp);
		break;

	case CUIButton::BtnEventPgmDown:
		m_Menu.EventHandler (CUIMenu::MenuEventPgmDown);
		break;

	case CUIButton::BtnEventBankUp:
		m_Menu.EventHandler (CUIMenu::MenuEventBankUp);
		break;

	case CUIButton::BtnEventBankDown:
		m_Menu.EventHandler (CUIMenu::MenuEventBankDown);
		break;

	case CUIButton::BtnEventTGUp:
		m_Menu.EventHandler (CUIMenu::MenuEventTGUp);
		break;

	case CUIButton::BtnEventTGDown:
		m_Menu.EventHandler (CUIMenu::MenuEventTGDown);
		break;

	default:
		break;
	}
}

void CUserInterface::UIButtonsEventStub (CUIButton::BtnEvent Event, void *pParam)
{
	CUserInterface *pThis = static_cast<CUserInterface *> (pParam);
	assert (pThis != 0);

	pThis->UIButtonsEventHandler (Event);
}

void CUserInterface::UIMIDICmdHandler (unsigned nMidiCh, unsigned nMidiType, unsigned nMidiData1, unsigned nMidiData2)
{
	// To Lua, if it handles the UI (it checks the channel itself)
	u8 Data[] = { MD_UI_MIDI, (u8) nMidiCh, (u8) nMidiType, (u8) nMidiData1, (u8) nMidiData2 };
	if (CLuaAPI::PushRaw (m_nEventDevice, MD_EV_UI, Data, sizeof Data))
	{
		return;
	}

	if (m_nMIDIButtonCh == CMIDIDevice::Disabled)
	{
		// MIDI buttons are not enabled
		return;
	}
	if ((m_nMIDIButtonCh != nMidiCh) && (m_nMIDIButtonCh != CMIDIDevice::OmniMode))
	{
		// Message not on the MIDI Button channel and MIDI buttons not in OMNI mode
		return;
	}

	TRACE (TraceMenu, "midi_button type=%u data=%u,%u", nMidiType, nMidiData1, nMidiData2);
	
	if (m_pUIButtons)
	{
		m_pUIButtons->BtnMIDICmdHandler (nMidiType, nMidiData1, nMidiData2);
	}
}

void CUserInterface::MenuEvent (unsigned nEvent)
{
	if (nEvent < CUIMenu::MenuEventUnknown)
	{
		m_Menu.EventHandler ((CUIMenu::TMenuEvent) nEvent);
	}
}

void CUserInterface::InjectEncoderEvent (unsigned nEvent, unsigned nHoldSeconds)
{
	m_nInjectedHoldSeconds = nHoldSeconds;
	EncoderEventHandler ((CKY040::TEvent) nEvent);
	m_nInjectedHoldSeconds = 0;
}

void CUserInterface::UISetMIDIButtonChannel (unsigned uCh)
{
	// Mirrors the logic in Performance Config for handling MIDI channel configuration
	if (uCh == 0)
	{
		m_nMIDIButtonCh = CMIDIDevice::Disabled;
		LOGNOTE("MIDI Button channel not set");
	}
	else if (uCh <= CMIDIDevice::Channels)
	{
		m_nMIDIButtonCh = uCh - 1;
		LOGNOTE("MIDI Button channel set to: %d", m_nMIDIButtonCh+1);
	}
	else
	{
		m_nMIDIButtonCh = CMIDIDevice::OmniMode;
		LOGNOTE("MIDI Button channel set to: OMNI");
	}
}
