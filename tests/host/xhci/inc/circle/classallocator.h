// Circle's, for tests/host/xhci: the heap, counted
#pragma once
#include <stdlib.h>
extern int g_nRequests;
#define DECLARE_CLASS_ALLOCATOR \
	public: void *operator new (size_t n) { g_nRequests++; return malloc (n); } \
	void operator delete (void *p) { if (p) g_nRequests--; free (p); }
#define IMPLEMENT_CLASS_ALLOCATOR(c)
