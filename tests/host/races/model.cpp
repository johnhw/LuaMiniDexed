// model.cpp: the kernel's own ways to share memory, for ThreadSanitizer (races-test.sh; compiled without it).
//
// The kernel has "volatile" words with a DataMemBarrier beside them, as Circle has, for what C++ has relaxed atomics and
// fences. ThreadSanitizer takes a volatile for a plain word, and knows no fences. Here GCC calls a function at each
// volatile access (--param tsan-distinguish-volatile=1), and what is ordered is told exactly as C++ (and Arm) have it:
// what a thread did before a fence is seen by another after a fence of its own, if that one read a word before its fence
// that this one wrote after his. So a barrier that is missing on either side, or on the wrong side of the word, is a data
// race of what the word guards. (The words themselves are never one: "volatile" says that they are shared.)
//
#include "model.h"
#undef __atomic_thread_fence
#undef __atomic_load_n
#undef __atomic_store_n
#include <sanitizer/tsan_interface.h>
#include <sched.h>
#include <stdint.h>

namespace
{
struct TThread
{
	const volatile void *Seen[256];		// words read since the last fence (more: the oldest go: seen later, or not)
	unsigned nSeen = 0;
	bool bFenced = false;
	char Fence = 0;				// what it had done at its last fence is known by this address,
	void *pFiber = 0;			// and by this fiber, whose own clock is that and no more
	bool bCore0 = false, bInside = false;
	unsigned nCritical = 0, nOneIn = 0, nRandom = 1;
	void (*pInterrupt) (void) = 0;
};
thread_local TThread t;

// An interrupt here, perhaps
void Point (void)
{
	if (!t.bCore0 || t.nOneIn == 0 || t.bInside || t.nCritical != 0) return;
	t.nRandom = t.nRandom * 1103515245 + 12345;
	if ((t.nRandom >> 8) % t.nOneIn != 0) return;
	t.bInside = true;
	t.nCritical++;
	(*t.pInterrupt) ();
	t.nCritical--;
	t.bInside = false;
}
}

void Model::Read (const volatile void *p)
{
	if (t.nSeen > 0 && t.Seen[(t.nSeen - 1) % 256] == p) return;	// (a loop that waits)
	t.Seen[t.nSeen++ % 256] = p;
}

void Model::Write (const volatile void *p)
{
	if (!t.bFenced) return;
	void *pSelf = __tsan_get_current_fiber ();
	__tsan_switch_to_fiber (t.pFiber, __tsan_switch_to_fiber_no_sync);
	__tsan_acquire (&t.Fence);
	__tsan_release ((void *) p);
	__tsan_switch_to_fiber (pSelf, __tsan_switch_to_fiber_no_sync);
}

void Model::Fence (void)
{
	const unsigned n = t.nSeen < 256 ? t.nSeen : 256;
	for (unsigned i = 0; i < n; i++) __tsan_acquire ((void *) t.Seen[i]);
	t.nSeen = 0;
	if (t.pFiber == 0) t.pFiber = __tsan_create_fiber (0);
	__tsan_release (&t.Fence);
	t.bFenced = true;
	Point ();
}

void Model::EnterCritical (void)
{
	Point ();
	t.nCritical++;
}
void Model::LeaveCritical (void)
{
	t.nCritical--;
	Point ();
}

void Model::Lock (unsigned *p)
{
	for (unsigned n = 0; __atomic_exchange_n (p, 1, __ATOMIC_ACQUIRE) != 0; n++) if (n > 100) sched_yield ();
	__tsan_acquire (p);
}
void Model::Unlock (unsigned *p)
{
	__tsan_release (p);
	__atomic_store_n (p, 0, __ATOMIC_RELEASE);
}

// (not memcpy, which ThreadSanitizer has one of its own for)
void Model::Peek (void *pTo, const void *pFrom, unsigned long nBytes)
{
	const volatile uint32_t *p = (const volatile uint32_t *) pFrom;
	for (unsigned long i = 0; i < nBytes / 4; i++) ((uint32_t *) pTo)[i] = p[i];
}

static int s_nStill = 0;			// 1 asked for, 2 it stands
void Model::Still (bool bOn)
{
	__atomic_store_n (&s_nStill, bOn ? 1 : 0, __ATOMIC_RELEASE);
	while (bOn && __atomic_load_n (&s_nStill, __ATOMIC_ACQUIRE) == 1) sched_yield ();
}
void Model::MayStand (void)
{
	if (__atomic_load_n (&s_nStill, __ATOMIC_ACQUIRE) != 1) return;
	__atomic_store_n (&s_nStill, 2, __ATOMIC_RELEASE);
	while (__atomic_load_n (&s_nStill, __ATOMIC_ACQUIRE) == 2) sched_yield ();
}

void Model::IsCore0 (void (*pInterrupt) (void), unsigned nOneIn)
{
	t.bCore0 = true;
	t.pInterrupt = pInterrupt;
	t.nOneIn = nOneIn;
}

// What GCC calls before a volatile access of so many bytes
extern "C"
{
#define ACCESS(n)								\
	void __tsan_volatile_read##n (void *p)		{ Model::Read (p); }	\
	void __tsan_volatile_write##n (void *p)		{ Model::Write (p); Point (); }	\
	void __tsan_unaligned_volatile_read##n (void *p)	{ Model::Read (p); }	\
	void __tsan_unaligned_volatile_write##n (void *p)	{ Model::Write (p); }
ACCESS (1)
ACCESS (2)
ACCESS (4)
ACCESS (8)
ACCESS (16)
}
