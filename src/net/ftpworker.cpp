//
// ftpworker.cpp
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

// MiniDexed: one path for every command (Resolve), commands taken as lines,
// folders listed as they are read, a protected file named by lua/net.lua. The
// card in RAM (ramcard.h) is FatFs's affair; here only the words about it.

#include <circle/logger.h>
#include <circle/net/in.h>
#include <circle/net/error.h>
#include <circle/net/netsubsystem.h>
#include <circle/sched/scheduler.h>
#include <circle/timer.h>
#include <circle/util.h>
#include <fatfs/ff.h>

#include <cstdio>
#include <cstring>

#include "ftpworker.h"
#include "placefile.h"
#include "luaapi.h"
#include "luaengine.h"
#include "bootmode.h"
#include "ramcard.h"

// Use a per-instance name for the log macros
#define From m_LogName

constexpr size_t TextBufferSize = 512;
// A client silent for this long is dropped; so is one that takes no data
// for this long (TCP's Send waits for ever otherwise: FTP, one session at a
// time, was gone until a reboot)
constexpr unsigned int SocketTimeout = 60;
constexpr unsigned int MainLoopSeconds = 10;		// (CWithCard waits no longer)
// Not logged in this long after connecting: closed (the one session would
// otherwise be held by anyone who connects and keeps sending)
constexpr unsigned int LoginTimeout = 30;
constexpr size_t TempSuffixLength = sizeof RecoveryTempSuffix - 1;
// A passive data connection the client does not open in this time is given
// up: else the worker waited for ever
constexpr unsigned int AcceptTimeout = 10;
// A file is sent so many bytes at a time: a TCP segment's data on Ethernet, as Circle makes segments
// of its own of each Send
constexpr UINT SegmentSize = 1460;

const char MOTDBanner[] = "Welcome to the MiniDexed FTP server.";

using TCommandHandler = void (CFTPWorker::*)(const char* pArgs);

struct TFTPCommand
{
	const char* pCmdStr;
	TCommandHandler pHandler;
};

const TFTPCommand CFTPWorker::Commands[] =
{
	{ "SYST",	&CFTPWorker::System			},
	{ "USER",	&CFTPWorker::Username			},
	{ "PASS",	&CFTPWorker::Password			},
	{ "TYPE",	&CFTPWorker::Type			},
	{ "PASV",	&CFTPWorker::Passive			},
	{ "PORT",	&CFTPWorker::Port			},
	{ "RETR",	&CFTPWorker::Retrieve			},
	{ "STOR",	&CFTPWorker::Store			},
	{ "DELE",	&CFTPWorker::Delete			},
	{ "RMD",	&CFTPWorker::Delete			},
	{ "MKD",	&CFTPWorker::MakeDirectory		},
	{ "CWD",	&CFTPWorker::ChangeWorkingDirectory	},
	{ "CDUP",	&CFTPWorker::ChangeToParentDirectory	},
	{ "PWD",	&CFTPWorker::PrintWorkingDirectory	},
	{ "LIST",	&CFTPWorker::List			},
	{ "NLST",	&CFTPWorker::ListFileNames		},
	{ "RNFR",	&CFTPWorker::RenameFrom			},
	{ "RNTO",	&CFTPWorker::RenameTo			},
	{ "SITE",	&CFTPWorker::Site			},
	{ "BYE",	&CFTPWorker::Bye			},
	{ "QUIT",	&CFTPWorker::Bye			},
	{ "NOOP",	&CFTPWorker::NoOp			},
	{ "ABOR",	&CFTPWorker::Abort			},
};

u8 CFTPWorker::s_nInstanceCount = 0;
u16 CFTPWorker::s_nPassivePorts = 0;

// Volume names from ffconf.h
const char* const VolumeNames[] = { FF_VOLUME_STRS };

static const char* VolumeName(const char* pName, size_t nLength)
{
	for (const auto pVolume : VolumeNames)
	{
		if (strlen(pVolume) == nLength && strncasecmp(pVolume, pName, nLength) == 0)
			return pVolume;
	}

	return nullptr;
}

static bool IsSeparator(char c)
{
	return c == '/' || c == '\\';		// (FatFs takes both)
}

static const char* FileName(const char* pPath)
{
	const char* pName = pPath;
	for (const char* p = pPath; *p; ++p)
		if (IsSeparator(*p) || *p == ':')
			pName = p + 1;
	return pName;
}

CFTPWorker::CFTPWorker(CSocket* pControlSocket, const char* pExpectedUser, const char* pExpectedPassword,
		       const char* pProtected, u16 nPassiveFirst, u16 nPassiveLast)
	: CTask(TASK_STACK_SIZE),
	  m_LogName(),
	  m_pExpectedUser(pExpectedUser),
	  m_pExpectedPassword(pExpectedPassword),
	  m_pProtected(pProtected),
	  m_nPassiveFirst(nPassiveFirst),
	  m_nPassiveLast(nPassiveLast),
	  m_pControlSocket(pControlSocket),
	  m_pDataSocket(nullptr),
	  m_nDataSocketPort(0),
	  m_DataSocketIPAddress(),
	  m_nLine(0),
	  m_bLineTooLong(false),
	  m_nPending(0),
	  m_User(),
	  m_Password(),
	  m_TransferMode(TTransferMode::Active),
	  m_Folder(),
	  m_RenameFrom()
{
	++s_nInstanceCount;
	m_LogName.Format("ftpd[%d]", s_nInstanceCount);
}

CFTPWorker::~CFTPWorker()
{
	if (m_pControlSocket)
		delete m_pControlSocket;

	if (m_pDataSocket)
		delete m_pDataSocket;

	--s_nInstanceCount;

	LOGNOTE("Instance count is now %d", s_nInstanceCount);
}

void CFTPWorker::Run()
{
	assert(m_pControlSocket != nullptr);

	const size_t nWorkerNumber = s_nInstanceCount;
	CScheduler* const pScheduler = CScheduler::Get();

	LOGNOTE("Worker task %d spawned", nWorkerNumber);

	m_pControlSocket->SetOptionSendTimeout(SocketTimeout * 1000000);
	if (!SendStatus(TFTPStatus::ReadyForNewUser, MOTDBanner))
		return;

	CTimer* const pTimer = CTimer::Get();
	unsigned int nTimeout = pTimer->GetTicks();
	const unsigned int nConnected = nTimeout;

	while (m_pControlSocket)
	{
		if (!LoggedIn() && pTimer->GetTicks() - nConnected >= LoginTimeout * HZ)
		{
			LOGNOTE("Not logged in after %u s: closed", LoginTimeout);
			break;
		}

		// (Receive takes up to a frame, and drops what does not fit)
		int nReceiveBytes = m_nPending;
		if (nReceiveBytes > 0)		// (sent during a transfer)
		{
			memcpy(m_ControlBuffer, m_Pending, m_nPending);
			m_nPending = 0;
		}
		else
			nReceiveBytes = m_pControlSocket->Receive(m_ControlBuffer, sizeof(m_ControlBuffer), MSG_DONTWAIT);

		if (nReceiveBytes == 0)
		{
			if (pTimer->GetTicks() - nTimeout >= SocketTimeout * HZ)
			{
				LOGNOTE("Socket timed out");
				break;
			}

			pScheduler->Yield();
			continue;
		}

		if (nReceiveBytes < 0)
		{
			LOGNOTE("Connection closed");
			break;
		}

		// Each whole line is a command; part of one waits for the rest
		for (int i = 0; i < nReceiveBytes && m_pControlSocket; i++)
		{
			const char c = m_ControlBuffer[i];
			if (c != '\n')
			{
				if (m_nLine < sizeof m_Line - 1)
					m_Line[m_nLine++] = c;
				else
					m_bLineTooLong = true;
				continue;
			}

			if (m_nLine > 0 && m_Line[m_nLine - 1] == '\r')
				--m_nLine;
			m_Line[m_nLine] = '\0';
			if (m_bLineTooLong)
				SendStatus(TFTPStatus::CommandUnrecognized, "Line too long.");
			else
				Command(m_Line);
			m_nLine = 0;
			m_bLineTooLong = false;
		}

		nTimeout = pTimer->GetTicks();
	}

	LOGNOTE("Worker task %d shutting down", nWorkerNumber);

	delete m_pControlSocket;
	m_pControlSocket = nullptr;
}

// One command line, without its line end
void CFTPWorker::Command(char* pLine)
{
	// (before ABOR, telnet's interrupt and synch: IAC IP IAC DM)
	while (static_cast<u8>(*pLine) >= 0xF0)
		++pLine;

	char* pArgs = pLine;
	while (*pArgs && *pArgs != ' ')
		++pArgs;
	if (*pArgs == ' ')
		*pArgs++ = '\0';

	if (*pLine == '\0')
	{
		LOGDBG("Empty command");
		return;
	}

	TCommandHandler pHandler = nullptr;
	for (const TFTPCommand& Entry : Commands)
	{
		if (strcasecmp(pLine, Entry.pCmdStr) == 0)
		{
			pHandler = Entry.pHandler;
			break;
		}
	}

	if (!pHandler)
	{
		SendStatus(TFTPStatus::CommandNotImplemented, "Command not implemented.");
		return;
	}

	(this->*pHandler)(pArgs);

	// A passive listener serves one transfer, whether it was used or not:
	// a client connects to it before it sends the command, so one left
	// open after a failed RETR (a missing file) keeps that connection
	// queued, and a few of them fill its backlog
	if (pHandler == &CFTPWorker::Retrieve || pHandler == &CFTPWorker::Store
	    || pHandler == &CFTPWorker::List || pHandler == &CFTPWorker::ListFileNames)
		CloseDataListener();
}

void CFTPWorker::CloseDataListener()
{
	if (m_pDataSocket != nullptr)
	{
		delete m_pDataSocket;
		m_pDataSocket = nullptr;
	}
}

// The client has gone (or closed the control connection, as one that is killed)
bool CFTPWorker::ClientGone() const
{
	return m_pControlSocket == nullptr || m_pControlSocket->GetStatus().bPeerClosed;
}

// What the client sends during a transfer waits here for Run, which reads no
// more until it is done; true if there is an ABOR in it
bool CFTPWorker::PeekAbort()
{
	while (m_nPending < sizeof m_Pending && m_pControlSocket->GetStatus().bRxReady)
	{
		const int nReceived = m_pControlSocket->Receive(m_DataBuffer, sizeof m_DataBuffer, MSG_DONTWAIT);
		if (nReceived <= 0)
			break;
		for (int i = 0; i < nReceived && m_nPending < sizeof m_Pending; i++)
			m_Pending[m_nPending++] = m_DataBuffer[i];
	}

	for (size_t i = 0; i + 4 <= m_nPending; i++)
	{
		if (strncasecmp(reinterpret_cast<const char*>(m_Pending + i), "ABOR", 4) == 0)
			return true;
	}
	return false;
}

CSocket* CFTPWorker::OpenDataConnection()
{
	CSocket* pDataSocket = nullptr;

	// Active: Create new socket and connect to client (one try: it takes
	// up to 10 s, and no one else is served meanwhile)
	if (m_TransferMode == TTransferMode::Active)
	{
		if (m_nDataSocketPort == 0 || !m_DataSocketIPAddress.IsSet())
		{
			SendStatus(TFTPStatus::DataConnectionFailed, "Use PORT or PASV first.");
			return nullptr;
		}

		pDataSocket = new CSocket(CNetSubSystem::Get(), IPPROTO_TCP);
		if (pDataSocket->Connect(m_DataSocketIPAddress, m_nDataSocketPort) < 0)
		{
			delete pDataSocket;
			pDataSocket = nullptr;
		}
	}

	// Passive: Use previously-created socket and accept connection from
	// client, as long as it is there
	else if (m_pDataSocket != nullptr)
	{
		for (unsigned i = 0; i < AcceptTimeout * 10 && pDataSocket == nullptr && !ClientGone(); i++)
		{
			CIPAddress ClientIPAddress;
			u16 nClientPort;
			pDataSocket = m_pDataSocket->AcceptWithTimeout(&ClientIPAddress, &nClientPort, 100000);
		}
	}

	if (pDataSocket == nullptr)
	{
		LOGNOTE("Unable to open data socket");
		SendStatus(TFTPStatus::DataConnectionFailed, "Couldn't open data connection.");
		return nullptr;
	}

	pDataSocket->SetOptionSendTimeout(SocketTimeout * 1000000);
	return pDataSocket;
}

bool CFTPWorker::SendStatus(TFTPStatus StatusCode, const char* pMessage)
{
	assert(m_pControlSocket != nullptr);

	int nLength = snprintf(m_Reply, sizeof(m_Reply), "%d %s\r\n", StatusCode, pMessage);
	if (nLength >= static_cast<int>(sizeof m_Reply))
	{
		nLength = sizeof m_Reply - 1;		// (cut: its line end too)
		m_Reply[nLength - 2] = '\r';
		m_Reply[nLength - 1] = '\n';
	}
	if (m_pControlSocket->Send(m_Reply, nLength, 0) < 0)
	{
		LOGNOTE("Failed to send status");
		return false;
	}

	return true;
}

// The current folder as "/SD/a" (quoted), in a reply
void CFTPWorker::ReplyPath(TFTPStatus StatusCode)
{
	char Buffer[TextBufferSize];
	snprintf(Buffer, sizeof(Buffer), "\"/%s\"", static_cast<const char*>(m_Folder));
	SendStatus(StatusCode, Buffer);
}

bool CFTPWorker::LoggedIn() const
{
	// (by strcmp: Circle's CString::Compare took an empty string as equal
	// to any other, so FTP needed no login: circle-string-compare.diff)
	const char* pUser = m_User;
	const char* pPassword = m_Password;
	return    m_pExpectedUser != nullptr && m_pExpectedPassword != nullptr
	       && strcmp(pUser ? pUser : "", m_pExpectedUser) == 0
	       && strcmp(pPassword ? pPassword : "", m_pExpectedPassword) == 0;
}

bool CFTPWorker::CheckLoggedIn()
{
	if (LoggedIn())
		return true;

	SendStatus(TFTPStatus::NotLoggedIn, "Not logged in.");
	return false;
}

// pArgs from the current folder, into pOut as "SD/a/b" ("" for the root).
// False if it does not fit, or a name has a ':' (FatFs would take it for a
// volume).
bool CFTPWorker::Join(const char* pArgs, char* pOut, size_t nSize) const
{
	assert(pArgs != nullptr && nSize > 0);

	size_t nOut = 0;
	if (!IsSeparator(*pArgs))
	{
		nOut = m_Folder.GetLength();
		if (nOut >= nSize)
			return false;
		memcpy(pOut, static_cast<const char*>(m_Folder), nOut);
	}

	const char* p = pArgs;
	while (*p)
	{
		while (IsSeparator(*p))
			++p;
		const char* pName = p;
		while (*p && !IsSeparator(*p))
			++p;
		const size_t nName = p - pName;

		if (nName == 0 || (nName == 1 && pName[0] == '.'))
			continue;

		if (nName == 2 && pName[0] == '.' && pName[1] == '.')
		{
			while (nOut > 0 && pOut[nOut - 1] != '/')
				--nOut;
			if (nOut > 0)
				--nOut;			// (its '/')
			continue;
		}

		if (memchr(pName, ':', nName))
			return false;

		if (nOut + 1 + nName >= nSize)
			return false;
		if (nOut > 0)
			pOut[nOut++] = '/';
		memcpy(pOut + nOut, pName, nName);
		nOut += nName;
	}

	pOut[nOut] = '\0';
	return true;
}

// A folder as Join gives it, as FatFs's path: the first name is the volume
// ("SD/a" is "SD:/a", "SD" is "SD:/", "" is ""). False if it is no volume.
bool CFTPWorker::FatFsPath(const char* pFolder, CString& rPath)
{
	if (*pFolder == '\0')
	{
		rPath = "";
		return true;
	}

	const char* pSlash = strchr(pFolder, '/');
	const size_t nVolume = pSlash ? static_cast<size_t>(pSlash - pFolder) : strlen(pFolder);
	const char* pVolume = VolumeName(pFolder, nVolume);
	if (!pVolume)
		return false;

	rPath.Format("%s:/%s", pVolume, pSlash ? pSlash + 1 : "");
	return true;
}

bool CFTPWorker::Resolve(const char* pArgs, CString& rPath) const
{
	char Folder[TextBufferSize];
	return Join(pArgs, Folder, sizeof Folder) && FatFsPath(Folder, rPath);
}

// A file's (or folder's) path in a volume: replies 550 if it is not one
bool CFTPWorker::ResolveFile(const char* pArgs, CString& rPath)
{
	// (a file: not "", "." or "..", which named the folder itself, or its
	// parent: DELE . deleted the folder, RNFR "" renamed it)
	const char* pLast = FileName(pArgs ? pArgs : "");
	const bool bFolder = *pLast == '\0' || strcmp(pLast, ".") == 0 || strcmp(pLast, "..") == 0;

	if (!bFolder && Resolve(pArgs, rPath) && rPath.GetLength() > 0
	    && static_cast<const char*>(rPath)[rPath.GetLength() - 1] != '/')
		return true;

	SendStatus(TFTPStatus::FileNotFound, "No such file.");
	return false;
}

// On the card, while its files are in RAM (boot.sdram)
static bool IsInRAM(const char* pPath)
{
	return CRAMCard::IsOn() && strncasecmp(pPath, "SD:", 3) == 0;
}

// A path that is to be written, on a card that is locked (boot.mode): replies
// 550, and how it is opened
bool CFTPWorker::IsLocked(const char* pPath)
{
	if (!CBootMode::IsLocked() || CRAMCard::IsOn() || strncasecmp(pPath, "SD:", 3) != 0)
		return false;

	char Buffer[TextBufferSize];
	snprintf(Buffer, sizeof(Buffer), "The SD card is read-only (boot.mode %s). SITE REBOOT NORMAL makes the next boot writable.",
		 CBootMode::GetName(CBootMode::Get()));
	SendStatus(TFTPStatus::FileNotFound, Buffer);
	return true;
}

void CFTPWorker::System(const char* pArgs)
{
	// Some FTP clients (e.g. Directory Opus) will only attempt to parse LIST responses as IIS/DOS-style if we pretend to be Windows NT
	SendStatus(TFTPStatus::SystemType, "Windows_NT");
}

void CFTPWorker::Username(const char* pArgs)
{
	m_User = pArgs;
	char Buffer[TextBufferSize];
	snprintf(Buffer, sizeof(Buffer), "Password required for '%s'.", static_cast<const char*>(m_User));
	SendStatus(TFTPStatus::PasswordRequired, Buffer);
}

void CFTPWorker::Port(const char* pArgs)
{
	if (!CheckLoggedIn())
		return;

	char Buffer[TextBufferSize];
	strncpy(Buffer, pArgs, sizeof(Buffer) - 1);
	Buffer[sizeof(Buffer) - 1] = '\0';

	// (no port until this one is accepted: a transfer is refused)
	CloseDataListener();
	m_TransferMode = TTransferMode::Active;
	m_nDataSocketPort = 0;

	u8 PortBytes[6];
	char* pSavePtr;
	char* pToken = strtok_r(Buffer, " ,", &pSavePtr);
	bool bParseError = (pToken == nullptr);

	if (!bParseError)
	{
		PortBytes[0] = static_cast<u8>(atoi(pToken));

		for (u8 i = 0; i < 5; ++i)
		{
			pToken = strtok_r(nullptr, " ,", &pSavePtr);
			if (pToken == nullptr)
			{
				bParseError = true;
				break;
			}

			PortBytes[i + 1] = static_cast<u8>(atoi(pToken));
		}
	}

	if (bParseError)
	{
		SendStatus(TFTPStatus::SyntaxError, "Syntax error.");
		return;
	}

	// Only to the client itself (else a logged-in client could have the
	// synth connect anywhere: FTP bounce)
	const u8* pClient = m_pControlSocket->GetForeignIP();		// (null: it has gone)
	if (pClient == nullptr || memcmp(PortBytes, pClient, IP_ADDRESS_SIZE) != 0)
	{
		SendStatus(TFTPStatus::SyntaxError, "Address not the client's.");
		return;
	}

	m_DataSocketIPAddress.Set(PortBytes);
	m_nDataSocketPort = (PortBytes[4] << 8) + PortBytes[5];

	SendStatus(TFTPStatus::Success, "Command OK.");
}

void CFTPWorker::Passive(const char* pArgs)
{
	if (!CheckLoggedIn())
		return;

	// A new listener for each PASV (on the next port, so it is not bound
	// again at once), which drops any connection queued on the last one
	CloseDataListener();
	m_TransferMode = TTransferMode::Passive;
	m_nDataSocketPort = m_nPassiveFirst + s_nPassivePorts++ % (m_nPassiveLast - m_nPassiveFirst + 1);

	CNetSubSystem* const pNet = CNetSubSystem::Get();
	m_pDataSocket = new CSocket(pNet, IPPROTO_TCP);

	if (m_pDataSocket->Bind(m_nDataSocketPort) < 0)
	{
		SendStatus(TFTPStatus::DataConnectionFailed, "Could not bind to data port.");
		CloseDataListener();
		return;
	}

	if (m_pDataSocket->Listen() < 0)
	{
		SendStatus(TFTPStatus::DataConnectionFailed, "Could not listen on data port.");
		CloseDataListener();
		return;
	}

	u8 IPAddress[IP_ADDRESS_SIZE];
	pNet->GetConfig()->GetIPAddress()->CopyTo(IPAddress);

	char Buffer[TextBufferSize];
	snprintf(Buffer, sizeof(Buffer), "Entering passive mode (%d,%d,%d,%d,%d,%d).",
		IPAddress[0],
		IPAddress[1],
		IPAddress[2],
		IPAddress[3],
		(m_nDataSocketPort >> 8) & 0xFF,
		(m_nDataSocketPort & 0xFF)
	);

	SendStatus(TFTPStatus::EnteringPassiveMode, Buffer);
}

void CFTPWorker::Password(const char* pArgs)
{
	if (m_User.GetLength() == 0)
	{
		SendStatus(TFTPStatus::AccountRequired, "Need account for login.");
		return;
	}

	m_Password = pArgs;

	if (CheckLoggedIn())
		SendStatus(TFTPStatus::UserLoggedIn, "User logged in.");
}

// ASCII and binary are the same here: files go as they are
void CFTPWorker::Type(const char* pArgs)
{
	if (!CheckLoggedIn())
		return;

	if (strcasecmp(pArgs, "A") == 0)
		SendStatus(TFTPStatus::Success, "Type set to ASCII.");
	else if (strcasecmp(pArgs, "I") == 0)
		SendStatus(TFTPStatus::Success, "Type set to binary.");
	else
		SendStatus(TFTPStatus::SyntaxError, "Syntax error.");
}

unsigned CFTPWorker::s_nWithCard = 0;

CFTPWorker::CWithCard::CWithCard()
{
	const unsigned nStart = CTimer::GetClockTicks();
	while (   CLuaEngine::Get()->IsInTick()
	       && CTimer::GetClockTicks() - nStart < MainLoopSeconds * CLOCKHZ)
		CScheduler::Get()->Yield();
	s_nWithCard++;
}

void CFTPWorker::Retrieve(const char* pArgs)
{
	CString Path;
	if (!CheckLoggedIn() || !ResolveFile(pArgs, Path))
		return;

	if (IsProtected(Path))
	{
		SendStatus(TFTPStatus::FileNameNotAllowed, "Reading this file is not allowed");
		return;
	}

	FIL File;
	if (f_open(&File, Path, FA_READ) != FR_OK)
	{
		SendStatus(TFTPStatus::FileActionNotTaken, "Could not open file for reading.");
		return;
	}
	if (IsInRAM(Path) && !CRAMCard::Holds(File))	// (451: it is there, as 450 would not say)
	{
		f_close(&File);
		SendStatus(TFTPStatus::ActionAborted, "This file is on the card only, and not in RAM (boot.sdram).");
		return;
	}

	if (!SendStatus(TFTPStatus::FileStatusOk, "Command OK."))
	{
		f_close(&File);
		return;
	}

	CSocket* pDataSocket = OpenDataConnection();
	if (pDataSocket == nullptr)
	{
		f_close(&File);
		return;
	}

	bool bSuccess = true;
	while (true)
	{
		UINT nBytesRead;
		FRESULT nResult;
		{
			CWithCard Card;
			nResult = f_read(&File, m_DataBuffer, SegmentSize, &nBytesRead);
		}
		if (nResult != FR_OK)
		{
			bSuccess = false;
			break;
		}

		// (to the file's end, as it is now: Lua may have shortened it)
		if (nBytesRead == 0)
			break;

		if (pDataSocket->Send(m_DataBuffer, nBytesRead, 0) < 0)
		{
			bSuccess = false;
			break;
		}
	}

	delete pDataSocket;
	f_close(&File);
	if (bSuccess)
		SendStatus(TFTPStatus::TransferComplete, "Transfer complete.");
	else
		SendStatus(TFTPStatus::ActionAborted, "File action aborted, local error.");
}

// STEPS: 1 all of it to NAME.md-tmp, 2 its place taken (f_replace); cut after 1: the old file is whole, and the rest is removed at a listing; retry: a new upload
// CRITICAL (transaction): half an upload in the place of a file, or of the kernel; held by: a file of its own beside it, put in place only if all of it came
void CFTPWorker::Store(const char* pArgs)
{
	CString Path;
	if (!CheckLoggedIn() || !ResolveFile(pArgs, Path) || IsLocked(Path))
		return;

	// The upload goes to NAME.md-tmp, which takes the file's place only when
	// all of it has come: a transfer that fails or is never opened leaves the
	// file as it was, and a power cut leaves the old one or the new (f_replace:
	// circle-fatfs-safe.diff)
	// (a name of FatFs's 255 characters has no room for ".md-tmp": NET-14)
	const char *pName = strrchr(Path, '/');
	pName = pName ? pName + 1 : static_cast<const char*>(Path);
	if (strlen(pName) > FF_MAX_LFN - TempSuffixLength)
	{
		SendStatus(TFTPStatus::FileNameNotAllowed, "Name too long: 248 characters at most.");
		return;
	}

	FIL File;
	CString PartPath;
	PartPath.Format("%s%s", static_cast<const char*>(Path), RecoveryTempSuffix);

	// (Not over a folder: said before anything is sent)
	FILINFO Info;
	if (f_stat(Path, &Info) == FR_OK && (Info.fattrib & AM_DIR))
	{
		SendStatus(TFTPStatus::FileNameNotAllowed, "A folder of that name exists.");
		return;
	}

	FRESULT nOpened;
	{
		CWithCard Card;
		nOpened = f_open(&File, PartPath, FA_CREATE_ALWAYS | FA_WRITE);
	}
	if (nOpened != FR_OK)
	{
		SendStatus(TFTPStatus::FileActionNotTaken, "Could not open file for writing.");
		return;
	}

	if (!SendStatus(TFTPStatus::FileStatusOk, "Command OK."))
	{
		f_close(&File);
		(void) f_unlink(PartPath);
		return;
	}

	CSocket* pDataSocket = OpenDataConnection();
	if (pDataSocket == nullptr)
	{
		f_close(&File);
		(void) f_unlink(PartPath);
		return;
	}

	bool bSuccess = true;
	size_t nBuffered = 0;		// in m_WriteBuffer, not yet written

	auto WriteBuffered = [&]() -> bool
	{
		UINT nWritten;
		CWithCard Card;
		FRESULT nResult = f_write(&File, m_WriteBuffer, nBuffered, &nWritten);
		if (nResult != FR_OK || nWritten != nBuffered)
		{
			LOGERR("Write FAILED, return code %d (%u of %u bytes)", nResult,
			       (unsigned) nWritten, (unsigned) nBuffered);
			return false;
		}
		nBuffered = 0;
		return true;
	};

	CTimer* const pTimer = CTimer::Get();
	unsigned int nTimeout = pTimer->GetTicks();

	while (true)
	{
		int nReceiveResult = pDataSocket->Receive(m_DataBuffer, sizeof(m_DataBuffer), MSG_DONTWAIT);

		if (nReceiveResult == 0)
		{
			if (pTimer->GetTicks() - nTimeout >= SocketTimeout * HZ)
			{
				LOGNOTE("Socket timed out");
				bSuccess = false;
				break;
			}
			CScheduler::Get()->Yield();
			continue;
		}

		// All done: the client closed the data connection (FIN). Reset
		// (a client that cancelled, a connection lost): cut short, the
		// file kept as it was (circle-tcp-fin.diff tells them apart)
		if (nReceiveResult < 0)
		{
			if (nReceiveResult != -NET_ERROR_NOT_CONNECTED)
			{
				LOGWARN("Upload cut short (error %d): the file is kept as it was",
					nReceiveResult);
				bSuccess = false;
				break;
			}
			LOGNOTE("Receive done, no more data");
			if (nBuffered > 0 && !WriteBuffered())
				bSuccess = false;

			// A client that is killed ends the data connection as at
			// the end of a file, and the control connection with it (a
			// moment later, perhaps); one that cancels sends ABOR
			for (unsigned i = 0; i < 10 && !ClientGone(); i++)
				CScheduler::Get()->MsSleep(5);
			if (ClientGone() || PeekAbort())
			{
				LOGWARN("Upload cancelled: the file is kept as it was");
				bSuccess = false;
			}
			break;
		}

		// MiniDexed: no f_sync per block: it made uploads slow and the
		// card's pauses held up the main loop; f_close writes what is left
		// Whole blocks only, but the last: they stay sector-aligned
		const u8* pReceived = m_DataBuffer;
		size_t nReceived = static_cast<size_t>(nReceiveResult);
		while (nReceived > 0 && bSuccess)
		{
			size_t nCopy = WriteBufferSize - nBuffered;
			if (nCopy > nReceived)
				nCopy = nReceived;
			memcpy(m_WriteBuffer + nBuffered, pReceived, nCopy);
			nBuffered += nCopy;
			pReceived += nCopy;
			nReceived -= nCopy;
			if (nBuffered == WriteBufferSize && !WriteBuffered())
				bSuccess = false;
		}
		if (!bSuccess)
			break;
		CScheduler::Get()->Yield();

		nTimeout = pTimer->GetTicks();
	}

	delete pDataSocket;
	{
		CWithCard Card;
		const FRESULT Result = PlaceFile(&File, bSuccess, PartPath, Path);
		if (bSuccess && Result != FR_OK)
			LOGERR("Could not replace %s (%d)", static_cast<const char*>(Path), Result);
		bSuccess = Result == FR_OK;
	}

	if (bSuccess)
	{
		md_fs_note('w', Path);		// (Lua: lua/live.lua)
		SendStatus(TFTPStatus::TransferComplete,	// (tools/deploy.py looks for "in RAM only")
			   !IsInRAM(Path) ? "Transfer complete."
			   : CBootMode::IsLocked() ? "Transfer complete, in RAM only: gone at power off (boot.mode)."
						   : "Transfer complete, in RAM only: SITE SYNC writes it to the card.");
	}
	else
		SendStatus(TFTPStatus::ActionAborted, "File action aborted, local error.");
}

void CFTPWorker::Delete(const char* pArgs)
{
	CString Path;
	if (!CheckLoggedIn() || !ResolveFile(pArgs, Path) || IsLocked(Path))
		return;

	if (f_unlink(Path) != FR_OK)
		SendStatus(TFTPStatus::FileActionNotTaken, "File was not deleted.");
	else
	{
		md_fs_note('d', Path);
		SendStatus(TFTPStatus::FileActionOk, "File deleted.");
	}
}

void CFTPWorker::MakeDirectory(const char* pArgs)
{
	CString Path;
	if (!CheckLoggedIn() || !ResolveFile(pArgs, Path) || IsLocked(Path))
		return;

	if (f_mkdir(Path) != FR_OK)
		SendStatus(TFTPStatus::FileActionNotTaken, "Directory creation failed.");
	else
	{
		char Folder[TextBufferSize];
		Join(pArgs, Folder, sizeof Folder);
		char Buffer[TextBufferSize + 32];
		snprintf(Buffer, sizeof(Buffer), "\"/%s\" directory created.", Folder);
		SendStatus(TFTPStatus::PathCreated, Buffer);
	}
}

// To a folder, or the root, or a volume's root (f_stat fails on those)
void CFTPWorker::ChangeWorkingDirectory(const char* pArgs)
{
	if (!CheckLoggedIn())
		return;

	char Folder[TextBufferSize];
	CString Path;
	DIR Dir;
	bool bSuccess = Join(pArgs, Folder, sizeof Folder) && FatFsPath(Folder, Path);
	if (bSuccess && Path.GetLength() > 0)
	{
		bSuccess = f_opendir(&Dir, Path) == FR_OK;
		if (bSuccess)
			f_closedir(&Dir);
	}

	if (bSuccess)
	{
		m_Folder = Folder;
		ReplyPath(TFTPStatus::FileActionOk);
	}
	else
		SendStatus(TFTPStatus::FileNotFound, "Directory unavailable.");
}

void CFTPWorker::ChangeToParentDirectory(const char* pArgs)
{
	ChangeWorkingDirectory("..");
}

void CFTPWorker::PrintWorkingDirectory(const char* pArgs)
{
	if (CheckLoggedIn())
		ReplyPath(TFTPStatus::PathCreated);
}

void CFTPWorker::List(const char* pArgs)
{
	ListFolder(pArgs, false);
}

void CFTPWorker::ListFileNames(const char* pArgs)
{
	ListFolder(pArgs, true);
}

// LIST (in Microsoft IIS's format) or NLST (the files' names) of the folder
// named after any options ("-la"), or of the current one. Each entry is
// sent as it is read, unsorted (clients sort): a big folder neither takes
// memory nor holds up the main loop (a yield after each).
void CFTPWorker::ListFolder(const char* pArgs, bool bNamesOnly)
{
	if (!CheckLoggedIn())
		return;

	while (*pArgs == '-')			// options: skipped
	{
		while (*pArgs && *pArgs != ' ')
			++pArgs;
		while (*pArgs == ' ')
			++pArgs;
	}

	CString Path;
	if (!Resolve(pArgs, Path))
	{
		SendStatus(TFTPStatus::FileNotFound, "No such folder.");
		return;
	}

	if (!SendStatus(TFTPStatus::FileStatusOk, "Command OK."))
		return;

	CSocket* pDataSocket = OpenDataConnection();
	if (pDataSocket == nullptr)
		return;

	char Buffer[TextBufferSize];
	char Date[9];
	char Time[8];
	bool bSuccess = true, bRead = true;

	auto SendEntry = [&](const char* pName, bool bFolder, u64 nSize, u16 nDate, u16 nTime) -> bool
	{
		int nLength;
		if (bNamesOnly)
		{
			if (bFolder)
				return true;
			nLength = snprintf(Buffer, sizeof(Buffer), "%s\r\n", pName);
		}
		else
		{
			FormatLastModifiedDate(nDate, Date, sizeof(Date));
			FormatLastModifiedTime(nTime, Time, sizeof(Time));
			if (bFolder)
				nLength = snprintf(Buffer, sizeof(Buffer), "%-9s %-13s %-14s %s\r\n", Date, Time, "<DIR>", pName);
			else
				nLength = snprintf(Buffer, sizeof(Buffer), "%-9s %-13s %14llu %s\r\n", Date, Time, (unsigned long long) nSize, pName);
		}

		CScheduler::Get()->Yield();
		{ CWithCard Card; }		// (only to wait: the folder is read on between these)
		return pDataSocket->Send(Buffer, nLength, 0) >= 0;
	};

	DIR Dir;
	if (Path.GetLength() == 0)		// the root: the volumes there are
	{
		for (const auto pVolume : VolumeNames)
		{
			char Volume[TextBufferSize];
			snprintf(Volume, sizeof(Volume), "%s:", pVolume);
			if (f_opendir(&Dir, Volume) != FR_OK)
				continue;
			f_closedir(&Dir);
			if (!(bSuccess = SendEntry(pVolume, true, 0, 0, 0)))
				break;
		}
	}
	else
	{
		FILINFO FileInfo;
		FRESULT Result = f_findfirst(&Dir, &FileInfo, Path, "*");
		while (Result == FR_OK && *FileInfo.fname)
		{
			if (!(bSuccess = SendEntry(FileInfo.fname, FileInfo.fattrib & AM_DIR, FileInfo.fsize,
						   FileInfo.fdate, FileInfo.ftime)))
				break;
			Result = f_findnext(&Dir, &FileInfo);
		}
		bRead = Result == FR_OK;
		f_closedir(&Dir);
	}

	delete pDataSocket;
	if (!bRead)			// (an empty list would say that the files are gone)
		SendStatus(TFTPStatus::ActionAborted, "No such folder, or it cannot be read.");
	else if (bSuccess)
		SendStatus(TFTPStatus::TransferComplete, "Transfer complete.");
	else
		SendStatus(TFTPStatus::DataConnectionFailed, "Transfer error.");
}

void CFTPWorker::RenameFrom(const char* pArgs)
{
	CString Path;
	if (!CheckLoggedIn() || !ResolveFile(pArgs, Path) || IsLocked(Path))
		return;

	if (IsProtected(Path))
	{
		SendStatus(TFTPStatus::FileNameNotAllowed, "Renaming this file is not allowed");
		return;
	}

	m_RenameFrom = Path;
	SendStatus(TFTPStatus::PendingFurtherInfo, "Requested file action pending further information.");
}

void CFTPWorker::RenameTo(const char* pArgs)
{
	if (!CheckLoggedIn())
		return;

	if (m_RenameFrom.GetLength() == 0)
	{
		SendStatus(TFTPStatus::BadCommandSequence, "Bad sequence of commands.");
		return;
	}

	CString DestPath;
	if (ResolveFile(pArgs, DestPath) && !IsLocked(DestPath))
	{
		// (f_rename drops the new name's volume: the file stayed on the
		// old one, under the new name)
		const size_t nVolume = strcspn(m_RenameFrom, ":") + 1;
		if (strncasecmp(m_RenameFrom, DestPath, nVolume) != 0)
			SendStatus(TFTPStatus::FileNameNotAllowed, "Only within one volume: copy it instead.");
		else if (f_rename(m_RenameFrom, DestPath) != FR_OK)
			SendStatus(TFTPStatus::FileNameNotAllowed, "File name not allowed.");
		else
		{
			md_fs_note('d', m_RenameFrom);
			md_fs_note('w', DestPath);
			SendStatus(TFTPStatus::FileActionOk, "File renamed.");
		}
	}

	m_RenameFrom = "";
}

// (kernels up to December 2026 rebooted here: tools/deploy.py)
void CFTPWorker::Bye(const char* pArgs)
{
	SendStatus(TFTPStatus::ClosingControl, "Goodbye.");
	delete m_pControlSocket;
	m_pControlSocket = nullptr;
}

void CFTPWorker::Site(const char* pArgs)
{
	if (!CheckLoggedIn())
		return;

	// SITE SYNC: the card in RAM written to the card, here and now: the main loop, and what it
	// plays, goes on, but for one that wants a file
	if (strcasecmp(pArgs, "SYNC") == 0)
	{
		const bool bOn = CRAMCard::IsOn();
		const unsigned nKB = CRAMCard::GetUnwritten();
		const char* pWhy = md_sdram_sync();
		CString Text;
		if (pWhy != nullptr)
			Text.Format("Not synced: %s.", pWhy);
		else if (bOn)
			Text.Format("Synced: %u KB written to the card.", nKB);
		else
			Text = "All is on the card: it is in use.";
		LOGNOTE("%s", static_cast<const char*>(Text));
		SendStatus(pWhy != nullptr ? TFTPStatus::FileNotFound : TFTPStatus::Success, Text);
		return;
	}

	// SITE REBOOT, or SITE REBOOT NORMAL (or another mode's name: the next
	// boot's mode, that boot only: bootmode.h)
	// (not 502: that is a server without SITE, to tools/deploy.py)
	CBootMode::TMode Mode = CBootMode::Unknown;
	bool bValid = strncasecmp(pArgs, "REBOOT", 6) == 0;
	if (bValid && pArgs[6] != '\0')
	{
		for (unsigned i = CBootMode::Normal; i < CBootMode::Unknown; i++)
		{
			if (pArgs[6] == ' ' && strcasecmp(pArgs + 7, CBootMode::GetName((CBootMode::TMode) i)) == 0)
				Mode = (CBootMode::TMode) i;
		}
		bValid = Mode != CBootMode::Unknown;
	}
	if (!bValid)
	{
		CString Names;
		for (unsigned i = CBootMode::Normal; i < CBootMode::Unknown; i++)
		{
			Names.Append(i == 0 ? "" : i + 1 < CBootMode::Unknown ? ", " : " or ");
			Names.Append(CBootMode::GetName((CBootMode::TMode) i));
		}
		CString Text;
		Text.Format("SITE SYNC, SITE REBOOT, or SITE REBOOT and a boot.mode: %s.", (const char *) Names);
		SendStatus(TFTPStatus::SyntaxError, Text);
		return;
	}

	SendStatus(TFTPStatus::Success, "Rebooting.");
	delete m_pControlSocket;
	m_pControlSocket = nullptr;
	// (by the main loop, once Lua has said goodbye on the network)
	CLuaEngine::Get()->RequestReboot(Mode);
}

void CFTPWorker::NoOp(const char* pArgs)
{
	SendStatus(TFTPStatus::Success, "Command OK.");
}

void CFTPWorker::Abort(const char* pArgs)
{
	SendStatus(TFTPStatus::TransferComplete, "Nothing is being transferred.");
}

// By its name only, in any folder (its short name, say, is not looked for)
bool CFTPWorker::IsProtected(const char* pPath) const
{
	return strcasecmp(FileName(pPath), FileName(m_pProtected)) == 0;
}

void CFTPWorker::FormatLastModifiedDate(u16 nDate, char* pOutBuffer, size_t nSize)
{
	// 2-digit year
	const u16 nYear = (1980 + (nDate >> 9)) % 100;
	u16 nMonth = (nDate >> 5) & 0x0F;
	u16 nDay = nDate & 0x1F;

	if (nMonth == 0)
		nMonth = 1;
	if (nDay == 0)
		nDay = 1;

	snprintf(pOutBuffer, nSize, "%02d-%02d-%02d", nMonth, nDay, nYear);
}

void CFTPWorker::FormatLastModifiedTime(u16 nDate, char* pOutBuffer, size_t nSize)
{
	u16 nHour = (nDate >> 11) & 0x1F;
	const u16 nMinute = (nDate >> 5) & 0x3F;
	const char* pSuffix = nHour < 12 ? "AM" : "PM";

	if (nHour == 0)
		nHour = 12;
	else if (nHour >= 12)
		nHour -= 12;

	snprintf(pOutBuffer, nSize, "%02d:%02d%s", nHour, nMinute, pSuffix);
}