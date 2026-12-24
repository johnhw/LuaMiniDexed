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
#include "minidexed.h"
#include "trace.h"
#include "ftpworker.h"
#include "telnet.h"
#include <circle/logger.h>
#include <circle/net/syslogdaemon.h>
#include <circle/net/ipaddress.h>
#include <string.h>
#include <stdio.h>
#include <assert.h>

LOGMODULE ("network");

CNetwork::CNetwork (CMiniDexed *pSynth)
:	m_pSynth (pSynth),
	m_pNet (nullptr),
	m_pNetDevice (nullptr),
	m_WLAN (nullptr),
	m_WPASupplicant (nullptr),
	m_bNetworkReady (false),
	m_bNetworkInit (false),
	m_pRTPMIDI (nullptr),
	m_pUDPMIDI (nullptr),
	m_pFTPDaemon (nullptr),
	m_pTelnet (nullptr),
	m_pmDNSPublisher (nullptr),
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

bool CNetwork::Start (const char *pType, const char *pHostname, u32 nIP, u32 nMask,
		      u32 nGateway, u32 nDNS, const char *pFirmwarePath,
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
			delete m_WLAN; m_WLAN = nullptr;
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

	if (!m_pNet || !m_pNet->Initialize(false))
	{
		LOGERR ("Failed to initialize network subsystem");
		delete m_pNet; m_pNet = nullptr;
		delete m_WLAN; m_WLAN = nullptr;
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
	m_pNetDevice = CNetDevice::GetNetDevice (NetDeviceType);

	TRACE (TraceNet, "started");
	return true;
}

bool CNetwork::Running (void)
{
	if (!m_pNet || !m_pNetDevice)
	{
		return false;
	}
	if (m_nTestLink >= 0)
	{
		return m_nTestLink != 0;
	}

	bool bRunning = m_pNet->IsRunning();
	if (m_pNetDevice->GetType() == NetDeviceTypeEthernet)
		bRunning &= m_pNetDevice->IsLinkUp();
	else if (m_pNetDevice->GetType() == NetDeviceTypeWLAN)
		bRunning &= (m_WPASupplicant && m_WPASupplicant->IsConnected());

	return bRunning;
}

int CNetwork::SSID (char *pBuffer, unsigned nSize)
{
	return m_WPASupplicant ? CWPASupplicant::GetSSID (pBuffer, nSize) : -1;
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

bool CNetwork::StartFTP (const char *pUser, const char *pPassword, u16 nPort,
			 u16 nPassiveFirst, u16 nPassiveLast)
{
	assert (pUser && pPassword);
	if (!m_pNet || m_pFTPDaemon)
	{
		TRACE (TraceNet, "ftp 0");
		return false;
	}

	m_FTPUser = pUser;
	m_FTPPassword = pPassword;
	m_pFTPDaemon = new CFTPDaemon (m_FTPUser, m_FTPPassword, m_WPAConfig, nPort,
				       nPassiveFirst, nPassiveLast);
	if (!m_pFTPDaemon->Initialize())
	{
		LOGERR("Failed to init FTP daemon");
		m_pFTPDaemon = nullptr;		// (a task never started cannot be deleted: Circle asserts. It stays, suspended)
	}
	else 
	{
		LOGNOTE("FTP daemon initialized");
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
	default:		return 0;
	}
}

bool CNetwork::StartTelnet (unsigned nPort)
{
	if (!m_pNet || m_pTelnet)
	{
		TRACE (TraceNet, "telnet %u 0", nPort);
		return false;
	}
	m_pTelnet = new CTelnetConsole (nPort);
	if (!m_pTelnet->Initialize ())
	{
		m_pTelnet = nullptr;		// (a task never started cannot be deleted: Circle asserts. It stays, suspended)
	}
	TRACE (TraceNet, "telnet %u %d", nPort, m_pTelnet != nullptr);
	return m_pTelnet != nullptr;
}

bool CNetwork::Publish (const char *pName, const char *pType, unsigned nPort,
			const char *pText)
{
	assert (pName && pType);
	if (!m_pNet)
	{
		TRACE (TraceNet, "publish %s %s %u 0", pName, pType, nPort);
		return false;
	}

	if (!m_pmDNSPublisher)
	{
		m_pmDNSPublisher = new CmDNSPublisher (m_pNet);
	}

	// The TXT records, separated by '\n' (more than the publisher takes:
	// left out)
	static const unsigned MaxText = CmDNSPublisher::MaxTextRecords;
	CString Text[MaxText];
	const char *ppText[MaxText + 1] = {nullptr};
	unsigned nText = 0;
	while (pText && *pText && nText < MaxText)
	{
		const char *pEnd = strchr (pText, '\n');
		size_t nLength = pEnd ? (size_t) (pEnd - pText) : strlen (pText);
		char Record[256];
		snprintf (Record, sizeof Record, "%.*s", (int) nLength, pText);
		Text[nText] = Record;
		ppText[nText] = Text[nText];
		nText++;
		pText = pEnd ? pEnd + 1 : nullptr;
	}

	bool bOK = m_pmDNSPublisher->PublishService (pName, pType, nPort, nText ? ppText : nullptr);
	TRACE (TraceNet, "publish %s %s %u %d", pName, pType, nPort, bOK);
	return bOK;
}

void CNetwork::Unpublish (const char *pName)
{
	assert (pName);
	TRACE (TraceNet, "unpublish %s", pName);
	if (m_pmDNSPublisher)
	{
		// every service of that name (one call removes the first)
		while (m_pmDNSPublisher->UnpublishService (pName))
		{
		}
	}
}

void CNetwork::UnpublishAll (void)
{
	if (m_pmDNSPublisher)
	{
		m_pmDNSPublisher->UnpublishAll ();
	}
}

bool CNetwork::MDNSProbe (const char *pName)
{
	assert (pName);
	if (!m_pNet)
	{
		return false;
	}
	if (!m_pmDNSPublisher)
	{
		m_pmDNSPublisher = new CmDNSPublisher (m_pNet);
	}
	TRACE (TraceNet, "mdns probe %s", pName);
	m_pmDNSPublisher->StartProbe (pName);
	return true;
}

unsigned CNetwork::MDNSProbeState (void)
{
	return m_pmDNSPublisher ? m_pmDNSPublisher->GetProbe () : CmDNSPublisher::ProbeNone;
}

bool CNetwork::SetMDNSName (const char *pName)
{
	assert (pName);
	if (!m_pNet)
	{
		return false;
	}
	if (!m_pmDNSPublisher)
	{
		m_pmDNSPublisher = new CmDNSPublisher (m_pNet);
	}
	TRACE (TraceNet, "mdns name %s", pName);
	m_pmDNSPublisher->SetHostname (pName);
	return true;
}

int CNetwork::MDNSName (char *pBuffer, unsigned nSize)
{
	if (!m_pmDNSPublisher || !m_pmDNSPublisher->IsClaimed ())
	{
		return 0;
	}
	return snprintf (pBuffer, nSize, "%s", m_pmDNSPublisher->GetHostname ()) >= (int) nSize
	       ? nSize - 1 : strlen (pBuffer);
}

bool CNetwork::MDNSConflict (void)
{
	return m_pmDNSPublisher && m_pmDNSPublisher->TakeConflict ();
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
	if (bReady && !m_bNetworkReady && !s_bMarked)
	{
		BootMark ("network ready");
		s_bMarked = true;
	}
	m_bNetworkInit = bInit;
	m_bNetworkReady = bReady;
}

