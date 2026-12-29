//
// npl.c: NimBLE's porting layer for one cooperative task
//
// All of the host runs in one task: its events, its timers, what came from the controller. So a mutex has nobody to
// keep out, and a semaphore, which the host uses only to wait for the answer to an HCI command, reads the controller
// itself while it waits. No other task and no interrupt may call NimBLE: they leave their bytes in a queue.
//
#include <stddef.h>
#include "nimble/nimble_npl.h"
#include "nimble/nimble_port.h"
#include "npl.h"

static struct ble_npl_callout *s_callouts;

bool ble_npl_os_started (void)			{ return true; }
void *ble_npl_get_current_task_id (void)	{ return &s_callouts; }

void ble_npl_eventq_init (struct ble_npl_eventq *evq)	{ evq->first = evq->last = NULL; }

void ble_npl_eventq_put (struct ble_npl_eventq *evq, struct ble_npl_event *ev)
{
	if (ev->queued)
	{
		return;
	}
	ev->queued = true;
	ev->next = NULL;
	if (evq->last)
	{
		evq->last->next = ev;
	}
	else
	{
		evq->first = ev;
	}
	evq->last = ev;
}

void ble_npl_eventq_remove (struct ble_npl_eventq *evq, struct ble_npl_event *ev)
{
	struct ble_npl_event *before = NULL;
	for (struct ble_npl_event *e = evq->first; e; before = e, e = e->next)
	{
		if (e == ev)
		{
			*(before ? &before->next : &evq->first) = e->next;
			if (evq->last == e)
			{
				evq->last = before;
			}
			ev->queued = false;
			return;
		}
	}
}

struct ble_npl_event *ble_npl_eventq_get (struct ble_npl_eventq *evq, ble_npl_time_t timeout)
{
	struct ble_npl_event *ev = evq->first;		// (never waits: only ble_port_poll asks)
	(void) timeout;
	if (ev)
	{
		ble_npl_eventq_remove (evq, ev);
	}
	return ev;
}

void ble_npl_event_run (struct ble_npl_event *ev)	{ ev->fn (ev); }

void ble_npl_event_init (struct ble_npl_event *ev, ble_npl_event_fn *fn, void *arg)
{
	ev->next = NULL;
	ev->queued = false;
	ev->fn = fn;
	ev->arg = arg;
}

bool ble_npl_event_is_queued (struct ble_npl_event *ev)		{ return ev->queued; }
void *ble_npl_event_get_arg (struct ble_npl_event *ev)		{ return ev->arg; }
void ble_npl_event_set_arg (struct ble_npl_event *ev, void *arg)	{ ev->arg = arg; }

ble_npl_error_t ble_npl_mutex_init (struct ble_npl_mutex *mu)	{ mu->depth = 0; return BLE_NPL_OK; }

ble_npl_error_t ble_npl_mutex_pend (struct ble_npl_mutex *mu, ble_npl_time_t timeout)
{
	(void) timeout;
	mu->depth++;
	return BLE_NPL_OK;
}

ble_npl_error_t ble_npl_mutex_release (struct ble_npl_mutex *mu)
{
	if (mu->depth == 0)
	{
		return BLE_NPL_BAD_MUTEX;
	}
	mu->depth--;
	return BLE_NPL_OK;
}

ble_npl_error_t ble_npl_sem_init (struct ble_npl_sem *sem, uint16_t tokens)	{ sem->tokens = tokens; return BLE_NPL_OK; }
ble_npl_error_t ble_npl_sem_release (struct ble_npl_sem *sem)			{ sem->tokens++; return BLE_NPL_OK; }
uint16_t ble_npl_sem_get_count (struct ble_npl_sem *sem)			{ return sem->tokens; }

ble_npl_error_t ble_npl_sem_pend (struct ble_npl_sem *sem, ble_npl_time_t timeout)
{
	uint32_t start = ble_port_ms ();
	while (sem->tokens == 0)
	{
		if (ble_port_ms () - start >= timeout)
		{
			return BLE_NPL_TIMEOUT;
		}
		ble_port_wait ();
	}
	sem->tokens--;
	return BLE_NPL_OK;
}

void ble_npl_callout_init (struct ble_npl_callout *co, struct ble_npl_eventq *evq, ble_npl_event_fn *fn, void *arg)
{
	bool listed = false;
	for (struct ble_npl_callout *c = s_callouts; c; c = c->next)
	{
		listed |= c == co;
	}
	if (!listed)
	{
		co->next = s_callouts;
		s_callouts = co;
	}
	co->active = false;
	co->evq = evq;
	ble_npl_event_init (&co->ev, fn, arg);
}

ble_npl_error_t ble_npl_callout_reset (struct ble_npl_callout *co, ble_npl_time_t ticks)
{
	co->due = ble_port_ms () + ticks;
	co->active = true;
	return BLE_NPL_OK;
}

void ble_npl_callout_stop (struct ble_npl_callout *co)
{
	co->active = false;
	if (co->ev.queued)
	{
		ble_npl_eventq_remove (co->evq, &co->ev);
	}
}

bool ble_npl_callout_is_active (struct ble_npl_callout *co)			{ return co->active; }
ble_npl_time_t ble_npl_callout_get_ticks (struct ble_npl_callout *co)		{ return co->due; }

ble_npl_time_t ble_npl_callout_remaining_ticks (struct ble_npl_callout *co, ble_npl_time_t time)
{
	return co->active && (int32_t) (co->due - time) > 0 ? co->due - time : 0;
}

void ble_npl_callout_set_arg (struct ble_npl_callout *co, void *arg)		{ co->ev.arg = arg; }

ble_npl_time_t ble_npl_time_get (void)						{ return ble_port_ms (); }
ble_npl_error_t ble_npl_time_ms_to_ticks (uint32_t ms, ble_npl_time_t *out)	{ *out = ms; return BLE_NPL_OK; }
ble_npl_error_t ble_npl_time_ticks_to_ms (ble_npl_time_t ticks, uint32_t *out)	{ *out = ticks; return BLE_NPL_OK; }
ble_npl_time_t ble_npl_time_ms_to_ticks32 (uint32_t ms)				{ return ms; }
uint32_t ble_npl_time_ticks_to_ms32 (ble_npl_time_t ticks)			{ return ticks; }

void ble_npl_time_delay (ble_npl_time_t ticks)
{
	uint32_t start = ble_port_ms ();
	while (ble_port_ms () - start < ticks)
	{
		ble_port_wait ();
	}
}

uint32_t ble_npl_hw_enter_critical (void)	{ return 0; }	// (no interrupt comes here)
void ble_npl_hw_exit_critical (uint32_t ctx)	{ (void) ctx; }
bool ble_npl_hw_is_in_critical (void)		{ return true; }

extern uint16_t ble_hs_max_services, ble_hs_max_attrs, ble_hs_max_client_configs;	// (NimBLE's: how much there will be)

void ble_port_start (void)
{
	ble_hs_max_services = ble_hs_max_attrs = ble_hs_max_client_configs = 0;	// (else each new start adds to them)
	s_callouts = NULL;
	nimble_port_init ();
}

void ble_port_poll (void)
{
	uint32_t now = ble_port_ms ();
	for (struct ble_npl_callout *c = s_callouts; c; c = c->next)
	{
		if (c->active && (int32_t) (now - c->due) >= 0)
		{
			c->active = false;
			ble_npl_eventq_put (c->evq, &c->ev);
		}
	}
	// (at most so many a pass: what makes a new event of each must not hold the synth)
	for (int n = 0; n < 32; n++)
	{
		struct ble_npl_event *ev = ble_npl_eventq_get (nimble_port_get_dflt_eventq (), 0);
		if (!ev)
		{
			return;
		}
		ble_npl_event_run (ev);
	}
}
