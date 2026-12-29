//
// ramcard-test.cpp: the card in RAM (support/ramcard.cpp, under support/diskio.cpp and Circle's FatFs), on a card
// in memory whose power can go after any sector written, or that fails at any command. Each start of MiniDexed is a
// process of its own: the card is shared, its RAM is not.
//
//   loaded, no command goes to the card, and not a byte of it changes, whatever is written
//   what was left out cannot be read: an error, no wrong content; written whole, it can
//   a sync cut after each of its sectors, and the start after it cut too: the files are all as before or all as
//   after it, no two have the same clusters, and none are lost
//   a sync that fails at each of its commands, then more files written, then a sync: all is there
//   another card, or this one changed on a PC: refused, not a byte written
//   what does not fit; what is written while it loads, and on a card that is read-only
//
#include <fatfs/ff.h>
#include <fatfs/diskio.h>
#include <circle/devicenameservice.h>
#include "arena.h"
#include "diskio.h"
#include "ramcard.h"
#include <functional>
#include <map>
#include <set>
#include <stdio.h>
#include <stdlib.h>
#include <string>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>
#include <vector>

using namespace std;

static const size_t MaxSize = 40 << 20;
static const unsigned MaxUndo = 60000;
static uint8_t *s_pDisk;
static size_t s_nSize;
static CDevice s_Device;
static struct TShared				// (all processes')
{
	unsigned nFailed;
	long nCommands, nSectors;		// so far; of writes
	uint64_t nHash;
	long nCut;				// no sector is written after so many (-1: all are)
	unsigned nUndo;				// what was there, of each written since it was 0
	struct { uint32_t nSector; uint8_t Data[512]; } Undo[MaxUndo];
}
*S;
static long s_nFail = -1;			// this command fails, and those after it
static bool s_bLands = false;			// though what it wrote is there
static bool s_bOther = false;			// another card is in: nothing on it is ours,
static uint32_t s_nJournal;			// but a journal of its own, where ours is

static void Check (bool bOK, const string &Text)
{
	if (!bOK && S->nFailed++ < 20) printf ("FAILED: %s\n", Text.c_str ()), fflush (stdout);
}

int CDevice::Read (void *p, size_t n)
{
	S->nCommands++;
	if ((s_nFail >= 0 && S->nCommands >= s_nFail) || m_nOffset + n > s_nSize) return -1;
	memcpy (p, s_pDisk + m_nOffset, n);
	if (s_bOther)
	{
		memset (p, 0xA5, n);
		if (m_nOffset / 512 == s_nJournal && n == 512)	// (whole, and with nothing in it: only its name would be taken off)
		{
			uint64_t J[64] = { 0x15953444Dull };	// (its magic, and version 1)
			J[63] = 1;
			for (int i = 0; i < 63; i++) J[63] = (J[63] ^ J[i]) * 0x9E3779B97F4A7C15ull, J[63] ^= J[63] >> 29;
			memcpy (p, J, n);
		}
	}
	return n;
}
int CDevice::Write (const void *p, size_t n)
{
	S->nCommands++;
	if (s_bOther) { Check (false, "written to another card, at " + to_string (m_nOffset / 512)); return n; }
	if (n == 512 && !memcmp (p, "MDSY", 4)) s_nJournal = m_nOffset / 512;
	const bool bFails = (s_nFail >= 0 && S->nCommands >= s_nFail) || m_nOffset + n > s_nSize;
	if (bFails && (S->nCommands > s_nFail || !s_bLands)) return -1;
	for (size_t i = 0; i < n; i += 512)
	{
		if (S->nCut >= 0 && S->nSectors++ >= S->nCut) continue;
		if (S->nCut < 0) S->nSectors++;
		uint8_t *pTo = s_pDisk + m_nOffset + i;
		if (S->nUndo < MaxUndo)
		{
			auto &U = S->Undo[S->nUndo++];
			U.nSector = (m_nOffset + i) / 512;
			memcpy (U.Data, pTo, 512);
		}
		memcpy (pTo, (const uint8_t *) p + i, 512);
	}
	return bFails ? -1 : n;
}
static void Undo (void)
{
	if (S->nUndo == MaxUndo) printf ("FAILED: too much written\n"), exit (1);
	while (S->nUndo > 0)
	{
		auto &U = S->Undo[--S->nUndo];
		memcpy (s_pDisk + (size_t) U.nSector * 512, U.Data, 512);
	}
}
u64 CDevice::GetSize (void) const	{ return s_nSize; }
CDevice *CDeviceNameService::GetDevice (const char *pName, int)
{
	return !strcmp (pName, "emmc1") ? &s_Device : 0;
}

extern "C"
{
DWORD get_fattime (void)		{ return 0x5A210000; }
void *ff_memalloc (UINT n)		{ return malloc (n); }
void ff_memfree (void *p)		{ free (p); }
static bool s_bLocked[FF_VOLUMES + 1];
int ff_mutex_create (int)		{ return 1; }
void ff_mutex_delete (int)		{}
int ff_mutex_busy (int n)		{ return s_bLocked[n]; }
int ff_mutex_take (int n)		{ Check (!s_bLocked[n], "a lock taken twice"); s_bLocked[n] = true; return 1; }
void ff_mutex_give (int n)		{ Check (s_bLocked[n], "a lock given that is not held"); s_bLocked[n] = false; }
void ff_mutex_let (int)			{}
}

typedef map<string, string> TFiles;		// path = contents; a folder's: "/"
static FATFS s_FS;

static string Get (const string &Path)
{
	FIL File;
	UINT n = 0;
	if (f_open (&File, ("SD:" + Path).c_str (), FA_READ) != FR_OK) return "none";
	string Text (f_size (&File), 0);
	bool bOK = Text.empty () || (f_read (&File, &Text[0], Text.size (), &n) == FR_OK && n == Text.size ());
	f_close (&File);
	return bOK ? Text : "unreadable";
}
static bool PutAt (const string &Path, const string &Text, BYTE nMode, size_t nAt = 0)
{
	FIL File;
	UINT n = 0;
	if (f_open (&File, ("SD:" + Path).c_str (), nMode) != FR_OK) return false;
	bool bOK = (nAt == 0 || f_lseek (&File, nAt) == FR_OK) && f_write (&File, Text.data (), Text.size (), &n) == FR_OK
		   && n == Text.size ();
	return f_close (&File) == FR_OK && bOK;
}
static bool Put (const string &Path, const string &Text)
{
	const string Tmp = Path + ".md-tmp";
	return PutAt (Tmp, Text, FA_WRITE | FA_CREATE_ALWAYS)
	       && f_replace (("SD:" + Tmp).c_str (), ("SD:" + Path).c_str ()) == FR_OK;
}
static void Walk (const string &Path, function<void (const string &, bool)> fn)
{
	DIR Dir;
	FILINFO Info;
	Check (f_opendir (&Dir, ("SD:" + Path + "/").c_str ()) == FR_OK, "a folder: " + Path);
	vector<string> Folders;
	FRESULT r;
	while ((r = f_readdir (&Dir, &Info)) == FR_OK && Info.fname[0])
	{
		const string Name = Path + "/" + Info.fname;
		fn (Name, Info.fattrib & AM_DIR);
		if (Info.fattrib & AM_DIR) Folders.push_back (Name);
	}
	Check (r == FR_OK, "a folder is read: " + Path);
	f_closedir (&Dir);
	for (auto &F : Folders) Walk (F, fn);
}
static TFiles All (void)
{
	TFiles Files;
	Walk ("", [&] (const string &Path, bool bFolder)
	{
		if (Path != "/data" && Path != "/data/sync.dat") Files[Path] = bFolder ? "/" : Get (Path);
	});
	return Files;
}
// Each cluster in use is one file's or folder's, and none are nobody's
static void Sound (const string &What)
{
	if (s_FS.fs_type == FS_EXFAT) return;		// (what Get reads is enough: there is no FAT to look at)
	const bool b16 = s_FS.fs_type == FS_FAT16;
	const uint8_t *pFAT = s_pDisk + (size_t) s_FS.fatbase * 512;
	auto Next = [&] (uint32_t c) { return b16 ? ((uint16_t *) pFAT)[c] : ((uint32_t *) pFAT)[c] & 0x0FFFFFFF; };
	set<uint32_t> Seen;
	bool bOK = true;
	auto Chain = [&] (uint32_t c) { for (; c >= 2 && c < s_FS.n_fatent; c = Next (c)) if (!Seen.insert (c).second) { bOK = false; return; } };
	if (!b16) Chain (s_FS.dirbase);
	Walk ("", [&] (const string &Path, bool bFolder)
	{
		if (bFolder)
		{
			DIR Dir;
			f_opendir (&Dir, ("SD:" + Path).c_str ());
			Chain (Dir.obj.sclust);
			f_closedir (&Dir);
			return;
		}
		FIL File;
		f_open (&File, ("SD:" + Path).c_str (), FA_READ);
		Chain (File.obj.sclust);
		f_close (&File);
	});
	Check (bOK, What + ": two files on one cluster");
	unsigned nLost = 0;
	for (uint32_t c = 2; c < s_FS.n_fatent; c++) nLost += Next (c) != 0 && !Seen.count (c);
	Check (nLost == 0, What + ": " + to_string (nLost) + " clusters are nobody's");
}

// A process of its own; it ends with fn
static pid_t Start (function<void ()> fn)
{
	fflush (stdout);
	const pid_t n = fork ();
	if (n == 0) fn (), fflush (stdout), _exit (0);
	return n;
}
static void Run (function<void ()> fn)
{
	int nStatus = 0;
	waitpid (Start (fn), &nStatus, 0);
	Check (nStatus == 0, "a process crashed");
}

static void Mount (void)			// (as circle_stdlib_app.h)
{
	Check (f_mount (&s_FS, "SD:", 1) == FR_OK, "mounted");
	const CRAMCard::TFinish Sync = CRAMCard::Finish ();
	Check (Sync != CRAMCard::Unfinished && !CRAMCard::IsUnfinished (), "a cut sync finished");
	if (Sync != CRAMCard::NoSync) Check (f_mount (&s_FS, "SD:", 1) == FR_OK, "mounted again");
}
static bool HoldAll (const string &Path)
{
	if (CRAMCard::Hold (Path.c_str ()) < 0) return false;
	int n;
	while ((n = CRAMCard::HoldStep (64)) > 0) {}
	return n == 0;
}
static const char *Load (size_t nMemory = 64 << 20)
{
	CArena::Large ().Setup (malloc (nMemory), nMemory);
	const char *pWhy = CRAMCard::Begin ();
	if (pWhy) return pWhy;
	bool bOK = HoldAll ("") && HoldAll ("SD:/");
	// (folder by folder: each is held before it is listed)
	vector<string> Folders = { "" };
	for (size_t i = 0; i < Folders.size () && bOK; i++)
	{
		DIR Dir;
		FILINFO Info;
		f_opendir (&Dir, ("SD:" + Folders[i] + "/").c_str ());
		vector<string> Files;
		while (f_readdir (&Dir, &Info) == FR_OK && Info.fname[0])
		{
			const string Name = Folders[i] + "/" + Info.fname;
			if (Info.fattrib & AM_DIR) Folders.push_back (Name);
			if (Name.find ("/left") == string::npos || (Info.fattrib & AM_DIR)) Files.push_back (Name);
		}
		f_closedir (&Dir);
		for (auto &F : Files) bOK = bOK && HoldAll ("SD:" + F);
	}
	if (!bOK) { CRAMCard::GiveUp (); return "not loaded"; }
	return CRAMCard::LetGo ();
}

static string Random (char c, int nMost = 9000)	{ string s (rand () % nMost, c); for (auto &x : s) x += rand () % 20; return s; }

// So much changed in Files, and (bHere) on the card
static void Change (TFiles &Files, int nTimes, bool bHere = true)
{
	auto Do = [&] (const char *pWhat, function<bool ()> fn) { if (bHere) Check (fn (), pWhat); };
	for (int i = 0; i < nTimes; i++)
	{
		const string Name = "/a/f" + to_string (rand () % 25), Other = "/b/a long name, of more than one entry " + to_string (rand () % 25);
		const string New = "/new" + to_string (rand () % 5), Text = Random ('A');
		const bool bThere = Files.count (Name);
		switch (rand () % 8)
		{
		case 0: case 1:
			Files[Name] = Text;
			Do ("a save", [&] { return Put (Name, Text); });
			break;
		case 2:
			Files[Other] = Text;
			Do ("a save", [&] { return Put (Other, Text); });
			break;
		case 3:
			Files.erase (Name);
			Do ("a removal", [&] { return (f_unlink (("SD:" + Name).c_str ()) == FR_OK) == bThere; });
			break;
		case 4:					// (changed where it is)
			if (!bThere || Files[Name].size () < 1000 + Text.size ()) break;
			Files[Name].replace (1000, Text.size (), Text);
			Do ("written in place", [&] { return PutAt (Name, Text, FA_READ | FA_WRITE | FA_OPEN_EXISTING, 1000); });
			break;
		case 5:					// (longer)
			if (!bThere) break;
			Files[Name] += Text;
			Do ("added to", [&] { return PutAt (Name, Text, FA_WRITE | FA_OPEN_APPEND); });
			break;
		case 6:
			if (!bThere || Files.count (Other)) break;
			Files[Other] = Files[Name];
			Files.erase (Name);
			Do ("renamed", [&] { return f_rename (("SD:" + Name).c_str (), ("SD:" + Other).c_str ()) == FR_OK; });
			break;
		case 7:
			if (!Files.count (New)) Do ("a folder", [&] { return f_mkdir (("SD:" + New).c_str ()) == FR_OK; });
			Files[New] = "/";
			Files[New + "/x"] = Text;
			Do ("a save in it", [&] { return Put (New + "/x", Text); });
			break;
		}
	}
}

// (the files of a folder gone too: their clusters are free, in a row, but not on the card)
static void Much (TFiles &Files, bool bHere)
{
	Change (Files, 12, bHere);
	for (auto i = Files.begin (); i != Files.end ();)
	{
		if (i->first.find ("/a/deep/") != 0) { i++; continue; }
		if (bHere) Check (f_unlink (("SD:" + i->first).c_str ()) == FR_OK, "a removal");
		i = Files.erase (i);
	}
}

static void Same (const TFiles &Files, const string &What)
{
	const TFiles Now = All ();
	if (Now == Files) return;
	string Text = What + ":";
	for (auto &F : Files) if (!Now.count (F.first) || Now.at (F.first) != F.second) Text += " not " + F.first;
	for (auto &F : Now) if (!Files.count (F.first)) Text += " also " + F.first;
	Check (false, Text.substr (0, 300));
}

static bool Wait (int n)	{ char c; return read (n, &c, 1) == 1; }
static void Tell (int n)	{ if (write (n, "x", 1) != 1) _exit (1); }

// The runs of a sync that ends early: fn(k, New) in a process that has Old loaded and changed to New, until it says
// that it did not end early; then a start in one that has not, whose card has to be one of wants(k, New)
static void Early (const TFiles &Old, const char *pWhat, int nSeed, function<bool (long, TFiles &)> fn,
		   function<vector<TFiles> (long, const TFiles &, bool)> wants)
{
	int To[2], From[2];
	if (pipe (To) || pipe (From)) exit (1);
	bool *pEnd = (bool *) mmap (0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	S->nUndo = 0;
	const pid_t nLoaded = Start ([&]
	{
		close (To[1]), close (From[0]);
		srand (nSeed);
		Mount ();
		const char *pWhy = Load ();
		Check (pWhy == 0, string ("loaded: ") + (pWhy ? pWhy : ""));
		TFiles New = Old;
		Much (New, true);
		Tell (From[1]);
		for (long k = 0; Wait (To[0]); k++) { Run ([&] { *pEnd = fn (k, New); }); Tell (From[1]); }
	});
	close (To[0]), close (From[1]);
	Wait (From[0]);
	TFiles New = Old;
	srand (nSeed);
	Much (New, false);
	for (long k = 0; ; k++)
	{
		S->nCut = -1;
		Tell (To[1]);
		if (!Wait (From[0])) break;
		S->nCut = -1;
		if (k % 3 == 1)				// (the start is cut too)
		{
			S->nSectors = 0, S->nCut = rand () % 40;
			Run ([] { Mount (); });
			S->nCut = -1;
		}
		Run ([&]
		{
			Mount ();
			const string What = string (pWhat) + " " + to_string (k);
			const vector<TFiles> Wanted = wants (k, New, *pEnd);
			const TFiles Now = All ();
			bool bOK = false;
			for (auto &F : Wanted) bOK = bOK || F == Now;
			if (!bOK) Same (Wanted.back (), What);
			Sound (What);
		});
		Undo ();
		if (*pEnd) { printf ("  %s: %ld points\n", pWhat, k); break; }
	}
	close (To[1]);
	waitpid (nLoaded, 0, 0);
	munmap (pEnd, 4096);
}

int main (void)
{
	static BYTE Work[65536];
	s_pDisk = (uint8_t *) mmap (0, MaxSize, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	S = (TShared *) mmap (0, sizeof *S, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	S->nCut = -1;
	static const struct { const char *pName; MKFS_PARM P; size_t nSize; } Cards[] =
	{
		{ "FAT16, a cluster 2 KB", { FM_FAT, 2, 0, 0, 2048 }, 12 << 20 },
		{ "FAT32, a cluster 512 bytes", { FM_FAT32, 2, 0, 0, 512 }, MaxSize },
		{ "exFAT, a cluster 4 KB", { FM_EXFAT, 1, 0, 0, 4096 }, 12 << 20 },
	};
	int nSeed = 1;
	for (auto &C : Cards)
	{
		printf ("%s\n", C.pName);
		s_nSize = C.nSize;
		memset (s_pDisk, 0, s_nSize);
		Check (f_mkfs ("SD:", &C.P, Work, sizeof Work) == FR_OK, "f_mkfs");
		TFiles Old;
		const string Left = Random ('L', 5000) + string (30000, 'l');
		Run ([&]
		{
			// (what was there before is not zeros)
			f_mount (&s_FS, "SD:", 1);
			PutAt ("/fill", string (6 << 20, '#'), FA_WRITE | FA_CREATE_ALWAYS);
			f_unlink ("SD:/fill");
		});
		f_mount (&s_FS, "SD:", 1);
		for (const char *p : { "/a", "/b", "/rec", "/a/deep", "/data" })
		{
			f_mkdir ((string ("SD:") + p).c_str ());
			if (strcmp (p, "/data")) Old[p] = "/";
		}
		srand (77);
		for (int i = 0; i < 30; i++)
		{
			const string Name = i < 20 ? "/a/f" + to_string (i) : "/a/deep/an old file with a long name " + to_string (i);
			Put (Name, Old[Name] = Random ('o'));
		}
		Put ("/rec/left.wav", Old["/rec/left.wav"] = Left);
		Put ("/zeros", Old["/zeros"] = string (100000, 0));
		Put ("/data/sync.dat", string (512, 0));		// (as an earlier start left it)
		f_mount (0, "SD:", 0);
		vector<uint8_t> Before (s_pDisk, s_pDisk + s_nSize);
		auto Untouched = [&] (const string &What) { Check (!memcmp (s_pDisk, &Before[0], s_nSize), string (C.pName) + ": " + What + ": the card has changed"); };

		// Loaded and changed, on a card that is read-only
		Run ([&]
		{
			Mount ();
			DiskProtect (0, true);
			const char *pWhy = Load ();
			Check (pWhy == 0, string ("loaded: ") + (pWhy ? pWhy : ""));
			const long nCommands = S->nCommands;
			Check (Get ("/rec/left.wav") == "unreadable", "a file left out is read");
			Check (!CRAMCard::Holds ("SD:/rec/left.wav") && CRAMCard::Holds ("SD:/a/f1"), "what is held");
			TFiles New = Old;
			Check (Put ("/rec/left.wav", New["/rec/left.wav"] = Random ('n')), "a file left out is written whole");
			Same (New, "read back");
			Check (CRAMCard::Holds ("SD:/rec/left.wav"), "held since");
			srand (5);
			Change (New, 300);
			Same (New, "after 300 changes");
			// past a file's end: zeros
			Check (PutAt ("/a/gap", "end", FA_WRITE | FA_CREATE_ALWAYS, 70001), "written past the end");
			Check (Get ("/a/gap").substr (69900) == string (101, 0) + "end", "zeros before it");
			Check (f_mount (&s_FS, "SD:", 1) == FR_OK, "mounted from RAM");
			New["/a/gap"] = Get ("/a/gap");
			Same (New, "mounted again");
			// a file's memory is let go
			const string Big (3 << 20, 'b');
			const unsigned nHeld = CRAMCard::GetHeld ();
			Check (Put ("/big", Big) && Get ("/big") == Big, "3 MB");
			f_unlink ("SD:/big");
			Check (CRAMCard::GetHeld () < nHeld + 200, "a removed file's memory");
			Check (CRAMCard::GetUnwritten () > 0 && CRAMCard::GetUnwritten () < 3000, "what is not written: " + to_string (CRAMCard::GetUnwritten ()));
			Check (CRAMCard::Sync (0) != 0, "a sync on a card that is read-only");
			// no memory left: an error, and all that was there still is
			while (CArena::Large ().Allocate (4 << 20)) {}
			Check (!PutAt ("/big", string (8 << 20, 'b'), FA_WRITE | FA_CREATE_ALWAYS), "8 MB where 4 are left");
			f_unlink ("SD:/big");
			Same (New, "after a file that did not fit");
			Check (S->nCommands == nCommands, "a command to the card after it was let go");
		});
		Untouched ("in RAM");

		// What is written as it loads goes to the card too
		S->nUndo = 0;
		Run ([&]
		{
			Mount ();
			CArena::Large ().Setup (malloc (64 << 20), 64 << 20);
			CRAMCard::Begin ();
			HoldAll ("");
			HoldAll ("SD:/a");
			HoldAll ("SD:/a/f3");
			TFiles New = Old;
			srand (6);
			Change (New, 60);
			HoldAll ("SD:/b");
			CRAMCard::GiveUp ();
			Same (New, "given up");
			Check (Load () == 0, "loaded, then");
			New.erase ("/rec/left.wav");
			f_unlink ("SD:/rec/left.wav");
			Same (New, "loaded after");
			Check (CRAMCard::Sync (0) == 0, "a sync");
		});
		Run ([&] { Mount (); Check (Get ("/rec/left.wav") == "none", "removed by the sync"); Sound ("written as it loaded"); });
		Undo ();
		Untouched ("put back");

		// Files open and being written as a sync comes: their last clusters may be in no FAT sector yet
		Run ([&]
		{
			Mount ();
			Check (Load () == 0, "loaded, for the open files");
			FIL File[3];
			string Text[3];
			for (int f = 0; f < 3; f++) Check (f_open (&File[f], ("SD:/open" + to_string (f)).c_str (), FA_WRITE | FA_CREATE_ALWAYS) == FR_OK, "opened");
			for (int i = 0; i < 40; i++)
			{
				for (int f = 0; f < 3; f++)
				{
					string More (512 * (1 + rand () % 9), 'a' + rand () % 26);
					for (auto &c : More) c += rand () % 5;
					UINT n;
					Check (f_write (&File[f], More.data (), More.size (), &n) == FR_OK && n == More.size (), "written");
					Text[f] += More;
				}
				Check (CRAMCard::Sync (0) == 0, "a sync with files open");
			}
			for (int f = 0; f < 3; f++) Check (f_close (&File[f]) == FR_OK, "closed");
			Check (CRAMCard::Sync (0) == 0, "the sync after");
			S->nHash = 0;
			for (int f = 0; f < 3; f++) for (char c : Text[f]) S->nHash = S->nHash * 31 + c;
		});
		Run ([&]
		{
			Mount ();				// (the card itself)
			uint64_t h = 0;
			for (int f = 0; f < 3; f++) for (char c : Get ("/open" + to_string (f))) h = h * 31 + c;
			Check (h == S->nHash, "files that were open as syncs came, on the card");
			Sound ("synced with files open");
		});
		Undo ();
		Untouched ("put back");

		// Too little memory for what is written meanwhile: the card is used on, and has it
		Run ([&]
		{
			Mount ();
			CArena::Large ().Setup (malloc (5 << 20), 5 << 20);
			Check (CRAMCard::Begin () == 0 && HoldAll (""), "begun with 5 MB");
			const string Big (5 << 20, 'b');
			Check (Put ("/big", Big), "5 MB written as it loads");
			Check (CRAMCard::LetGo () != 0, "loaded, though it did not fit");
			CRAMCard::GiveUp ();
			TFiles New = Old;
			New["/big"] = Big;
			Same (New, "used on");
		});
		Undo ();

		// On a card changed by a PC, and on another, nothing is written
		for (int nWhat = 0; nWhat < 3; nWhat++)
		{
			int To[2], From[2];
			if (pipe (To) || pipe (From)) return 1;
			const pid_t n = Start ([&]
			{
				Mount ();
				Load ();
				Put ("/mine", "mine");
				Tell (From[1]);
				Wait (To[0]);
				vector<uint8_t> Now (s_pDisk, s_pDisk + s_nSize);
				Check (CRAMCard::Sync (0) != 0 && !memcmp (&Now[0], s_pDisk, s_nSize), "a sync to a card changed by a PC, " + to_string (nWhat));
				Check (CRAMCard::GetUnwritten () > 0 && Get ("/mine") == "mine", "still not written");
			});
			Wait (From[0]);
			Run ([&]
			{
				if (nWhat == 0) f_mount (&s_FS, "SD:", 1), Put ("/pc", "from a PC");
				if (nWhat == 1) f_mount (&s_FS, "SD:", 1), PutAt ("/a/f2", "x", FA_WRITE | FA_OPEN_EXISTING), f_utime ("SD:/a/f2", [] { static FILINFO I; I.fdate = 0x5A22; return &I; } ());
				if (nWhat == 2) memset (s_pDisk, 0xFF, s_nSize);
			});
			Tell (To[1]);
			waitpid (n, 0, 0);
			memcpy (s_pDisk, &Before[0], s_nSize);
			S->nUndo = 0;
		}

		// The power goes after each sector
		Early (Old, "cut", nSeed++, [&] (long k, TFiles &)
		{
			S->nSectors = 0;
			S->nCut = k;
			CRAMCard::Sync (0);
			return S->nSectors <= k;
		},
		[&] (long, const TFiles &New, bool bEnd) { return bEnd ? vector<TFiles> { New } : vector<TFiles> { Old, New }; });
		Untouched ("after the cuts");

		// The power goes, and the next start cannot finish it: the journal is damaged, or the card fails. Then nothing
		// is taken for done, and the start after that finishes it
		unsigned nNamed = 0;
		for (long k = 0; k < 400 && nNamed < 5; k++)
		{
			S->nUndo = 0;
			S->nHash = 0;
			Run ([&]
			{
				Mount ();
				Load ();
				TFiles New = Old;
				srand (nSeed);
				Much (New, true);
				S->nSectors = 0;
				S->nCut = 3 * k;
				CRAMCard::Sync (0);
				S->nHash = s_nJournal != 0 && !memcmp (s_pDisk + (size_t) s_nJournal * 512, "MDSY", 4) ? s_nJournal : 0;
			});
			S->nCut = -1;
			const size_t nJournal = S->nHash * 512;
			if (nJournal != 0)
			{
				nNamed++;
				const uint32_t *pJ = (const uint32_t *) (s_pDisk + nJournal);
				uint8_t *pData = s_pDisk + (size_t) (pJ[2] + rand () % pJ[3]) * 512 + rand () % 512;
				const vector<uint8_t> Cut (s_pDisk, s_pDisk + s_nSize);
				*pData ^= 0x40;
				Run ([&]
				{
					f_mount (&s_FS, "SD:", 1);
					Check (CRAMCard::Finish () == CRAMCard::Unfinished && CRAMCard::IsUnfinished (), "a damaged journal is told");
				});
				*pData ^= 0x40;
				Check (!memcmp (&Cut[0], s_pDisk, s_nSize), "a damaged journal: nothing is written, and it stays");
				// (its name, all but the magic: the version, where it is, its check)
				for (const size_t nAt : { 4, 8, 12, 16, 100, 504, 511 })
				{
					const string What = "a journal's name damaged at " + to_string (nAt);
					s_pDisk[nJournal + nAt] ^= 0x40;
					Run ([&]
					{
						f_mount (&s_FS, "SD:", 1);
						Check (CRAMCard::Finish () == CRAMCard::Unfinished && CRAMCard::IsUnfinished (), What + " is told");
						Check (Load () != 0, What + ": the card is not used from RAM");
					});
					s_pDisk[nJournal + nAt] ^= 0x40;
					Check (!memcmp (&Cut[0], s_pDisk, s_nSize), What + ": nothing is written, and it stays");
				}
				for (int nFail = 0; S->nHash != 0 && nFail < 500; nFail += 1 + rand () % 5)
				{
					Run ([&]
					{
						f_mount (&s_FS, "SD:", 1);
						s_nFail = S->nCommands + 1 + nFail;
						const bool bDone = CRAMCard::Finish () == CRAMCard::Finished;
						Check (bDone == (S->nCommands < s_nFail), "a start whose card fails at " + to_string (nFail));
						Check (bDone != CRAMCard::IsUnfinished (), "... is told");
						Check (bDone || !memcmp (s_pDisk + nJournal, "MDSY", 4), "... and the journal stays");
						if (bDone) S->nHash = 0;
					});
				}
				Run ([&]
				{
					Mount ();
					TFiles New = Old;
					srand (nSeed);
					Much (New, false);
					Same (New, "finished by a later start");
					Sound ("finished by a later start");
				});
			}
			Undo ();
		}
		nSeed++;
		Check (nNamed > 3, "syncs cut once the journal was named: " + to_string (nNamed));
		Untouched ("after the starts that failed");

		// The card fails at each command; more is written; then it does not fail
		Early (Old, "fails", nSeed++, [&] (long k, TFiles &New)
		{
			s_nFail = S->nCommands + 1 + k / 2;
			s_bLands = k % 2;
			const char *pWhy = CRAMCard::Sync (0);
			const bool bAll = S->nCommands < s_nFail;
			Check ((pWhy == 0) == bAll, "what a sync says of a card that fails at " + to_string (k) + ": " + (pWhy ? pWhy : "all is well"));
			Check ((CRAMCard::GetUnwritten () == 0) == (pWhy == 0), "what it leaves to be written");
			s_nFail = -1;
			if (pWhy != 0)				// (another card in, then this one again)
			{
				s_bOther = true;
				Check (CRAMCard::Sync (0) != 0, "a sync to another card, after one that failed at " + to_string (k));
				s_bOther = false;
			}
			srand (k);
			Change (New, 5);
			Check (CRAMCard::Sync (0) == 0, "the next sync, after one that failed at " + to_string (k));
			New["/rec/left.wav"] = "unreadable";	// (left out)
			Same (New, "here, after it");
			return bAll;
		},
		[&] (long k, const TFiles &New, bool)
		{
			TFiles Then = New;
			srand (k);
			Change (Then, 5, false);
			return vector<TFiles> { Then };
		});
		Untouched ("after the failures");
	}
	printf (S->nFailed ? "%u FAILED\n" : "ok\n", S->nFailed);
	return S->nFailed ? 1 : 0;
}
