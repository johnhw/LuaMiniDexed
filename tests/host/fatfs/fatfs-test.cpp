//
// fatfs-test.cpp: our changes to Circle's FatFs (circle-fatfs-safe.diff), on
// a disk in memory whose power can go after any sector written.
//
//   f_replace   (every save, and FTP's uploads) cut after each of its sectors,
//               in folders of many lengths (so that the names' entries fall in
//               one sector or two): the file is the old one or the new, no two
//               names have the same clusters, and what is saved after the
//               boot's clean-up does not go over it
//   f_unlink    of a name that a cut f_rename left on another's clusters: that
//               one keeps them
//               of a large file: the volume's lock is let go between pieces
//   both names  that a cut f_rename left, one of them saved over: the other's
//               contents stay
//   a torn entry of an exFAT folder hides no other file, nor stops a save
//   a card that takes no more writes (worn out) can still be read
//   f_close     after a card error: the file is closed, and can be saved again
//               a file's sector of the FAT or its folder's, lost as another file was read: its close says so
//
#include <fatfs/ff.h>
#include <fatfs/diskio.h>
#include <map>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <vector>

using namespace std;

static vector<uint8_t> s_Disk;
static long s_nWrites = 0;
static long s_nCut = -1;		// no sector is written after this many (-1: all are)
static long s_nFail = -1;		// this write fails, once
static bool s_bWorn = false;		// every write fails
static bool s_bLocked[FF_VOLUMES + 1];
static long s_nLocked = 0, s_nLongest = 0;	// sectors written while a volume is locked

extern "C"
{
DSTATUS disk_initialize (BYTE)		{ return 0; }
DSTATUS disk_status (BYTE)		{ return 0; }
DWORD get_fattime (void)		{ return 0x5A210000; }
void *ff_memalloc (UINT n)		{ return malloc (n); }
void ff_memfree (void *p)		{ free (p); }

// (one task: the locks only checked, and what is done under one counted)
static void Bad (const char *pWhat)	{ printf ("FAILED: %s\n", pWhat); exit (1); }
int ff_mutex_create (int)		{ return 1; }
void ff_mutex_delete (int n)		{ if (s_bLocked[n]) Bad ("a lock deleted while held"); }
int ff_mutex_busy (int n)		{ return s_bLocked[n]; }
int ff_mutex_take (int n)
{
	if (s_bLocked[n]) Bad ("a lock taken twice");
	s_bLocked[n] = true;
	if (n < FF_VOLUMES) s_nLocked = s_nWrites;
	return 1;
}
void ff_mutex_give (int n)
{
	if (!s_bLocked[n]) Bad ("a lock given that is not held");
	s_bLocked[n] = false;
	if (n < FF_VOLUMES && s_nWrites - s_nLocked > s_nLongest) s_nLongest = s_nWrites - s_nLocked;
}
void ff_mutex_let (int n)
{
	if (s_bLocked[FF_VOLUMES]) Bad ("the system's lock kept while others are let in");
	ff_mutex_give (n);
	ff_mutex_take (n);
}

DRESULT disk_read (BYTE, BYTE *p, LBA_t nSector, UINT nCount)
{
	memcpy (p, &s_Disk[(size_t) nSector * 512], nCount * 512);
	return RES_OK;
}

DRESULT disk_write (BYTE, const BYTE *p, LBA_t nSector, UINT nCount)
{
	for (UINT i = 0; i < nCount; i++)
	{
		s_nWrites++;
		if (s_nWrites == s_nFail || s_bWorn) return RES_ERROR;
		if (s_nCut >= 0 && s_nWrites > s_nCut) continue;
		memcpy (&s_Disk[((size_t) nSector + i) * 512], p + i * 512, 512);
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

static FATFS s_FS;
static unsigned s_nFailed = 0;

static void Check (bool bOK, const string &Text)
{
	if (!bOK && s_nFailed++ < 20) printf ("FAILED: %s\n", Text.c_str ());
}

static void Mount (void)	{ f_mount (&s_FS, "SD:", 1); }
static void Unmount (void)	{ f_mount (0, "SD:", 0); }

static bool Exists (const string &Path)
{
	FILINFO Info;
	return f_stat (Path.c_str (), &Info) == FR_OK;
}

static bool Put (const string &Path, const string &Text)
{
	FIL File;
	UINT n = 0;
	if (f_open (&File, Path.c_str (), FA_WRITE | FA_CREATE_ALWAYS) != FR_OK) return false;
	bool bOK = f_write (&File, Text.data (), Text.size (), &n) == FR_OK && n == Text.size ();
	return f_close (&File) == FR_OK && bOK;
}

static string Get (const string &Path)
{
	FIL File;
	UINT n = 0;
	if (f_open (&File, Path.c_str (), FA_READ) != FR_OK) return "none";
	string Text (f_size (&File), 0);
	bool bOK = f_read (&File, &Text[0], Text.size (), &n) == FR_OK && n == Text.size ();
	f_close (&File);
	return bOK ? Text : "unreadable";
}

// As lua/datafile.lua's write
static bool Save (const string &Path, const string &Text)
{
	string Tmp = Path + ".md-tmp";
	bool bOK = Put (Tmp, Text) && f_replace (Tmp.c_str (), Path.c_str ()) == FR_OK;
	if (!bOK) f_unlink (Tmp.c_str ());
	return bOK;
}

static vector<string> List (const string &Dir)
{
	vector<string> Names;
	DIR D;
	FILINFO Info;
	if (f_opendir (&D, Dir.c_str ()) != FR_OK) return Names;
	while (f_readdir (&D, &Info) == FR_OK && Info.fname[0]) Names.push_back (Info.fname);
	f_closedir (&D);
	return Names;
}

// As the boot's datafile.recover_dir
static void CleanUp (const string &Dir)
{
	for (const string &Name : List (Dir))
	{
		if (Name.size () < 8) continue;
		string Base = Dir + "/" + Name.substr (0, Name.size () - 7), End = Name.substr (Name.size () - 7);
		if (End != ".md-old" && End != ".md-tmp") continue;
		if (Exists (Base)) f_unlink ((Dir + "/" + Name).c_str ());
		else if (End == ".md-old") f_rename ((Dir + "/" + Name).c_str (), Base.c_str ());
	}
}

// Whether two names of the folder have the same clusters
static bool Shared (const string &Dir)
{
	map<DWORD, int> Seen;
	for (const string &Name : List (Dir))
	{
		FIL File;
		if (f_open (&File, (Dir + "/" + Name).c_str (), FA_READ) != FR_OK) continue;
		DWORD nCluster = File.obj.sclust;
		f_close (&File);
		if (nCluster != 0 && Seen[nCluster]++ > 0) return true;
	}
	return false;
}

struct TFormat { const char *pName; BYTE nType; unsigned nMB; unsigned nCluster; };
static const TFormat Formats[] =
{
	{ "FAT16", FM_FAT | FM_SFD, 20, 2048 },
	{ "FAT32", FM_FAT32, 40, 512 },
	{ "exFAT", FM_EXFAT, 20, 4096 },
};

static vector<uint8_t> Format (const TFormat &F)
{
	static BYTE Work[65536];
	s_Disk.assign ((size_t) F.nMB << 20, 0);
	s_nCut = s_nFail = -1;
	MKFS_PARM P = { F.nType, 1, 0, 0, F.nCluster };
	Check (f_mkfs ("SD:", &P, Work, sizeof Work) == FR_OK, string (F.pName) + ": f_mkfs");
	return s_Disk;
}

int main (void)
{
	const string Dir = "SD:b", Path = Dir + "/000002_Slow Strings.lua";
	const string Old (3000, 'O'), New (3500, 'N');

	for (const TFormat &F : Formats)
	{
		const vector<uint8_t> Blank = Format (F);
		const bool bExFAT = F.nType == FM_EXFAT;
		// the drive's name (circle-fatfs-label.diff): none, given, and another
		Mount ();
		for (const char *pName : { "", "MYTAKES", "ELEVEN CHAR" })
		{
			char Name[36] = "?";
			if (*pName) Check (f_setlabel ((string ("SD:") + pName).c_str ()) == FR_OK, string (F.pName) + ": f_setlabel");
			Check (f_getlabel ("SD:", Name, 0) == FR_OK && !strcmp (Name, pName), string (F.pName) + ": the name \"" + pName + "\", got \"" + Name + "\"");
		}
		Unmount ();
		long nCuts = 0, nTorn = 0;
		for (int nCase = 0; nCase < 2 * 16; nCase++)	// (with an old file, and without; a sector has 16 entries)
		{
			const bool bHad = nCase & 1;
			const int nBefore = nCase / 2;
			s_Disk = Blank;
			Mount ();
			f_mkdir (Dir.c_str ());
			for (int i = 0; i < nBefore; i++) Put (Dir + "/z" + to_string (i), "q");
			if (bHad) Put (Path, Old);
			Unmount ();
			const vector<uint8_t> Start = s_Disk;

			Mount ();
			s_nWrites = 0;
			Check (Save (Path, New), string (F.pName) + ": a save");
			const long nWrites = s_nWrites;
			Check (Get (Path) == New, string (F.pName) + ": what a save wrote");
			Check (!Exists (Path + ".md-tmp"), string (F.pName) + ": no .md-tmp left");
			Unmount ();

			for (long nCut = 0; nCut <= nWrites; nCut++, nCuts++)
			{
				const string What = string (F.pName) + ", " + to_string (nBefore) + " files, "
						  + (bHad ? "replaced" : "new") + ", cut after " + to_string (nCut);
				s_Disk = Start;
				Mount ();
				s_nWrites = 0;
				s_nCut = nCut;
				Save (Path, New);
				s_nCut = -1;
				Unmount ();

				Mount ();
				Check (!Shared (Dir), What + ": two names have the same clusters");
				CleanUp (Dir);
				string Text = Get (Path);
				if (bExFAT && bHad && Text == "none")
				{
					nTorn++;		// (its entry in two sectors: f_replace)
				}
				else
				{
					Check (Text == New || Text == (bHad ? Old : "none"), What + ": neither old nor new");
				}
				Save (Dir + "/000003_Other.lua", string (3000, 'X'));
				Save (Dir + "/000004_Other.lua", string (3000, 'Y'));
				Check (Get (Path) == Text, What + ": written over by the next saves");
				Unmount ();
			}

			// A cut f_rename: both names on the file's clusters, one removed
			if (bHad)
			{
				const string Leftover = Path + ".md-old";
				for (long nCut = 0; nCut < 8; nCut++)
				{
					s_Disk = Start;
					Mount ();
					s_nWrites = 0;
					s_nCut = nCut;
					f_rename (Path.c_str (), Leftover.c_str ());
					s_nCut = -1;
					Unmount ();
					Mount ();
					CleanUp (Dir);
					Save (Dir + "/000003_Other.lua", string (3000, 'X'));
					Save (Dir + "/000004_Other.lua", string (3000, 'Y'));
					string Text = Get (Path);
					Check (Text == Old || (bExFAT && Text == "none"), string (F.pName) + ", " + to_string (nBefore)
						+ " files: a rename cut after " + to_string (nCut) + ": the file is lost");
					Unmount ();
				}
			}
		}
		Check (nTorn <= nCuts / 50, string (F.pName) + ": too many entries torn");
		printf ("%s: %ld cuts (%ld in the middle of an entry)\n", F.pName, nCuts, nTorn);

		// Both names of a cut rename, and one is saved over
		int nBoth = 0;
		for (int nBefore = 0; nBefore < 16; nBefore++)
		{
			for (long nCut = 0; nCut < 8; nCut++)
			{
				const string A = Dir + "/Alpha performance.lua", B = Dir + "/Beta performance.lua";
				const string What = string (F.pName) + ", " + to_string (nBefore) + " files, a rename cut after "
						  + to_string (nCut);
				s_Disk = Blank;
				Mount ();
				f_mkdir (Dir.c_str ());
				for (int i = 0; i < nBefore; i++) Put (Dir + "/z" + to_string (i), "q");
				Put (A, Old);
				s_nWrites = 0;
				s_nCut = nCut;
				f_rename (A.c_str (), B.c_str ());
				s_nCut = -1;
				Unmount ();
				Mount ();
				if (Exists (A) && Exists (B))
				{
					nBoth++;
					Save (B, New);
					Save (Dir + "/Gamma.lua", string (3000, 'X'));
					Check (Get (A) == Old && Get (B) == New, What + ", then one saved over: the other's contents");
				}
				Unmount ();
			}
		}
		Check (nBoth > 0, string (F.pName) + ": both names never there");

		// An entry cut in two: every other file can still be read, and a new one saved
		if (bExFAT)
		{
			int nTornSeen = 0;
			for (int nBefore = 1; nBefore < 16; nBefore++)
			{
				s_Disk = Blank;
				Mount ();
				f_mkdir (Dir.c_str ());
				for (int i = 0; i < 2 * nBefore; i++) Put (Dir + "/" + to_string (i) + " take.mid", Old);
				Unmount ();
				const vector<uint8_t> Start = s_Disk;
				Mount ();
				s_nWrites = 0;
				Save (Dir + "/" + to_string (nBefore) + " take.mid", New);
				const long nWrites = s_nWrites;
				Unmount ();
				for (long nCut = 0; nCut <= nWrites; nCut++)
				{
					s_Disk = Start;
					Mount ();
					s_nWrites = 0;
					s_nCut = nCut;
					Save (Dir + "/" + to_string (nBefore) + " take.mid", New);
					s_nCut = -1;
					Unmount ();
					Mount ();
					bool bOK = true;
					for (int i = 0; i < 2 * nBefore; i++)
					{
						const string Text = Get (Dir + "/" + to_string (i) + " take.mid");
						if (i != nBefore) bOK = bOK && Text == Old;
						else nTornSeen += Text == "none";
					}
					bOK = bOK && Save (Dir + "/new.mid", New) && Get (Dir + "/new.mid") == New;
					Check (bOK, to_string (2 * nBefore) + " files, cut after " + to_string (nCut)
						+ ": a torn entry hides the files after it");
					Unmount ();
				}
			}
			Check (nTornSeen > 0, "no entry was torn");
		}

		// A worn-out card: what is refused is lost, and nothing else
		s_Disk = Blank;
		Mount ();
		f_mkdir (Dir.c_str ());
		for (int i = 0; i < 40; i++) Put (Dir + "/" + to_string (i) + ".lua", Old);
		s_bWorn = true;
		Check (!Save (Dir + "/3.lua", New), string (F.pName) + ": a save on a worn-out card");
		for (int i = 0; i < 40; i++)
		{
			if (Get (Dir + "/" + to_string (i) + ".lua") != Old)
			{
				Check (false, string (F.pName) + ": a card that takes no writes cannot be read either");
				break;
			}
		}
		Check (f_unlink ((Dir + "/4.lua").c_str ()) != FR_OK && List (Dir).size () == 40,
		       string (F.pName) + ": nor listed");
		s_bWorn = false;
		Check (Save (Dir + "/5.lua", New) && Get (Dir + "/5.lua") == New, string (F.pName) + ": and if it takes them again");
		Unmount ();

		// A large file removed, and replaced
		s_Disk = Blank;
		Mount ();
		DWORD nFree = 0, nAfter = 0;
		FATFS *pFS;
		f_getfree ("SD:", &nFree, &pFS);
		const string Large (12 << 20, 'L');
		for (int i = 0; i < 2; i++)
		{
			Check (Put ("SD:large", Large), string (F.pName) + ": a large file");
			s_nLongest = 0;
			if (i == 0) Check (f_unlink ("SD:large") == FR_OK, string (F.pName) + ": it is removed");
			else Check (Save ("SD:large", "") && f_unlink ("SD:large") == FR_OK, string (F.pName) + ": it is replaced");
			Check (s_nLongest <= 80, string (F.pName) + ": " + to_string (s_nLongest) + " sectors written in one lock");
			f_getfree ("SD:", &nAfter, &pFS);
			Check (nAfter == nFree, string (F.pName) + ": its clusters are free");
			pFS->free_clst = 0xFFFFFFFF;
			f_getfree ("SD:", &nAfter, &pFS);	// (counted in the FAT)
			Check (nAfter == nFree, string (F.pName) + ": its clusters are free in the FAT");
		}
		Unmount ();

		// A file being written while others are looked at: what FatFs has yet to write of it (its folder's sector, the FAT's)
		// goes to the card with whoever reads next. If that write fails, the file's own f_sync or f_close says so
		s_Disk = Blank;
		Mount ();
		f_mkdir (Dir.c_str ());
		f_mkdir ("SD:other");
		Put ("SD:other/a", Old);
		unsigned nSaid = 0;
		for (int bSync = 0; bSync < 2; bSync++)
		{
			for (long nFail = 1; nFail < 400; nFail++)
			{
				const string Name = Dir + "/growing" + to_string (nFail % 3), Where = string (F.pName) + ": write " + to_string (nFail)
					+ " failed, perhaps while another file was read" + (bSync ? ", synced" : "");
				f_unlink (Name.c_str ());
				FIL File;
				UINT n = 0;
				string All;
				s_nWrites = 0;
				s_nFail = nFail;
				bool bOK = f_open (&File, Name.c_str (), FA_WRITE | FA_CREATE_ALWAYS) == FR_OK, bOpen = bOK;
				for (int i = 0; i < 8 && bOK; i++)
				{
					const string Part (700 + 900 * i, 'a' + i);
					All += Part;
					bOK = f_write (&File, Part.data (), Part.size (), &n) == FR_OK && n == Part.size ();
					Get ("SD:other/a");
					if (bSync) f_sync (&File);	// (f_close says it too, or a later one mended it)
				}
				if (bOpen && f_close (&File) != FR_OK) bOK = false;
				const bool bAll = s_nWrites < nFail;
				s_nFail = -1;
				Unmount ();		// (what the memory still has is gone)
				Mount ();
				nSaid += !bOK;
				Check (!bOK || Get (Name) == All, Where + ": said to be written, and it is not");
				// (exFAT: a name whose clusters its bitmap has not. The first to write over it is refused, and frees it)
				Check ((Put (Name, New) || (string (F.pName) == "exFAT" && Put (Name, New))) && Get (Name) == New, Where + ": the next one");
				if (bAll) break;
			}
		}
		Check (nSaid > 10, string (F.pName) + ": no error was seen");
		Unmount ();

		// Card errors
		s_Disk = Blank;
		Mount ();
		s_nWrites = 0;
		Save ("SD:a", Old);
		const long nWrites = s_nWrites;
		for (int nRound = 0; nRound < 10; nRound++)	// (more errors than FatFs has locks: 64)
		{
			for (long nFail = 1; nFail <= nWrites; nFail++)
			{
				string Name = "SD:f" + to_string (nFail);
				s_nWrites = 0;
				s_nFail = nFail;
				Save (Name, Old);
				s_nFail = -1;
				Check (Save (Name, New) && Get (Name) == New, string (F.pName) + ": write "
					+ to_string (nFail) + " failed once: the next save too");
			}
		}
		Unmount ();
	}

	printf (s_nFailed ? "%u FAILED\n" : "ok\n", s_nFailed);
	return s_nFailed ? 1 : 0;
}
