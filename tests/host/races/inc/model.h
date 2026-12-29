// What ThreadSanitizer does not know of the kernel's own ways to share memory between cores, told to it (model.cpp).
// Included before all else in each file that is compiled for the test (races-test.sh).
#pragma once
#ifdef __cplusplus
namespace Model
{
	// DataMemBarrier, __atomic_thread_fence: orders what this thread read and wrote of volatile and atomic
	// words, before it and after it, as the architecture has it, and no more
	void Fence (void);
	void Read (const volatile void *p);		// (of a word that is read atomically, before it is)
	void Write (const volatile void *p);

	// Core 0's interrupts off, on. On another core: nothing
	void EnterCritical (void);
	void LeaveCritical (void);
	void Lock (unsigned *p);
	void Unlock (unsigned *p);

	// A copy of what another may write over meanwhile, and which is thrown away if it did
	void Peek (void *pTo, const void *pFrom, unsigned long nBytes);

	// Core 1 stands still between Still (true) and Still (false), at its next MayStand, and nothing is told of it: whatever
	// is read of what it wrote has to be ordered by the code's own means
	void Still (bool bOn);
	void MayStand (void);

	// This thread is core 0, and pInterrupt what may interrupt it: it runs wherever core 0 shares something and has its
	// interrupts on, one time in so many (0: never)
	void IsCore0 (void (*pInterrupt) (void), unsigned nOneIn);
}

#define __atomic_thread_fence(order)	Model::Fence ()
#define __atomic_load_n(p, order)	(Model::Read (p), __atomic_load_n (p, order))
#define __atomic_store_n(p, v, order)	(Model::Write (p), __atomic_store_n (p, v, order))
#endif
