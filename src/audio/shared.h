//
// shared.h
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
// A word that one core sets while another reads it, with no lock: whole at any time, and that is all. It says nothing of
// any other word, before it or after it: two that belong together go under a lock, or by a CMailbox. (An ordinary load
// or store, as the machine has it; an ordinary member may be read twice, or in parts, as the compiler likes. And the test
// races, tests/host/races, takes an ordinary one that is shared for a fault, which it mostly is.)
//
#ifndef _shared_h
#define _shared_h

// One in a table of ordinary words
template <class T> inline T ReadShared (const T &r)
{
	static_assert (sizeof (T) <= 4, "a word, on a 32-bit Pi too");
	T Value;
	__atomic_load (&r, &Value, __ATOMIC_RELAXED);
	return Value;
}
template <class T> inline void WriteShared (T &r, T Value)
{
	static_assert (sizeof (T) <= 4, "a word, on a 32-bit Pi too");
	__atomic_store (&r, &Value, __ATOMIC_RELAXED);
}

template <class T> class CShared
{
public:
	CShared (T Value = T ()) : m_Value (Value) {}
	operator T (void) const		{ return ReadShared (m_Value); }
	CShared &operator= (T Value)	{ WriteShared (m_Value, Value); return *this; }
	CShared (const CShared &) = delete;
	CShared &operator= (const CShared &) = delete;

private:
	T m_Value;
};

#endif
