//
// openport.h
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

#ifndef _openport_h
#define _openport_h

#include <circle/logger.h>
#include <circle/net/in.h>
#include <circle/net/netsubsystem.h>
#include <circle/net/socket.h>

// A socket on a port of ours (IPPROTO_TCP: listening), or nullptr and a line in the log: the
// port is taken. A service's task is made with its socket in hand, as a
// task that never started cannot be deleted (Circle asserts). The network must be there
inline CSocket* OpenPort(int nProtocol, u16 nPort)
{
	CSocket* pSocket = new CSocket(CNetSubSystem::Get(), nProtocol);
	if (pSocket->Bind(nPort) == 0 && (nProtocol != IPPROTO_TCP || pSocket->Listen() == 0))
		return pSocket;

	CLogger::Get()->Write("network", LogError, "Cannot open port %u", nPort);
	delete pSocket;
	return nullptr;
}

#endif
