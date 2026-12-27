//
// ftpdaemon.cpp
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
#include <circle/net/ipaddress.h>
#include <circle/net/netsubsystem.h>
#include <circle/string.h>

#include "ftpdaemon.h"
#include "ftpworker.h"

LOGMODULE("ftpd");

constexpr u8 MaxConnections = 1;

CFTPDaemon::CFTPDaemon(CSocket* pListen, const char* pUser, const char* pPassword, const char* pProtected,
		       u16 nPassiveFirst, u16 nPassiveLast)
	: m_pListenSocket(pListen),
	  m_pUser(pUser),
	  m_pPassword(pPassword),
	  m_pProtected(pProtected),
	  m_nPassiveFirst(nPassiveFirst),
	  m_nPassiveLast(nPassiveLast)
{
}

CFTPDaemon::~CFTPDaemon()
{
	delete m_pListenSocket;
}

void CFTPDaemon::Run()
{
	LOGNOTE("Listener task spawned");

	while (true)
	{
		CIPAddress ClientIPAddress;
		u16 nClientPort;

		LOGDBG("Listener: waiting for connection");
		CSocket* pConnection = m_pListenSocket->Accept(&ClientIPAddress, &nClientPort);

		if (pConnection == nullptr)
		{
			LOGERR("Unable to accept connection");
			continue;
		}

		CString IPAddressString;
		ClientIPAddress.Format(&IPAddressString);
		LOGNOTE("Incoming connection from %s:%d", static_cast<const char*>(IPAddressString), nClientPort);

		if (CFTPWorker::GetInstanceCount() >= MaxConnections)
		{
			static const char Busy[] = "421 Maximum number of connections reached.\r\n";
			pConnection->Send(Busy, sizeof Busy - 1, 0);
			delete pConnection;
			LOGWARN("Maximum number of connections reached");
			continue;
		}

		// Spawn new worker
		new CFTPWorker(pConnection, m_pUser, m_pPassword, m_pProtected, m_nPassiveFirst, m_nPassiveLast);
	}
}