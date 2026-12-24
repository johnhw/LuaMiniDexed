//
// freplace-test.cpp
//
// See freplace-test.sh. f_replace on a disk in memory, FAT16 and FAT32, the
// power cut before its first write, its second... : the file is the old one or
// the new one, whole, and stays so when what the cut left (NAME.md-tmp) is
// removed and other files are written.
//
#include <fatfs/ff.h>
#include <fatfs/diskio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <vector>

typedef std::vector<uint8_t> TBytes;
static TBytes s_Disk;
static unsigned s_nWrites = 0;		// sectors
static unsigned s_nPowerFor = ~0u;	// the writes that still reach the disk

extern "C"
{
DSTATUS disk_initialize (BYTE)	{ return 0; }
DSTATUS disk_status (BYTE)	{ return 0; }
DRESULT disk_read (BYTE, BYTE *p, LBA_t n, UINT c)
{
	memcpy (p, &s_Disk[n * 512], c * 512);
	return RES_OK;
}
DRESULT disk_write (BYTE, const BYTE *p, LBA_t n, UINT c)
{
	for (; c > 0; c--, n++, p += 512)
	{
		if (s_nWrites++ < s_nPowerFor) memcpy (&s_Disk[n * 512], p, 512);
	}
	return RES_OK;
}
DRESULT disk_ioctl (BYTE, BYTE cmd, void *p)
{
	if (cmd == GET_SECTOR_COUNT) *(LBA_t *) p = s_Disk.size () / 512;
	if (cmd == GET_SECTOR_SIZE) *(WORD *) p = 512;
	if (cmd == GET_BLOCK_SIZE) *(DWORD *) p = 1;
	return RES_OK;
}
DWORD get_fattime (void)	{ return 0x5A210000; }
void *ff_memalloc (UINT n)	{ return malloc (n); }
void ff_memfree (void *p)	{ free (p); }
}

static unsigned s_nFailed = 0;
static const char *s_pVolume = "";
static void Check (bool bOK, const char *pWhat, int nCut = -1)
{
	if (!bOK)
	{
		printf ("FAILED: %s, cut %d: %s\n", s_pVolume, nCut, pWhat);
		s_nFailed++;
	}
}

static FATFS s_FS;
static void Mount (void)
{
	f_mount (0, "SD:", 0);
	f_mount (&s_FS, "SD:", 1);
}

static void Put (const char *pPath, const TBytes &Data)
{
	FIL File;
	UINT n = 0;
	bool bOK = f_open (&File, pPath, FA_WRITE | FA_CREATE_ALWAYS) == FR_OK
		   && f_write (&File, Data.data (), Data.size (), &n) == FR_OK && n == Data.size ();
	Check (f_close (&File) == FR_OK && bOK, "a file written");
}

static TBytes Get (const char *pPath)
{
	TBytes Data;
	FIL File;
	UINT n = 0;
	if (f_open (&File, pPath, FA_READ) == FR_OK)
	{
		Data.resize (f_size (&File));
		if (f_read (&File, Data.data (), Data.size (), &n) != FR_OK || n != Data.size ()) Data.clear ();
		f_close (&File);
	}
	return Data;
}

static TBytes Bytes (size_t nSize, uint8_t nSeed)
{
	TBytes Data (nSize);
	for (size_t i = 0; i < nSize; i++) Data[i] = (uint8_t) (i * 7 + i / 512 + nSeed);
	return Data;
}

static bool Format (BYTE nFormat, size_t nMB)
{
	s_nPowerFor = ~0u;
	s_Disk.assign (nMB << 20, 0);
	static BYTE Work[65536];
	MKFS_PARM Parm = { nFormat, 1, 0, 0, nFormat == FM_FAT ? 2048u : 512u };
	bool bOK = f_mkfs ("SD:", &Parm, Work, sizeof Work) == FR_OK;
	Check (bOK, "formatted");
	Mount ();
	return bOK;
}

static const char Path[] = "SD:kernel8-rpi4.img";
static const char Tmp[] = "SD:kernel8-rpi4.img.md-tmp";

static void TestCuts (const char *pName, BYTE nFormat, size_t nMB, size_t nOld, size_t nNew)
{
	s_pVolume = pName;
	if (!Format (nFormat, nMB)) return;
	const TBytes Old = Bytes (nOld, 1), New = Bytes (nNew, 2), Other = Bytes (400000, 3);
	// (the two names in different sectors of the folder)
	Put (Path, Old);
	for (int i = 0; i < 20; i++)
	{
		char Name[40];
		sprintf (Name, "SD:a file with a long name %d.txt", i);
		Put (Name, Bytes (100, i));
	}
	Put (Tmp, New);
	const TBytes Before = s_Disk;

	s_nWrites = 0;
	Check (f_replace (Tmp, Path) == FR_OK, "replaced");
	const unsigned nWrites = s_nWrites;
	Check (Get (Path) == New, "the new one there");
	FILINFO Info;
	Check (f_stat (Tmp, &Info) == FR_NO_FILE, "its other name gone");

	unsigned nWasOld = 0;
	for (unsigned nCut = 0; nCut <= nWrites; nCut++)
	{
		s_Disk = Before;
		Mount ();
		s_nWrites = 0;
		s_nPowerFor = nCut;
		f_replace (Tmp, Path);
		s_nPowerFor = ~0u;

		Mount ();			// (the next boot)
		TBytes Now = Get (Path);
		Check (Now == Old || Now == New, "neither the old one nor the new", nCut);
		Check (nCut < nWrites || Now == New, "done, but not the new one", nCut);
		nWasOld += Now == Old;
		f_unlink (Tmp);			// (as main.lua's uploads step does)
		Put ("SD:other.bin", Other);
		Check (Get (Path) == Now, "changed by what was written after it", nCut);
	}
	printf ("%s: %u writes, the old one left by the first %u cuts\n", pName, nWrites, nWasOld);
}

int main (void)
{
	TestCuts ("FAT32", FM_FAT32, 40, 300000, 330000);
	TestCuts ("FAT32, smaller", FM_FAT32, 40, 300000, 1000);
	TestCuts ("FAT32, an empty one replaced", FM_FAT32, 40, 0, 5000);
	TestCuts ("FAT16", FM_FAT, 40, 300000, 330000);

	s_pVolume = "refused";
	Format (FM_FAT32, 40);
	const TBytes A = Bytes (5000, 1), B = Bytes (6000, 2);
	Put (Tmp, B);
	Check (f_replace (Tmp, Path) == FR_NO_FILE, "nothing there to replace");
	Check (f_mkdir (Path) == FR_OK && f_replace (Tmp, Path) == FR_DENIED, "a folder there");
	f_unlink (Path);
	Put (Path, A);
	Check (f_replace (Path, Path) == FR_DENIED, "itself");
	FIL File;
	f_open (&File, Path, FA_READ);
	Check (f_replace (Tmp, Path) == FR_LOCKED, "the old one open");
	f_close (&File);
	Check (Get (Path) == A && Get (Tmp) == B, "both as they were");
	Format (FM_EXFAT, 40);
	Put (Path, A);
	Put (Tmp, B);
	Check (f_replace (Tmp, Path) == FR_DENIED && Get (Path) == A && Get (Tmp) == B, "exFAT");
	Check (f_rename (Tmp, "SD:x") == FR_OK, "exFAT goes on");

	printf ("freplace: %u failed\n", s_nFailed);
	return s_nFailed != 0;
}
