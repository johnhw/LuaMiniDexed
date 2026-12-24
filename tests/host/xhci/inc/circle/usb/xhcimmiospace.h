// Circle's, for tests/host/xhci: the doorbells and the command ring's register
#pragma once
#include <circle/types.h>
class CXHCIMMIOSpace
{
public:
	void db_write32 (unsigned nSlot, u32 nValue);
	void op_write64 (u32 nOffset, u64 nValue);
	boolean op_wait32 (u32 nOffset, u32 nMask, u32 nExpectedValue, unsigned nTimeoutUsecs);
};
