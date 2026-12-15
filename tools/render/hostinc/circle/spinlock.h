// Host stand-in for Circle's spin lock (tools/render: one thread)
#pragma once
class CSpinLock { public: CSpinLock (unsigned = 0) {} void Acquire (void) {} void Release (void) {} };
