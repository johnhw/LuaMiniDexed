// Before every file of the pad's test: a malloc that can be made to fail (pad-test.cpp)
#include <stdlib.h>
extern int malloc_left;			// how many more succeed
inline void *TestMalloc (size_t n)	{ return malloc_left-- > 0 ? malloc (n) : 0; }
#define malloc TestMalloc
