//
// card-test.cpp: support/diskio.cpp under Circle's FatFs: what goes to the drives, and the
// SD card taken out as MiniDexed runs, written to on a PC, and put back. As the driver has it: the first access after that fails, the
// next is taken. The PC is another process, with a FatFs of its own.
//
//   what the PC wrote is there after the next saves, and the file system is whole
//   a large transfer goes in pieces that the driver of the Pi (RASPPI) takes
//   an error of the card alone: FatFs goes on, and a file open then too, or says that it failed
//
#include <fatfs/ff.h>
#include <fatfs/diskio.h>
#include <circle/devicenameservice.h>
#include <map>
#include <stdio.h>
#include <stdlib.h>
#include <string>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>
#include <vector>

using namespace std;

static const size_t MaxSize = 40 << 20;
static uint8_t *s_pDisk;		// (shared with the PC)
static size_t s_nSize;
static CDevice s_Device;		// (its place is moved by Seek only, as the drivers have it)
static int s_nFail = 0;			// so many accesses to the card fail
static const size_t DriverMost = RASPPI == 3 ? 524288 : MaxSize;	// (sdhost.cpp: max_req_size)

// Another task's, while this one waits for the card: a USB drive's sector is read, that has the place of this one in the cache
static CDevice s_USB;
static bool s_bMeanwhile = false;
static unsigned s_nMeanwhile = 0;

int CDevice::Read (void *p, size_t n)
{
	if (this == &s_USB) { memset (p, 0x55, n); return n; }
	if (s_bMeanwhile)
	{
		BYTE Sector[512];
		s_nMeanwhile += disk_read (2, Sector, m_nOffset / 512, 1) == RES_OK;
	}
	if (s_nFail > 0) { s_nFail--; return -1; }
	if (m_nOffset + n > s_nSize || n > DriverMost) return -1;
	memcpy (p, s_pDisk + m_nOffset, n);
	return n;
}
int CDevice::Write (const void *p, size_t n)
{
	if (s_nFail > 0) { s_nFail--; return -1; }
	if (n > DriverMost) return -1;
	memcpy (s_pDisk + m_nOffset, p, n);
	return n;
}
u64 CDevice::GetSize (void) const	{ return s_nSize; }
CDevice *CDeviceNameService::GetDevice (const char *pName, int)
{
	return !strcmp (pName, "emmc1") ? &s_Device : !strcmp (pName, "umsd1") ? &s_USB : 0;
}

extern "C"
{
DWORD get_fattime (void)		{ return 0x5A210000; }
void *ff_memalloc (UINT n)		{ return malloc (n); }
void ff_memfree (void *p)		{ free (p); }
int ff_mutex_create (int)		{ return 1; }
void ff_mutex_delete (int)		{}
int ff_mutex_busy (int)			{ return 0; }
int ff_mutex_take (int)			{ return 1; }
void ff_mutex_give (int)		{}
void ff_mutex_let (int)			{}
}

static FATFS s_FS;
static unsigned s_nFailed = 0;
static void Check (bool bOK, const string &Text)
{
	if (!bOK && s_nFailed++ < 20) printf ("FAILED: %s\n", Text.c_str ());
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
static bool Save (const string &Path, const string &Text)
{
	string Tmp = Path + ".md-tmp";
	bool bOK = Put (Tmp, Text) && f_replace (Tmp.c_str (), Path.c_str ()) == FR_OK;
	if (!bOK) f_unlink (Tmp.c_str ());
	return bOK;
}
static string Name (int i, const char *pKind)	{ return "b/" + to_string (i) + pKind + ".lua"; }
static string Random (char c)			{ return string (500 + rand () % 5500, c); }

int main (void)
{
	static BYTE Work[65536];
	s_pDisk = (uint8_t *) mmap (0, MaxSize, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);

	// 2 MB and a bit, as a recording is written
	s_nSize = MaxSize;
	disk_initialize (0);
	static uint32_t Out[(2 * 1024 * 1024 + 1024) / 4], In[sizeof Out / 4];
	for (uint32_t &x : Out) x = rand ();
	Check (disk_write (0, (BYTE *) Out, 100, sizeof Out / 512) == RES_OK, "2 MB written at once");
	Check (disk_read (0, (BYTE *) In, 100, sizeof In / 512) == RES_OK && !memcmp (In, Out, sizeof In), "... and read");
	for (BYTE nType : { FM_FAT | FM_SFD, FM_FAT32 })
	{
		const string What = nType == FM_FAT32 ? "FAT32" : "FAT16";
		int nRefused = 0;
		for (int nRound = 1; nRound <= 100; nRound++)
		{
			srand (nRound);
			s_nSize = nType == FM_FAT32 ? MaxSize : MaxSize / 2;
			memset (s_pDisk, 0, s_nSize);
			MKFS_PARM P = { nType, 1, 0, 0, nType == FM_FAT32 ? 512u : 2048u };
			Check (f_mkfs ("SD:", &P, Work, sizeof Work) == FR_OK, "f_mkfs");
			f_mount (&s_FS, "SD:", 1);
			map<string, string> Files;
			f_mkdir ("SD:b");
			for (int i = 0; i < 20; i++) Put ("SD:" + Name (i, "Old"), Files[Name (i, "Old")] = Random ('o'));
			for (auto &F : Files) Check (Get ("SD:" + F.first) == F.second, What + ": a file");

			// The PC
			fflush (stdout);
			const pid_t nPC = fork ();
			if (nPC == 0) f_mount (0, "SD:", 0), f_mount (&s_FS, "SD:", 1);
			for (int i = rand () % 8; i >= 0; i--)	// (both know what is to be there)
			{
				const string Path = rand () % 3 ? Name (i, "PC") : Name (rand () % 20, "Old");
				if (rand () % 3)
				{
					Files[Path] = Random ('p');
					if (nPC == 0) Put ("SD:" + Path, Files[Path]);
				}
				else
				{
					Files.erase (Path);
					if (nPC == 0) f_unlink (("SD:" + Path).c_str ());
				}
			}
			if (nPC == 0) f_mount (0, "SD:", 0), _exit (0);
			waitpid (nPC, 0, 0);
			s_nFail = 1;

			for (int i = 0; i < 4; i++)
			{
				const string Path = rand () % 4 ? Name (i, "New") : Name (i, "Old"), Text = Random ('n');
				if (Save ("SD:" + Path, Text)) Files[Path] = Text;
				else nRefused++, f_unlink (("SD:" + Path).c_str ()), Files.erase (Path);
			}
			f_mount (0, "SD:", 0);
			f_mount (&s_FS, "SD:", 1);
			bool bOK = true;
			for (auto &F : Files) bOK = bOK && Get ("SD:" + F.first) == F.second;
			Check (bOK, What + ", round " + to_string (nRound) + ": files are lost after the card was in a PC");
		}
		printf ("%s: %d of 400 saves refused\n", What.c_str (), nRefused);
		Check (nRefused <= 100, "more than the first save fails");

		// An error and no more, while a file is open to write: it stays open. If what
		// failed was a write of FatFs's own (the file's clusters, perhaps), it says so
		const string Text (4096, 'x');
		for (int bSynced = 0; bSynced < 2; bSynced++)
		{
			FIL File;
			UINT n;
			Check (f_open (&File, "SD:long", FA_WRITE | FA_CREATE_ALWAYS) == FR_OK, "open");
			f_write (&File, Text.data (), 4096, &n);
			if (bSynced) f_sync (&File);
			s_nFail = 1;
			Get ("SD:" + Name (1, "nowhere at all"));
			BYTE Sector[512];
			if (s_nFail) disk_read (0, Sector, 5000, 1);
			Check (s_nFail == 0, "no access failed");
			bool bOK = f_write (&File, Text.data (), 4096, &n) == FR_OK && n == 4096;
			bOK = f_close (&File) == FR_OK && bOK;
			if (bSynced) Check (bOK, What + ": a file open as a read failed");
			if (bOK) Check (Get ("SD:long") == Text + Text, What + ": a file said to be written");
			Check (Save ("SD:long", Text) && Get ("SD:long") == Text, What + ": the next save after an error");
		}

		// The same, and a USB drive is read as the card is looked at: the card is still the one it was
		{
			FIL File;
			UINT n;
			disk_initialize (2);
			Check (f_open (&File, "SD:long", FA_WRITE | FA_CREATE_ALWAYS) == FR_OK, "open");
			f_write (&File, Text.data (), 4096, &n);
			f_sync (&File);
			s_nFail = 1;
			BYTE Sector[512];
			Get ("SD:" + Name (1, "nowhere at all"));
			if (s_nFail) disk_read (0, Sector, 5000, 1);
			s_nMeanwhile = 0;
			s_bMeanwhile = true;
			const bool bOK = f_write (&File, Text.data (), 4096, &n) == FR_OK && n == 4096;
			s_bMeanwhile = false;
			Check (s_nMeanwhile > 0, "nothing was read of the USB drive");
			Check (f_close (&File) == FR_OK && bOK && Get ("SD:long") == Text + Text, What + ": a file open on the card, as a USB drive is read after an error");
		}
		f_mount (0, "SD:", 0);
	}
	printf (s_nFailed ? "%u FAILED\n" : "ok\n", s_nFailed);
	return s_nFailed ? 1 : 0;
}
