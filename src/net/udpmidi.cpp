//
// udpmidi.cpp
//
// mt32-pi - A baremetal MIDI synthesizer for Raspberry Pi
// Copyright (C) 2020-2023 Dale Whinham <daleyo@gmail.com>
//
// This file is part of mt32-pi.
//
// mt32-pi is free software: you can redistribute it and/or modify it under the
// terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version.
//
// mt32-pi is distributed in the hope that it will be useful, but WITHOUT ANY
// WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
// FOR A PARTICULAR PURPOSE. See the GNU General Public License for more
// details.
//
// You should have received a copy of the GNU General Public License along with
// mt32-pi. If not, see <http://www.gnu.org/licenses/>.
//

#include <circle/logger.h>
#include <circle/net/in.h>
#include <circle/sched/scheduler.h>

#include "udpmidi.h"

LOGMODULE("udpmidi");

CUDPMIDIReceiver::CUDPMIDIReceiver(CSocket* pSocket, CNetMIDIHandler* pHandler)
	: m_pMIDISocket(pSocket),
	  m_MIDIBuffer{0},
	  m_pHandler(pHandler)
{
}

CUDPMIDIReceiver::~CUDPMIDIReceiver()
{
	delete m_pMIDISocket;
}

void CUDPMIDIReceiver::Run()
{
	CScheduler* const pScheduler = CScheduler::Get();

	while (true)
	{
		// (not waiting: the handler sends between datagrams.) An error
		// is an ICMP answer to a datagram of ours: the peer's. Every
		// datagram waiting is read, up to MaxDatagramsPerRound: one a
		// round let a dense stream back up, late by the queue's length.
		for (unsigned i = 0; i < MaxDatagramsPerRound; i++)
		{
			const int nMIDIResult = m_pMIDISocket->Receive(m_MIDIBuffer, sizeof(m_MIDIBuffer), MSG_DONTWAIT);

			if (nMIDIResult < 0)
				LOGDBG("MIDI socket receive error: %d", nMIDIResult);
			if (nMIDIResult <= 0)
				break;
			m_pHandler->OnMIDIData(m_MIDIBuffer, nMIDIResult);
		}

		m_pHandler->OnMIDIPoll();

		// Allow other tasks to run
		pScheduler->Yield();
	}
}