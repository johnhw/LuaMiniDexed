//
// stub.h
//
// What bootguard.cpp and bootmode.cpp use of Circle and FatFs, for the host
// (bootguard-test.sh puts it in the place of each of their headers): one
// file on the card (the boot record), pins, a clock the test sets.
//
#ifndef _stub_h
#define _stub_h

#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <strings.h>

typedef uint8_t u8;
typedef uint32_t u32;
typedef uint64_t u64;
typedef uintptr_t uintptr;
typedef int32_t s32;
typedef uint16_t u16;

#define PACKED		__attribute__ ((packed))
#define ALIGN(n)	__attribute__ ((aligned (n)))

enum { LogPanic };
#define LOGMODULE(name)
#define LOGWARN(...)	((void) 0)
#define LOGNOTE(...)	((void) 0)
struct CLogger
{
	static CLogger *Get (void) { static CLogger Logger; return &Logger; }
	void Write (const char *, int, const char *) {}
	void WriteNoAlloc (const char *, int, const char *) {}
};

// (a boot's end: thrown to the test)
struct TEnded { bool bRebooted; };
[[noreturn]] void reboot (void);
[[noreturn]] void halt (void);
extern void (*g_pHaltHook) (void);
static void (*g_pPanicHook) (void) __attribute__ ((unused));
struct CSoundBaseDevice { static void SilenceAll (void) {} };
static inline bool ff_mutex_busy (int) { return false; }
extern char g_LastPanic[160];
#define LEAVE_QEMU_ON_HALT		// (no watchdog registers)

#define GPIO_PINS	54
enum { LOW, HIGH };
enum { GPIOModeInputPullUp };
extern unsigned g_nLowPin;		// 0: none
struct CGPIOPin
{
	CGPIOPin (unsigned nPin, int) : m_nPin (nPin) {}
	int Read (void) { return m_nPin == g_nLowPin ? LOW : HIGH; }
	unsigned m_nPin;
};

#define HZ	100
#define CLOCKHZ	1000000
extern void (*g_pLogWriteHook) (const char *pText, unsigned nLength);
extern unsigned g_nClock;		// us
struct CTimer
{
	static CTimer *Get (void) { return 0; }
	unsigned GetTicks (void) { return 0; }
	static unsigned GetClockTicks (void) { return g_nClock; }
	static u64 GetClockTicks64 (void) { return g_nClock; }
	static void SimpleMsDelay (unsigned) {}
};
struct CScheduler
{
	static CScheduler *Get (void) { return 0; }
	static bool IsActive (void) { return false; }
	static void Freeze (void) {}
	void Yield (void) {}
};

#define PROPTAG_GET_BOARD_SERIAL 0
struct TPropertyTagSerial { u32 Serial[2]; };
struct CBcmPropertyTags
{
	bool GetTag (int, TPropertyTagSerial *pTag, unsigned) { pTag->Serial[0] = 0x1234; return true; }
};

#define IRQ_LEVEL	1
inline void EnterCritical (int) {}
inline void LeaveCritical (void) {}
inline void DataSyncBarrier (void) {}
inline void CleanAndInvalidateDataCacheRange (uintptr, size_t) {}

// The page of RAM a reset leaves
#ifndef PAGE_SIZE			// (a 64-bit Pi's is 64 KB)
#define PAGE_SIZE	4096
#endif
extern u8 g_Page[PAGE_SIZE];
#define MEM_COHERENT_REGION	((uintptr) g_Page + PAGE_SIZE)

typedef unsigned UINT;
typedef uint8_t BYTE;
typedef uint32_t LBA_t;
enum FRESULT { FR_OK, FR_NO_FILE, FR_WRITE_PROTECTED, FR_DENIED };
enum DRESULT { RES_OK, RES_ERROR };
#define FA_READ			0x01
#define FA_WRITE		0x02
#define FA_OPEN_EXISTING	0x00
#define FA_OPEN_ALWAYS		0x10
struct FATFS { LBA_t database; unsigned csize; BYTE pdrv; };
struct FIL { struct { FATFS *fs; u32 sclust; } obj; };
#define AM_DIR			0x10
struct FILINFO { u32 fsize; uint16_t fdate, ftime; BYTE fattrib; char fname[64]; };
struct DIR { unsigned n; };
FRESULT f_opendir (DIR *pDir, const char *pPath);
FRESULT f_readdir (DIR *pDir, FILINFO *pInfo);
inline FRESULT f_closedir (DIR *) { return FR_OK; }
FRESULT f_stat (const char *pPath, FILINFO *pInfo);
FRESULT f_open (FIL *pFile, const char *pPath, int nMode);
FRESULT f_read (FIL *, void *pBuffer, UINT nBytes, UINT *pRead);
FRESULT f_write (FIL *, const void *pBuffer, UINT nBytes, UINT *pWritten);
inline FRESULT f_sync (FIL *) { return FR_OK; }
inline FRESULT f_close (FIL *) { return FR_OK; }
inline FRESULT f_mkdir (const char *) { return FR_OK; }
DRESULT disk_read (BYTE, BYTE *pBuffer, LBA_t, UINT);
DRESULT disk_write (BYTE, const BYTE *pBuffer, LBA_t, UINT);
void disk_protect (BYTE, int bOn);
struct CEMMCDevice { static void SetReadOnly (bool) {} };

#endif
