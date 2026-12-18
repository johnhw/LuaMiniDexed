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

//#define FTPDAEMON_DEBUG

#include <circle/logger.h>
#include <circle/net/in.h>
#include <circle/net/netsubsystem.h>
#include <circle/sched/scheduler.h>
#include <circle/timer.h>
#include <circle/startup.h>
#include <fatfs/ff.h>

#include <cstdio>
#include <cstring>

#include "ftpworker.h"
#include "utility.h"
#include "luaapi.h"

// Use a per-instance name for the log macros
#define From m_LogName

constexpr u16 PassivePortBase = 9000;
constexpr u8 PassivePorts = 16;		// PASV uses 9000 to 9015 in turn
constexpr size_t TextBufferSize = 512;
constexpr unsigned int SocketTimeout = 60;
constexpr unsigned int NumRetries = 3;
// A passive data connection the client does not open in this time is given
// up (each of the NumRetries tries): else the worker waited for ever
constexpr unsigned int AcceptTimeout = 10;

#ifndef MT32_PI_VERSION
#define MT32_PI_VERSION "(version unknown)"
#endif

const char MOTDBanner[] = "Welcome to the MiniDexed " MT32_PI_VERSION " embedded FTP server!";
const char* exclude_filename = "wpa_supplicant.conf";

enum class TDirectoryListEntryType
{
	File,
	Directory,
};

struct TDirectoryListEntry
{
	char Name[FF_LFN_BUF + 1];
	TDirectoryListEntryType Type;
	u32 nSize;
	u16 nLastModifedDate;
	u16 nLastModifedTime;
};

using TCommandHandler = bool (CFTPWorker::*)(const char* pArgs);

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
// TODO: Share with soundfontmanager.cpp
const char* const VolumeNames[] = { FF_VOLUME_STRS };

bool ValidateVolumeName(const char* pVolumeName)
{
	for (const auto pName : VolumeNames)
	{
		if (strcasecmp(pName, pVolumeName) == 0)
			return true;
	}

	return false;
}

// Comparator for sorting directory listings
inline bool DirectoryCaseInsensitiveAscending(const TDirectoryListEntry& EntryA, const TDirectoryListEntry& EntryB)
{
	// Directories first in ascending order
	if (EntryA.Type != EntryB.Type)
		return EntryA.Type == TDirectoryListEntryType::Directory;

	return strncasecmp(EntryA.Name, EntryB.Name, sizeof(TDirectoryListEntry::Name)) < 0;
}


CFTPWorker::CFTPWorker(CSocket* pControlSocket, const char* pExpectedUser, const char* pExpectedPassword, CmDNSPublisher* pMDNSPublisher, const char* pHostname)
	: CTask(TASK_STACK_SIZE),
	  m_LogName(),
	  m_pExpectedUser(pExpectedUser),
	  m_pExpectedPassword(pExpectedPassword),
	  m_pControlSocket(pControlSocket),
	  m_pDataSocket(nullptr),
	  m_nDataSocketPort(0),
	  m_DataSocketIPAddress(),
	  m_CommandBuffer{'\0'},
	  m_DataBuffer{0},
	  m_User(),
	  m_Password(),
	  m_DataType(TDataType::ASCII),
	  m_TransferMode(TTransferMode::Active),
	  m_CurrentPath(),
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

	if (!SendStatus(TFTPStatus::ReadyForNewUser, MOTDBanner))
		return;

	CTimer* const pTimer = CTimer::Get();
	unsigned int nTimeout = pTimer->GetTicks();

	while (m_pControlSocket)
	{
		// Block while waiting to receive
#ifdef FTPDAEMON_DEBUG
		LOGDBG("Waiting for command");
#endif
		const int nReceiveBytes = m_pControlSocket->Receive(m_CommandBuffer, sizeof(m_CommandBuffer), MSG_DONTWAIT);

		if (nReceiveBytes == 0)
		{
			if (pTimer->GetTicks() - nTimeout >= SocketTimeout * HZ)
			{
				LOGERR("Socket timed out");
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

		// The command without its line end. (It was cut 2 bytes short
		// whatever came: a 1-byte packet wrote before the buffer.)
		size_t nCommand = static_cast<size_t>(nReceiveBytes);
		if (nCommand >= sizeof m_CommandBuffer)
			nCommand = sizeof m_CommandBuffer - 1;
		while (nCommand > 0 && (m_CommandBuffer[nCommand - 1] == '\r'
					|| m_CommandBuffer[nCommand - 1] == '\n'))
			nCommand--;
		m_CommandBuffer[nCommand] = '\0';

#ifdef FTPDAEMON_DEBUG
		const u8* pIPAddress = m_pControlSocket->GetForeignIP();
		LOGDBG("<-- Received %d bytes from %d.%d.%d.%d: '%s'", nReceiveBytes, pIPAddress[0], pIPAddress[1], pIPAddress[2], pIPAddress[3], m_CommandBuffer);
#endif

		char* pSavePtr;
		char* pToken = strtok_r(m_CommandBuffer, " \r\n", &pSavePtr);

		if (!pToken)
		{
			LOGERR("String tokenization error (received: '%s')", m_CommandBuffer);
			continue;
		}

		TCommandHandler pHandler = nullptr;
		for (size_t i = 0; i < Utility::ArraySize(Commands); ++i)
		{
			if (strcasecmp(pToken, Commands[i].pCmdStr) == 0)
			{
				pHandler = Commands[i].pHandler;
				break;
			}
		}

		if (pHandler)
		{
			// (strtok_r leaves no rest after a command at the very end:
			// its argument is then empty, not a null pointer)
			static char Empty[1] = "";
			(this->*pHandler)(pSavePtr ? pSavePtr : Empty);

			// A passive listener serves one transfer, whether it was used
			// or not: a client connects to it before it sends the command,
			// so one left open after a failed RETR (a missing file) keeps
			// that connection queued, and a few of them fill its backlog
			if (pHandler == &CFTPWorker::Retrieve || pHandler == &CFTPWorker::Store
			    || pHandler == &CFTPWorker::List || pHandler == &CFTPWorker::ListFileNames)
				CloseDataListener();
		}
		else
			SendStatus(TFTPStatus::CommandNotImplemented, "Command not implemented.");

		nTimeout = pTimer->GetTicks();
	}

	LOGNOTE("Worker task %d shutting down", nWorkerNumber);

	delete m_pControlSocket;
	m_pControlSocket = nullptr;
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

			if (pDataSocket == nullptr)
			{
				SendStatus(TFTPStatus::DataConnectionFailed, "Could not open socket.");
				return nullptr;
			}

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
		LOGERR("Unable to open data socket after %d attempts", NumRetries);
		SendStatus(TFTPStatus::DataConnectionFailed, "Couldn't open data connection.");
	}

	return pDataSocket;
}

bool CFTPWorker::SendStatus(TFTPStatus StatusCode, const char* pMessage)
{
	assert(m_pControlSocket != nullptr);

	const int nLength = snprintf(m_CommandBuffer, sizeof(m_CommandBuffer), "%d %s\r\n", StatusCode, pMessage);
	if (m_pControlSocket->Send(m_CommandBuffer, nLength, 0) < 0)
	{
		LOGERR("Failed to send status");
		return false;
	}
#ifdef FTPDAEMON_DEBUG
	else
	{
		m_CommandBuffer[nLength - 2] = '\0';
		LOGDBG("--> Sent: '%s'", m_CommandBuffer);
	}
#endif

	return true;
}

bool CFTPWorker::CheckLoggedIn()
{
#ifdef FTPDAEMON_DEBUG
	LOGDBG("Username compare: expected '%s', actual '%s'", static_cast<const char*>(m_pExpectedUser), static_cast<const char*>(m_User));
	LOGDBG("Password compare: expected '%s', actual '%s'", static_cast<const char*>(m_pExpectedPassword),  static_cast<const char*>(m_Password));
#endif

	if (m_User.Compare(m_pExpectedUser) == 0 && m_Password.Compare(m_pExpectedPassword) == 0)
		return true;

	SendStatus(TFTPStatus::NotLoggedIn, "Not logged in.");
	return false;
}

CString CFTPWorker::RealPath(const char* pInBuffer) const
{
	assert(pInBuffer != nullptr);

	CString Path;
	const bool bAbsolute = pInBuffer[0] == '/';

	if (bAbsolute)
	{
		char Buffer[TextBufferSize];
		FTPPathToFatFsPath(pInBuffer, Buffer, sizeof(Buffer));
		Path = Buffer;
	}
	else
		Path.Format("%s/%s", static_cast<const char*>(m_CurrentPath), pInBuffer);

	return Path;
}

// The FatFs path LIST or NLST lists: their argument (a folder), after any
// options ("-la"), or the current folder; "" for the volumes
CString CFTPWorker::ListPath(const char* pArgs) const
{
	while (*pArgs == '-')			// options: skipped
	{
		while (*pArgs && *pArgs != ' ')
			++pArgs;
		while (*pArgs == ' ')
			++pArgs;
	}

	if (*pArgs == '\0')
		return m_CurrentPath;

	if (strcmp(pArgs, "/") == 0)
		return CString("");

	if (pArgs[0] != '/' && m_CurrentPath.GetLength() == 0)
	{
		CString Absolute;		// (in the volume list: a volume)
		Absolute.Format("/%s", pArgs);
		return RealPath(Absolute);
	}

	return RealPath(pArgs);
}

// pPath: a FatFs path, or "" for the volumes
const TDirectoryListEntry* CFTPWorker::BuildDirectoryList(const char* pPath, size_t& nOutEntries) const
{
	DIR Dir;
	FILINFO FileInfo;
	FRESULT Result;

	TDirectoryListEntry* pEntries = nullptr;
	nOutEntries = 0;

	// Volume list
	if (*pPath == '\0')
	{
		constexpr size_t nVolumes = Utility::ArraySize(VolumeNames);
		bool VolumesAvailable[nVolumes] = { false };

		for (size_t i = 0; i < nVolumes; ++i)
		{
			char VolumeName[6];
			strncpy(VolumeName, VolumeNames[i], sizeof(VolumeName) - 1);
			strcat(VolumeName, ":");

			// Returns FR_
			if ((Result = f_opendir(&Dir, VolumeName)) == FR_OK)
			{
				f_closedir(&Dir);
				VolumesAvailable[i] = true;
				++nOutEntries;
			}
		}

		pEntries = new TDirectoryListEntry[nOutEntries];

		size_t nCurrentEntry = 0;
		for (size_t i = 0; i < nVolumes && nCurrentEntry < nOutEntries; ++i)
		{
			if (VolumesAvailable[i])
			{
				TDirectoryListEntry& Entry = pEntries[nCurrentEntry++];
				strncpy(Entry.Name, VolumeNames[i], sizeof(Entry.Name));
				Entry.Type = TDirectoryListEntryType::Directory;
				Entry.nSize = 0;
				Entry.nLastModifedDate = 0;
				Entry.nLastModifedTime = 0;
			}
		}

		return pEntries;
	}

	// Directory list
	Result = f_findfirst(&Dir, &FileInfo, pPath, "*");
	if (Result == FR_OK && *FileInfo.fname)
	{
		// Count how many entries we need
		do
		{
			++nOutEntries;
			Result = f_findnext(&Dir, &FileInfo);
		} while (Result == FR_OK && *FileInfo.fname);

		f_closedir(&Dir);

		if (nOutEntries && (pEntries = new TDirectoryListEntry[nOutEntries]))
		{
			size_t nCurrentEntry = 0;
			// (the folder may have changed since it was counted: Lua
			// writes to the card while FTP runs)
			Result = f_findfirst(&Dir, &FileInfo, pPath, "*");
			while (Result == FR_OK && *FileInfo.fname && nCurrentEntry < nOutEntries)
			{
				TDirectoryListEntry& Entry = pEntries[nCurrentEntry++];
				strncpy(Entry.Name, FileInfo.fname, sizeof(Entry.Name));

				if (FileInfo.fattrib & AM_DIR)
				{
					Entry.Type = TDirectoryListEntryType::Directory;
					Entry.nSize = 0;
				}
				else
				{
					Entry.Type = TDirectoryListEntryType::File;
					Entry.nSize = FileInfo.fsize;
				}

				Entry.nLastModifedDate = FileInfo.fdate;
				Entry.nLastModifedTime = FileInfo.ftime;

				Result = f_findnext(&Dir, &FileInfo);
			}

			f_closedir(&Dir);

			nOutEntries = nCurrentEntry;
			if (nOutEntries > 1)
				Utility::QSort(pEntries, DirectoryCaseInsensitiveAscending, 0, nOutEntries - 1);
		}
	}

	return pEntries;
}

bool CFTPWorker::System(const char* pArgs)
{
	// Some FTP clients (e.g. Directory Opus) will only attempt to parse LIST responses as IIS/DOS-style if we pretend to be Windows NT
	SendStatus(TFTPStatus::SystemType, "Windows_NT");
	return true;
}

bool CFTPWorker::Username(const char* pArgs)
{
	m_User = pArgs;
	char Buffer[TextBufferSize];
	snprintf(Buffer, sizeof(Buffer), "Password required for '%s'.", static_cast<const char*>(m_User));
	SendStatus(TFTPStatus::PasswordRequired, Buffer);
	return true;
}

bool CFTPWorker::Port(const char* pArgs)
{
	if (!CheckLoggedIn())
		return false;

	char Buffer[TextBufferSize];
	strncpy(Buffer, pArgs, sizeof(Buffer) - 1);
	Buffer[sizeof(Buffer) - 1] = '\0';

	if (m_pDataSocket != nullptr)
	{
		delete m_pDataSocket;
		m_pDataSocket = nullptr;
	}

	m_TransferMode = TTransferMode::Active;

	// TODO: PORT IP Address should match original IP address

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
		return false;
	}

	m_DataSocketIPAddress.Set(PortBytes);
	m_nDataSocketPort = (PortBytes[4] << 8) + PortBytes[5];

#ifdef FTPDAEMON_DEBUG
	CString IPAddressString;
	m_DataSocketIPAddress.Format(&IPAddressString);
	LOGDBG("PORT set to: %s:%d", static_cast<const char*>(IPAddressString), m_nDataSocketPort);
#endif

	SendStatus(TFTPStatus::Success, "Command OK.");
	return true;
}

bool CFTPWorker::Passive(const char* pArgs)
{
	if (!CheckLoggedIn())
		return false;

	// A new listener for each PASV (on the next port, so it is not bound
	// again at once), which drops any connection queued on the last one
	CloseDataListener();
	{
		m_TransferMode = TTransferMode::Passive;
		m_nDataSocketPort = PassivePortBase + s_nNextPassivePort;
		s_nNextPassivePort = (s_nNextPassivePort + 1) % PassivePorts;

		CNetSubSystem* const pNet = CNetSubSystem::Get();
		m_pDataSocket = new CSocket(pNet, IPPROTO_TCP);

		if (m_pDataSocket == nullptr)
		{
			SendStatus(TFTPStatus::ServiceNotAvailable, "Failed to open port for passive mode.");
			return false;
		}

		if (m_pDataSocket->Bind(m_nDataSocketPort) < 0)
		{
			SendStatus(TFTPStatus::DataConnectionFailed, "Could not bind to data port.");
			delete m_pDataSocket;
			m_pDataSocket = nullptr;
			return false;
		}

		if (m_pDataSocket->Listen() < 0)
		{
			SendStatus(TFTPStatus::DataConnectionFailed, "Could not listen on data port.");
			delete m_pDataSocket;
			m_pDataSocket = nullptr;
			return false;
		}
	}

	u8 IPAddress[IP_ADDRESS_SIZE];
	CNetSubSystem::Get()->GetConfig()->GetIPAddress()->CopyTo(IPAddress);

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
	return true;
}

bool CFTPWorker::Password(const char* pArgs)
{
	if (m_User.GetLength() == 0)
	{
		SendStatus(TFTPStatus::AccountRequired, "Need account for login.");
		return false;
	}

	m_Password = pArgs;

	if (!CheckLoggedIn())
		return false;

	SendStatus(TFTPStatus::UserLoggedIn, "User logged in.");
	return true;
}

bool CFTPWorker::Type(const char* pArgs)
{
	if (!CheckLoggedIn())
		return false;

	if (strcasecmp(pArgs, "A") == 0)
	{
		m_DataType = TDataType::ASCII;
		SendStatus(TFTPStatus::Success, "Type set to ASCII.");
		return true;
	}

	if (strcasecmp(pArgs, "I") == 0)
	{
		m_DataType = TDataType::Binary;
		SendStatus(TFTPStatus::Success, "Type set to binary.");
		return true;
	}

	SendStatus(TFTPStatus::SyntaxError, "Syntax error.");
	return false;
}

bool CFTPWorker::Retrieve(const char* pArgs)
{
	if (!CheckLoggedIn())
		return false;

	FIL File;
	CString Path = RealPath(pArgs);

	if (IsProtected(Path))
	{
		SendStatus(TFTPStatus::FileNameNotAllowed, "Reading this file is not allowed");
		return false;
	}

	if (f_open(&File, Path, FA_READ) != FR_OK)
	{
		SendStatus(TFTPStatus::FileActionNotTaken, "Could not open file for reading.");
		return false;
	}

	if (!SendStatus(TFTPStatus::FileStatusOk, "Command OK."))
	{
		f_close(&File);
		return false;
	}

	CSocket* pDataSocket = OpenDataConnection();
	if (pDataSocket == nullptr)
	{
		f_close(&File);
		return false;
	}

	size_t nSize = f_size(&File);
	size_t nSent = 0;

	while (nSent < nSize)
	{
		UINT nBytesRead;
#ifdef FTPDAEMON_DEBUG
		LOGDBG("Sending data");
#endif
		if (f_read(&File, m_DataBuffer, sizeof(m_DataBuffer), &nBytesRead) != FR_OK || pDataSocket->Send(m_DataBuffer, nBytesRead, 0) < 0)
		{
			delete pDataSocket;
			f_close(&File);
			SendStatus(TFTPStatus::ActionAborted, "File action aborted, local error.");
			return false;
		}

		nSent += nBytesRead;
		assert(nSent <= nSize);
	}

	delete pDataSocket;
	f_close(&File);
	SendStatus(TFTPStatus::TransferComplete, "Transfer complete.");

	return false;
}

bool CFTPWorker::Store(const char* pArgs)
{
	if (!CheckLoggedIn())
		return false;

	// The upload goes to NAME.part, which takes the file's place only when
	// all of it has come (as NAME.old meanwhile, which lua/datafile.lua
	// puts back if a power cut leaves only it): a transfer that fails or is
	// never opened leaves the file as it was
	FIL File;
	CString Path = RealPath(pArgs);
	CString PartPath, OldPath;
	PartPath.Format("%s.part", static_cast<const char*>(Path));
	OldPath.Format("%s.old", static_cast<const char*>(Path));

	// Not over a folder: it would be renamed NAME.old and the file put in
	// its place (SD:/performance, with every bank, gone from the synth)
	FILINFO Info;
	if (f_stat(Path, &Info) == FR_OK && (Info.fattrib & AM_DIR))
	{
		SendStatus(TFTPStatus::FileNameNotAllowed, "A folder of that name exists.");
		return false;
	}

	if (f_open(&File, PartPath, FA_CREATE_ALWAYS | FA_WRITE) != FR_OK)
	{
		SendStatus(TFTPStatus::FileActionNotTaken, "Could not open file for writing.");
		return false;
	}

	if (!SendStatus(TFTPStatus::FileStatusOk, "Command OK."))
	{
		f_close(&File);
		f_unlink(PartPath);
		return false;
	}

	CSocket* pDataSocket = OpenDataConnection();
	if (pDataSocket == nullptr)
	{
		f_close(&File);
		f_unlink(PartPath);
		return false;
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
#ifdef FTPDAEMON_DEBUG
		LOGDBG("Waiting to receive");
#endif
		int nReceiveResult = pDataSocket->Receive(m_DataBuffer, sizeof(m_DataBuffer), MSG_DONTWAIT);

		if (nReceiveResult == 0)
		{
			if (pTimer->GetTicks() - nTimeout >= SocketTimeout * HZ)
			{
				LOGERR("Socket timed out");
				bSuccess = false;
				break;
			}
			CScheduler::Get()->Yield();
			continue;
		}

		// All done
		if (nReceiveResult < 0)
		{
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

#ifdef FTPDAEMON_DEBUG
	LOGDBG("Closing socket/file");
#endif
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

	return true;
}

bool CFTPWorker::Delete(const char* pArgs)
{
	if (!CheckLoggedIn())
		return false;

	CString Path = RealPath(pArgs);

	if (f_unlink(Path) != FR_OK)
		SendStatus(TFTPStatus::FileActionNotTaken, "File was not deleted.");
	else
	{
		md_fs_note('d', Path);
		SendStatus(TFTPStatus::FileActionOk, "File deleted.");
	}

	return true;
}

bool CFTPWorker::MakeDirectory(const char* pArgs)
{
	if (!CheckLoggedIn())
		return false;

	CString Path = RealPath(pArgs);

	if (f_mkdir(Path) != FR_OK)
		SendStatus(TFTPStatus::FileActionNotTaken, "Directory creation failed.");
	else
	{
		char Buffer[TextBufferSize];
		FatFsPathToFTPPath(Path, Buffer, sizeof(Buffer));
		CString Message;
		Message.Format("%s directory created.", Buffer);
		SendStatus(TFTPStatus::PathCreated, Message);
	}

	return true;
}

bool CFTPWorker::ChangeWorkingDirectory(const char* pArgs)
{
	if (!CheckLoggedIn())
		return false;

	char Buffer[TextBufferSize];
	bool bSuccess = false;

	const bool bAbsolute = pArgs[0] == '/';
	if (bAbsolute)
	{
		// Root
		if (pArgs[1] == '\0')
		{
			m_CurrentPath = "";
			bSuccess = true;
		}
		else
		{
			DIR Dir;
			FTPPathToFatFsPath(pArgs, Buffer, sizeof(Buffer));

			// f_stat() will fail if we're trying to CWD to the root of a volume, so use f_opendir()
			if (f_opendir(&Dir, Buffer) == FR_OK)
			{
				f_closedir(&Dir);
				m_CurrentPath = Buffer;
				bSuccess = true;
			}
		}
	}
	else
	{
		const bool bAtRoot = m_CurrentPath.GetLength() == 0;
		if (bAtRoot)
		{
			if (ValidateVolumeName(pArgs))
			{
				m_CurrentPath.Format("%s:", pArgs);
				bSuccess = true;
			}
		}
		else
		{
			CString NewPath;
			NewPath.Format("%s/%s", static_cast<const char*>(m_CurrentPath), pArgs);

			// (the current path must fit the text buffers it is copied to)
			if (NewPath.GetLength() < TextBufferSize - 4 && f_stat(NewPath, nullptr) == FR_OK)
			{
				m_CurrentPath = NewPath;
				bSuccess = true;
			}
		}
	}

	if (bSuccess)
	{
		const bool bAtRoot = m_CurrentPath.GetLength() == 0;
		if (bAtRoot)
			strncpy(Buffer, "\"/\"", sizeof(Buffer));
		else
			FatFsPathToFTPPath(m_CurrentPath, Buffer, sizeof(Buffer));
		SendStatus(TFTPStatus::FileActionOk, Buffer);
	}
	else
		SendStatus(TFTPStatus::FileNotFound, "Directory unavailable.");

	return bSuccess;
}

bool CFTPWorker::ChangeToParentDirectory(const char* pArgs)
{
	if (!CheckLoggedIn())
		return false;

	char Buffer[TextBufferSize];
	bool bSuccess = false;
	bool bAtRoot = m_CurrentPath.GetLength() == 0;

	if (!bAtRoot)
	{
		DIR Dir;
		FatFsParentPath(m_CurrentPath, Buffer, sizeof(Buffer));

		bAtRoot = Buffer[0] == '\0';
		if (bAtRoot)
		{
			m_CurrentPath = Buffer;
			bSuccess = true;
		}
		else if (f_opendir(&Dir, Buffer) == FR_OK)
		{
			f_closedir(&Dir);
			m_CurrentPath = Buffer;
			bSuccess = true;
		}
	}

	if (bSuccess)
	{
		bAtRoot = m_CurrentPath.GetLength() == 0;
		if (bAtRoot)
			strncpy(Buffer, "\"/\"", sizeof(Buffer));
		else
			FatFsPathToFTPPath(m_CurrentPath, Buffer, sizeof(Buffer));
		SendStatus(TFTPStatus::FileActionOk, Buffer);
	}
	else
		SendStatus(TFTPStatus::FileNotFound, "Directory unavailable.");

	return false;
}

bool CFTPWorker::PrintWorkingDirectory(const char* pArgs)
{
	if (!CheckLoggedIn())
		return false;

	char Buffer[TextBufferSize];

	const bool bAtRoot = m_CurrentPath.GetLength() == 0;
	if (bAtRoot)
		strncpy(Buffer, "\"/\"", sizeof(Buffer));
	else
		FatFsPathToFTPPath(m_CurrentPath, Buffer, sizeof(Buffer));

	SendStatus(TFTPStatus::PathCreated, Buffer);

	return true;
}

bool CFTPWorker::List(const char* pArgs)
{
	if (!CheckLoggedIn())
		return false;

	// (before any reply: pArgs is in m_CommandBuffer, which SendStatus reuses)
	const CString Path = ListPath(pArgs);

	if (!SendStatus(TFTPStatus::FileStatusOk, "Command OK."))
		return false;

	CSocket* pDataSocket = OpenDataConnection();
	if (pDataSocket == nullptr)
		return false;

	char Buffer[TextBufferSize];
	char Date[9];
	char Time[8];

	size_t nEntries;
	const TDirectoryListEntry* pDirEntries = BuildDirectoryList(Path, nEntries);

	if (pDirEntries)
	{
		for (size_t i = 0; i < nEntries; ++i)
		{
			const TDirectoryListEntry& Entry = pDirEntries[i];
			int nLength;

			// Mimic the Microsoft IIS LIST format
			FormatLastModifiedDate(Entry.nLastModifedDate, Date, sizeof(Date));
			FormatLastModifiedTime(Entry.nLastModifedTime, Time, sizeof(Time));

			if (Entry.Type == TDirectoryListEntryType::Directory)
				nLength = snprintf(Buffer, sizeof(Buffer), "%-9s %-13s %-14s %s\r\n", Date, Time, "<DIR>", Entry.Name);
			else
				nLength = snprintf(Buffer, sizeof(Buffer), "%-9s %-13s %14d %s\r\n", Date, Time, Entry.nSize, Entry.Name);

			if (pDataSocket->Send(Buffer, nLength, 0) < 0)
			{
				delete[] pDirEntries;
				delete pDataSocket;
				SendStatus(TFTPStatus::DataConnectionFailed, "Transfer error.");
				return false;
			}
		}

		delete[] pDirEntries;
	}

	delete pDataSocket;
	SendStatus(TFTPStatus::TransferComplete, "Transfer complete.");
	return true;
}

bool CFTPWorker::ListFileNames(const char* pArgs)
{
	if (!CheckLoggedIn())
		return false;

	// (before any reply: pArgs is in m_CommandBuffer, which SendStatus reuses)
	const CString Path = ListPath(pArgs);

	if (!SendStatus(TFTPStatus::FileStatusOk, "Command OK."))
		return false;

	CSocket* pDataSocket = OpenDataConnection();
	if (pDataSocket == nullptr)
		return false;

	char Buffer[TextBufferSize];
	size_t nEntries;
	const TDirectoryListEntry* pDirEntries = BuildDirectoryList(Path, nEntries);

	if (pDirEntries)
	{
		for (size_t i = 0; i < nEntries; ++i)
		{
			const TDirectoryListEntry& Entry = pDirEntries[i];
			if (Entry.Type == TDirectoryListEntryType::Directory)
				continue;
			const int nLength = snprintf(Buffer, sizeof(Buffer), "%s\r\n", Entry.Name);
			if (pDataSocket->Send(Buffer, nLength, 0) < 0)
			{
				delete[] pDirEntries;
				delete pDataSocket;
				SendStatus(TFTPStatus::DataConnectionFailed, "Transfer error.");
				return false;
			}
		}

		delete[] pDirEntries;
	}

	delete pDataSocket;
	SendStatus(TFTPStatus::TransferComplete, "Transfer complete.");
	return true;
}

bool CFTPWorker::RenameFrom(const char* pArgs)
{
	if (!CheckLoggedIn())
		return false;

	if (IsProtected(RealPath(pArgs)))
	{
		SendStatus(TFTPStatus::FileNameNotAllowed, "Renaming this file is not allowed");
		return false;
	}

	m_RenameFrom = pArgs;
	SendStatus(TFTPStatus::PendingFurtherInfo, "Requested file action pending further information.");

	return false;
}

bool CFTPWorker::RenameTo(const char* pArgs)
{
	if (!CheckLoggedIn())
		return false;

	if (m_RenameFrom.GetLength() == 0)
	{
		SendStatus(TFTPStatus::BadCommandSequence, "Bad sequence of commands.");
		return false;
	}

	CString SourcePath = RealPath(m_RenameFrom);
	CString DestPath = RealPath(pArgs);

	if (f_rename(SourcePath, DestPath) != FR_OK)
		SendStatus(TFTPStatus::FileNameNotAllowed, "File name not allowed.");
	else
	{
		md_fs_note('d', SourcePath);
		md_fs_note('w', DestPath);
		SendStatus(TFTPStatus::FileActionOk, "File renamed.");
	}

	m_RenameFrom = "";

	return false;
}

bool CFTPWorker::Bye(const char* pArgs)
{
	if (!CheckLoggedIn())
	{
		SendStatus(TFTPStatus::ClosingControl, "Goodbye.");
		delete m_pControlSocket;
		m_pControlSocket = nullptr;
		return true;
	}

	SendStatus(TFTPStatus::ClosingControl, "Goodbye. Rebooting");
	delete m_pControlSocket;
	m_pControlSocket = nullptr;

	// Unpublish the mDNS services: every one under the hostname (one call
	// removes the first; lua/net.lua's M.services says which they are)
	if (m_pmDNSPublisher && m_pHostname)
	{
		while (m_pmDNSPublisher->UnpublishService(m_pHostname))
		{
		}
	}

	// Non-blocking 2 second delay before reboot
	CTimer* const pTimer = CTimer::Get();
	unsigned int start = pTimer->GetTicks();
	while ((pTimer->GetTicks() - start) < 2 * HZ) {
		CScheduler::Get()->Yield();
	}

	// Reboot the system if the user disconnects in order to apply any changes made
	reboot();
	return true;
}

bool CFTPWorker::NoOp(const char* pArgs)
{
	SendStatus(TFTPStatus::Success, "Command OK.");
	return true;
}

// wpa_supplicant.conf (the Wi-Fi password), in any directory, is never
// read nor renamed, by any name FatFs takes for it: its short name
// (WPA_SU~1.CON), or with dots or spaces after it. So the file a path names
// is compared with that directory's wpa_supplicant.conf by their short
// names (unique in a directory).
bool CFTPWorker::IsProtected(const char* pPath)
{
	static const char Protected[] = "wpa_supplicant.conf";

	const char* pName = pPath;
	for (const char* p = pPath; *p; ++p)
		if (*p == '/' || *p == ':')
			pName = p + 1;

	char Sibling[FF_LFN_BUF + 1];		// (Circle's Format has no %.*s)
	size_t nDir = pName - pPath;
	if (nDir + sizeof Protected > sizeof Sibling)
		return true;			// (no such path)
	memcpy(Sibling, pPath, nDir);
	memcpy(Sibling + nDir, Protected, sizeof Protected);

	FILINFO Info, ProtectedInfo;
	if (   f_stat(pPath, &Info) == FR_OK
	    && f_stat(Sibling, &ProtectedInfo) == FR_OK
	    && Info.fsize == ProtectedInfo.fsize && Info.fdate == ProtectedInfo.fdate
	    && Info.ftime == ProtectedInfo.ftime
	    && (   strcasecmp(Info.altname, ProtectedInfo.altname) == 0
		|| strcasecmp(Info.fname, ProtectedInfo.altname) == 0))
		return true;		// (looked up by its short name, FatFs may give that as fname)

	// (not there: by the name given, without the dots and spaces at its end)
	size_t nLength = strlen(pName);
	while (nLength > 0 && (pName[nLength - 1] == '.' || pName[nLength - 1] == ' '))
		--nLength;

	return nLength == sizeof Protected - 1 && strncasecmp(pName, Protected, nLength) == 0;
}

void CFTPWorker::FatFsPathToFTPPath(const char* pInBuffer, char* pOutBuffer, size_t nSize)
{
	assert(pOutBuffer && nSize > 2);
	const char* pEnd = pOutBuffer + nSize;
	const char* pInChar = pInBuffer;
	char* pOutChar = pOutBuffer;

	*pOutChar++ = '"';
	*pOutChar++ = '/';

	// (room left for the closing quote and the NUL: a longer path is cut)
	while (*pInChar != '\0' && pOutChar < pEnd - 2)
	{
		// Kill the volume colon
		if (*pInChar == ':')
		{
			*pOutChar++ = '/';
			++pInChar;

			// Kill any slashes after the colon
			while (*pInChar == '/') ++pInChar;
			continue;
		}

		// Kill duplicate slashes
		if (*pInChar == '/')
		{
			*pOutChar++ = *pInChar++;
			while (*pInChar == '/') ++pInChar;
			continue;
		}

		*pOutChar++ = *pInChar++;
	}

	// Kill trailing slash
	if (*(pOutChar - 1) == '/')
		--pOutChar;

	*pOutChar++ = '"';
	*pOutChar++ = '\0';
}

void CFTPWorker::FTPPathToFatFsPath(const char* pInBuffer, char* pOutBuffer, size_t nSize)
{
	assert(pInBuffer && pOutBuffer);
	const char* pEnd = pOutBuffer + nSize;
	const char* pInChar = pInBuffer;
	char* pOutChar = pOutBuffer;

	// Kill leading slashes
	while (*pInChar == '/') ++pInChar;

	// (room left for the volume colon and the NUL: a longer path is cut,
	// and then names no file)
	bool bGotVolume = false;
	while (*pInChar != '\0' && pOutChar < pEnd - 2)
	{
		// Kill the volume colon
		if (!bGotVolume && *pInChar == '/')
		{
			bGotVolume = true;
			*pOutChar++ = ':';
			++pInChar;

			// Kill any slashes after the colon
			while (*pInChar == '/') ++pInChar;
			continue;
		}

		// Kill duplicate slashes
		if (*pInChar == '/')
		{
			*pOutChar++ = *pInChar++;
			while (*pInChar == '/') ++pInChar;
			continue;
		}

		*pOutChar++ = *pInChar++;
	}

	// Kill trailing slash
	if (pOutChar > pOutBuffer && *(pOutChar - 1) == '/')
		--pOutChar;

	// Add volume colon
	if (!bGotVolume)
		*pOutChar++ = ':';

	*pOutChar++ = '\0';
}

void CFTPWorker::FatFsParentPath(const char* pInBuffer, char* pOutBuffer, size_t nSize)
{
	assert(pInBuffer != nullptr && pOutBuffer != nullptr);

	size_t nLength = strlen(pInBuffer);
	if (nLength == 0 || nLength >= nSize)		// (no parent that fits: none)
	{
		*pOutBuffer = '\0';
		return;
	}

	const char* pLastChar = pInBuffer + nLength - 1;
	const char* pInChar = pLastChar;

	// Kill trailing slashes
	while (*pInChar == '/' && pInChar > pInBuffer) --pInChar;

	// Kill subdirectory name
	while (*pInChar != '/' && *pInChar != ':' && pInChar > pInBuffer) --pInChar;

	// Kill trailing slashes
	while (*pInChar == '/' && pInChar > pInBuffer) --pInChar;

	// Pointer didn't move (we're already at a volume root), or we reached the start of the string (path invalid)
	if (pInChar == pLastChar || pInChar == pInBuffer)
	{
		*pOutBuffer = '\0';
		return;
	}

	// Truncate string
	nLength = pInChar - pInBuffer + 1;
	memcpy(pOutBuffer, pInBuffer, nLength);
	pOutBuffer[nLength] = '\0';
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