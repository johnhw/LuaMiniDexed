//
// delayline.h
//
// A delay line: a power-of-two circular buffer with its own write position.
// The building block of the reverb (effect_dattorro), the delay
// (effect_delay) and the chorus (effect_chorus).
//
// Each sample has a slot. Within a sample, Tap (n) reads the value written n
// samples before (Tap (0): this sample's, once written), Write sets this
// sample's value, and Advance moves on to the next sample's slot (after the
// sample's reads and writes).
//
// Copyright (c) 2011-2025 John Williamson
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.
//
#ifndef _delayline_h
#define _delayline_h

#include <string.h>
#include <assert.h>

class CDelayLine
{
public:
	CDelayLine (void)
	:	m_pBuffer (0),
		m_nMask (0),
		m_nWrite (0)
	{
	}

	~CDelayLine (void)
	{
		delete [] m_pBuffer;
	}

	// Room for taps up to nLongest samples back, and the sample after (to
	// interpolate); silent. Called once, before the audio core reads this
	// line (a TG's second one: while the TG plays on, as only a stereo
	// synth, handed over later, has it read)
	void Allocate (unsigned nLongest)
	{
		unsigned nSize = 1;
		while (nSize < nLongest + 2)
		{
			nSize <<= 1;
		}
		delete [] m_pBuffer;
		m_pBuffer = new float[nSize];
		assert (m_pBuffer);
		m_nMask = nSize - 1;
		Clear ();
	}

	bool IsAllocated (void) const	{ return m_pBuffer != 0; }

	void Clear (void)
	{
		memset (m_pBuffer, 0, (m_nMask + 1) * sizeof *m_pBuffer);
	}

	float Tap (unsigned nAgo) const
	{
		return m_pBuffer[(m_nWrite - nAgo) & m_nMask];
	}

	// fAgo (>= 0) samples back, linearly interpolated
	float TapLinear (float fAgo) const
	{
		unsigned nWhole = (unsigned) fAgo;
		float a = Tap (nWhole);
		return a + (fAgo - nWhole) * (Tap (nWhole + 1) - a);
	}

	unsigned Size (void) const	{ return m_nMask + 1; }

	// As TapLinear, a line cleared nSince samples ago and not yet all
	// written again: what is older is silent (it need not be zeroed)
	float TapLinearSince (float fAgo, unsigned nSince) const
	{
		unsigned nWhole = (unsigned) fAgo;
		float a = nWhole <= nSince ? Tap (nWhole) : 0.0f;
		float b = nWhole < nSince ? Tap (nWhole + 1) : 0.0f;
		return a + (fAgo - nWhole) * (b - a);
	}

	void Write (float fValue)
	{
		m_pBuffer[m_nWrite & m_nMask] = fValue;
	}

	void Advance (void)
	{
		m_nWrite++;
	}

	// A Schroeder allpass of nDelay samples, x fed back with -g (as
	// Dattorro draws it); writes this sample's value
	float Allpass (float x, float g, unsigned nDelay)
	{
		float fDelayed = Tap (nDelay);
		float v = x - g * fDelayed;
		Write (v);
		return fDelayed + g * v;
	}

private:
	CDelayLine (const CDelayLine &);		// not copied: it owns its buffer
	CDelayLine &operator= (const CDelayLine &);

	float *m_pBuffer;
	unsigned m_nMask;
	unsigned m_nWrite;
};

#endif
