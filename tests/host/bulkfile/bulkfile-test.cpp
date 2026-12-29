// Host test of CBulkFile (src/support/bulkfile.cpp) with Circle's FatFs on a
// disk in memory, FAT32 with 512-byte and 32 KB clusters and exFAT:
//   - finding the run (Reserve's first step) allocates nothing;
//   - no step of reserving writes more than a 1 MB chain's FAT entries (one
//     step used to make the whole chain: seconds on a card);
//   - the file is one run on an empty volume, several on a fragmented one,
//     and reads back as written;
//   - an abort at any step, and a volume that fills up part way, give
//     every cluster back.
#include "bulkfile.h"
#include <fatfs/diskio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <vector>

static std::vector<uint8_t> Disk;
static uint64_t nWritten = 0;		// sectors

extern "C"
{
DSTATUS disk_initialize (BYTE)	{ return 0; }
DSTATUS disk_status (BYTE)	{ return 0; }
DRESULT disk_read (BYTE, BYTE *p, LBA_t n, UINT c)
{
	memcpy (p, &Disk[n * 512], c * 512);
	return RES_OK;
}
DRESULT disk_write (BYTE, const BYTE *p, LBA_t n, UINT c)
{
	memcpy (&Disk[n * 512], p, c * 512);
	nWritten += c;
	return RES_OK;
}
DRESULT disk_ioctl (BYTE, BYTE cmd, void *p)
{
	if (cmd == GET_SECTOR_COUNT) *(LBA_t *) p = Disk.size () / 512;
	if (cmd == GET_SECTOR_SIZE) *(WORD *) p = 512;
	if (cmd == GET_BLOCK_SIZE) *(DWORD *) p = 1;
	return RES_OK;
}
DWORD get_fattime (void)	{ return 0x5A210000; }
void *ff_memalloc (UINT n)	{ return malloc (n); }
void ff_memfree (void *p)	{ free (p); }
}

static int nFailed = 0;
static const char *pVolume = "";
static void Check (bool bOK, const char *pWhat)
{
	if (!bOK)
	{
		printf ("FAILED %s: %s\n", pVolume, pWhat);
		nFailed++;
	}
}

static FATFS FS;
// The free clusters, counted from the volume itself
static DWORD Free (void)
{
	f_mount (0, "SD:", 0);
	f_mount (&FS, "SD:", 1);
	FS.free_clst = 0xFFFFFFFF;
	DWORD n = 0;
	FATFS *p;
	return f_getfree ("SD:", &n, &p) == FR_OK ? n : 0;
}

static const uint64_t Size = 10 * 1024 * 1024 + 512 * 3;

// To the end of reserving, or nSteps steps; the last result
static int Reserve (CBulkFile &F, int nSteps, uint64_t *pMost)
{
	int r = 0;
	for (int i = 0; r == 0 && i < nSteps; i++)
	{
		uint64_t n = nWritten;
		r = F.Reserve ();
		if (pMost != 0 && nWritten - n > *pMost) *pMost = nWritten - n;
	}
	return r;
}

static void TestVolume (const char *pName, BYTE Format, DWORD nCluster)
{
	pVolume = pName;
	Disk.assign (nCluster > 512 && Format == FM_FAT32 ? 2200u << 20 : 100u << 20, 0);
	static BYTE Work[65536];
	MKFS_PARM Parm = { Format, 1, 0, 0, nCluster };
	FRESULT r = f_mkfs ("SD:", &Parm, Work, sizeof Work);
	Check (r == FR_OK, "formatted");
	if (r != FR_OK) return;
	static CBulkFile F;
	std::vector<uint8_t> Data (Size);
	for (size_t i = 0; i < Size; i++) Data[i] = (uint8_t) (i * 7 + i / 512);

	for (int nFragmented = 0; nFragmented < 2; nFragmented++)
	{
		uint64_t nSize = Size;
		if (nFragmented)	// two files to the volume's end, by turns; one goes
		{
			static FIL Turn[2];
			f_open (&Turn[0], "SD:s0", FA_WRITE | FA_CREATE_ALWAYS);
			f_open (&Turn[1], "SD:s1", FA_WRITE | FA_CREATE_ALWAYS);
			FSIZE_t nTo = 0;
			do
			{
				nTo += 64 * nCluster;
			}
			while (   f_lseek (&Turn[0], nTo) == FR_OK && f_tell (&Turn[0]) == nTo
			       && f_lseek (&Turn[1], nTo) == FR_OK && f_tell (&Turn[1]) == nTo);
			f_close (&Turn[0]);
			f_close (&Turn[1]);
			f_unlink ("SD:s1");
		}
		DWORD nBefore = Free ();

		// found, nothing allocated
		Check (F.Open ("SD:a.wav", nSize) == FR_OK, "opened");
		Check (F.Reserve () == 0 && F.GetReserved () == 0, "the first step: more to do");
		Check (FS.free_clst == nBefore, "finding the run allocates nothing");
		F.Abort ();
		Check (Free () == nBefore, "aborted before the chain: as before");

		// aborted part way
		Check (F.Open ("SD:a.wav", nSize) == FR_OK, "opened again");
		Check (Reserve (F, 5, 0) == 0 && F.GetReserved () > 0, "part way");
		f_chmod ("SD:a.wav", AM_RDO, AM_RDO);
		Check (F.Abort () == FR_DENIED, "aborted, and not removed: said");
		f_chmod ("SD:a.wav", 0, AM_RDO);
		Check (f_unlink ("SD:a.wav") == FR_OK, "it was there still");
		Check (F.Open ("SD:a.wav", nSize) == FR_OK && Reserve (F, 5, 0) == 0, "part way again");
		Check (F.Abort () == FR_OK, "aborted");
		Check (Free () == nBefore, "aborted part way: every cluster back");
		FILINFO Info;
		Check (f_stat ("SD:a.wav", &Info) == FR_NO_FILE, "aborted: no file");

		// whole
		uint64_t nMost = 0;
		Check (F.Open ("SD:a.wav", nSize) == FR_OK, "opened a third time");
		Check (Reserve (F, 1000, &nMost) == 1 && F.IsReady (), "reserved");
		Check (nMost <= 128, "no step writes more than 1 MB of chain");
		printf ("%s%s: %u runs, at most %u sectors written a step\n", pName,
			nFragmented ? ", fragmented" : "", F.GetRuns (), (unsigned) nMost);
		Check (nFragmented ? F.GetRuns () > 1 : F.GetRuns () == 1, "the runs");
		bool bOK = true;
		for (uint64_t n = 0; n < nSize; n += 1 << 20)
		{
			uint64_t nPart = nSize - n < 1 << 20 ? nSize - n : 1 << 20;
			bOK = bOK && F.Write (&Data[n], nPart);
		}
		Check (bOK, "written");
		Check (F.Close () == FR_OK, "closed");
		Free ();			// (mounted again)
		FIL File;
		UINT nRead = 0;
		std::vector<uint8_t> Back (nSize);
		Check (f_open (&File, "SD:a.wav", FA_READ) == FR_OK && f_size (&File) == nSize, "its size");
		f_read (&File, Back.data (), nSize, &nRead);
		f_close (&File);
		Check (nRead == nSize && memcmp (Back.data (), Data.data (), nSize) == 0, "reads back as written");
		f_unlink ("SD:a.wav");
		Check (Free () == nBefore, "removed: as before");
	}

	// The room is taken by another file meanwhile: told, and every cluster back
	DWORD nBefore = Free ();
	uint64_t nWant = (uint64_t) (nBefore / 2) * nCluster / 512 * 512;
	Check (F.Open ("SD:b.wav", nWant) == FR_OK && Reserve (F, 2, 0) == 0, "part way to a full volume");
	FIL Other;
	Check (   f_open (&Other, "SD:other", FA_WRITE | FA_CREATE_ALWAYS) == FR_OK
	       && f_lseek (&Other, (FSIZE_t) (nBefore / 2 + 100) * nCluster) == FR_OK, "another file");
	f_close (&Other);
	Check (Reserve (F, 5000, 0) < 0, "a full volume is told");
	Check (!F.IsReady (), "a full volume: the file given up");
	f_unlink ("SD:other");
	Check (Free () == nBefore, "a full volume: every cluster back");
}

int main (void)
{
	TestVolume ("FAT32, 512-byte clusters", FM_FAT32, 512);
	TestVolume ("FAT32, 32 KB clusters", FM_FAT32, 32768);
	TestVolume ("exFAT, 4 KB clusters", FM_EXFAT, 4096);
	printf ("%s\n", nFailed ? "FAILED" : "passed");
	return nFailed != 0;
}
