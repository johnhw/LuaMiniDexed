//
// ftpworker.h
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

#ifndef _ftpworker_h
#define _ftpworker_h

#include <circle/net/ipaddress.h>
#include <circle/net/socket.h>
#include <circle/sched/task.h>
#include <circle/string.h>

// What a file's name has after it while a new one takes its place: the new
// one, not whole yet, and the old one. lua/datafile.lua's too (to Lua:
// native.constants.RecoveryTempSuffix and RecoveryOldSuffix), and nothing a
// user names a file
constexpr char RecoveryTempSuffix[] = ".md-tmp";
constexpr char RecoveryOldSuffix[] = ".md-old";

// The replies' codes (RFC 959)
enum TFTPStatus
{
	FileStatusOk		= 150,

	Success			= 200,
	SystemType		= 215,
	ReadyForNewUser		= 220,
	ClosingControl		= 221,
	TransferComplete	= 226,
	EnteringPassiveMode	= 227,
	UserLoggedIn		= 230,
	FileActionOk		= 250,
	PathCreated		= 257,

	PasswordRequired	= 331,
	AccountRequired		= 332,
	PendingFurtherInfo	= 350,

	ServiceNotAvailable	= 421,
	DataConnectionFailed	= 425,
	FileActionNotTaken	= 450,
	ActionAborted		= 451,

	CommandUnrecognized	= 500,
	SyntaxError		= 501,
	CommandNotImplemented	= 502,
	BadCommandSequence	= 503,
	NotLoggedIn		= 530,
	FileNotFound		= 550,
	FileNameNotAllowed	= 553,
};

enum class TTransferMode
{
	Active,
	Passive,
};

struct TFTPCommand;

class CFTPWorker : protected CTask
{
public:
	// pProtected: a FatFs path (the Wi-Fi settings, lua/net.lua's
	// WPAConfig): a file of its name is never read nor renamed. PASV uses
	// the ports nPassiveFirst to nPassiveLast in turn. The strings are
	// kept as pointers.
	CFTPWorker(CSocket* pControlSocket, const char* pExpectedUser, const char* pExpectedPassword,
		   const char* pProtected, u16 nPassiveFirst, u16 nPassiveLast);
	virtual ~CFTPWorker() override;

	virtual void Run() override;

	static u8 GetInstanceCount() { return s_nInstanceCount; }

	// At boot, before the files are read: an upload a power cut stopped
	// between its renames (Store) left NAME.md-old and no NAME: put back.
	// A NAME.md-tmp beside NAME is what is left of a cut upload: removed.
	// pFolder: e.g. "SD:/" (the firmware's and the network's files)
	static void RecoverUploads(const char* pFolder);

private:
	void Command(char* pLine);

	CSocket* OpenDataConnection();
	void CloseDataListener();

	bool SendStatus(TFTPStatus StatusCode, const char* pMessage);
	void ReplyPath(TFTPStatus StatusCode);	// the current folder, quoted

	bool LoggedIn() const;
	bool CheckLoggedIn();			// replies 530 if not

	// Paths. Every command's argument goes through Resolve: the folder
	// it names, from the current one (m_Folder), with '\' taken as '/',
	// "." and ".." folded and empty names dropped, as "SD/a/b" ("" for
	// the root, where the volumes are); then as FatFs's "SD:/a/b" ("SD:/"
	// for a volume's root, "" for the root). Only that path is used, for
	// the file, for IsProtected and for md_fs_note.
	bool Join(const char* pArgs, char* pOut, size_t nSize) const;
	static bool FatFsPath(const char* pFolder, CString& rPath);
	bool Resolve(const char* pArgs, CString& rPath) const;
	bool ResolveFile(const char* pArgs, CString& rPath);	// a name in a volume; replies if not
	bool IsLocked(const char* pPath);	// on a card that is read-only; replies if so
	bool IsProtected(const char* pPath) const;

	void ListFolder(const char* pArgs, bool bNamesOnly);

	// FTP command handlers
	void System(const char* pArgs);
	void Username(const char* pArgs);
	void Port(const char* pArgs);
	void Passive(const char* pArgs);
	void Password(const char* pArgs);
	void Type(const char* pArgs);
	void Retrieve(const char* pArgs);
	void Store(const char* pArgs);
	void Delete(const char* pArgs);
	void MakeDirectory(const char* pArgs);
	void ChangeWorkingDirectory(const char* pArgs);
	void ChangeToParentDirectory(const char* pArgs);
	void PrintWorkingDirectory(const char* pArgs);
	void List(const char* pArgs);
	void ListFileNames(const char* pArgs);
	void RenameFrom(const char* pArgs);
	void RenameTo(const char* pArgs);
	void Site(const char* pArgs);		// SITE REBOOT [MODE]
	void Bye(const char* pArgs);
	void NoOp(const char* pArgs);

	CString m_LogName;

	// Authentication
	const char* m_pExpectedUser;
	const char* m_pExpectedPassword;
	const char* m_pProtected;
	u16 m_nPassiveFirst, m_nPassiveLast;

	// TCP sockets
	CSocket* m_pControlSocket;
	CSocket* m_pDataSocket;
	u16 m_nDataSocketPort;
	CIPAddress m_DataSocketIPAddress;

	// Commands are lines: a TCP read may hold part of one, or several
	u8 m_ControlBuffer[FRAME_BUFFER_SIZE];
	static constexpr size_t LineSize = 1024;
	char m_Line[LineSize];
	size_t m_nLine;			// bytes in m_Line
	bool m_bLineTooLong;		// dropping a line too long, up to its end
	char m_Reply[LineSize];
	u8 m_DataBuffer[FRAME_BUFFER_SIZE];
	// An upload is written to the card in blocks this size: written as it
	// came (about 1.5 KB a packet), each write was a slow partial-sector
	// one, and the card is written on the main loop's core
	static constexpr size_t WriteBufferSize = 32 * 1024;
	u8 m_WriteBuffer[WriteBufferSize];

	// Session state
	CString m_User;
	CString m_Password;
	TTransferMode m_TransferMode;
	CString m_Folder;		// the current folder, as Join gives it
	CString m_RenameFrom;		// RNFR's path, resolved

	static void FormatLastModifiedDate(u16 nDate, char* pOutBuffer, size_t nSize);
	static void FormatLastModifiedTime(u16 nDate, char* pOutBuffer, size_t nSize);

	static const TFTPCommand Commands[];
	static u8 s_nInstanceCount;
	static u16 s_nPassivePorts;	// used so far (one a transfer)
};

#endif
