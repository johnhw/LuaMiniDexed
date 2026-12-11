#!/usr/bin/env python3
#
# A reference for src/audio/effect_dattorro.cpp, written from Dattorro's
# paper (figure 1, tables 1 and 2) independently of it: the impulse
# response without modulation, at the paper's rate (29761 Hz) and size, one
# "L R" line per sample, to compare with reverb-test's "ir".
#
# Usage: reverb-ref.py SAMPLES BANDWIDTH_HZ DAMPING_HZ DECAY DD1 ID1 ID2

import math
import sys

FS = 29761.0
n, bw_hz, damp_hz, decay, dd1, id1, id2 = (int(sys.argv[1]),) + tuple(map(float, sys.argv[2:]))
dd2 = min(max(decay + 0.15, 0.25), 0.5)
k_bw = 1 - math.exp(-2 * math.pi * bw_hz / FS)
k_damp = 1 - math.exp(-2 * math.pi * damp_hz / FS)


class Line:
	"""A delay line keeping its whole history: ago(k) is the value written
	k samples ago (0: this sample's, once written)."""
	def __init__(self, length):
		self.length = length
		self.h = [0.0] * 8192
		self.t = 0

	def ago(self, k):
		return self.h[(self.t - k) % 8192]

	def write(self, v):
		self.h[self.t % 8192] = v


def allpass(line, x, g):
	d = line.ago(line.length)
	v = x - g * d
	line.write(v)
	return d + g * v


L = {k: Line(k) for k in (142, 107, 379, 277, 672, 4453, 1800, 3720, 908, 4217, 2656, 3163)}
lp_in = lp_l = lp_r = 0.0
for i in range(n):
	x = 1.0 if i == 0 else 0.0			# no predelay
	lp_in = lp_in + k_bw * (x - lp_in)
	x = allpass(L[142], lp_in, id1)
	x = allpass(L[107], x, id1)
	x = allpass(L[379], x, id2)
	x = allpass(L[277], x, id2)
	left = x + decay * L[3163].ago(3163)
	right = x + decay * L[3720].ago(3720)
	# left half: 672 (decay diffusion 1, sign reversed), 4453, damping, decay, 1800 (dd2), 3720
	left = allpass(L[672], left, -dd1)
	L[4453].write(left)
	left = L[4453].ago(4453)
	lp_l = lp_l + k_damp * (left - lp_l)
	L[3720].write(allpass(L[1800], decay * lp_l, dd2))
	# right half: 908, 4217, damping, decay, 2656, 3163
	right = allpass(L[908], right, -dd1)
	L[4217].write(right)
	right = L[4217].ago(4217)
	lp_r = lp_r + k_damp * (right - lp_r)
	L[3163].write(allpass(L[2656], decay * lp_r, dd2))
	# table 2
	yl = (L[4217].ago(266) + L[4217].ago(2974) - L[2656].ago(1913) + L[3163].ago(1996)
	      - L[4453].ago(1990) - L[1800].ago(187) - L[3720].ago(1066))
	yr = (L[4453].ago(353) + L[4453].ago(3627) - L[1800].ago(1228) + L[3720].ago(2673)
	      - L[4217].ago(2111) - L[2656].ago(335) - L[3163].ago(121))
	print("%.9g %.9g" % (0.6 * yl, 0.6 * yr))
	for line in L.values():
		line.t += 1
