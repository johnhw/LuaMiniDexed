// What NimBLE wants of an operating system (its "NPL"), for one task: see npl.c
#ifndef _NIMBLE_NPL_OS_H_
#define _NIMBLE_NPL_OS_H_

#include <stdint.h>
#include <stdbool.h>
#include "nimble/nimble_npl_atomic_builtin.h"

#ifdef __cplusplus
extern "C" {
#endif

#define BLE_NPL_OS_ALIGNMENT	__SIZEOF_POINTER__
#define BLE_NPL_TIME_FOREVER	UINT32_MAX

typedef uint32_t ble_npl_time_t;	// ms
typedef int32_t ble_npl_stime_t;

struct ble_npl_event
{
	struct ble_npl_event *next;
	bool queued;
	ble_npl_event_fn *fn;
	void *arg;
};

struct ble_npl_eventq
{
	struct ble_npl_event *first, *last;
};

struct ble_npl_callout
{
	struct ble_npl_callout *next;	// all there are
	bool active;
	ble_npl_time_t due;
	struct ble_npl_eventq *evq;
	struct ble_npl_event ev;
};

struct ble_npl_mutex
{
	int depth;
};

struct ble_npl_sem
{
	int tokens;
};

#ifdef __cplusplus
}
#endif

#endif
