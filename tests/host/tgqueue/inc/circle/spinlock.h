// Host stand-in for Circle's spin lock (tests/host/tgqueue: a real one, for two threads)
#pragma once
#include <atomic>
#ifndef TASK_LEVEL
#define TASK_LEVEL 0
#endif
class CSpinLock
{
public:
	CSpinLock (unsigned = 0) { m_Flag.clear (); }
	void Acquire (void) { while (m_Flag.test_and_set (std::memory_order_acquire)) {} }
	void Release (void) { m_Flag.clear (std::memory_order_release); }
private:
	std::atomic_flag m_Flag;
};
