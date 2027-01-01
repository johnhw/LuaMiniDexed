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
// syslog). Each step is traced ("net"). IP addresses as
// CIPAddress::Get() (0: none).
//
#ifndef _network_h
#define _network_h

#include <circle/types.h>
#include <circle/string.h>
#include <circle/net/netsubsystem.h>
#include <wlan/bcm4343.h>
#include <wlan/hostap/wpa_supplicant/wpasupplicant.h>
#include "net/ftpdaemon.h"
#include "net/telnet.h"
#include "udpmididevice.h"
#include "luaapi.h"

class CMiniDexed;

class CNetwork
{
public:
	CNetwork (CMiniDexed *pSynth);

	bool Start (const char *pType, const char *pHostname, u32 nIP, u32 nMask,
		    u32 nGateway, u32 nDNS, bool bLocalOnly, const char *pFirmwarePath,
		    const char *pWPAConfig);	// nIP 0: DHCP
	bool Reachable (u32 nIP) const;		// false: beyond our network, with bLocalOnly
	bool Running (void);			// running, link up or WLAN connected
	unsigned State (void) const		// see md_net_state
	{
		return m_pNet ? 1 : 0;
	}
	u32 IPAddress (void);
	// The WLAN's SSID, connected (cut to nSize): its length; -1 if none
	int SSID (char *pBuffer, unsigned nSize);
	// How it came up so far, or why not (md_net_info), and the Wi-Fi networks
	// heard (md_net_heard); false: not started, or no more of them
	bool Info (md_net_status *pInfo);
	bool Heard (unsigned nIndex, md_wifi_network *pNetwork);
	// RTP-MIDI and UDP MIDI (the devices "rtp" and "udp": udpmididevice.h)
	bool StartRTPMIDI (const char *pName, u16 nPort);
	bool StartUDPMIDI (u16 nPort, u32 nSendIP);
	// A page in a browser (the device "web")
	bool StartWebMIDI (u16 nPort, const char *pOrigins);
	// FTP: the Wi-Fi settings (Start's pWPAConfig) are never read;
	// transfers use the ports nPassiveFirst to nPassiveLast
	bool StartFTP (const char *pUser, const char *pPassword, u16 nPort,
		       u16 nPassiveFirst, u16 nPassiveLast);
	void StartSyslog (u32 nServer, unsigned nPort);
	bool StartTelnet (unsigned nPort);	// the console (net/telnet.h)
	// Who is connected to a service now (from the main loop): RTP-MIDI's
	// session, the console's client and the page 0 or 1, FTP's as many as there are
	enum TService { ServiceRTPMIDI, ServiceFTP, ServiceTelnet, ServiceWebMIDI };
	unsigned Clients (unsigned nService) const;
	void SetReady (bool bInit, bool bReady);	// net.lua says how far it is: the trace, the boot's times
	void TestLink (int nState) { m_nTestLink = nState; }	// tests: 0 down, 1 up, -1 real

private:
	CMiniDexed *m_pSynth;

	CNetSubSystem *m_pNet;
	CBcm4343Device *m_WLAN;
	bool m_bFailed;			// it did not start: not tried again until a reboot
	CWPASupplicant *m_WPASupplicant;
	CRTPMIDIDevice *m_pRTPMIDI;
	CUDPMIDIDevice *m_pUDPMIDI;
	CWebMIDIDevice *m_pWebMIDI;
	CFTPDaemon *m_pFTPDaemon;
	CTelnetConsole *m_pTelnet;
	CString m_Hostname;		// (network.hostname, from Start)
	static const unsigned MaxHostname = 30;	// (Circle's DHCP client asserts it)
	CString m_WPAConfig;		// (CFTPDaemon keeps a pointer)
	bool m_bSyslog;
	CString m_FTPUser;		// CFTPDaemon keeps the pointers
	CString m_FTPPassword;
	int m_nTestLink;		// Running() forced by a test, -1 if not
};

#endif
