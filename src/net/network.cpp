//
// network.cpp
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
#include "bootmark.h"
#include "network.h"
#include "openport.h"
#include "minidexed.h"
#include "trace.h"
#include "ftpworker.h"
#include "telnet.h"
#include <circle/logger.h>
#include <circle/net/syslogdaemon.h>
#include <circle/net/ipaddress.h>
#include <circle/net/dhcpclient.h>
#include <string.h>
#include <stdio.h>
#include <assert.h>

LOGMODULE ("network");

CNetwork::CNetwork (CMiniDexed *pSynth)
:	m_pSynth (pSynth),
	m_pNet (nullptr),
	m_WLAN (nullptr),
	m_bFailed (false),
	m_WPASupplicant (nullptr),
	m_pRTPMIDI (nullptr),
	m_pUDPMIDI (nullptr),
	m_pWebMIDI (nullptr),
	m_pFTPDaemon (nullptr),
	m_pTelnet (nullptr),
	m_bSyslog (false),
	m_nTestLink (-1)
{
}


static CString FormatIP (u32 nIP)
{
	CString String;
	CIPAddress (nIP).Format (&String);
	return String;
}

// CRITICAL (stall): a Wi-Fi driver that failed hangs as it is deleted; held by: it is left as it is, and tried no more
bool CNetwork::Start (const char *pType, const char *pHostname, u32 nIP, u32 nMask,
		      u32 nGateway, u32 nDNS, bool bLocalOnly, const char *pFirmwarePath,
		      const char *pWPAConfig)
{
	assert (pType && pHostname && pFirmwarePath && pWPAConfig);
	TRACE (TraceNet, "start %s host=%s ip=%s mask=%s gw=%s dns=%s", pType, pHostname,
	       (const char *) FormatIP (nIP), (const char *) FormatIP (nMask),
	       (const char *) FormatIP (nGateway), (const char *) FormatIP (nDNS));

	if (m_pNet != nullptr)
	{
		LOGERR ("The network is already started");
		return false;
	}
	// (after a full reset of Lua: Circle's WLAN driver starts once only, and
	// asserts the second time)
	if (m_bFailed)
	{
		LOGERR ("The network did not start before: not tried again until a reboot");
		return false;
	}

	TNetDeviceType NetDeviceType;
	if (strcmp (pType, "wlan") == 0)
	{
		LOGNOTE ("Initializing WLAN");
		NetDeviceType = NetDeviceTypeWLAN;
		m_WLAN = new CBcm4343Device (pFirmwarePath);
		if (m_WLAN && m_WLAN->Initialize())
		{
			LOGNOTE ("WLAN initialized");
		}
		else
		{
			LOGERR ("Failed to initialize WLAN, maybe firmware files are missing?");
			// (left as it is: deleted, the driver sends a command to a
			// chip that never started, which halts or waits for ever)
			m_WLAN = nullptr;
			m_bFailed = true;
			return false;
		}
	}
	else if (strcmp (pType, "ethernet") == 0)
	{
		LOGNOTE ("Initializing Ethernet");
		NetDeviceType = NetDeviceTypeEthernet;
	}
	else
	{
		LOGERR ("Network type is not set, please check your minidexed configuration file.");
		return false;
	}

	// (DHCP asserts a hostname of 30 characters at most: config.lua keeps
	// it so, and this whatever a script passes)
	m_Hostname = pHostname;
	if (m_Hostname.GetLength () > MaxHostname)
	{
		char Name[MaxHostname + 1];
		strncpy (Name, pHostname, MaxHostname);
		Name[MaxHostname] = '\0';
		LOGWARN ("Hostname cut to %u characters: %s", MaxHostname, Name);
		m_Hostname = Name;
	}
	pHostname = m_Hostname;
	m_WPAConfig = pWPAConfig;
	if (nIP == 0)
	{
		LOGNOTE ("Creating CNetSubSystem with DHCP (Hostname: %s)", pHostname);
		m_pNet = new CNetSubSystem (0, 0, 0, 0, pHostname, NetDeviceType);
	}
	else
	{
		LOGNOTE ("Creating CNetSubSystem with IP: %s / %s",
			(const char *) FormatIP (nIP), (const char *) FormatIP (nMask));
		u8 IP[4], Mask[4], Gateway[4], DNS[4];
		CIPAddress (nIP).CopyTo (IP);
		CIPAddress (nMask).CopyTo (Mask);
		CIPAddress (nGateway).CopyTo (Gateway);
		CIPAddress (nDNS).CopyTo (DNS);
		m_pNet = new CNetSubSystem (IP, Mask, nGateway ? Gateway : 0, nDNS ? DNS : 0,
					    pHostname, NetDeviceType);
	}

	if (m_pNet)
	{
		m_pNet->GetConfig ()->SetLocalOnly (bLocalOnly);
	}
	if (!m_pNet || !m_pNet->Initialize(false))
	{
		LOGERR ("Failed to initialize network subsystem");
		m_pNet = nullptr;		// (both left as they are, as above)
		m_WLAN = nullptr;
		m_bFailed = true;
		return false;
	}
	// WPASupplicant needs to be started after netdevice available
	if (NetDeviceType == NetDeviceTypeWLAN)
	{
		LOGNOTE ("Initializing WPASupplicant");
		m_WPASupplicant = new CWPASupplicant (pWPAConfig);
		if (!m_WPASupplicant || !m_WPASupplicant->Initialize())
		{
			LOGERR ("Failed to initialize WPASupplicant, maybe wlan config is missing?");
			delete m_WPASupplicant; m_WPASupplicant = nullptr;
			// Continue without the supplicant
		}
	}

	TRACE (TraceNet, "started");
	return true;
}

bool CNetwork::Running (void)
{
	// (no device was ever there: nor has a test's link anything to go over)
	if (!m_pNet || !m_pNet->GetNetDeviceLayer ()->GetMACAddress ())
	{
		return false;
	}
	if (m_nTestLink >= 0)
	{
		return m_nTestLink != 0;
	}

	// (the device's link too. The device itself is not kept here: one on
	// USB may be pulled out)
	bool bRunning = m_pNet->IsRunning();
	if (m_WLAN)
		bRunning &= (m_WPASupplicant && m_WPASupplicant->IsConnected());

	return bRunning;
}

bool CNetwork::Reachable (u32 nIP) const
{
	return m_pNet && m_pNet->GetConfig ()->IsReachable (CIPAddress (nIP));
}

int CNetwork::SSID (char *pBuffer, unsigned nSize)
{
	return m_WPASupplicant ? CWPASupplicant::GetSSID (pBuffer, nSize) : -1;
}

bool CNetwork::Info (md_net_status *pInfo)
{
	memset (pInfo, 0, sizeof *pInfo);
	pInfo->wifi = -1;
	if (!m_pNet)
	{
		return false;
	}
	pInfo->link = m_pNet->GetNetDeviceLayer ()->IsRunning () ? 1 : 0;

	TWPAStatus WPA;
	if (m_WPASupplicant && CWPASupplicant::GetStatus (&WPA))
	{
		pInfo->wifi = WPA.nState;
		pInfo->networks = WPA.nNetworks;
		pInfo->refused = WPA.nRefused;
		pInfo->heard = WPA.nHeard;
		memcpy (pInfo->country, WPA.Country, sizeof WPA.Country);
	}

	TDHCPInfo DHCP;
	if (!m_pNet->GetDHCPInfo (&DHCP))
	{
		pInfo->dhcp = m_pNet->GetConfig ()->IsDHCPUsed () ? 0 : -1;
	}
	else
	{
		pInfo->dhcp = DHCP.bBound ? 2 : 1;
		pInfo->asked = DHCP.nAsked;
		pInfo->offers = DHCP.nOffers;
		pInfo->refusals = DHCP.nRefusals;
		pInfo->server = DHCP.nServer;
	}
	if (pInfo->dhcp == 2 || pInfo->dhcp == -1)
	{
		memcpy (&pInfo->mask, m_pNet->GetConfig ()->GetNetMask (), sizeof pInfo->mask);
		pInfo->gateway = *m_pNet->GetConfig ()->GetDefaultGateway ();
	}
	return true;
}

bool CNetwork::Heard (unsigned nIndex, md_wifi_network *pNetwork)
{
	TWPAHeard Heard;
	if (!m_WPASupplicant || !CWPASupplicant::GetHeard (nIndex, &Heard))
	{
		return false;
	}
	memset (pNetwork, 0, sizeof *pNetwork);
	memcpy (pNetwork->ssid, Heard.SSID, sizeof pNetwork->ssid);
	pNetwork->wanted = Heard.bWanted ? 1 : 0;
	pNetwork->security = Heard.nSecurity;
	pNetwork->level = Heard.nLevel;
	pNetwork->freq = Heard.nFrequency;
	return true;
}

u32 CNetwork::IPAddress (void)
{
	return m_pNet ? (u32) *m_pNet->GetConfig()->GetIPAddress() : 0;
}

// (a device is made when its service starts: a "udp" or "rtp" route goes
// nowhere until then)
bool CNetwork::StartRTPMIDI (const char *pName, u16 nPort)
{
	TRACE (TraceNet, "rtpmidi %s", pName);
	if (!m_pNet)
	{
		return false;
	}
	if (!m_pRTPMIDI)
	{
		m_pRTPMIDI = new CRTPMIDIDevice (m_pSynth);
	}
	return m_pRTPMIDI->Start (pName, nPort);
}

bool CNetwork::StartUDPMIDI (u16 nPort, u32 nSendIP)
{
	TRACE (TraceNet, "udpmidi port=%u to=%s", nPort, (const char *) FormatIP (nSendIP));
	if (!m_pNet)
	{
		return false;
	}
	if (!m_pUDPMIDI)
	{
		m_pUDPMIDI = new CUDPMIDIDevice (m_pSynth);
	}
	return m_pUDPMIDI->Start (nPort, nSendIP);
}

bool CNetwork::StartWebMIDI (u16 nPort, const char *pOrigins)
{
	TRACE (TraceNet, "webmidi port=%u", nPort);
	if (!m_pNet)
	{
		return false;
	}
	if (!m_pWebMIDI)
	{
		m_pWebMIDI = new CWebMIDIDevice (m_pSynth);
	}
	return m_pWebMIDI->Start (nPort, pOrigins);
}

bool CNetwork::StartFTP (const char *pUser, const char *pPassword, u16 nPort,
			 u16 nPassiveFirst, u16 nPassiveLast)
{
	assert (pUser && pPassword);
	// (or there since before a Lua reset: it listens)
	CSocket *pListen = m_pNet && !m_pFTPDaemon ? OpenPort (IPPROTO_TCP, nPort) : nullptr;
	if (pListen)
	{
		m_FTPUser = pUser;
		m_FTPPassword = pPassword;
		m_pFTPDaemon = new CFTPDaemon (pListen, m_FTPUser, m_FTPPassword, m_WPAConfig,
					       nPassiveFirst, nPassiveLast);
		LOGNOTE ("FTP daemon initialized");
		BootMark ("ftp");
	}

	TRACE (TraceNet, "ftp %d", m_pFTPDaemon != nullptr);
	return m_pFTPDaemon != nullptr;
}

unsigned CNetwork::Clients (unsigned nService) const
{
	switch (nService)
	{
	case ServiceRTPMIDI:	return m_pRTPMIDI != nullptr && m_pRTPMIDI->IsConnected () ? 1 : 0;
	case ServiceFTP:	return CFTPWorker::GetInstanceCount ();
	case ServiceTelnet:	return CTelnetConsole::Connected () ? 1 : 0;
	case ServiceWebMIDI:	return m_pWebMIDI != nullptr && m_pWebMIDI->IsConnected () ? 1 : 0;
	default:		return 0;
	}
}

bool CNetwork::StartTelnet (unsigned nPort)
{
	CSocket *pListen = m_pNet && !m_pTelnet ? OpenPort (IPPROTO_TCP, nPort) : nullptr;
	if (pListen)
	{
		m_pTelnet = new CTelnetConsole (pListen);
		LOGNOTE ("Console on port %u", nPort);
	}
	TRACE (TraceNet, "telnet %u %d", nPort, m_pTelnet != nullptr);
	return m_pTelnet != nullptr;
}

void CNetwork::StartSyslog (u32 nServer, unsigned nPort)
{
	CString IPString = FormatIP (nServer);
	TRACE (TraceNet, "syslog %s:%u", (const char *) IPString, nPort);
	if (!m_pNet || m_bSyslog)
	{
		return;
	}
	m_bSyslog = true;

	LOGNOTE ("Sending log messages to syslog server %s:%u", (const char *) IPString, nPort);
	new CSysLogDaemon (m_pNet, CIPAddress (nServer), nPort);
}

void CNetwork::SetReady (bool bInit, bool bReady)
{
	TRACE (TraceNet, "ready init=%d ready=%d", bInit, bReady);
	static bool s_bMarked = false;	// (the boot's: not a reconnection's)
	if (bReady && !s_bMarked)
	{
		BootMark ("network ready");
		s_bMarked = true;
	}
}

