//
// pckeyboard.cpp
//
// MiniSynth Pi - A virtual analogue synthesizer for Raspberry Pi
// Copyright (C) 2017-2020  R. Stange <rsta2@o2online.de>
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
#include "pckeyboard.h"
#include <circle/devicenameservice.h>
#include <circle/util.h>
#include <circle/string.h>
#include <assert.h>

// The key reports (modifiers, 6 key codes) go to Lua, which turns them
// into notes (lua/pckeyboard.lua)

CPCKeyboard *CPCKeyboard::s_pThis[MaxKeyboards];

CPCKeyboard::CPCKeyboard (CMiniDexed *pSynthesizer, unsigned nIndex)
:	CMIDIDevice (pSynthesizer),
	m_nIndex (nIndex),
	m_pKeyboard (0)
{
	assert (nIndex < MaxKeyboards);
	s_pThis[nIndex] = this;

	m_Name[0] = '\0';
	CString Name;
	Name.Format ("ukbd%u", nIndex + 1);
	strncpy (m_Name, Name, sizeof m_Name - 1);
	m_Name[sizeof m_Name - 1] = '\0';
	AddDevice (m_Name);
}

CPCKeyboard::~CPCKeyboard (void)
{
	s_pThis[m_nIndex] = 0;
}

void CPCKeyboard::Process (boolean bPlugAndPlayUpdated)
{
	if (!bPlugAndPlayUpdated)
	{
		return;
	}

	if (m_pKeyboard == 0)
	{
		m_pKeyboard =
			(CUSBKeyboardDevice *) CDeviceNameService::Get ()->GetDevice (m_Name, FALSE);
		if (m_pKeyboard != 0)
		{
			static void (*const Handlers[MaxKeyboards]) (unsigned char, const unsigned char *) =
				{ KeyStatusHandlerRaw<0>, KeyStatusHandlerRaw<1>,
				  KeyStatusHandlerRaw<2>, KeyStatusHandlerRaw<3> };
			m_pKeyboard->RegisterKeyStatusHandlerRaw (Handlers[m_nIndex]);

			m_pKeyboard->RegisterRemovedHandler (DeviceRemovedHandler, this);
		}
	}
}

template <unsigned N>
void CPCKeyboard::KeyStatusHandlerRaw (unsigned char ucModifiers, const unsigned char RawKeys[6])
{
	if (s_pThis[N] != 0)
	{
		s_pThis[N]->Report (ucModifiers, RawKeys);
	}
}

void CPCKeyboard::Report (unsigned char ucModifiers, const unsigned char RawKeys[6])
{
	u8 Report[7] = { ucModifiers };
	memcpy (Report + 1, RawKeys, 6);
	HandleRaw (MD_EV_KEYS, Report, sizeof Report);
}

// Unplugged: a report with no key down, so that the keys held then are
// let go (lua/pckeyboard.lua plays their note offs)
void CPCKeyboard::DeviceRemovedHandler (CDevice *pDevice, void *pContext)
{
	CPCKeyboard *pThis = (CPCKeyboard *) pContext;
	assert (pThis != 0);
	pThis->m_pKeyboard = 0;

	u8 Report[7] = { 0 };
	pThis->HandleRaw (MD_EV_KEYS, Report, sizeof Report);
}
