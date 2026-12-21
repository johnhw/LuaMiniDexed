//
// midiparser.cpp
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
#include "midiparser.h"
#include <assert.h>

// Data bytes of channel messages, by status >> 4 (8..E)
static const u8 ChannelLength[8] = { 2, 2, 2, 2, 1, 1, 2, 0 };

static bool IsRealTime (u8 uchByte)
{
	return uchByte != 0xF9 && uchByte != 0xFD;	// F8..FF, defined ones
}

int CMIDIParser::DataBytes (u8 uchStatus)
{
	if (uchStatus >= 0x80 && uchStatus < 0xF0)
	{
		return ChannelLength[(uchStatus >> 4) - 8];
	}

	switch (uchStatus)
	{
	case 0xF1:	return 1;
	case 0xF2:	return 2;
	case 0xF3:	return 1;
	case 0xF6:	return 0;
	default:	return -1;
	}
}

CMIDIParser::CMIDIParser (TMessageHandler *pHandler, void *pParam, bool bRunningStatus)
:	m_pHandler (pHandler),
	m_pParam (pParam),
	m_bRunningStatus (bRunningStatus),
	m_uchRunning (0),
	m_nNeed (0),
	m_nHave (0),
	m_nSysEx (0),
	m_bOverflow (false)
{
	assert (m_pHandler != 0);
}

void CMIDIParser::Reset (void)
{
	m_uchRunning = 0;
	m_nNeed = 0;
	m_nHave = 0;
	m_nSysEx = 0;
	m_bOverflow = false;
}

// A status byte (not real-time, not F7 ending a SysEx)
void CMIDIParser::Status (u8 uchByte)
{
	m_nSysEx = 0;

	if (uchByte == 0xF0)
	{
		m_SysEx[0] = uchByte;
		m_nSysEx = 1;
		m_bOverflow = false;
		m_uchRunning = 0;
		m_nNeed = 0;
	}
	else if (uchByte < 0xF0)
	{
		m_Message[0] = uchByte;
		m_uchRunning = m_bRunningStatus ? uchByte : 0;
		m_nNeed = DataBytes (uchByte);
		m_nHave = 0;
	}
	else
	{
		m_uchRunning = 0;
		m_nNeed = 0;

		int nLength = DataBytes (uchByte);
		if (nLength == 0)
		{
			(*m_pHandler) (&uchByte, 1, m_pParam);
		}
		else if (nLength > 0)
		{
			m_Message[0] = uchByte;
			m_nNeed = nLength;
			m_nHave = 0;
		}
	}
}

void CMIDIParser::Parse (const u8 *pData, size_t nLength)
{
	for (size_t i = 0; i < nLength; i++)
	{
		u8 uchByte = pData[i];

		if (uchByte >= 0xF8)
		{
			if (IsRealTime (uchByte))
			{
				(*m_pHandler) (&uchByte, 1, m_pParam);
			}
		}
		else if (m_nSysEx > 0)
		{
			if (uchByte < 0x80)
			{
				if (m_nSysEx < MaxSysEx - 1)
				{
					m_SysEx[m_nSysEx++] = uchByte;
				}
				else
				{
					m_bOverflow = true;
				}
			}
			else if (uchByte == 0xF7)
			{
				size_t nSysEx = m_nSysEx;
				m_nSysEx = 0;	// before the call: the handler may parse

				if (!m_bOverflow)
				{
					m_SysEx[nSysEx] = uchByte;
					(*m_pHandler) (m_SysEx, nSysEx + 1, m_pParam);
				}
			}
			else
			{
				Status (uchByte);	// ends the SysEx unsent
			}
		}
		else if (uchByte >= 0x80)
		{
			if (uchByte != 0xF7)
			{
				Status (uchByte);
			}
			else
			{
				// An F7 with no SysEx to end is a system common
				// message all the same: it cancels running status
				// (else the data bytes after it would play as notes)
				m_uchRunning = 0;
				m_nNeed = 0;
			}
		}
		else if (m_nNeed > 0)
		{
			m_Message[++m_nHave] = uchByte;
			if (m_nHave == m_nNeed)
			{
				unsigned nMessage = m_nNeed + 1;
				m_nHave = 0;
				// running status: the next data byte starts the same
				// message again
				if (m_uchRunning == 0)
				{
					m_nNeed = 0;
				}

				(*m_pHandler) (m_Message, nMessage, m_pParam);
			}
		}
	}
}
