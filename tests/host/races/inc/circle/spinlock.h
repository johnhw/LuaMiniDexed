// Circle's spin lock (lib/spinlock.cpp): taken with acquire and given back with release, interrupts off meanwhile
#pragma once
#include <circle/synchronize.h>
class CSpinLock
{
public:
	CSpinLock (unsigned nLevel = IRQ_LEVEL) : m_nLevel (nLevel) {}
	void Acquire (void)
	{
		if (m_nLevel >= IRQ_LEVEL) EnterCritical ();
		Model::Lock (&m_nLocked);
	}
	void Release (void)
	{
		Model::Unlock (&m_nLocked);
		if (m_nLevel >= IRQ_LEVEL) LeaveCritical ();
	}
private:
	unsigned m_nLevel;
	unsigned m_nLocked = 0;
};
