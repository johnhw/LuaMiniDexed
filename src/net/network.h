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

#include "config.h"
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
	CNetwork (CMiniDexed *pSynth, CConfig *pConfig);
	~CNetwork (void);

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
	// RTP-MIDI and UDP MIDI (CUDPMIDIDevice::StartRTP, StartUDP)
	bool StartRTPMIDI (const char *pName);
	bool StartUDPMIDI (unsigned nPort, u32 nSendIP);
	bool StartFTP (const char *pUser, const char *pPassword);
	bool Publish (const char *pName, const char *pType, unsigned nPort,
		      const char *pText);	// TXT records separated by '\n'
	void Unpublish (const char *pName);
	void StartSyslog (u32 nServer, unsigned nPort);
	bool StartTelnet (unsigned nPort);	// the console (net/telnet.h)
	void SetReady (bool bInit, bool bReady);	// net.lua's state, kept over a Lua reset
	void TestLink (int nState) { m_nTestLink = nState; }	// tests: 0 down, 1 up, -1 real

	// A TG's MIDI channel, for the UDP MIDI device (also before it exists)

private:
	CMiniDexed *m_pSynth;
	CConfig *m_pConfig;

	CNetSubSystem *m_pNet;
	CNetDevice *m_pNetDevice;
	CBcm4343Device *m_WLAN;
	CWPASupplicant *m_WPASupplicant;
	bool m_bNetworkReady;
	bool m_bNetworkInit;
	CUDPMIDIDevice *m_UDPMIDI;
	CFTPDaemon *m_pFTPDaemon;
	CTelnetConsole *m_pTelnet;
	CmDNSPublisher *m_pmDNSPublisher;
	CString m_Hostname;		// (network.hostname, from Start)
	CString m_FTPUser;		// CFTPDaemon keeps the pointers
	CString m_FTPPassword;
	int m_nTestLink;		// Running() forced by a test, -1 if not
};

#endif
