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
// folders listed as they are read, a protected file named by lua/net.lua.

#include <circle/logger.h>
#include <circle/net/in.h>
#include <circle/net/error.h>
#include <circle/net/netsubsystem.h>
#include <circle/sched/scheduler.h>
#include <circle/timer.h>
#include <circle/startup.h>
#include <circle/util.h>
#include <fatfs/ff.h>
#include "bootguard.h"

#include <cstdio>
#include <cstring>

#include "ftpworker.h"
#include "luaapi.h"

// Use a per-instance name for the log macros
#define From m_LogName

constexpr u16 PassivePortBase = 9000;
constexpr u8 PassivePorts = 16;		// PASV uses 9000 to 9015 in turn
constexpr size_t TextBufferSize = 512;
// A client silent for this long is dropped; so is one that takes no data
// for this long (TCP's Send waits for ever otherwise: FTP, one session at a
// time, was gone until a reboot)
constexpr unsigned int SocketTimeout = 60;
// Not logged in this long after connecting: closed (the one session would
// otherwise be held by anyone who connects and keeps sending)
constexpr unsigned int LoginTimeout = 30;
constexpr unsigned int NumRetries = 3;
// A passive data connection the client does not open in this time is given
// up (each of the NumRetries tries): else the worker waited for ever
constexpr unsigned int AcceptTimeout = 10;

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
	{ "BYE",	&CFTPWorker::Bye			},
	{ "QUIT",	&CFTPWorker::Bye			},
	{ "NOOP",	&CFTPWorker::NoOp			},
};

u8 CFTPWorker::s_nInstanceCount = 0;
u8 CFTPWorker::s_nNextPassivePort = 0;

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

CFTPWorker::CFTPWorker(CSocket* pControlSocket, const char* pExpectedUser, const char* pExpectedPassword,
		       const char* pProtected, CmDNSPublisher* pMDNSPublisher, const char* pHostname)
	: CTask(TASK_STACK_SIZE),
	  m_LogName(),
	  m_pExpectedUser(pExpectedUser),
	  m_pExpectedPassword(pExpectedPassword),
	  m_pProtected(pProtected),
	  m_pControlSocket(pControlSocket),
	  m_pDataSocket(nullptr),
	  m_nDataSocketPort(0),
	  m_DataSocketIPAddress(),
	  m_nLine(0),
	  m_bLineTooLong(false),
	  m_User(),
	  m_Password(),
	  m_TransferMode(TTransferMode::Active),
	  m_Folder(),
	  m_RenameFrom(),
	  m_pmDNSPublisher(pMDNSPublisher),
	  m_pHostname(pHostname)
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
		const int nReceiveBytes = m_pControlSocket->Receive(m_ControlBuffer, sizeof(m_ControlBuffer), MSG_DONTWAIT);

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

CSocket* CFTPWorker::OpenDataConnection()
{
	CSocket* pDataSocket = nullptr;
	u8 nRetries = NumRetries;

	while (pDataSocket == nullptr && nRetries > 0)
	{
		// Active: Create new socket and connect to client
		if (m_TransferMode == TTransferMode::Active)
		{
			CNetSubSystem* const pNet = CNetSubSystem::Get();
			pDataSocket = new CSocket(pNet, IPPROTO_TCP);

			if (pDataSocket->Connect(m_DataSocketIPAddress, m_nDataSocketPort) < 0)
			{
				// (one reply to the command, after the last try: below)
				delete pDataSocket;
				pDataSocket = nullptr;
			}
		}

		// Passive: Use previously-created socket and accept connection from client
		else if (m_TransferMode == TTransferMode::Passive && m_pDataSocket != nullptr)
		{
			CIPAddress ClientIPAddress;
			u16 nClientPort;
			pDataSocket = m_pDataSocket->AcceptWithTimeout(&ClientIPAddress, &nClientPort, AcceptTimeout * 1000000);
		}

		--nRetries;
	}

	if (pDataSocket == nullptr)
	{
		LOGNOTE("Unable to open data socket after %d attempts", NumRetries);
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
	const char* pLast = pArgs ? strrchr(pArgs, '/') : nullptr;
	pLast = pLast ? pLast + 1 : (pArgs ? pArgs : "");
	const bool bFolder = *pLast == '\0' || strcmp(pLast, ".") == 0 || strcmp(pLast, "..") == 0;

	if (!bFolder && Resolve(pArgs, rPath) && rPath.GetLength() > 0
	    && static_cast<const char*>(rPath)[rPath.GetLength() - 1] != '/')
		return true;

	SendStatus(TFTPStatus::FileNotFound, "No such file.");
	return false;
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

	CloseDataListener();
	m_TransferMode = TTransferMode::Active;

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
	if (memcmp(PortBytes, m_pControlSocket->GetForeignIP(), IP_ADDRESS_SIZE) != 0)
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
	m_nDataSocketPort = PassivePortBase + s_nNextPassivePort;
	s_nNextPassivePort = (s_nNextPassivePort + 1) % PassivePorts;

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
		if (f_read(&File, m_DataBuffer, sizeof(m_DataBuffer), &nBytesRead) != FR_OK)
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

void CFTPWorker::Store(const char* pArgs)
{
	CString Path;
	if (!CheckLoggedIn() || !ResolveFile(pArgs, Path))
		return;

	// The upload goes to NAME.part, which takes the file's place only when
	// all of it has come (as NAME.old meanwhile, which lua/datafile.lua
	// puts back if a power cut leaves only it): a transfer that fails or is
	// never opened leaves the file as it was
	// (a name of FatFs's 255 characters has no room for ".part": NET-14)
	const char *pName = strrchr(Path, '/');
	pName = pName ? pName + 1 : static_cast<const char*>(Path);
	if (strlen(pName) > FF_MAX_LFN - 5)
	{
		SendStatus(TFTPStatus::FileNameNotAllowed, "Name too long: 250 characters at most.");
		return;
	}

	FIL File;
	CString PartPath, OldPath;
	PartPath.Format("%s.part", static_cast<const char*>(Path));
	OldPath.Format("%s.old", static_cast<const char*>(Path));

	// Not over a folder: it would be renamed NAME.old and the file put in
	// its place (SD:/performance, with every bank, gone from the synth)
	FILINFO Info;
	if (f_stat(Path, &Info) == FR_OK && (Info.fattrib & AM_DIR))
	{
		SendStatus(TFTPStatus::FileNameNotAllowed, "A folder of that name exists.");
		return;
	}

	if (f_open(&File, PartPath, FA_CREATE_ALWAYS | FA_WRITE) != FR_OK)
	{
		SendStatus(TFTPStatus::FileActionNotTaken, "Could not open file for writing.");
		return;
	}

	if (!SendStatus(TFTPStatus::FileStatusOk, "Command OK."))
	{
		f_close(&File);
		f_unlink(PartPath);
		return;
	}

	CSocket* pDataSocket = OpenDataConnection();
	if (pDataSocket == nullptr)
	{
		f_close(&File);
		f_unlink(PartPath);
		return;
	}

	bool bSuccess = true;
	size_t nBuffered = 0;		// in m_WriteBuffer, not yet written

	auto WriteBuffered = [&]() -> bool
	{
		UINT nWritten;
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
	if (f_close(&File) != FR_OK)
	{
		LOGERR("Close FAILED");
		bSuccess = false;
	}

	if (bSuccess)
	{
		const bool bExists = f_stat(Path, &Info) == FR_OK;
		f_unlink(OldPath);
		if (   (bExists && f_rename(Path, OldPath) != FR_OK)
		    || f_rename(PartPath, Path) != FR_OK)
		{
			LOGERR("Could not replace %s", static_cast<const char*>(Path));
			if (bExists && f_stat(Path, &Info) != FR_OK)
				f_rename(OldPath, Path);
			bSuccess = false;
		}
		else if (bExists)
			f_unlink(OldPath);
	}
	if (!bSuccess)
		f_unlink(PartPath);

	if (bSuccess)
	{
		md_fs_note('w', Path);		// (Lua: lua/live.lua)
		SendStatus(TFTPStatus::TransferComplete, "Transfer complete.");
	}
	else
		SendStatus(TFTPStatus::ActionAborted, "File action aborted, local error.");
}

void CFTPWorker::RecoverUploads(const char* pFolder)
{
	DIR Dir;
	FILINFO Entry;
	if (f_opendir(&Dir, pFolder) != FR_OK)
		return;

	const size_t nFolder = strlen(pFolder);
	const bool bSlash = nFolder > 0 && pFolder[nFolder - 1] == '/';
	char Name[FF_LFN_BUF + 1], Path[FF_LFN_BUF + 8], Other[FF_LFN_BUF + 8];
	unsigned nRestored = 0, nRemoved = 0;
	while (f_readdir(&Dir, &Entry) == FR_OK && Entry.fname[0] != '\0')
	{
		if (Entry.fattrib & AM_DIR)
			continue;
		const size_t nLength = strlen(Entry.fname);
		size_t nSuffix = 0;
		if (nLength > 4 && strcasecmp(Entry.fname + nLength - 4, ".old") == 0)
			nSuffix = 4;
		else if (nLength > 5 && strcasecmp(Entry.fname + nLength - 5, ".part") == 0)
			nSuffix = 5;
		if (nSuffix == 0 || nFolder + nLength + 2 > sizeof Path)
			continue;

		memcpy(Name, Entry.fname, nLength - nSuffix);
		Name[nLength - nSuffix] = '\0';
		snprintf(Path, sizeof Path, "%s%s%s", pFolder, bSlash ? "" : "/", Name);
		snprintf(Other, sizeof Other, "%s%s%s", pFolder, bSlash ? "" : "/", Entry.fname);
		FILINFO Info;
		const bool bThere = f_stat(Path, &Info) == FR_OK;
		if (nSuffix == 4 && !bThere)
		{
			if (f_rename(Other, Path) == FR_OK)
			{
				CLogger::Get()->Write("ftpd", LogWarning,
					"%s put back (an upload a power cut stopped)", Path);
				nRestored++;
			}
		}
		else if (nSuffix == 5 && bThere)
		{
			if (f_unlink(Other) == FR_OK)
				nRemoved++;
		}
	}
	f_closedir(&Dir);
	if (nRemoved > 0)
		CLogger::Get()->Write("ftpd", LogNotice,
			"%u uploads cut short removed from %s", nRemoved, pFolder);
	(void) nRestored;
}

void CFTPWorker::Delete(const char* pArgs)
{
	CString Path;
	if (!CheckLoggedIn() || !ResolveFile(pArgs, Path))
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
	if (!CheckLoggedIn() || !ResolveFile(pArgs, Path))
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
	bool bSuccess = true;

	auto SendEntry = [&](const char* pName, bool bFolder, u32 nSize, u16 nDate, u16 nTime) -> bool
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
				nLength = snprintf(Buffer, sizeof(Buffer), "%-9s %-13s %14u %s\r\n", Date, Time, (unsigned) nSize, pName);
		}

		CScheduler::Get()->Yield();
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
		f_closedir(&Dir);
	}

	delete pDataSocket;
	if (bSuccess)
		SendStatus(TFTPStatus::TransferComplete, "Transfer complete.");
	else
		SendStatus(TFTPStatus::DataConnectionFailed, "Transfer error.");
}

void CFTPWorker::RenameFrom(const char* pArgs)
{
	CString Path;
	if (!CheckLoggedIn() || !ResolveFile(pArgs, Path))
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
	if (ResolveFile(pArgs, DestPath))
	{
		if (f_rename(m_RenameFrom, DestPath) != FR_OK)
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

void CFTPWorker::Bye(const char* pArgs)
{
	if (!LoggedIn())
	{
		SendStatus(TFTPStatus::ClosingControl, "Goodbye.");
		delete m_pControlSocket;
		m_pControlSocket = nullptr;
		return;
	}

	SendStatus(TFTPStatus::ClosingControl, "Goodbye. Rebooting");
	delete m_pControlSocket;
	m_pControlSocket = nullptr;

	// Unpublish the mDNS services: every one (under whatever name
	// lua/net.lua chose: NET-8)
	if (m_pmDNSPublisher)
	{
		m_pmDNSPublisher->UnpublishAll();
	}

	// Non-blocking 2 second delay before reboot
	CTimer* const pTimer = CTimer::Get();
	unsigned int start = pTimer->GetTicks();
	while ((pTimer->GetTicks() - start) < 2 * HZ) {
		CScheduler::Get()->Yield();
	}

	// Reboot the system if the user disconnects in order to apply any changes made
	CBootGuard::Clean ();		// (on purpose: not a boot that failed)
	reboot();
}

void CFTPWorker::NoOp(const char* pArgs)
{
	SendStatus(TFTPStatus::Success, "Command OK.");
}

// The protected file (m_pProtected's name: wpa_supplicant.conf, with the
// Wi-Fi password), in any folder, is never read nor renamed, by any name
// FatFs takes for it: its short name (WPA_SU~1.CON), or with dots or spaces
// after it. So the file a path names is compared with that folder's
// protected file by their short names (unique in a folder). pPath is as
// Resolve gives it: its last name is the file's.
bool CFTPWorker::IsProtected(const char* pPath) const
{
	const char* pProtected = m_pProtected;
	for (const char* p = m_pProtected; *p; ++p)
		if (*p == '/' || *p == '\\' || *p == ':')
			pProtected = p + 1;
	const size_t nProtected = strlen(pProtected);
	if (nProtected == 0)
		return false;

	const char* pName = strrchr(pPath, '/');
	if (!pName)
		return false;
	++pName;

	char Sibling[FF_LFN_BUF + 1];		// (Circle's Format has no %.*s)
	const size_t nDir = pName - pPath;
	if (nDir + nProtected + 1 > sizeof Sibling)
		return true;			// (no such path)
	memcpy(Sibling, pPath, nDir);
	memcpy(Sibling + nDir, pProtected, nProtected + 1);

	FILINFO Info, ProtectedInfo;
	if (   f_stat(pPath, &Info) == FR_OK
	    && f_stat(Sibling, &ProtectedInfo) == FR_OK
	    && Info.fsize == ProtectedInfo.fsize && Info.fdate == ProtectedInfo.fdate
	    && Info.ftime == ProtectedInfo.ftime
	    && (   strcasecmp(Info.altname, ProtectedInfo.altname) == 0
		|| strcasecmp(Info.fname, ProtectedInfo.altname) == 0))
		return true;		// (looked up by its short name, FatFs may give that as fname)

	// The name, or its copies an upload leaves if the power is cut (NAME.old,
	// NAME.part), without the dots and spaces at its end. The file's long
	// name too, if it is there (asked for by a short name: WPA_SU~2.OLD)
	auto Matches = [pProtected, nProtected](const char* pGiven) -> bool
	{
		size_t nLength = strlen(pGiven);
		while (nLength > 0 && (pGiven[nLength - 1] == '.' || pGiven[nLength - 1] == ' '))
			--nLength;
		if (nLength < nProtected || strncasecmp(pGiven, pProtected, nProtected) != 0)
			return false;
		const char* pRest = pGiven + nProtected;
		const size_t nRest = nLength - nProtected;
		return    nRest == 0
		       || (nRest == 4 && strncasecmp(pRest, ".old", 4) == 0)
		       || (nRest == 5 && strncasecmp(pRest, ".part", 5) == 0);
	};
	if (Matches(pName))
		return true;
	// (by a short name, f_stat may give the short name back: the folder's
	// entry with this short or long name, by its long name)
	char Folder[FF_LFN_BUF + 1];
	size_t nFolder = pName - pPath > 1 ? pName - pPath - 1 : 1;
	if (nFolder > 0 && pPath[nFolder - 1] == ':')
		++nFolder;			// (the root: "SD:/")
	if (nFolder >= sizeof Folder)
		return true;			// (no such path)
	memcpy(Folder, pPath, nFolder);
	Folder[nFolder] = '\0';
	DIR Dir;
	FILINFO Entry;
	bool bProtected = false;
	if (f_opendir(&Dir, Folder) == FR_OK)
	{
		while (f_readdir(&Dir, &Entry) == FR_OK && Entry.fname[0] != '\0')
		{
			if (   strcasecmp(Entry.fname, pName) == 0
			    || strcasecmp(Entry.altname, pName) == 0)
			{
				bProtected = Matches(Entry.fname);
				break;
			}
		}
		f_closedir(&Dir);
	}
	return bProtected;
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