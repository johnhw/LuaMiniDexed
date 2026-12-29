//
// mailbox.h
//
// The effects and their route. Each effect describes its parameters
// (effect_param.h); here they are set by number, in one table per effect
// that leaves out those another sets (FlagHidden) and adds "enabled" to
// each effect in the route. lua/fx.lua names them, and builds the
// settings, performances, menus, MIDI learn and curves on that.
//
// The route is a list of steps, each an effect from one bus to another:
//   main     the TGs' mix (by their volume and pan)
//   reverb   each TG by its reverb send
//   delay    each TG by its delay send
// An effect that changes its input (the chorus, the EQ) is an insert: from
// a bus to the same bus. One that makes a wet signal (the delay, the
// reverb) adds it to its "to" bus, at its level; the delay also adds it to
// the reverb bus, at its reverb_send. The default:
//   chorus main>main, delay delay>main, reverb reverb>main, eq main>main,
//   stereo main>main (out of the path at width 1, position 0),
//   compressor main>main (off until enabled: the TGs have their own)
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//
// Values set on core 0 (and by curves) for the audio core, by number: it takes them all at the
// start of a chunk, and a later value of one takes the earlier one's place. Put and Take are called under the owner's
// spin lock, which may guard more that belongs with them: only for the copy, never as they are applied.
//
#ifndef _mailbox_h
#define _mailbox_h

template <unsigned N> class CMailbox
{
public:
	void Put (unsigned n, float fValue)
	{
		m_fValue[n] = fValue;
		m_bSet[n] = true;
		__atomic_store_n (&m_bAny, true, __ATOMIC_RELAXED);
	}
	CMailbox Take (void)
	{
		const CMailbox All = *this;
		for (bool &r : m_bSet) r = false;
		__atomic_store_n (&m_bAny, false, __ATOMIC_RELAXED);
		return All;
	}

	// (without the lock: at worst a chunk late. What there is, is read under it)
	bool Any (void) const			{ return __atomic_load_n (&m_bAny, __ATOMIC_RELAXED); }
	bool Has (unsigned n) const		{ return m_bSet[n]; }
	float Get (unsigned n) const		{ return m_fValue[n]; }

private:
	// SHARED: core 0 puts, and core 1 for a curve, core 1 takes; guard: lock m_SpinLock; the owner's
	float m_fValue[N] = {};
	bool m_bSet[N] = {};
	// SHARED: written under that lock, read without; guard: atomic
	bool m_bAny = false;
};

#endif
