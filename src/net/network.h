//
// network.h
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
// The network: the steps of its bring-up, which lua/net.lua decides when
// to take (md_net_*), and the services it starts (UDP MIDI, RTP-MIDI, FTP,
// mDNS, syslog). Each step is traced ("net"). IP addresses as
// CIPAddress::Get() (0: none).
//
#ifndef _network_h
#define _network_h

#include <circle/types.h>
#include <circle/string.h>
#include <circle/net/netsubsystem.h>
#include <wlan/bcm4343.h>
#include <wlan/hostap/wpa_supplicant/wpasupplicant.h>
#include "net/mdnspublisher.h"
#include "net/ftpdaemon.h"
#include "net/telnet.h"
#include "udpmididevice.h"

class CMiniDexed;

class CNetwork
{
public:
	CNetwork (CMiniDexed *pSynth);

	bool Start (const char *pType, const char *pHostname, u32 nIP, u32 nMask,
		    u32 nGateway, u32 nDNS, const char *pFirmwarePath,
		    const char *pWPAConfig);	// nIP 0: DHCP
	bool Running (void);			// running, link up or WLAN connected
	unsigned State (void) const		// see md_net_state
	{
		return (m_pNet ? 1 : 0) | (m_bNetworkInit ? 2 : 0) | (m_bNetworkReady ? 4 : 0);
	}
	u32 IPAddress (void);
	// The WLAN's SSID, connected (cut to nSize): its length; -1 if none
	int SSID (char *pBuffer, unsigned nSize);
	// RTP-MIDI and UDP MIDI (the devices "rtp" and "udp": udpmididevice.h)
	bool StartRTPMIDI (const char *pName, u16 nPort);
	bool StartUDPMIDI (u16 nPort, u32 nSendIP);
	// FTP: the Wi-Fi settings (Start's pWPAConfig) are never read;
	// transfers use the ports nPassiveFirst to nPassiveLast
	bool StartFTP (const char *pUser, const char *pPassword, u16 nPort,
		       u16 nPassiveFirst, u16 nPassiveLast);
	bool Publish (const char *pName, const char *pType, unsigned nPort,
		      const char *pText);	// TXT records separated by '\n'
	void Unpublish (const char *pName);
	void UnpublishAll (void);		// under any name (before a reboot)
	// mDNS's name (NET-8): a probe of pName (no ".local"), its state
	// (CmDNSPublisher::Probe*), the name claimed, a conflict since
	bool MDNSProbe (const char *pName);
	unsigned MDNSProbeState (void);
	bool SetMDNSName (const char *pName);
	bool MDNSConflict (void);
	int MDNSName (char *pBuffer, unsigned nSize);	// (0: none claimed)
	void StartSyslog (u32 nServer, unsigned nPort);
	bool StartTelnet (unsigned nPort);	// the console (net/telnet.h)
	// Who is connected to a service now (from the main loop): RTP-MIDI's
	// session and the console's client 0 or 1, FTP's as many as there are
	enum TService { ServiceRTPMIDI, ServiceFTP, ServiceTelnet };
	unsigned Clients (unsigned nService) const;
	void SetReady (bool bInit, bool bReady);	// net.lua's state, kept over a Lua reset
	void TestLink (int nState) { m_nTestLink = nState; }	// tests: 0 down, 1 up, -1 real

private:
	CMiniDexed *m_pSynth;

	CNetSubSystem *m_pNet;
	CNetDevice *m_pNetDevice;
	CBcm4343Device *m_WLAN;
	CWPASupplicant *m_WPASupplicant;
	bool m_bNetworkReady;
	bool m_bNetworkInit;
	CRTPMIDIDevice *m_pRTPMIDI;
	CUDPMIDIDevice *m_pUDPMIDI;
	CFTPDaemon *m_pFTPDaemon;
	CTelnetConsole *m_pTelnet;
	CmDNSPublisher *m_pmDNSPublisher;
	CString m_Hostname;		// (network.hostname, from Start)
	static const unsigned MaxHostname = 30;	// (Circle's DHCP client asserts it)
	CString m_WPAConfig;		// (CFTPDaemon keeps a pointer)
	bool m_bSyslog;
	CString m_FTPUser;		// CFTPDaemon keeps the pointers
	CString m_FTPPassword;
	int m_nTestLink;		// Running() forced by a test, -1 if not
};

#endif
