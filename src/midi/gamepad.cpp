//
// gamepad.cpp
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
#include "gamepad.h"
#include <circle/devicenameservice.h>
#include <circle/usb/usbdevice.h>
#include <circle/synchronize.h>
#include <circle/string.h>
#include <circle/logger.h>
#include <circle/util.h>
#include <assert.h>

LOGMODULE ("gamepad");

CGamePad *CGamePad::s_pThis[MaxPads];

CGamePad::CGamePad (CMiniDexed *pSynthesizer, unsigned nIndex)
:	CMIDIDevice (pSynthesizer),
	m_nIndex (nIndex),
	m_pDevice (0),
	m_bPresent (FALSE)
{
	assert (nIndex < MaxPads);
	memset (&m_State, 0, sizeof m_State);
	s_pThis[nIndex] = this;

	CString Name;
	Name.Format ("upad%u", nIndex + 1);
	strncpy (m_Name, Name, sizeof m_Name - 1);
	m_Name[sizeof m_Name - 1] = '\0';
	AddDevice (m_Name);
}

CGamePad::~CGamePad (void)
{
	s_pThis[m_nIndex] = 0;
}

void CGamePad::Process (boolean bPlugAndPlayUpdated)
{
	if (!bPlugAndPlayUpdated || m_pDevice != 0)
	{
		return;
	}

	// (Circle numbers the pads from 1, the lowest free: upadN is the
	// status handler's index N-1)
	CUSBGamePadDevice *pDevice =
		(CUSBGamePadDevice *) CDeviceNameService::Get ()->GetDevice (m_Name, FALSE);
	if (pDevice == 0)
	{
		return;
	}

	const TUSBDeviceDescriptor *pDesc = pDevice->GetDevice ()->GetDeviceDescriptor ();
	EnterCritical ();
	memset (&m_State, 0, sizeof m_State);
	m_State.properties = pDevice->GetProperties ();
	m_State.vendor = pDesc != 0 ? pDesc->idVendor : 0;
	m_State.product = pDesc != 0 ? pDesc->idProduct : 0;
	m_bPresent = TRUE;
	m_pDevice = pDevice;
	LeaveCritical ();

	// The controls' numbers and ranges as plugged in, until a report
	// comes (no button held)
	const TGamePadState *pInitial = pDevice->GetInitialState ();
	if (pInitial != 0)
	{
		TGamePadState Initial = *pInitial;
		Initial.buttons = 0;
		// (at rest until a report comes, not at the drivers' 0: a stick
		// in the middle, a known pad's triggers (analog buttons) let go;
		// a generic pad's axes in the middle)
		boolean bKnown = !!(m_State.properties & GamePadPropertyIsKnown);
		for (int i = 0; i < Initial.naxes && i < MAX_AXIS; i++)
		{
			int nMin = Initial.axes[i].minimum, nMax = Initial.axes[i].maximum;
			Initial.axes[i].value = bKnown && i >= GamePadAxisButtonLT
						? nMin : nMin + (nMax - nMin + 1) / 2;
		}
		StatusHandler (m_nIndex, &Initial);
	}

	LOGNOTE ("%s: %04x:%04x, properties %x", m_Name, (unsigned) m_State.vendor,
		 (unsigned) m_State.product, m_State.properties);

	pDevice->RegisterRemovedHandler (RemovedHandler, this);
	pDevice->RegisterStatusHandler (StatusHandler);
}

// USB interrupt context (and Process, Inject)
void CGamePad::StatusHandler (unsigned nDeviceIndex, const TGamePadState *pState)
{
	CGamePad *pThis = Get (nDeviceIndex);
	if (pThis == 0 || pState == 0)
	{
		return;
	}

	md_pad_state State;
	memset (&State, 0, sizeof State);
	State.buttons = pState->buttons;
	State.nbuttons = pState->nbuttons;
	State.naxes = pState->naxes;
	if (State.naxes < 0) State.naxes = 0;
	if (State.naxes > MD_PAD_AXES) State.naxes = MD_PAD_AXES;
	for (int i = 0; i < State.naxes; i++)
	{
		State.axis[i] = pState->axes[i].value;
		State.axis_min[i] = pState->axes[i].minimum;
		State.axis_max[i] = pState->axes[i].maximum;
	}
	State.nhats = pState->nhats;
	if (State.nhats < 0) State.nhats = 0;
	if (State.nhats > MD_PAD_HATS) State.nhats = MD_PAD_HATS;
	for (int i = 0; i < State.nhats; i++)
	{
		State.hats[i] = pState->hats[i];
	}

	pThis->Update (State);
}

// The new state of pad nPad; the presses and releases since the last read
// are kept (a button pressed and let go between two reads is seen)
void CGamePad::Update (const md_pad_state &State)
{
	EnterCritical ();
	if (m_bPresent)
	{
		md_pad_state &Now = m_State;
		u32 nPressed = Now.pressed | (State.buttons & ~Now.buttons);
		u32 nReleased = Now.released | (Now.buttons & ~State.buttons);
		boolean bChanged = State.buttons != Now.buttons
				|| memcmp (State.axis, Now.axis, sizeof State.axis) != 0
				|| memcmp (State.hats, Now.hats, sizeof State.hats) != 0;

		Now.buttons = State.buttons;
		Now.nbuttons = State.nbuttons;
		Now.naxes = State.naxes;
		Now.nhats = State.nhats;
		memcpy (Now.axis, State.axis, sizeof Now.axis);
		memcpy (Now.axis_min, State.axis_min, sizeof Now.axis_min);
		memcpy (Now.axis_max, State.axis_max, sizeof Now.axis_max);
		memcpy (Now.hats, State.hats, sizeof Now.hats);
		Now.pressed = nPressed;
		Now.released = nReleased;
		if (bChanged) Now.changes++;
	}
	LeaveCritical ();
}

boolean CGamePad::Read (md_pad_state *pState)
{
	if (pState == 0)
	{
		return FALSE;
	}

	EnterCritical ();
	boolean bPresent = m_bPresent;
	if (bPresent)
	{
		*pState = m_State;
		m_State.pressed = 0;
		m_State.released = 0;
	}
	LeaveCritical ();

	return bPresent;
}

boolean CGamePad::SetRumble (unsigned nMode)
{
	CUSBGamePadDevice *pDevice = m_pDevice;
	if (   pDevice == 0
	    || nMode >= GamePadRumbleModeUnknown	// (a driver asserts on another)
	    || !(pDevice->GetProperties () & GamePadPropertyHasRumble))
	{
		return FALSE;
	}

	return pDevice->SetRumbleMode ((TGamePadRumbleMode) nMode);
}

boolean CGamePad::SetLED (unsigned nMode)
{
	CUSBGamePadDevice *pDevice = m_pDevice;
	if (   pDevice == 0
	    || nMode >= GamePadLEDModeUnknown
	    || !(pDevice->GetProperties () & GamePadPropertyHasLED))
	{
		return FALSE;
	}

	return pDevice->SetLEDMode ((TGamePadLEDMode) nMode);
}

void CGamePad::Inject (const md_pad_state *pState)
{
	if (m_pDevice != 0)
	{
		return;			// (not over a real pad)
	}

	if (pState == 0)
	{
		EnterCritical ();
		memset (&m_State, 0, sizeof m_State);
		m_bPresent = FALSE;
		LeaveCritical ();
		return;
	}

	md_pad_state State = *pState;
	if (State.naxes < 0 || State.naxes > MD_PAD_AXES) State.naxes = MD_PAD_AXES;
	if (State.nhats < 0 || State.nhats > MD_PAD_HATS) State.nhats = MD_PAD_HATS;

	EnterCritical ();
	if (!m_bPresent)
	{
		memset (&m_State, 0, sizeof m_State);
		m_bPresent = TRUE;
	}
	m_State.properties = State.properties;
	m_State.vendor = State.vendor;
	m_State.product = State.product;
	LeaveCritical ();

	Update (State);
}

// Unplugged (USB's context): gone (gamepad.lua lets go of what it held)
void CGamePad::RemovedHandler (CDevice *pDevice, void *pContext)
{
	CGamePad *pThis = (CGamePad *) pContext;
	assert (pThis != 0);

	EnterCritical ();
	pThis->m_pDevice = 0;
	pThis->m_bPresent = FALSE;
	LeaveCritical ();
}
