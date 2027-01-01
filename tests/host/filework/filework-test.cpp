//
// filework-test.cpp: Lua's files read and written beside the main loop (src/support/filework.h), on a disk in memory with
// Circle's FatFs, and two tasks that take turns where a disk or a lock makes one wait, as Circle's scheduler has them.
//
//   a card      that fails at any one of its operations, or from there on: what is saved is the old or the new, whole;
//               a success is said only if it is the new; and the next save goes well
//   the power   goes after any sector written: the old or the new, whole
//   it pauses   in each operation: the main loop goes on meanwhile, with files of its own, and what it asked for
//               comes right; a second request waits; a Finish at any moment (Lua starts again) ends it whole
//   the rest    a full card; the asker's memory is not looked at again; folders and files of many sizes; bad requests
//
#include "filework.h"
#include <fatfs/diskio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <ucontext.h>
#include <vector>

using namespace std;

static const size_t DiskBytes = 4 << 20;
static vector<uint8_t> s_Disk;
struct TWritten { LBA_t nSector; uint8_t Was[512]; };
static vector<TWritten> *s_pJournal = 0;
static long s_nOps = 0, s_nFail = -1;
static bool s_bWorn = false;			// (all fail from there on)
static unsigned s_nFailed = 0;

static void Check (bool bOK, const string &Text)
{
	if (!bOK && s_nFailed++ < 25) printf ("FAILED: %s\n", Text.c_str ());
}

// ---- Two tasks on one core: the main loop, and the worker

static ucontext_t s_Main, s_Task;
static bool s_bInTask = false, s_bTasks = false;
static unsigned s_nPause = 0;			// how often an operation of the disk gives way

static void Yield (void)
{
	if (!s_bTasks) return;
	if (s_bInTask) { s_bInTask = false; swapcontext (&s_Task, &s_Main); }
	else { s_bInTask = true; swapcontext (&s_Main, &s_Task); }
}

static bool Operation (void)
{
	if (s_bInTask) for (unsigned i = 0; i < s_nPause; i++) Yield ();
	s_nOps++;
	return s_nOps != s_nFail && !(s_bWorn && s_nFail > 0 && s_nOps > s_nFail);
}

extern "C"
{
static unsigned s_nLocked[FF_VOLUMES + 1];	// (how often, by whom: a task may take one again, as Circle's)
static bool s_bLockedByTask[FF_VOLUMES + 1];
DSTATUS disk_initialize (BYTE)		{ return 0; }
DSTATUS disk_status (BYTE)		{ return 0; }
DWORD get_fattime (void)		{ return 0x5A210000; }
void *ff_memalloc (UINT n)		{ return malloc (n); }
void ff_memfree (void *p)		{ free (p); }
int ff_mutex_create (int)		{ return 1; }
void ff_mutex_delete (int)		{}
int ff_mutex_busy (int n)		{ return s_nLocked[n] != 0; }
int ff_mutex_take (int n)
{
	while (s_nLocked[n] != 0 && s_bLockedByTask[n] != s_bInTask) Yield ();
	s_nLocked[n]++;
	s_bLockedByTask[n] = s_bInTask;
	return 1;
}
void ff_mutex_give (int n)		{ if (--s_nLocked[n] == 0 && s_bInTask) Yield (); }	// (Release gives way)
void ff_mutex_let (int n)		{ ff_mutex_give (n); Yield (); ff_mutex_take (n); }

DRESULT disk_read (BYTE, BYTE *p, LBA_t nSector, UINT nCount)
{
	if (!Operation ()) return RES_ERROR;
	memcpy (p, &s_Disk[(size_t) nSector * 512], nCount * 512);
	return RES_OK;
}

DRESULT disk_write (BYTE, const BYTE *p, LBA_t nSector, UINT nCount)
{
	if (!Operation ()) return RES_ERROR;
	for (UINT i = 0; i < nCount; i++)
	{
		uint8_t *pTo = &s_Disk[((size_t) nSector + i) * 512];
		if (s_pJournal != 0)
		{
			s_pJournal->push_back (TWritten ());
			s_pJournal->back ().nSector = nSector + i;
			memcpy (s_pJournal->back ().Was, pTo, 512);
		}
		memcpy (pTo, p + i * 512, 512);
	}
	return RES_OK;
}

DRESULT disk_ioctl (BYTE, BYTE nCommand, void *p)
{
	if (nCommand == GET_SECTOR_COUNT) *(LBA_t *) p = s_Disk.size () / 512;
	if (nCommand == GET_SECTOR_SIZE) *(WORD *) p = 512;
	if (nCommand == GET_BLOCK_SIZE) *(DWORD *) p = 1;
	return RES_OK;
}
}

// ---- The volume

static FATFS s_FS;
static void Mount (void)	{ f_mount (&s_FS, "SD:", 1); }
static void Unmount (void)	{ f_mount (0, "SD:", 0); }

static bool Put (const string &Path, const string &Text)
{
	FIL File;
	UINT n = 0;
	if (f_open (&File, Path.c_str (), FA_WRITE | FA_CREATE_ALWAYS) != FR_OK) return false;
	bool bOK = f_write (&File, Text.data (), Text.size (), &n) == FR_OK && n == Text.size ();
	return f_close (&File) == FR_OK && bOK;
}

static string Get (const string &Path)		// ("(none)", "(error)")
{
	FIL File;
	UINT n = 0;
	FRESULT r = f_open (&File, Path.c_str (), FA_READ);
	if (r != FR_OK) return r == FR_NO_FILE ? "(none)" : "(error)";
	string Text (f_size (&File), '\0');
	r = Text.empty () ? FR_OK : f_read (&File, &Text[0], Text.size (), &n);
	f_close (&File);
	return r == FR_OK && n == Text.size () ? Text : "(error)";
}

static string Pattern (size_t nSize, unsigned nSeed)
{
	string Text (nSize, '\0');
	for (size_t i = 0; i < nSize; i++) Text[i] = (char) (i * 7 + i / 251 + nSeed);
	return Text;
}

static const string Old = Pattern (9000, 1), New = Pattern (40000, 2);
static bool s_bCopy = false;			// what is saved is copied from another file
static string Source (const string &Text)	{ return "SD:d/from" + to_string (Text.size ()); }

static void Format (void)
{
	static BYTE Work[65536];
	s_Disk.assign (DiskBytes, 0);
	s_nFail = -1;
	MKFS_PARM P = { FM_FAT, 1, 0, 0, 512 };
	Check (f_mkfs ("SD:", &P, Work, sizeof Work) == FR_OK, "f_mkfs");
	Mount ();
	f_mkdir ("SD:d");
	if (s_bCopy) Put (Source (Old), Old), Put (Source (New), New);
}

struct TEntry { uint32_t nSize; char Name[256]; };
static void MakeEntry (const FILINFO *pInfo, void *p)
{
	((TEntry *) p)->nSize = (uint32_t) pInfo->fsize;
	strcpy (((TEntry *) p)->Name, pInfo->fname);
}
static CFileWork s_Work (sizeof (TEntry), MakeEntry);

static int Do (CFileWork::TWork Work, const char *pPath, const char *pOther, const string &Text, size_t nSize)
{
	int r = s_Work.Ask (Work, pPath, pOther, Work == CFileWork::WorkWrite ? Text.data () : 0, nSize);
	if (r != 1) return r;
	while (s_Work.Step ()) {}
	return s_Work.GetResult ();
}
static int Copy (const string &From, const char *pTo)
{
	const int r = s_Work.Ask (CFileWork::WorkCopy, pTo, "SD:d/a file.lua.md-tmp", From.data (), From.size ());
	if (r != 1) return r;
	while (s_Work.Step ()) {}
	return s_Work.GetResult ();
}
static int Save (const string &Text)
{
	if (s_bCopy) return Copy (Source (Text), "SD:d/a file.lua");
	return Do (CFileWork::WorkWrite, "SD:d/a file.lua", "SD:d/a file.lua.md-tmp", Text, Text.size ());
}
static string Data (void)		{ return string ((const char *) s_Work.GetData (), s_Work.GetSize ()); }

// ---- The tests

static void TestFailures (void)
{
	for (int bWorn = 0; bWorn < 2; bWorn++)
	{
		for (long k = 1; ; k++)
		{
			const string Where = string (bWorn ? "worn from" : "a failure at") + " operation " + to_string (k);
			Format ();
			Put ("SD:d/a file.lua", Old);
			s_nOps = 0;
			s_nFail = k;
			s_bWorn = bWorn;
			const int r = Save (New);
			const bool bAll = s_nOps < k;
			s_nFail = -1;
			s_bWorn = false;
			Check (!s_Work.IsRunning () && r != 0, Where + ": it ended");
			Unmount ();			// (what FatFs still had in memory is gone)
			Mount ();
			const string Now = Get ("SD:d/a file.lua");
			Check (Now == Old || Now == New, Where + ": the old one or the new");
			Check (r != 1 || Now == New, Where + ": a success is one");
			Check (Save (Old) == 1 && Get ("SD:d/a file.lua") == Old, Where + ": the next save");
			Unmount ();
			if (bAll) break;
			Check (k < 2000, "no end");
		}
	}
	// Reads and folders: an error is said, never a part taken for the whole
	for (long k = 1; ; k++)
	{
		Format ();
		Put ("SD:d/a file.lua", New);
		Unmount ();
		Mount ();
		s_nOps = 0;
		s_nFail = k;
		const int r = Do (CFileWork::WorkRead, "SD:d/a file.lua", 0, "", 100000);
		const bool bAll = s_nOps < k;
		s_nFail = -1;
		Check (r != 0 && (r != 1 || Data () == New), "a read, a failure at " + to_string (k));
		Unmount ();
		if (bAll) break;
	}
}

static void TestPower (void)
{
	Format ();
	Put ("SD:d/a file.lua", Old);
	vector<TWritten> Journal;
	s_pJournal = &Journal;
	Check (Save (New) == 1, "saved");
	s_pJournal = 0;
	Unmount ();
	const vector<uint8_t> End = s_Disk;
	unsigned nOld = 0, nNew = 0;
	for (size_t nCut = Journal.size () + 1; nCut-- > 0;)
	{
		if (nCut < Journal.size ()) memcpy (&s_Disk[(size_t) Journal[nCut].nSector * 512], Journal[nCut].Was, 512);
		const vector<uint8_t> Here = s_Disk;
		Mount ();
		const string Now = Get ("SD:d/a file.lua");
		Check (Now == Old || Now == New, "the power gone after " + to_string (nCut) + " sectors");
		nOld += Now == Old;
		nNew += Now == New;
		Check (Save (New) == 1 && Get ("SD:d/a file.lua") == New, "and a save after it");
		Unmount ();
		s_Disk = Here;
	}
	Check (nOld > 5 && nNew >= 1, "the power: both were seen");
	s_Disk = End;
}

// The worker, as fileapi.cpp's task (it never ends)
static void Worker (void)
{
	while (true)
	{
		s_Work.Step ();
		Yield ();
	}
}

static void TestPauses (void)
{
	static char Stack[1 << 20];
	getcontext (&s_Task);
	s_Task.uc_stack.ss_sp = Stack;
	s_Task.uc_stack.ss_size = sizeof Stack;
	s_Task.uc_link = 0;
	makecontext (&s_Task, Worker, 0);
	s_bTasks = true;

	for (unsigned nPause = 1; nPause <= 5; nPause += 2)
	{
		Format ();
		Put ("SD:d/a file.lua", Old);
		Put ("SD:d/other", Old);
		s_nPause = nPause;
		char *pText = new char[New.size ()];	// (the asker's: gone right after)
		memcpy (pText, New.data (), New.size ());
		Check (s_Work.Ask (CFileWork::WorkWrite, "SD:d/a file.lua", "SD:d/tmp", pText, New.size ()) == 1, "asked");
		delete [] pText;
		unsigned nPasses = 0, nOwn = 0;
		while (s_Work.GetResult () == 0)
		{
			nPasses++;
			Check (s_Work.Ask (CFileWork::WorkStat, "SD:d", 0, 0, 0) == 0, "one at a time");
			s_Work.Drop ();
			Check (s_Work.GetData () == 0, "nothing to see yet");
			if (nPasses % 7 == 0)		// (a file of the main loop's own meanwhile)
			{
				nOwn++;
				Check (Get ("SD:d/other") == Old, "another file, meanwhile");
				Check (Get ("SD:d/a file.lua") == Old || Get ("SD:d/a file.lua") == New, "the file itself, meanwhile");
			}
			Yield ();
		}
		Check (s_Work.GetResult () == 1 && Get ("SD:d/a file.lua") == New, "written beside the main loop");
		Check (nPasses > 20 && nOwn > 2, "the main loop went on: " + to_string (nPasses));
		Unmount ();
	}

	// A listing meanwhile, which removes what a cut left: one that is being written is open, and then it is in its place
	for (unsigned nEach = 1; nEach < 40; nEach++)
	{
		Format ();
		Put ("SD:d/a file.lua", Old);
		s_nPause = 3;
		s_Work.Ask (CFileWork::WorkWrite, "SD:d/a file.lua", "SD:d/tmp", New.data (), New.size ());
		for (unsigned i = 0; s_Work.GetResult () == 0; i++)
		{
			if (i % nEach == 0) (void) f_unlink ("SD:d/tmp");
			Yield ();
		}
		Check (s_Work.GetResult () == 1 && Get ("SD:d/a file.lua") == New, "a listing that tidies up meanwhile, every " + to_string (nEach));
		s_Work.Drop ();
		Unmount ();
	}

	// Lua starts again at any moment: all of it is done then
	for (unsigned nAt = 0; nAt < 200; nAt++)
	{
		Format ();
		Put ("SD:d/a file.lua", Old);
		s_nPause = 3;
		s_Work.Ask (CFileWork::WorkWrite, "SD:d/a file.lua", "SD:d/tmp", New.data (), New.size ());
		for (unsigned i = 0; i < nAt; i++) Yield ();
		s_Work.Finish (Yield);
		const bool bDone = s_Work.GetResult () == 1;
		s_Work.Drop ();
		for (unsigned i = 0; i < 9; i++) Yield ();
		Check (bDone && !s_Work.IsRunning () && Get ("SD:d/a file.lua") == New && Get ("SD:d/tmp") == "(none)",
		       "finished after " + to_string (nAt));
		Unmount ();
	}
	s_nPause = 0;
	s_bTasks = false;
}

static void TestRest (void)
{
	Format ();
	for (size_t n : { 0, 1, 511, 512, 8191, 8192, 8193, 32767, 32768, 32769, 100000 })
	{
		const string Text = Pattern (n, 3), Name = to_string (n) + " bytes";
		Check (Save (Text) == 1 && Get ("SD:d/a file.lua") == Text, Name + ": written");
		Check (Do (CFileWork::WorkRead, "SD:d/a file.lua", 0, "", n) == 1 && Data () == Text, Name + ": read");
		if (n > 0) Check (Do (CFileWork::WorkRead, "SD:d/a file.lua", 0, "", n - 1) == CFileWork::ErrorLarge, Name + ": too large");
	}
	for (size_t n : { 0, 1, 8192, 32767, 32768, 32769, 65536, 300000 })
	{
		const string Text = Pattern (n, 4), Name = to_string (n) + " bytes";
		Put ("SD:d/source", Text);
		Check (Copy ("SD:d/source", "SD:d/copy") == 1 && Get ("SD:d/copy") == Text && Get ("SD:d/source") == Text, Name + ": copied");
		Check (s_Work.GetSize () == 0, Name + ": nothing of it is left");
	}
	Check (Copy ("SD:d/none", "SD:d/copy") == -(int) FR_NO_FILE && Get ("SD:d/copy").size () == 300000, "a copy of none: what was there stays");
	Check (Do (CFileWork::WorkRead, "SD:d/none", 0, "", 9) == -(int) FR_NO_FILE, "a file that is not there");
	Check (Do (CFileWork::WorkList, "SD:none", 0, "", 0) == -(int) FR_NO_PATH, "nor a folder");

	Check (Save (string (DiskBytes, 'x')) == CFileWork::ErrorFull, "a full card: said");
	Check (Get ("SD:d/a file.lua") == Pattern (100000, 3) && Get ("SD:d/a file.lua.md-tmp") == "(none)", "a full card: as it was");
	Check (Save (New) == 1, "a full card: and room again");

	for (unsigned n : { 0, 1, 31, 32, 33, 64, 100 })
	{
		const string Folder = "SD:f" + to_string (n);
		Check (Do (CFileWork::WorkMakeDir, Folder.c_str (), 0, "", 0) == 1, "a folder made");
		Check (Do (CFileWork::WorkMakeDir, Folder.c_str (), 0, "", 0) == -(int) FR_EXIST, "and not again");
		for (unsigned i = 0; i < n; i++) Put (Folder + "/a long name " + to_string (i), string (i, 'x'));
		Check (Do (CFileWork::WorkList, Folder.c_str (), 0, "", 0) == 1 && s_Work.GetSize () == n * sizeof (TEntry), Folder + ": listed");
		const TEntry *p = (const TEntry *) s_Work.GetData ();
		for (unsigned i = 0; i < n; i++)
			Check (p[i].nSize == i && p[i].Name == "a long name " + to_string (i), Folder + ": entry " + to_string (i));
	}
	Check (Do (CFileWork::WorkStat, "SD:f100/a long name 7", 0, "", 0) == 1 && ((const TEntry *) s_Work.GetData ())->nSize == 7, "one entry");
	Check (Do (CFileWork::WorkReplace, "SD:d/a file.lua", "SD:f100/a long name 7", "", 0) == 1 && Get ("SD:d/a file.lua") == "xxxxxxx", "replaced");
	Check (Do (CFileWork::WorkRemove, "SD:d/a file.lua", 0, "", 0) == 1 && Get ("SD:d/a file.lua") == "(none)", "removed");

	const string Long (CFileWork::MaxPath, 'a');
	Check (s_Work.Ask (CFileWork::WorkRead, 0, 0, 0, 0) < 0 && s_Work.Ask (CFileWork::WorkRead, "", 0, 0, 0) < 0
	       && s_Work.Ask (CFileWork::WorkRead, Long.c_str (), 0, 0, 0) < 0 && s_Work.Ask ((CFileWork::TWork) -1, "SD:a", 0, 0, 0) < 0
	       && s_Work.Ask (CFileWork::WorkWrite, "SD:a", 0, "x", 1) < 0 && s_Work.Ask (CFileWork::WorkWrite, "SD:a", "SD:b", 0, 1) < 0
	       && s_Work.Ask (CFileWork::WorkReplace, "SD:a", "", 0, 0) < 0 && !s_Work.IsRunning () && !s_Work.Step (), "bad requests");
	Unmount ();
}

// What a volume has free: exFAT does not say it until it is counted, and then it stays right
static void TestSpace (void)
{
	static BYTE Work[8192];
	s_Disk.assign (DiskBytes, 0);
	MKFS_PARM P = { FM_EXFAT, 1, 0, 0, 512 };
	Check (f_mkfs ("SD:", &P, Work, sizeof Work) == FR_OK, "exFAT: f_mkfs");
	Mount ();
	Check (s_FS.fs_type == FS_EXFAT && s_FS.free_clst > s_FS.n_fatent, "exFAT: not known at first");
	Check (Do (CFileWork::WorkSpace, "SD:", 0, "", 0) == 1 && s_FS.free_clst < s_FS.n_fatent - 2, "exFAT: counted");
	const DWORD nFree = s_FS.free_clst;
	Put ("SD:a", string (100 * 512, 'x'));
	const DWORD nWith = s_FS.free_clst;
	Check (nWith == nFree - 100, "exFAT: a file's room is gone");
	Unmount ();
	Mount ();
	Check (Do (CFileWork::WorkSpace, "SD:", 0, "", 0) == 1 && s_FS.free_clst == nWith, "exFAT: the same, counted again");
	Check (Do (CFileWork::WorkRemove, "SD:a", 0, "", 0) == 1 && s_FS.free_clst == nFree, "exFAT: removed, it is back");
	Check (Do (CFileWork::WorkSpace, "USB:", 0, "", 0) < 0, "no such volume");
	Unmount ();
}

int main (void)
{
	TestRest ();
	TestSpace ();
	for (int i = 0; i < 2; i++)		// (a text written; then a file copied, all the same of it)
	{
		s_bCopy = i != 0;
		TestFailures ();
		TestPower ();
	}
	s_bCopy = false;
	TestPauses ();
	printf (s_nFailed == 0 ? "filework: passed\n" : "filework: %u FAILED\n", s_nFailed);
	return s_nFailed != 0;
}
