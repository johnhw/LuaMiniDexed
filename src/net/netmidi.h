//
// netmidi.h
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

#ifndef _netmidi_h
#define _netmidi_h

#include <circle/types.h>

// Who takes what a MIDI service on the network receives (CAppleMIDIParticipant,
// CUDPMIDIReceiver): called in the service's task
class CNetMIDIHandler
{
public:
	virtual void OnMIDIData(const u8* pData, size_t nSize) = 0;
	// Each turn of the task: the time to send
	virtual void OnMIDIPoll() = 0;
	// The session has ended (RTP-MIDI: BY, a time-out, or the initiator
	// starting a new one): what it held down must be let go
	virtual void OnMIDISessionEnd() = 0;

protected:
	~CNetMIDIHandler() = default;		// (nobody deletes one as such)
};

#endif
