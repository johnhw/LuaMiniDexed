//
// netapi.cpp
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
// The network's part of the Lua API (see luaapi.h): the steps of its start,
// for lua/net.lua, and UDP. Only multi-core builds have the network.
//
#include "luaapi.h"
#include "minidexed.h"
#include <string.h>

#ifdef ARM_ALLOW_MULTI_CORE

#include <circle/net/ipaddress.h>
#include "net/openport.h"

static CMiniDexed *Synth (void)	{ return CLuaAPI::GetSynthesizer (); }

int md_net_start (const char *pType, const char *pHostname, uint32_t nIP, uint32_t nMask,
		  uint32_t nGateway, uint32_t nDNS, int bLocalOnly, const char *pFirmwarePath,
		  const char *pWPAConfig)
{
	if (pType == 0 || pHostname == 0 || pFirmwarePath == 0 || pWPAConfig == 0) return 0;
	return Synth () != 0 && Synth ()->GetNetwork ()->Start (pType, pHostname, nIP, nMask, nGateway, nDNS,
						    bLocalOnly != 0, pFirmwarePath, pWPAConfig) ? 1 : 0;
}

int md_net_reachable (uint32_t nIP)
{
	return Synth () != 0 && Synth ()->GetNetwork ()->Reachable (nIP) ? 1 : 0;
}

int md_net_running (void)
{
	return Synth () != 0 && Synth ()->GetNetwork ()->Running () ? 1 : 0;
}

unsigned md_net_state (void)
{
	return Synth () != 0 ? Synth ()->GetNetwork ()->State () : 0;
}

uint32_t md_net_ip (void)
{
	return Synth () != 0 ? Synth ()->GetNetwork ()->IPAddress () : 0;
}

int md_net_ssid (char *pBuffer, unsigned nSize)
{
	return Synth () != 0 && pBuffer != 0 && nSize > 0
	       ? Synth ()->GetNetwork ()->SSID (pBuffer, nSize) : -1;
}

int md_net_info (md_net_status *pInfo)
{
	return Synth () != 0 && pInfo != 0 && Synth ()->GetNetwork ()->Info (pInfo) ? 1 : 0;
}

int md_net_heard (unsigned nIndex, md_wifi_network *pNetwork)
{
	return Synth () != 0 && pNetwork != 0 && Synth ()->GetNetwork ()->Heard (nIndex, pNetwork) ? 1 : 0;
}

int md_net_rtpmidi (const char *pName, unsigned nPort)
{
	if (pName == 0 || nPort == 0 || nPort > 65534) return 0;	// (and nPort + 1)
	return Synth () != 0 && Synth ()->GetNetwork ()->StartRTPMIDI (pName, nPort) ? 1 : 0;
}

int md_net_udpmidi (unsigned nPort, uint32_t nSendIP)
{
	if (nPort == 0 || nPort > 65535) return 0;
	return Synth () != 0 && Synth ()->GetNetwork ()->StartUDPMIDI (nPort, nSendIP) ? 1 : 0;
}

int md_net_ftp (const char *pUser, const char *pPassword, unsigned nPort,
		unsigned nPassiveFirst, unsigned nPassiveLast)
{
	if (pUser == 0 || pPassword == 0 || nPort == 0 || nPort > 65535) return 0;
	if (nPassiveFirst == 0 || nPassiveLast < nPassiveFirst || nPassiveLast > 65535) return 0;
	return Synth () != 0 && Synth ()->GetNetwork ()->StartFTP (pUser, pPassword, nPort,
								  nPassiveFirst, nPassiveLast) ? 1 : 0;
}

void md_net_syslog (uint32_t nServer, unsigned nPort)
{
	if (Synth () != 0) Synth ()->GetNetwork ()->StartSyslog (nServer, nPort);
}

int md_net_telnet (unsigned nPort)
{
	if (nPort == 0 || nPort > 65535) return 0;
	return Synth () != 0 && Synth ()->GetNetwork ()->StartTelnet (nPort) ? 1 : 0;
}

unsigned md_net_clients (unsigned nService)
{
	return Synth () != 0 ? Synth ()->GetNetwork ()->Clients (nService) : 0;
}

void md_net_ready (int bInit, int bReady)
{
	if (Synth () != 0) Synth ()->GetNetwork ()->SetReady (bInit != 0, bReady != 0);
}

void md_test_net_link (int nState)
{
	if (Synth () != 0) Synth ()->GetNetwork ()->TestLink (nState);
}

// UDP for Lua: a few sockets, each bound to a port. ReceiveFrom and SendTo
// with MSG_DONTWAIT neither wait nor yield, so the main loop calls them.
static const unsigned UDPSockets = 6;		// (OSC's, mDNS's, and scripts')
static struct { CSocket *pSocket; unsigned nPort; uint32_t nGroup; } s_UDP[UDPSockets];

static CSocket *UDPSocket (int nHandle)
{
	return nHandle >= 0 && nHandle < (int) UDPSockets ? s_UDP[nHandle].pSocket : 0;
}

int md_udp_open (unsigned nPort)
{
	// (before the network is started, Circle's Get asserts)
	if (!(md_net_state () & 1) || nPort == 0 || nPort > 65535)
	{
		return -1;
	}
	int nFree = -1;
	for (unsigned i = 0; i < UDPSockets; i++)
	{
		if (s_UDP[i].pSocket != 0 && s_UDP[i].nPort == nPort)
		{
			return i;
		}
		if (s_UDP[i].pSocket == 0 && nFree < 0)
		{
			nFree = i;
		}
	}
	if (nFree < 0)
	{
		return -1;
	}
	CSocket *pSocket = OpenPort (IPPROTO_UDP, (u16) nPort);
	if (pSocket == 0)
	{
		return -1;
	}
	s_UDP[nFree].pSocket = pSocket;
	s_UDP[nFree].nPort = nPort;
	s_UDP[nFree].nGroup = 0;
	return nFree;
}

int md_udp_join (int nHandle, uint32_t nGroup)
{
	CSocket *pSocket = UDPSocket (nHandle);
	if (pSocket == 0)
	{
		return 0;
	}
	if (s_UDP[nHandle].nGroup != nGroup)	// (or joined, before a full reset)
	{
		if (pSocket->SetOptionAddMembership (CIPAddress (nGroup)) < 0)
		{
			return 0;
		}
		s_UDP[nHandle].nGroup = nGroup;
	}
	return 1;
}

int md_udp_recv (int nHandle, uint8_t *pBuffer, unsigned nSize, uint32_t *pIP, uint16_t *pPort)
{
	CSocket *pSocket = UDPSocket (nHandle);
	if (pSocket == 0 || pBuffer == 0)
	{
		return -1;
	}
	CIPAddress Sender;
	u16 nPort = 0;
	int nResult = pSocket->ReceiveFrom (pBuffer, nSize, MSG_DONTWAIT, &Sender, &nPort);
	if (nResult > 0)
	{
		if (pIP != 0)
		{
			memcpy (pIP, Sender.Get (), 4);
		}
		if (pPort != 0)
		{
			*pPort = nPort;
		}
	}
	return nResult;
}

int md_udp_send (int nHandle, uint32_t nIP, unsigned nPort, const uint8_t *pData, unsigned nLength)
{
	CSocket *pSocket = UDPSocket (nHandle);
	if (pSocket == 0 || pData == 0 || nPort == 0 || nPort > 65535)
	{
		return -1;
	}
	CIPAddress To (nIP);
	return pSocket->SendTo (pData, nLength, MSG_DONTWAIT, To, (u16) nPort);
}

void md_udp_close (int nHandle)
{
	CSocket *pSocket = UDPSocket (nHandle);
	if (pSocket != 0)
	{
		delete pSocket;
		s_UDP[nHandle].pSocket = 0;
		s_UDP[nHandle].nGroup = 0;
	}
}

// One that has joined a group is kept: to leave it and join it again is four
// commands to the Wi-Fi chip, waited for. (The new state's md_udp_open of its
// port gives it; not read, its queue has an end)
void CLuaAPI::CloseUDPSockets (void)
{
	for (unsigned i = 0; i < UDPSockets; i++)
	{
		if (s_UDP[i].nGroup == 0)
		{
			md_udp_close (i);
		}
	}
}

#else

int md_net_start (const char *, const char *, uint32_t, uint32_t, uint32_t, uint32_t,
		  int, const char *, const char *)	{ return -1; }
int md_net_reachable (uint32_t)				{ return 0; }
int md_net_running (void)				{ return 0; }
uint32_t md_net_ip (void)				{ return 0; }
int md_net_ssid (char *, unsigned)			{ return -1; }
unsigned md_net_state (void)				{ return 0; }
int md_net_info (md_net_status *)			{ return 0; }
int md_net_heard (unsigned, md_wifi_network *)		{ return 0; }
int md_net_rtpmidi (const char *, unsigned)		{ return 0; }
int md_net_udpmidi (unsigned, uint32_t)			{ return 0; }
int md_net_ftp (const char *, const char *, unsigned, unsigned, unsigned) { return 0; }
void md_net_syslog (uint32_t, unsigned)			{ }
int md_net_telnet (unsigned)				{ return 0; }
unsigned md_net_clients (unsigned)			{ return 0; }
void md_net_ready (int, int)				{ }
void md_test_net_link (int)				{ }
int md_udp_open (unsigned)				{ return -1; }
int md_udp_join (int, uint32_t)				{ return 0; }
int md_udp_recv (int, uint8_t *, unsigned, uint32_t *, uint16_t *) { return -1; }
int md_udp_send (int, uint32_t, unsigned, const uint8_t *, unsigned) { return -1; }
void md_udp_close (int)					{ }
void CLuaAPI::CloseUDPSockets (void)			{ }

#endif

#ifdef MINIDEXED_BLE

#include "ble/probe.h"

int md_ble_probe (unsigned nSteps, const uint8_t *pFirmware, unsigned nFirmware)
{
	if (nSteps == 0)
	{
		CBLEProbe::Stop ();
		return 1;
	}
	return CBLEProbe::Start (nSteps, pFirmware, nFirmware);
}

#else

int md_ble_probe (unsigned, const uint8_t *, unsigned)	{ return -1; }

#endif
