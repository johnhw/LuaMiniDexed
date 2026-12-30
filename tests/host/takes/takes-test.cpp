//
// takes-test.cpp: a recording written to its file while it is played (src/core/takewriter.h), on a disk in memory
// with Circle's FatFs, from the real recorder, whose samples say which they are.
//
//   the power   goes after any sector written, on FAT16, FAT32 and exFAT, with other files' holes in the free space
//               and old sound where the new goes: the file says so much as the last header had, and that is the
//               sound recorded; the next start's mend leaves it that long and no longer, and gives the clusters
//               back; what is saved afterwards goes over nothing, and no other file changed
//   the end     as asked; when the volume is full, WAV's 4 GB are, or the card is slower than the sound: the file
//               ends there, whole, and says why. A next one from that frame on has no gap
//   the mend    cut after any of its sectors, or its card failing at any command, is done again by the next: the
//               header's three sizes and the file's agree, in every format, and all else in it is as it was
//   the note    is there, whole, before the file is; never over another's: then the take is refused
//   a card      that fails once, or for good, that is read-only or pulled out: it is told, and what the header said is there
//   an abort    leaves nothing, and no note of another take's is touched if it had not begun yet
//   a file      that cannot be removed (an abort, a take with nothing in it) keeps its note, it is told, and the next mend
//               has it
//   a save      with the sound muted (src/core/savewriter.h) is cut, fails and is mended as a take is, its file in one run,
//               in many, or written by FatFs; over another's note it is saved, and the note stays
//
#include "takewriter.h"
#include "savewriter.h"
#include <fatfs/diskio.h>
#include <map>
#include <new>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <vector>

using namespace std;

static vector<uint8_t> s_Disk;
static map<LBA_t, vector<uint8_t>> s_Sparse;	// (instead: a disk of s_nSparse sectors, without the sound)
static uint64_t s_nSparse = 0;
struct TWritten { LBA_t nSector; uint8_t Was[512], Is[512]; };
static vector<TWritten> *s_pJournal = 0;
static long s_nWrites = 0, s_nFail = -1, s_nReads = 0, s_nReadFail = -1;
static bool s_bWorn = false, s_bGone = false, s_bProtected = false;
static bool s_bLocked[FF_VOLUMES + 1];
static long s_nLockedAt = 0, s_nLongest = 0;	// sectors written under one lock
static unsigned s_nFailed = 0;

static void Check (bool bOK, const string &Text)
{
	if (!bOK && s_nFailed++ < 25) printf ("FAILED: %s\n", Text.c_str ());
}

extern "C"
{
DSTATUS disk_initialize (BYTE)		{ return s_bGone ? STA_NOINIT : s_bProtected ? STA_PROTECT : 0; }
DSTATUS disk_status (BYTE)		{ return s_bGone ? STA_NOINIT : s_bProtected ? STA_PROTECT : 0; }
DWORD get_fattime (void)		{ return 0x5A210000; }
void *ff_memalloc (UINT n)		{ return malloc (n); }
void ff_memfree (void *p)		{ free (p); }
static void Bad (const char *p)		{ printf ("FAILED: %s\n", p); exit (1); }
int ff_mutex_create (int)		{ return 1; }
void ff_mutex_delete (int)		{}
int ff_mutex_busy (int n)		{ return s_bLocked[n]; }
int ff_mutex_take (int n)
{
	if (s_bLocked[n]) Bad ("a lock taken twice");
	s_bLocked[n] = true;
	if (n < FF_VOLUMES) s_nLockedAt = s_nWrites;
	return 1;
}
void ff_mutex_give (int n)
{
	if (!s_bLocked[n]) Bad ("a lock given that is not held");
	s_bLocked[n] = false;
	if (n < FF_VOLUMES && s_nWrites - s_nLockedAt > s_nLongest) s_nLongest = s_nWrites - s_nLockedAt;
}
void ff_mutex_let (int n)		{ ff_mutex_give (n); ff_mutex_take (n); }

DRESULT disk_read (BYTE, BYTE *p, LBA_t nSector, UINT nCount)
{
	if (s_bGone) return RES_NOTRDY;
	if (++s_nReads == s_nReadFail) return RES_ERROR;
	if (s_nSparse != 0)
	{
		for (UINT i = 0; i < nCount; i++)
		{
			auto It = s_Sparse.find (nSector + i);
			if (It == s_Sparse.end ()) memset (p + i * 512, 0, 512); else memcpy (p + i * 512, &It->second[0], 512);
		}
		return RES_OK;
	}
	memcpy (p, &s_Disk[(size_t) nSector * 512], nCount * 512);
	return RES_OK;
}

DRESULT disk_write (BYTE, const BYTE *p, LBA_t nSector, UINT nCount)
{
	if (s_bGone) return RES_NOTRDY;
	if (s_bProtected) return RES_WRPRT;
	for (UINT i = 0; i < nCount; i++)
	{
		s_nWrites++;
		if (s_nWrites == s_nFail || s_bWorn) return RES_ERROR;
		if (s_nSparse != 0)
		{
			if (nCount < 64) s_Sparse[nSector + i].assign (p + i * 512, p + i * 512 + 512);
			continue;
		}
		uint8_t *pTo = &s_Disk[((size_t) nSector + i) * 512];
		if (s_pJournal != 0)
		{
			s_pJournal->push_back (TWritten ());
			TWritten &W = s_pJournal->back ();
			W.nSector = nSector + i;
			memcpy (W.Was, pTo, 512);
			memcpy (W.Is, p + i * 512, 512);
		}
		memcpy (pTo, p + i * 512, 512);
	}
	return RES_OK;
}

DRESULT disk_ioctl (BYTE, BYTE nCommand, void *p)
{
	if (nCommand == GET_SECTOR_COUNT) *(LBA_t *) p = s_nSparse != 0 ? s_nSparse : s_Disk.size () / 512;
	if (nCommand == GET_SECTOR_SIZE) *(WORD *) p = 512;
	if (nCommand == GET_BLOCK_SIZE) *(DWORD *) p = 1;
	return RES_OK;
}
}

// The removal of a recording that the card refuses (its note's is not)
static bool s_bKept = false;
extern "C" FRESULT __real_f_unlink (const TCHAR *pPath);
extern "C" FRESULT __wrap_f_unlink (const TCHAR *pPath)
{
	return s_bKept && strstr (pPath, ".wav") != 0 ? FR_DISK_ERR : __real_f_unlink (pPath);
}

static FATFS s_FS;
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

// (what it returns is good for three more calls. Kept, as are the journals below: large blocks taken and given back some thousand
// times were half the test's time, in the kernel, under the sanitizer)
static const string &Get (const string &Path)
{
	static const string None = "none", Unreadable = "unreadable";
	static string Kept[4];
	static unsigned nNext = 0;
	FIL File;
	UINT n = 0;
	if (f_open (&File, Path.c_str (), FA_READ) != FR_OK) return None;
	string &Text = Kept[nNext++ % 4];
	Text.assign (f_size (&File), 0);
	bool bOK = f_read (&File, &Text[0], Text.size (), &n) == FR_OK && n == Text.size ();
	f_close (&File);
	return bOK ? Text : Unreadable;
}

static DWORD FreeClusters (void)	// (counted, not remembered)
{
	Unmount ();
	Mount ();
	s_FS.free_clst = 0xFFFFFFFF;
	DWORD n = 0;
	FATFS *p;
	f_getfree ("SD:", &n, &p);
	return n;
}

// ---- The sound: each sample says which it is

static const unsigned Rate = 4000, Channels = 2;	// (slow: a header every 320 KB)
static const unsigned FrameBytes = Channels * 4;
static float Sample (uint64_t n)	{ return (float) (1 + n % 0xFFFFFF) / 16777216.0f; }

static vector<float> s_Ring;
static CRecorder s_Recorder;
static uint64_t s_nFrame = 0;
static void Ring (size_t nFrames)
{
	s_Recorder.Clear ();
	s_Ring.assign (nFrames * Channels, 0.0f);
	s_Recorder.SetBuffer (&s_Ring[0], nFrames, Channels);
	s_Recorder.Configure (true, 0);
	s_Recorder.Start ();
	s_nFrame = 0;
}
static void Play (unsigned nChunks)
{
	float Chunk[256 * Channels];
	while (nChunks-- > 0)
	{
		for (unsigned i = 0; i < 256 * Channels; i++) Chunk[i] = Sample (s_nFrame * Channels + i);
		s_Recorder.Write (Chunk, Channels, 256, false);
		s_nFrame += 256;
	}
}

static uint32_t Ld32 (const string &s, size_t n)	{ uint32_t v; memcpy (&v, &s[n], 4); return v; }

// The frames a player finds, and whether they are those from nFrom on; -1: no recording
static long Plays (const string &Path, uint64_t nFrom, const string &At, uint64_t *pSize = 0)
{
	FIL File;
	UINT n = 0;
	if (f_open (&File, Path.c_str (), FA_READ) != FR_OK) return -1;
	static string Text;			// (kept, as Get's)
	Text.assign (1024, 0);
	long nFrames = -1;
	if (f_read (&File, &Text[0], 1024, &n) == FR_OK && n == 1024 && Text.compare (0, 4, "RIFF") == 0)
	{
		const uint32_t nData = Ld32 (Text, 1020);
		if (pSize != 0) *pSize = f_size (&File);
		Text.assign (nData, 0);
		Check (f_read (&File, &Text[0], nData, &n) == FR_OK && n == nData, At + ": not all that the header says can be read");
		const float *p = (const float *) Text.data ();
		bool bGood = true;
		for (uint32_t i = 0; i < nData / 4; i++) if (p[i] != Sample (nFrom * Channels + i)) bGood = false;
		Check (bGood, At + ": the sound is not what was played");
		nFrames = nData / FrameBytes;
	}
	f_close (&File);
	return nFrames;
}

// The header's sizes: RIFF's, fact's if it has one, data's; the file's: all of so many frames
static void Agrees (const string &Path, uint64_t nFrames, const string &At)
{
	const string &Text = Get (Path);
	if (Text.size () < 1024) { Check (false, At + ": no file"); return; }
	const unsigned nFrame = (uint8_t) Text[32] | (uint8_t) Text[33] << 8;
	const size_t nFact = 20 + Ld32 (Text, 16);
	Check (Text.size () == 1024 + nFrames * nFrame, At + ": its size is " + to_string (Text.size ()));
	Check (Ld32 (Text, 4) == Text.size () - 8, At + ": RIFF says " + to_string (Ld32 (Text, 4)));
	Check (Ld32 (Text, 1020) == Text.size () - 1024, At + ": data says " + to_string (Ld32 (Text, 1020)));
	Check (Text.compare (nFact, 4, "fact") != 0 || Ld32 (Text, nFact + 8) == nFrames, At + ": fact says " + to_string (Ld32 (Text, nFact + 8)));
}

static CWavSave::TBroadcast s_Broadcast;
static int Begin (CTakeWriter &T, const string &Path, uint64_t nFrom, uint64_t nTo)
{
	return T.Begin (Path.c_str (), CWavSave::FormatFloat32, Channels, Rate, nFrom, nTo, &s_Broadcast);
}
static void Finish (CTakeWriter &T)
{
	for (long i = 0; T.IsRunning (); i++)
	{
		if (i > 1000000) Bad ("a take does not end");
		T.Step ();
	}
}

struct TFormat { const char *pName; BYTE nType; unsigned nMB; unsigned nCluster; };
static const TFormat Formats[] =
{
	{ "FAT16/2K", FM_FAT | FM_SFD, 40, 2048 }, { "FAT32/512", FM_FAT32, 48, 512 },
	{ "exFAT/4K", FM_EXFAT, 40, 4096 }, { "exFAT/32K", FM_EXFAT, 48, 32768 },
};
static const string Take = "SD:r/0001.wav", Note = string ("SD:/") + CTakeNote::Name;
static const string Small (9000, 'h');
static void Undo (vector<TWritten> &Was)
{
	for (size_t i = Was.size (); i-- > 0; ) memcpy (&s_Disk[(size_t) Was[i].nSector * 512], Was[i].Was, 512);
	Was.clear ();
}

// A volume that was in use: old sound (another recording's, with its header) in what is free, and holes
static void Format (const TFormat &F)
{
	static BYTE Work[65536];
	s_Disk.assign ((size_t) F.nMB << 20, 0);
	s_nFail = -1;
	s_bWorn = s_bGone = s_bProtected = false;
	MKFS_PARM P = { F.nType, 1, 0, 0, F.nCluster };
	Check (f_mkfs ("SD:", &P, Work, sizeof Work) == FR_OK, string (F.pName) + ": f_mkfs");
	Mount ();
	f_mkdir ("SD:r");
	uint8_t Header[1024];
	CWavSave::MakeHeader (Header, Channels, Rate, CWavSave::FormatFloat32, 100000, 0);
	string Old;
	while (Old.size () < (size_t) F.nMB * 700000) Old += string ((char *) Header, 1024) + string (1024, (char) 0x3E);
	Put ("SD:old", Old);
	f_unlink ("SD:old");
	for (int i = 0; i < 60; i++) Put ("SD:r/h" + to_string (i), Small);
	for (int i = 0; i < 60; i++) if (i % 3) f_unlink (("SD:r/h" + to_string (i)).c_str ());
	Unmount ();
}

static void TestCuts (const TFormat &F, bool bLong)
{
	Format (F);
	const DWORD nFree = FreeClusters ();
	vector<uint8_t> Start = s_Disk;
	vector<TWritten> Journal;

	// (the sound comes at about the speed that it is written, so that the writer waits for it now and then)
	static CTakeWriter T (&s_Recorder);
	Ring (200000);
	Play (20);
	const uint64_t nFrom = 1000, nEnd = nFrom + 200001;
	vector<pair<size_t, long>> Said;		// (from so many sectors on the header has so many frames)
	Mount ();
	s_pJournal = &Journal;
	s_nLongest = 0;
	Check (Begin (T, Take, nFrom, CTakeWriter::Open) == 0, string (F.pName) + ": begun");
	Check (Begin (T, Take, nFrom, CTakeWriter::Open) == -101, string (F.pName) + ": one at a time");
	size_t nThere = 0, nEnding = 0;			// (as many sectors as there were before its last step)
	while (T.IsRunning ())
	{
		nEnding = Journal.size ();
		const long nWas = (long) T.GetGoodFrames ();
		T.Step ();
		if (nThere == 0 && T.GetBytes () > 0 && Exists (Take) && Get (Take).size () >= 1024) nThere = Journal.size ();
		if ((long) T.GetGoodFrames () != nWas) Said.push_back ({ Journal.size (), (long) T.GetGoodFrames () });
		if (s_nFrame < nEnd) Play (8);
		else T.EndAt (nEnd);
	}
	s_pJournal = 0;
	const string Name = F.pName;
	const long nLocked = s_nLongest;
	Check (T.GetState () == CTakeWriter::StateDone && T.GetError () == 0, Name + ": done");
	Check (s_nLongest <= 260, Name + ": " + to_string (s_nLongest) + " sectors written under one lock");
	uint64_t nSize = 0;
	Check (Plays (Take, nFrom, Name, &nSize) == (long) (nEnd - nFrom), Name + ": as long as asked");
	Check (nSize == 1024 + (nEnd - nFrom) * FrameBytes, Name + ": its size");
	Check (!Exists (Note), Name + ": no note left");
	Unmount ();
	const DWORD nTakes = (DWORD) ((nSize + F.nCluster - 1) / F.nCluster);
	Check (FreeClusters () == nFree - nTakes, Name + ": it has its clusters and no more");
	Unmount ();

	// Every state that the disk went through (each sector on its own, the next on top)
	s_Disk = Start;
	long nCuts = 0, nNone = 0, nMended = 0, nAgain = 0, nTorn = 0;
	DWORD nLost = 0;
	for (size_t nCut = 0; nCut <= Journal.size (); nCut++)
	{
		if (nCut > 0) memcpy (&s_Disk[(size_t) Journal[nCut - 1].nSector * 512], Journal[nCut - 1].Is, 512);
		bool bNear = nCut < 60 || nCut + 40 > Journal.size ();
		for (auto &S : Said) if (nCut + 4 > S.first && nCut < S.first + 4) bNear = true;
		if (!bLong && !bNear && nCut % 61 != 0) continue;
		nCuts++;
		const string At = Name + " cut after " + to_string (nCut);
		static vector<TWritten> Undo1, Mend;
		Undo1.clear ();
		s_pJournal = &Undo1;
		Mount ();
		long nMust = -1;
		if (nCut >= nThere) nMust = 0;
		for (auto &S : Said) if (nCut >= S.first) nMust = S.second;
		const long nPlays = Plays (Take, nFrom, At);
		Check (nPlays >= nMust, At + ": plays " + to_string (nPlays) + ", not " + to_string (nMust));
		if (nPlays < 0) nNone++;
		const string Was = nPlays > 0 ? Get (Take).substr (0, 1024) : "";
		const bool bTorn = nPlays > 0 && Ld32 (Was, 4) != Ld32 (Was, 1020) + 1016;	// (one sector of the header is new)
		nTorn += bTorn;

		// The next start
		static CTakeWriter Mender (&s_Recorder);
		const bool bNote = Exists (Note);
		Check (Mender.BeginMend ("SD:") == 0, At + ": a mend");
		Finish (Mender);
		Mend = Undo1;
		Check (Mender.GetState () != CTakeWriter::StateFailed, At + ": mended, " + to_string (Mender.GetError ()));
		Check (!Exists (Note), At + ": the note stays");
		uint64_t nNow = 0;
		const long nAfter = Plays (Take, nFrom, At + ", mended", &nNow);
		Check (nPlays <= 0 || nAfter == nPlays, At + ": the mend changed it");
		if (bNote && nPlays > 0)
		{
			nMended++;
			Agrees (Take, nPlays, At + ", mended");
			Check ((long) Mender.GetGoodFrames () == nPlays && Mender.GetRate () == Rate, At + ": what is said of it");
			// (no name may have what was just being laid out, exFAT's bitmap has it at once; or what was
			// just being freed)
			const DWORD nHas = (DWORD) ((nNow + F.nCluster - 1) / F.nCluster), nNowFree = FreeClusters ();
			Check (nNowFree <= nFree - nHas, At + ": it has too few clusters");
			if (nCut <= nEnding && F.nType != FM_EXFAT && nFree - nHas - nNowFree > nLost) nLost = nFree - nHas - nNowFree;
		}
		if (bNote && nPlays == 0) Check (!Exists (Take), At + ": an empty one stays");
		if (nCuts % 5 == 0)
		{
			const string Before = Get (Take);
			static const string Later (3 << 20, 'x');
			Put ("SD:r/after", Later);
			Unmount ();
			Mount ();
			Check (Get (Take) == Before, At + ": a later save goes over it");
			bool bOthers = true;
			for (int i = 0; i < 60; i += 3) if (Get ("SD:r/h" + to_string (i)) != Small) bOthers = false;
			Check (bOthers, At + ": another file changed");
		}
		Unmount ();
		// The mend cut too, after each of its sectors; then another
		for (size_t nMend = 0; bNote && nPlays > 0 && (bTorn || nCuts % (bLong ? 61 : 9) == 0) && nMend < Mend.size (); nMend++)
		{
			Undo (Undo1);
			for (size_t i = 0; i < nMend; i++)
			{
				Undo1.push_back (Mend[i]);
				memcpy (Undo1.back ().Was, &s_Disk[(size_t) Mend[i].nSector * 512], 512);
				memcpy (&s_Disk[(size_t) Mend[i].nSector * 512], Mend[i].Is, 512);
			}
			const string Then = At + ", its mend after " + to_string (nMend);
			Mount ();
			Mender.BeginMend ("SD:");
			Finish (Mender);
			Check (Mender.GetState () != CTakeWriter::StateFailed && !Exists (Note), Then + ": mended");
			Agrees (Take, nPlays, Then);
			Check (Plays (Take, nFrom, Then) == nPlays, Then + ": the sound");
			Unmount ();
			nAgain++;
		}
		s_pJournal = 0;
		Undo (Undo1);
	}
	Check (nTorn > 0, Name + ": no cut between the header's sectors");
	Check (nLost <= 256, Name + ": " + to_string (nLost) + " clusters lost");
	printf ("%-10s %zu sectors, %ld cuts: %ld before there is a file, %ld mended (%ld with the mend cut), at most %u clusters lost; at most %ld sectors under one lock\n",
		F.pName, Journal.size (), nCuts, nNone, nMended, nAgain, (unsigned) nLost, nLocked);
	fflush (stdout);
}

static void TestEnds (const TFormat &F, bool bLong)
{
	const string Name = F.pName;
	static CTakeWriter T (&s_Recorder);

	// The volume fills up
	Format (F);
	Ring (100000);
	Mount ();
	Begin (T, Take, 0, CTakeWriter::Open);
	while (T.IsRunning ()) { T.Step (); Play (8); }
	Check (T.GetState () == CTakeWriter::StateDone && T.GetError () == CTakeWriter::ErrorRoom, Name + ": full, and said");
	Check (Plays (Take, 0, Name + ": full") == (long) T.GetFrames () && T.GetFrames () > 100000, Name + ": full, and whole");
	Check (Put ("SD:r/0001.mid", string (1 << 20, 'm')), Name + ": full, and room for its MIDI file");
	Unmount ();
	Mount ();

	// Slower than the sound; and the next, from the frame now
	Format (F);
	Ring (100000);
	Mount ();
	Begin (T, Take, 0, CTakeWriter::Open);
	while (T.IsRunning ()) { T.Step (); Play (T.GetFrames () > 50000 ? 120 : 8); }
	Check (T.GetState () == CTakeWriter::StateDone && T.GetError () == CTakeWriter::ErrorSlow, Name + ": slow, and said");
	Check (Plays (Take, 0, Name + ": slow") == (long) T.GetFrames () && T.GetFrames () > 40000, Name + ": slow, and whole");
	const uint64_t nNow = s_Recorder.GetTotalFrames ();
	Check (Begin (T, "SD:r/0002.wav", nNow, CTakeWriter::Open) == 0, Name + ": another begun");
	while (T.GetFrames () < 40000) { T.Step (); Play (8); }
	T.EndAt (nNow + 50000);
	Play (200);
	Finish (T);
	Check (Plays ("SD:r/0002.wav", nNow, Name + ": the next") == 50000, Name + ": the next, whole");

	// One after another with no gap; the second begun when its first frames have long been played
	const uint64_t nA = s_nFrame;
	Play (60);
	Begin (T, "SD:r/0003.wav", nA, nA + 7001);
	Finish (T);
	Play (60);
	Begin (T, "SD:r/0004.wav", nA + 7001, nA + 20000);
	Finish (T);
	Check (   Plays ("SD:r/0003.wav", nA, Name + ": a") == 7001
	       && Plays ("SD:r/0004.wav", nA + 7001, Name + ": b") == 12999, Name + ": two with no gap");

	// Given up, and nothing in it
	DWORD nFree = FreeClusters ();
	Begin (T, "SD:r/0005.wav", nA + 20000, CTakeWriter::Open);
	for (int i = 0; i < 30; i++) T.Step ();
	T.Abort ();
	Finish (T);
	Check (T.GetState () == CTakeWriter::StateAborted && !Exists ("SD:r/0005.wav") && !Exists (Note), Name + ": aborted");
	Check (FreeClusters () == nFree, Name + ": aborted, every cluster back");
	Begin (T, "SD:r/0005.wav", s_nFrame, CTakeWriter::Open);
	T.EndAt (s_nFrame);
	Finish (T);
	Check (T.GetError () == CTakeWriter::ErrorNothing && !Exists ("SD:r/0005.wav"), Name + ": of no length: no file");
	Check (FreeClusters () == nFree, Name + ": of no length, every cluster back");
	Unmount ();

	// The card fails: once, at any write; or from then on, or it goes
	Format (F);
	const vector<uint8_t> Blank = s_Disk;
	for (int nHow = 0; nHow < 3; nHow++)
	{
		for (long nAt = 1; nAt < 3000; nAt += bLong ? (nAt < 400 ? 1 : 29) : nAt < 30 ? 1 : 411)
		{
			const string At = Name + (nHow == 0 ? ": a write fails, " : nHow == 1 ? ": worn from " : ": pulled out at ") + to_string (nAt);
			s_Disk = Blank;
			Ring (60000);
			Play (300);
			Mount ();
			s_nWrites = 0;
			s_nFail = nHow == 0 ? nAt : -1;
			Begin (T, Take, s_nFrame - 50000, CTakeWriter::Open);
			const uint64_t nFrom = T.GetFrom ();
			for (int i = 0; T.IsRunning (); i++)
			{
				if (nHow > 0 && s_nWrites >= nAt) (nHow == 1 ? s_bWorn : s_bGone) = true;
				T.Step ();
				Play (4);
				if (i == 300) T.EndAt (s_nFrame);
			}
			const long nGood = (long) T.GetGoodFrames ();
			// (a write that only FatFs's note needed may fail with nothing lost)
			Check (nHow == 0 || nAt > 2500 || T.GetState () == CTakeWriter::StateFailed, At + ": told");
			s_bWorn = s_bGone = false;
			s_nFail = -1;
			Unmount ();
			Mount ();
			const long nPlays = Plays (Take, nFrom, At);
			Check (nGood == 0 || nPlays == nGood || (nHow > 0 && nPlays >= nGood), At + ": plays " + to_string (nPlays) + ", said " + to_string (nGood));
			static CTakeWriter Mender (&s_Recorder);
			Mender.BeginMend ("SD:");
			Finish (Mender);
			Check (nPlays <= 0 || Plays (Take, nFrom, At + ", mended") == nPlays, At + ": mended");
			Check (Put ("SD:r/x", "x") && Get ("SD:r/x") == "x", At + ": the card is used on");
			Unmount ();
		}
	}
	s_Disk = Blank;
	Mount ();
	s_bProtected = true;
	Begin (T, Take, s_nFrame - 5000, CTakeWriter::Open);
	Finish (T);
	Check (T.GetState () == CTakeWriter::StateFailed && T.GetError () == -(int) FR_WRITE_PROTECTED, Name + ": read-only, and said");
	s_bProtected = false;
	Unmount ();

	// A note of somebody else's names no file of ours
	Mount ();
	for (const char *pText : { "SD:r/h0", "SD:r/none.wav", "USB:r/h0", "", "\xff\xff\xff" })
	{
		Put (Note, pText);
		T.BeginMend ("SD:");
		Finish (T);
		Check (Get ("SD:r/h0") == Small && !Exists (Note), Name + ": a note that names no recording");
	}
	T.BeginMend ("SD:");
	Finish (T);
	Check (T.GetState () == CTakeWriter::StateNone, Name + ": nothing to mend");
	Unmount ();
}

// A file cut off, of each format, whose header says what a cut could leave, or never would: mended, also when the card
// fails at each command of the mend
static void TestMend (const TFormat &F)
{
	static CTakeWriter T (&s_Recorder);
	static const struct { CWavSave::TFormat Format; unsigned nChannels; const char *pName; } Kinds[] =
	{
		{ CWavSave::FormatPCM16, 2, "16 bits" }, { CWavSave::FormatFloat32, 2, "float" },
		{ CWavSave::FormatPCM16, 6, "16 bits, 6 channels" }, { CWavSave::FormatFloat32, 8, "float, 8 channels" },
		{ CWavSave::FormatPCM16, 1, "16 bits, mono" },
	};
	const uint32_t nHas = 5000, nOld = 3000;		// (frames in the file; as the older header had it)
	CWavSave::TBroadcast B = {};
	strcpy (B.Description, "a take");
	B.nTimeReference = 0x123456789Aull;
	Format (F);
	const vector<uint8_t> Blank = s_Disk;
	long nFailures = 0;
	Ring (20000);
	Play (20);
	for (auto &K : Kinds)
	{
		const unsigned nFrame = K.nChannels * CWavSave::SampleBytes (K.Format);
		uint8_t Old[1024], New[1024], Right[1024];
		string Sound (nHas * nFrame, 0);
		for (size_t i = 0; i < Sound.size (); i++) Sound[i] = (char) (i * 7 + i / 251);
		struct { const char *pName; uint32_t nFirst, nSecond, nMore, nWant; } Cuts[] =
		{
			{ "between the sectors", nHas, nOld * nFrame, 0, nOld },
			{ "the second alone", nOld, nHas * nFrame, 0, nHas },
			{ "as it should be", nHas, nHas * nFrame, 0, nHas },
			{ "not whole frames", nOld, nOld * nFrame + nFrame - 1, nFrame - 1, nOld },
			{ "more than there is", nHas, 0xFFFFFFF0u, 0, nHas },
			{ "nothing yet", nHas, 0, 0, 0 },
		};
		for (auto &C : Cuts)
		{
			const string At = string (F.pName) + ", " + K.pName + ", " + C.pName;
			CWavSave::MakeHeader (New, K.nChannels, 48000, K.Format, C.nFirst, &B);
			CWavSave::MakeHeader (Old, K.nChannels, 48000, K.Format, nOld, &B);
			CWavSave::MakeHeader (Right, K.nChannels, 48000, K.Format, C.nWant, &B);
			memcpy (New + 512, Old + 512, 512);
			for (int i = 0; i < 4; i++) New[1020 + i] = (uint8_t) (C.nSecond >> 8 * i);
			static vector<TWritten> Made, Since;
			Made.clear ();
			Since.clear ();
			s_pJournal = &Made;
			Mount ();
			Put (Take, string ((char *) New, 1024) + Sound);
			Put (Note, Take + "\r\n(...)\r\n");
			Unmount ();
			s_pJournal = &Since;
			auto Mended = [&] (const string &At)
			{
				Check (T.GetState () == CTakeWriter::StateDone && T.GetError () == 0 && !Exists (Note), At + ": mended");
				Check (T.GetFrames () == C.nWant && T.GetRate () == 48000, At + ": what is said of it");
				if (C.nWant == 0) { Check (!Exists (Take), At + ": an empty one stays"); return; }
				Agrees (Take, C.nWant, At);
				Check (Get (Take) == string ((char *) Right, 1024) + Sound.substr (0, C.nWant * nFrame), At + ": all else as it was");
			};
			// (0: nothing fails; then each read, then each write)
			for (int nHow = 0; nHow < 3; nHow++)
			{
				for (long nAt = 1; ; nAt++)
				{
					Undo (Since);
					Mount ();
					s_nReads = s_nWrites = 0;
					if (nHow == 1) s_nReadFail = nAt;
					if (nHow == 2) s_nFail = nAt;
					T.BeginMend ("SD:");
					Finish (T);
					const bool bFailed = nHow > 0 && (nHow == 1 ? s_nReads : s_nWrites) >= nAt;
					s_nReadFail = s_nFail = -1;
					if (!bFailed) { Mended (At); Unmount (); break; }
					nFailures++;
					const string Then = At + (nHow == 1 ? ", read " : ", write ") + to_string (nAt) + " fails";
					// (a write of FatFs's second table or of its note may fail with nothing lost)
					if (T.GetState () != CTakeWriter::StateFailed) { Mended (Then); Unmount (); continue; }
					Check (T.GetError () != 0, Then + ": told");
					Unmount ();
					Mount ();
					// (an error as the note itself was removed, and it has gone: nothing has failed)
					const bool bNote = Exists (Note);
					Check (bNote, Then + ": said to have failed, and the note has gone");
					// Nothing is recorded there before it is mended
					if (bNote)
					{
						Begin (T, "SD:r/0002.wav", 0, 4000);
						Finish (T);
						Check (T.GetState () == CTakeWriter::StateFailed && T.GetError () == CTakeWriter::ErrorUnmended, Then + ": a new take is refused");
						Check (!Exists ("SD:r/0002.wav") && Get (Note).compare (0, Take.size (), Take) == 0, Then + ": ... and the note stays");
						T.BeginMend ("SD:");
						Finish (T);
						if (C.nWant == 0 && T.GetState () == CTakeWriter::StateNone)	// (its file went the first time)
							Check (!Exists (Take) && !Exists (Note), Then + ": then nothing is left");
						else Mended (Then + ", then");
					}
					Begin (T, "SD:r/0002.wav", 0, 4000);
					Finish (T);
					Check (Plays ("SD:r/0002.wav", 0, Then) == 4000 && !Exists (Note), Then + ": then a new take");
					Unmount ();
				}
			}
			s_pJournal = 0;
			Undo (Since);
			Undo (Made);
		}
	}

	// The note: whole before there is a file, or no take
	for (long nAt = 0; nAt < 20; nAt++)
	{
		const string At = string (F.pName) + ": the note, write " + to_string (nAt) + " fails";
		s_Disk = Blank;
		Mount ();
		s_nWrites = 0;
		s_nFail = nAt == 0 ? -1 : nAt;
		Begin (T, Take, 0, 4000);
		T.Step ();
		const bool bFailed = nAt > 0 && s_nWrites >= nAt;
		s_nFail = -1;
		// (or a write that FatFs can do without)
		if (!T.IsRunning ()) Check (bFailed && !Exists (Take), At + ": no file without it, and said");
		else Check (Get (Note).compare (0, Take.size () + 2, Take + "\r\n") == 0, At + ": it is there");
		T.Abort ();
		Finish (T);
		Unmount ();
		Mount ();
		T.BeginMend ("SD:");			// (what a card that failed left of it)
		Finish (T);
		Begin (T, Take, 0, 4000);
		Finish (T);
		Check (T.GetState () == CTakeWriter::StateDone, At + ": a take after it");
		Unmount ();
		if (!bFailed && nAt > 0) break;
		Check (nAt < 19, At + ": the note never came");
	}
	s_Disk = Blank;
	Mount ();
	{
		FIL File;
		UINT n;
		static const char Zeros[4096] = {};
		f_open (&File, "SD:full", FA_WRITE | FA_CREATE_ALWAYS);
		while (f_write (&File, Zeros, sizeof Zeros, &n) == FR_OK && n == sizeof Zeros) {}
		f_close (&File);
	}
	Begin (T, Take, 0, 4000);
	Finish (T);
	Check (T.GetState () == CTakeWriter::StateFailed && T.GetError () == CTakeWriter::ErrorRoom, string (F.pName) + ": no room for the note, and said");
	Check (!Exists (Take) && !Exists (Note), string (F.pName) + ": no room for the note: nothing is left");
	f_unlink ("SD:full");
	f_mkdir (Note.c_str ());			// (what no mend takes away)
	T.BeginMend ("SD:");
	Finish (T);
	Begin (T, Take, 0, 4000);
	Finish (T);
	Check (T.GetError () == CTakeWriter::ErrorUnmended && !Exists (Take), string (F.pName) + ": a folder in the note's place, and said");
	Unmount ();
	printf ("%-10s mends of each format, and %ld whose card failed\n", F.pName, nFailures);
}

// A take that is to leave no file, whose file the card does not remove: its note stays, for the mend
static void TestKept (const TFormat &F)
{
	static CTakeWriter T (&s_Recorder), Mender (&s_Recorder);
	const string Name = F.pName;
	Format (F);
	const vector<uint8_t> Blank = s_Disk;
	Ring (20000);
	Play (60);

	// (an abort as soon as there is a file, and after some of the sound; no sound; the loop come round at once;
	// a write that fails before there is any)
	long nFailures = 0;
	for (long nHow = -4; nHow < 60; nHow++)
	{
		const string At = Name + ": its file kept, " + (nHow == -4 ? "aborted as it began" : nHow == -3 ? "aborted"
			: nHow == -2 ? "no sound" : nHow == -1 ? "too slow at once" : "write " + to_string (nHow + 1) + " fails");
		s_Disk = Blank;
		Mount ();
		s_bKept = true;
		s_nWrites = 0;
		s_nFail = nHow >= 0 ? nHow + 1 : -1;
		const uint64_t nFrom = nHow == -2 ? s_nFrame : s_nFrame - 10000;
		Begin (T, Take, nFrom, CTakeWriter::Open);
		if (nHow == -2) T.EndAt (nFrom);
		if (nHow == -1) Play (200);
		// (a first header is written after a second: 4000 frames)
		for (int i = 0; i < (nHow == -3 ? 30 : nHow == -4 ? 2 : 0); i++) T.Step ();
		if (nHow == -3) Check (T.GetGoodFrames () > 0, At + ": there is something in it");
		if (nHow < -2) T.Abort ();
		else if (nHow >= 0) for (int i = 0; i < 100 && T.IsRunning () && s_nWrites <= nHow; i++) T.Step ();
		if (nHow >= 0) T.EndAt (s_nFrame);
		Finish (T);
		s_nFail = -1;
		if (nHow < 0)
		{
			Check (T.GetState () == (nHow < -2 ? CTakeWriter::StateAborted : CTakeWriter::StateFailed)
			       && T.GetError () == -(int) FR_DISK_ERR, At + ": told, " + to_string (T.GetError ()));
			Check (Exists (Take) && Get (Note).compare (0, Take.size (), Take) == 0, At + ": its note stays");
		}
		else if (T.GetState () == CTakeWriter::StateFailed && T.GetFrames () == 0 && Get (Take).size () >= 1024 && Get (Take) != "none")
		{
			nFailures++;
			Check (Exists (Note), At + ": its note stays");
		}
		if (nHow >= 0)			// (both failed: its clusters may be past what a mend can do)
		{
			s_bKept = false;
			Unmount ();
			continue;
		}
		Mender.BeginMend ("SD:");
		Finish (Mender);
		if (nHow == -2 || nHow == -1) Check (Mender.GetState () == CTakeWriter::StateFailed && Exists (Note), At + ": nor by a mend: the note stays");
		s_bKept = false;
		Unmount ();			// (the next start)
		Mount ();
		Mender.BeginMend ("SD:");
		Finish (Mender);
		Check (Mender.GetState () != CTakeWriter::StateFailed && !Exists (Note), At + ": then mended, " + to_string (Mender.GetError ()));
		if (nHow == -2 || nHow == -1) Check (!Exists (Take), At + ": then removed");
		if (nHow == -3) Agrees (Take, T.GetGoodFrames (), At + ", mended");
		Begin (T, "SD:r/0002.wav", s_nFrame - 4000, s_nFrame);
		Finish (T);
		Check (T.GetState () == CTakeWriter::StateDone && !Exists (Note), At + ": then a take");
		Unmount ();
	}
	Check (nFailures > 0, Name + ": no write failed before there was sound");

	// Aborted before its first step: an earlier take's note is not its own
	Mount ();
	Put (Note, Take + "\r\n(...)\r\n");
	const string Was = Get (Note);
	Begin (T, "SD:r/0003.wav", s_nFrame - 4000, s_nFrame);
	T.Abort ();
	Finish (T);
	Check (T.GetState () == CTakeWriter::StateAborted && T.GetError () == 0, Name + ": aborted before it began");
	Check (Get (Note) == Was, Name + ": aborted before it began: another's note stays");
	f_unlink (Note.c_str ());
	Unmount ();
	printf ("%-10s files that the card kept, %ld after a write that failed\n", F.pName, nFailures);
}

// WAV's 4 GB: the file ends, whole pieces, and the next frame is another's
static void TestLength (void)
{
	static BYTE Work[65536];
	s_nSparse = (uint64_t) 5 << 21;
	MKFS_PARM P = { FM_FAT32, 1, 0, 0, 32768 };
	Check (f_mkfs ("SD:", &P, Work, sizeof Work) == FR_OK, "5 GB: f_mkfs");
	Mount ();
	Ring (64 * 1024);
	static float Chunk[4096 * Channels];
	static CTakeWriter T (&s_Recorder);
	Begin (T, "SD:long.wav", 0, CTakeWriter::Open);
	while (T.IsRunning ())
	{
		T.Step ();
		while (s_Recorder.GetTotalFrames () < T.GetFrames () + 16384) s_Recorder.Write (Chunk, Channels, 4096, false);
	}
	FILINFO Info;
	f_stat ("SD:long.wav", &Info);
	Check (T.GetState () == CTakeWriter::StateDone && T.GetError () == CTakeWriter::ErrorLength, "4 GB: said, " + to_string (T.GetError ()));
	Check (Info.fsize == T.GetBytes () && Info.fsize > 0xFFF00000u, "4 GB: its size");
	Check (Begin (T, "SD:long2.wav", T.GetFrom () + T.GetFrames (), CTakeWriter::Open) == 0, "4 GB: the next");
	T.Step ();
	T.Abort ();
	Finish (T);
	Unmount ();
	s_nSparse = 0;
	s_Sparse.clear ();
}

// ---- A save with the sound muted

// (no memory for the file's map: it is written with f_write)
static bool s_bNoMap = false;
void *operator new[] (size_t n, const std::nothrow_t &) noexcept
{
	return s_bNoMap ? 0 : ::operator new[] (n);
}

static const size_t SaveFrames = 40000, SaveFirst = 25000;	// (the recorder's two pieces)
static uint8_t s_Staging[16384];
static int BeginSave (CSaveWriter &W)
{
	return W.Begin (Take.c_str (), &s_Ring[0], SaveFirst, &s_Ring[SaveFirst * Channels], SaveFrames - SaveFirst,
			Channels, Rate, CWavSave::FormatFloat32, s_Staging, sizeof s_Staging, &s_Broadcast);
}

static void TestSave (const TFormat &F, bool bNoMap)
{
	const string Name = string (F.pName) + (bNoMap ? ", a save by f_write" : ", a save");
	Format (F);
	Ring (SaveFrames);
	Play ((SaveFrames + 255) / 256);
	for (size_t i = 0; i < SaveFrames * Channels; i++) s_Ring[i] = Sample (i);
	const vector<uint8_t> Start = s_Disk;
	vector<TWritten> Journal;
	vector<pair<size_t, long>> Said;
	s_bNoMap = bNoMap;
	static CTakeWriter Mender (&s_Recorder);

	Mount ();
	{
		CSaveWriter W;
		s_pJournal = &Journal;
		Check (BeginSave (W) == 0, Name + ": begun");
		int r;
		while ((r = W.Step ()) > 0) ;
		s_pJournal = 0;
		Check (r == 0, Name + ": done, " + to_string (r));
		Check ((W.File ().GetRuns () == 0) == bNoMap, Name + ": " + to_string (W.File ().GetRuns ()) + " runs");
	}
	Check (Plays (Take, 0, Name) == (long) SaveFrames && !Exists (Note), Name + ": whole, and no note left");
	Agrees (Take, SaveFrames, Name);
	// (the headers, as they were written: two sectors, the second ends with how much sound there is)
	for (size_t i = 0; i + 1 < Journal.size (); i++)
	{
		uint32_t nData;
		memcpy (&nData, Journal[i + 1].Is + 508, 4);
		if (memcmp (Journal[i].Is, "RIFF", 4) == 0 && memcmp (Journal[i + 1].Is + 504, "data", 4) == 0 && nData != 0)
			Said.push_back ({ i + 2, (long) (nData / FrameBytes) });
	}
	Check (Said.size () >= 5, Name + ": the header came " + to_string (Said.size ()) + " times");
	Unmount ();

	long nCuts = 0, nMended = 0;
	s_Disk = Start;
	for (size_t nCut = 0; nCut <= Journal.size (); nCut++)
	{
		if (nCut > 0) memcpy (&s_Disk[(size_t) Journal[nCut - 1].nSector * 512], Journal[nCut - 1].Is, 512);
		bool bNear = nCut < 60 || nCut + 40 > Journal.size ();
		for (auto &S : Said) if (nCut + 4 > S.first && nCut < S.first + 4) bNear = true;
		if (!bNear && nCut % 13 != 0) continue;
		nCuts++;
		const string At = Name + " cut after " + to_string (nCut);
		static vector<TWritten> Undo1;
		Undo1.clear ();
		s_pJournal = &Undo1;
		Mount ();
		long nMust = -1;
		for (auto &S : Said) if (nCut >= S.first) nMust = S.second;
		const long nPlays = Plays (Take, 0, At);
		Check (nPlays >= nMust, At + ": plays " + to_string (nPlays) + ", not " + to_string (nMust));
		const bool bNote = Exists (Note);
		Check (bNote || nPlays < 0 || nPlays == (long) SaveFrames, At + ": a part, and no note of it");
		Check (Mender.BeginMend ("SD:") == 0, At + ": a mend");
		Finish (Mender);
		Check (Mender.GetState () != CTakeWriter::StateFailed && !Exists (Note), At + ": mended");
		if (nPlays > 0)
		{
			nMended += bNote;
			Agrees (Take, nPlays, At + ", mended");
			Check (Plays (Take, 0, At + ", mended") == nPlays, At + ": the mend changed it");
		}
		bool bOthers = true;
		for (int i = 0; i < 60; i += 3) if (Get ("SD:r/h" + to_string (i)) != Small) bOthers = false;
		Check (bOthers, At + ": another file changed");
		Unmount ();
		s_pJournal = 0;
		Undo (Undo1);
	}
	Check (nMended > 20, Name + ": " + to_string (nMended) + " mended");

	// A card that fails once: the file has gone and its note, or both are there for the next start. (What was
	// recorded is still held)
	long nWhole = 0;
	for (long nFail = 1; nWhole == 0; nFail += nFail < 40 ? 1 : 17)
	{
		s_Disk = Start;
		Mount ();
		s_nWrites = 0;
		s_nFail = nFail;
		int r;
		{
			CSaveWriter W;
			r = BeginSave (W);
			while (r == 0 && (r = W.Step ()) > 0) r = 0;
			if (s_nWrites < nFail) nWhole++;
		}
		s_nFail = -1;
		Unmount ();
		Mount ();
		const string At = Name + ", write " + to_string (nFail) + " fails";
		Check (r < 0 || Plays (Take, 0, At) == (long) SaveFrames, At + ": and is not told");
		Check (r == 0 || !Exists (Take) || Exists (Note) || Get (Take).size () == 0, At + ": a part stays, and no note of it");
		Unmount ();
		if (nFail > 100000) Bad ("no save ends");
	}

	// Another recording's note: it stays, and the save is made
	s_Disk = Start;
	Mount ();
	Put (Note, "SD:/r/other.wav\r\n");
	{
		CSaveWriter W;
		Check (BeginSave (W) == 0, Name + ": over another's note");
		int r;
		while ((r = W.Step ()) > 0) ;
		Check (r == 0 && Plays (Take, 0, Name) == (long) SaveFrames, Name + ": saved over another's note");
		Check (Get (Note) == "SD:/r/other.wav\r\n", Name + ": the other's note stays");
	}
	f_unlink (Note.c_str ());

	// Given up on the way
	f_unlink (Take.c_str ());
	{
		CSaveWriter W;
		BeginSave (W);
		for (int i = 0; i < 12; i++) W.Step ();
		Check (Exists (Take) && Exists (Note), Name + ": on its way");
		Check (W.Abort () == 0 && !Exists (Take) && !Exists (Note), Name + ": aborted, nothing left");
	}
	Unmount ();
	s_bNoMap = false;
	printf ("%-10s %zu sectors, %ld cuts, %ld mended%s\n", F.pName, Journal.size (), nCuts, nMended, bNoMap ? " (by f_write)" : " (a save)");
	fflush (stdout);
}

int main (int argc, char **argv)
{
	const bool bLong = argc > 2 && strcmp (argv[2], "long") == 0;
	const unsigned nPart = argc > 1 ? atoi (argv[1]) : 0;		// (from 1; takes-test.sh runs them side by side)
	if (nPart < 1 || nPart > 9) Bad ("which part? 1 to 9");
	if (nPart <= 4) TestCuts (Formats[nPart - 1], bLong);
	if (nPart == 5) TestEnds (Formats[0], bLong);
	if (nPart == 6) TestEnds (Formats[2], bLong);
	if (nPart >= 8)
	{
		TestSave (Formats[nPart == 8 ? 1 : 2], false);
		TestSave (Formats[nPart == 8 ? 0 : 3], nPart == 8);
	}
	if (nPart == 7)
	{
		TestMend (Formats[1]);
		TestMend (Formats[2]);
		TestKept (Formats[1]);
		TestKept (Formats[2]);
		TestLength ();
	}
	if (s_nFailed) printf ("FAILED: part %u\n", nPart);
	return s_nFailed != 0;
}
