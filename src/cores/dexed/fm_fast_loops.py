#!/usr/bin/env python3
"""Writes fm_fast_loops.S, the inner loops of fm_fast.h (FastUnit::play and the
feedback chains), at build time (core.mk). Usage: fm_fast_loops.py OUT

What it writes, and why it is generated:

- A step is one operator's sine for a block: 16 vectors of 4 samples, each the
  same dozen operations (Vector.ops). There are 16 kinds of step (modulated or
  not, added to its bus or not, its gain moving or still, going to the mix or
  not), each with and without the feedback chains.
- A Pi 4's core does one 4-lane float operation a cycle, two cycles for a
  conversion, which leaves half of each vector pipe free beside it. So a
  step's vectors are modulo scheduled: each vector's operations have places in
  a cycle of slots, and the next vector's are the same a cycle later
  (schedule). 'Ci F F ii' is four slots: a conversion with an integer
  operation, a float operation, another, and two integer ones.
- Which slots are best was measured, not worked out: Tuned is the best of some
  80 random patterns a kind, timed on a Pi 4 (notes/performance.md).
- The feedback chains (four, side by side) wait on every sample, and are
  integer code: a sample of each is spread evenly through every 4 vectors
  (weave), where it costs 1 to 2 cycles a sample instead of 6.

Oversampled (notes/oversampling.md), a chain hears its samples Over and
2 * Over back (FmLastOver): the steps with the chains are written once for
each Over, the others once for all.

The arithmetic is FastUnit's (fm_fast.cpp says what each part does); the order
of the operations changes nothing in the samples.
"""
import heapq
import sys

In, Add, Ramp, Sum = 1, 2, 4, 8         # (FastShape::Kind)
Longest = 128                           # (FmCore::LongestRun)
Overs = 1, 2, 4, 8, 16, 32              # (FastUnitOver's)

# Registers held throughout: the constants (FastUnit::consts), and the step's
Half, Mask, Two, Three, C1, C2, One, C0 = ('v%d' % r for r in range(16, 24))
Phase, PhaseStep, Gain, GainStep = 24, 25, 26, 27

# (kind, with the chains): the slots, then how many cycles later than its
# operands an operation is placed, how early loads are, and how late stores
Tuned = {
    (0, False): ('Ci i i F F F F F F F F F i', 1, 8, 0),
    (0, True): ('Ci i F F i F F F F F F F i', 1, 8, 10),
    (1, False): ('Ciii i F F F F F i F F F F', 1, 14, 4),
    (1, True): ('Ci - F F F F F F F F F ii ii', 2, 4, 0),
    (2, False): ('Ci i i i F F F F F F F F F i', 1, 4, 0),
    (2, True): ('Ci i i i F F F F F F F F F i', 1, 4, 0),
    (3, False): ('Ciiii - i F F Fi F F F F F F', 1, 14, 4),
    (3, True): ('Ciiii - i F F Fi F F F F F F', 1, 14, 4),
    (4, False): ('C iiF F F F F F ii F F F F', 0, 24, 0),
    (4, True): ('C ii F F F F F Fii F F F F', 0, 24, 0),
    (5, False): ('Ciii - F F F F F F F F F F ii', 0, 4, 4),
    (5, True): ('Ci i F F F F ii F F F i F F F', 1, 4, 0),
    (6, False): ('Cii i i F F i F F F F F F F F', 0, 24, 10),
    (6, True): ('Ci i F ii F F F F F F F F F i', 0, 4, 0),
    (7, False): ('Ci iii F F F F i Fi F F F F F', 0, 4, 4),
    (7, True): ('C - F i F iii F F F ii F F F F F', 0, 14, 4),
    (8, False): ('Cii iiF F F F F F Fi F F', 0, 24, 4),
    (8, True): ('Ci i F F F F F ii F F F F i', 0, 4, 4),
    (9, False): ('Ci F F F iii i F i F F F F F', 1, 8, 0),
    (9, True): ('Ci iF F F F F Fi F F i ii F', 1, 24, 0),
    (10, False): ('Cii ii F F F F F ii F F F F', 1, 14, 0),
    (10, True): ('Cii ii F F F F F F ii F F F', 1, 14, 10),
    (11, False): ('Cii i F F ii F F F ii F F F F', 1, 8, 10),
    (11, True): ('Ci ii F F F F F F F F i iii F', 0, 4, 10),
    (12, False): ('Cii ii F F F F i F F F F F F', 1, 4, 0),
    (12, True): ('Cii i F F F Fi F F F F F F i', 0, 14, 10),
    (13, False): ('Ci iF F F F ii Fi F F F F i F', 0, 14, 0),
    (13, True): ('C ii F F F F ii i F F F F F i F', 0, 14, 4),
    (14, False): ('Cii ii F F F F F F F F ii F F', 0, 4, 0),
    (14, True): ('C - i ii F F F ii F F F F F F F i', 0, 4, 4),
    (15, False): ('Ci iF F F F ii ii F F F F i F F', 1, 4, 0),
    (15, True): ('Cii i F F F i F F Fi ii F F F F', 0, 4, 0),
}


class Op:
    """An instruction of a vector: its class of slot (F, C or i), its latency,
    its text ({o}: its result, {0}..: its operands), and its registers, each a
    name and how many vectors on. again: its result is an operand too"""
    def __init__(self, slot, latency, text, result, operands, again=False):
        self.slot, self.latency, self.text = slot, latency, text
        self.result, self.operands, self.again = result, operands, again


def vector_ops(kind):
    """A vector of a step. p: the phases, g: the gains, i: the modulation,
    s: the sign (all ones in the second half cycle), y: the sample"""
    ops = []

    def op(*a, **k):
        ops.append(Op(*a, **k))
    x = 'd' if kind & In else 'p'
    op('i', 3, 'add {o}.4s, {0}.4s, v%d.4s' % PhaseStep, ('p', 1), [('p', 0)])
    if kind & Ramp:
        op('F', 3, 'fadd {o}.4s, {0}.4s, v%d.4s' % GainStep, ('g', 1), [('g', 0)])
    if kind & In:
        op('i', 3, 'add {o}.4s, {0}.4s, {1}.4s', ('d', 0), [('i', 0), ('p', 0)])
    op('i', 3, f'cmtst {{o}}.4s, {{0}}.4s, {Half}.4s', ('s', 0), [(x, 0)])
    # the phase's half cycle as a float in 2..4, less 3, squared
    op('i', 3, f'bif {{o}}.16b, {Two}.16b, {Mask}.16b', (x, 0), [(x, 0)], again=True)
    op('F', 3, f'fsub {{o}}.4s, {{0}}.4s, {Three}.4s', (x, 0), [(x, 0)])
    op('F', 4, 'fmul {o}.4s, {0}.4s, {0}.4s', (x, 0), [(x, 0)])
    # the polynomial (each product and sum rounded: not fmla)
    op('F', 4, f'fmul {{o}}.4s, {{0}}.4s, {C0}.4s', ('y', 0), [(x, 0)])
    for c in (C1, C2):
        op('F', 3, f'fadd {{o}}.4s, {{0}}.4s, {c}.4s', ('y', 0), [('y', 0)])
        op('F', 4, 'fmul {o}.4s, {0}.4s, {1}.4s', ('y', 0), [('y', 0), (x, 0)])
    op('F', 3, f'fadd {{o}}.4s, {{0}}.4s, {One}.4s', ('y', 0), [('y', 0)])
    if kind & Ramp:
        op('F', 4, 'fmul {o}.4s, {0}.4s, {1}.4s', ('y', 0), [('y', 0), ('g', 0)])
    else:
        op('F', 4, 'fmul {o}.4s, {0}.4s, v%d.s[0]' % Gain, ('y', 0), [('y', 0)])
    op('C', 3, 'fcvtzs {o}.4s, {0}.4s, #24', ('y', 0), [('y', 0)])
    op('i', 3, 'eor {o}.16b, {0}.16b, {1}.16b', ('y', 0), [('y', 0), ('s', 0)])
    if kind & Add:
        op('i', 3, 'add {o}.4s, {0}.4s, {1}.4s', ('y', 0), [('y', 0), ('b', 0)])
    if kind & Sum:
        op('i', 4, 'ssra {o}.4s, {1}.4s, #13', ('m', 0), [('m', 0), ('y', 0)], again=True)
    return ops


class Item:
    """An instruction of the step: when, text, the registers written and read"""
    def __init__(self, when, text, writes, reads, memory=None):
        self.when, self.text, self.writes, self.reads = when, text, writes, reads
        self.memory = memory            # (a load of the modulation, or a store of the bus: its place)


def place(kind, slots, slack):
    """Each of a vector's operations' time: the first slot of its class, free
    in the cycle, once its operands are ready"""
    free = {(t, c): s.count(c) for t, s in enumerate(slots) for c in 'FCi'}
    ready, times = {}, []
    for op in vector_ops(kind):
        t = max([ready.get(r, 0) for r in op.operands]) + (slack if op.result[1] == 0 else 0)
        while not free[(t % len(slots), op.slot)]:
            t += 1
        free[(t % len(slots), op.slot)] -= 1
        times.append(t)
        ready[op.result] = t + op.latency
    return times


def schedule(kind, vectors, slots, slack, lead, lag):
    """A step's instructions, in order, with their registers"""
    slots = slots.split()
    cycle, times = len(slots), place(kind, slots, slack)
    items, read_at, ready_at = [], {}, {}
    for k in range(vectors):
        for op, t in zip(vector_ops(kind), times):
            if op.result[1] and k + 1 == vectors:
                continue                # (no next vector)
            at = t + k * cycle
            reads = [(n, k + d) for n, d in op.operands]
            result = (op.result[0], k + op.result[1])
            items.append(Item((at, 'CiF'.index(op.slot)), op.text, [result], reads))
            for r in reads:
                read_at.setdefault(r, []).append(at)
            ready_at[result] = at + op.latency
    for name, base, used in (('i', 'x3', In), ('b', 'x4', Add), ('m', 'x2', Sum)):
        for k in range(0, vectors, 2) if kind & used else ():
            pair = [(name, k), (name, k + 1)]
            items.append(Item((min(read_at[pair[0]] + read_at[pair[1]]) - lead, 3),
                              'ldp q{o}, q{p}, [%s, #%d]' % (base, 16 * k), pair, [],
                              ('in', k) if name == 'i' else None))
    name, base = ('m', 'x2') if kind & Sum else ('y', 'x4')
    for k in range(0, vectors, 2):
        pair = [(name, k), (name, k + 1)]
        items.append(Item((max(ready_at[r] for r in pair) + lag, 4),
                          'stp q{0}, q{1}, [%s, #%d]' % (base, 16 * k), [], pair,
                          ('out', k) if base == 'x4' else None))
    return registers(kind, in_order(items))


def in_order(items):
    """The instructions by their times, each after those it depends on"""
    n = len(items)
    after = [set() for _ in items]
    writer, readers, loads = {}, {}, {}
    # (as written: the loads, the vectors' operations, the stores)
    rank = {'ldp': 0, 'stp': 2}
    for j in sorted(range(n), key=lambda j: (rank.get(items[j].text[:3], 1), j)):
        it = items[j]
        for r in it.reads + it.writes:
            if r in writer:
                after[j].add(writer[r])
        for r in it.writes:
            after[j] |= readers.pop(r, set())
        for r in it.reads:
            readers.setdefault(r, set()).add(j)
        for r in it.writes:
            writer[r] = j
        after[j].discard(j)
        if it.memory and it.memory[0] == 'in':
            loads[it.memory[1]] = j
        elif it.memory and it.memory[1] in loads:
            after[j].add(loads[it.memory[1]])   # (the modulation may be the same bus)
    before = [[] for _ in items]
    for j, a in enumerate(after):
        for i in a:
            before[i].append(j)
    left = [len(a) for a in after]
    heap = [(items[j].when, j) for j in range(n) if not left[j]]
    heapq.heapify(heap)
    out = []
    while heap:
        _, j = heapq.heappop(heap)
        out.append(items[j])
        for k in before[j]:
            left[k] -= 1
            if not left[k]:
                heapq.heappush(heap, (items[k].when, k))
    return out


def registers(kind, items):
    """The instructions' text, each value in a register free for its life"""
    last = {r: n for n, it in enumerate(items) for r in it.reads + it.writes}
    at = {('p', 0): Phase, ('g', 0): Gain}
    free = [r for r in range(32) if not 16 <= r <= 27] + ([] if kind & Ramp else [GainStep])
    text = []
    for n, it in enumerate(items):
        reads = [at[r] for r in it.reads]
        for r in dict.fromkeys(it.reads):
            if last[r] == n and r not in it.writes:
                free.append(at.pop(r))
        for r in it.writes:
            if r not in at:
                at[r] = free.pop(0)     # (IndexError: the pattern needs too many)
        names = dict(zip('op', (at[r] for r in it.writes)))
        v = (lambda r: r) if it.text[2] == 'p' else (lambda r: 'v%d' % r)
        text.append(it.text.format(*map(v, reads), **{k: v(r) for k, r in names.items()}))
        for r in it.writes:
            if last[r] == n:
                free.append(at.pop(r))
    return text


# The feedback chains. Each one's phase and gain (x), what a sample adds to
# them (dx), and its feedback's shift are held; its last two samples are read
# back from its output, at x7 (x6: the table)
X, DX, Shift = ('x9', 'x10', 'x11', 'x12'), ('x13', 'x14', 'x15', 'x16'), ('w17', 'w19', 'w20', 'w21')
A, B = ('22', '23', '24', '25'), ('26', '27', '28', '30')
Held = ('22', '23', '24', '25'), ('0', '1', '2', '3')     # (chains_alone)


def run(over):
    """The samples of a step (FastUnitOver::Run)"""
    return 64 if over == 1 else min(64 * over, Longest)


def first(over):
    """The samples of the block before in front of a chain's (FastUnitOver::First)"""
    return max(4, 2 * over)


def stride(over):
    return 4 * (first(over) + run(over) + 4)   # (FastUnitOver::Stride)


def chains(sample, over):
    """The next sample (sample on from x7) of each of the four, side by side"""
    def chain(k):
        a, b, x, to = A[k], B[k], X[k], k * stride(over) + 4 * sample

        def mem(op, r, at):
            return f'{op if at >= 0 else op.replace("r", "ur")} w{r}, [x7, #{at}]'
        return [mem('ldr', a, to - 8 * over), mem('ldr', b, to - 4 * over), f'add w{a}, w{a}, w{b}', f'asr w{a}, w{a}, {Shift[k]}',
                f'add x{a}, {x}, x{a}, lsl #40',
                f'lsr x{b}, x{a}, #54', f'ubfx x{a}, x{a}, #32, #22', f'ldr x{b}, [x6, x{b}, lsl #3]',
                f'smaddl x{a}, w{b}, w{a}, x{b}', f'asr x{a}, x{a}, #32',
                f'smull x{a}, w{a}, w{x[1:]}', f'add {x}, {x}, {DX[k]}', f'asr x{a}, x{a}, #24', mem('str', a, to)]
    return [i for four in zip(*(chain(k) for k in range(4))) for i in four]


def chains_alone(sample, last):
    """The same for the loop that does nothing else, whose chains' last two
    samples are held: this sample goes where the one before last was (last: 0
    or 1, which that is)"""
    def chain(k):
        a, was, b, x, to = Held[last][k], Held[1 - last][k], B[k], X[k], k * stride(1) + 4 * sample
        return [f'add w{a}, w{a}, w{was}', f'asr w{a}, w{a}, {Shift[k]}', f'add x{a}, {x}, x{a}, lsl #40',
                f'lsr x{b}, x{a}, #54', f'ubfx x{a}, x{a}, #32, #22', f'ldr x{b}, [x6, x{b}, lsl #3]',
                f'smaddl x{a}, w{b}, w{a}, x{b}', f'asr x{a}, x{a}, #32',
                f'smull x{a}, w{a}, w{x[1:]}', f'add {x}, {x}, {DX[k]}', f'asr x{a}, x{a}, #24',
                f'str w{a}, [x7, #{to}]']
    return [i for four in zip(*(chain(k) for k in range(4))) for i in four]


def weave(a, b):
    """b spread evenly through a"""
    out, n = [], 0
    for k, i in enumerate(a):
        out.append(i)
        while n < len(b) and (n + 1) * len(a) <= (k + 1) * len(b):
            out.append(b[n])
            n += 1
    return out + b[n:]


def step(kind, ticks, over=1):
    """A step: its phases and gains, then its vectors, with four samples of the
    chains if ticks (over apart). w26: the phase, w24: the frequency, w23, w25: the gain
    and its step"""
    ramp = kind & Ramp
    out = [f'dup v{Phase}.4s, w26', f'dup v{PhaseStep}.4s, w24']
    out += [f'dup v{Gain}.4s, w23', f'dup v{GainStep}.4s, w25'] if ramp else [f'fmov s{Gain}, w23']
    out += [f'mla v{Phase}.4s, v{PhaseStep}.4s, v28.4s']
    out += [f'mla v{Gain}.4s, v{GainStep}.4s, v28.4s'] if ramp else []
    out += [f'shl v{PhaseStep}.4s, v{PhaseStep}.4s, #2']
    out += [f'scvtf v{Gain}.4s, v{Gain}.4s, #24', f'scvtf v{GainStep}.4s, v{GainStep}.4s, #22'] if ramp \
        else [f'scvtf s{Gain}, s{Gain}, #24']
    vectors = run(over) // 4
    n = vectors // 4 if ticks else 0
    scalar = [i for k in range(n) for i in chains(k, over)] + ([f'add x7, x7, #{4 * n}'] if n else [])
    return out + weave(schedule(kind, vectors, *Tuned[(kind, ticks)]), scalar)

def out_at(over):
    """Where FastUnitOver::Chains has its first chain's first sample"""
    return 128 + 4 * first(over)


# To the next step: its registers set, and to its kind's code (by over's table)
Next = """
	.macro next over, run, lg
	ldr w22, [x0], #4			// at, kind, in, out
	add x25, x1, w22, uxtb
	ubfx x23, x22, #16, #8
	ldp w26, w24, [x25, #24]		// phase, freq
	lsr w27, w22, #24
	ubfx x22, x22, #8, #8
	ldr x28, [x1, #8]			// (the feedback operator's output)
	add x3, x5, x23, lsl #\\lg
	cmp w23, #3
	csel x3, x28, x3, eq
	ldp w23, w25, [x25, #16]		// gain, dgain
	add x4, x5, x27, lsl #\\lg
	cmp w27, #3
	csel x4, x28, x4, eq
	cmp w25, #0
	cset w28, ne
	add w22, w22, w28, lsl #2		// (Ramp)
	cmp w8, #\\run
	cset w28, lt
	add w22, w22, w28, lsl #5		// (with the chains)
	adr x27, .Ltable\\over
	ldrsw x28, [x27, w22, uxtw #2]
	add x27, x27, x28
	ldr q28, .Llanes\\over
	br x27
	.endm
"""

Play = """
	.text
	{Place}
	.global fm_fast_play{Over}
	.type fm_fast_play{Over}, %function
// x0, x1: the notes, from and to; x2: the mix; x3: the chains to move on, or
// 0; x4: the sine's constants; x5: the chains' table; x6: the buses
fm_fast_play{Over}:
	stp x29, x30, [sp, #-176]!
	stp x19, x20, [sp, #16]
	stp x21, x22, [sp, #32]
	stp x23, x24, [sp, #48]
	stp x25, x26, [sp, #64]
	stp x27, x28, [sp, #80]
	stp d8, d9, [sp, #96]
	stp d10, d11, [sp, #112]
	stp d12, d13, [sp, #128]
	stp d14, d15, [sp, #144]
	str x3, [sp, #160]
	mov x29, x1				// (x0: the step, x1: its note)
	mov x1, x0
	ldr x0, [x1]
	mov x22, x5
	mov x5, x6
	mov x6, x22
	ldp q16, q17, [x4]
	ldp q18, q19, [x4, #32]
	ldp q20, q21, [x4, #64]
	ldp q22, q23, [x4, #96]
	mov w8, #{Run}
	cbz x3, .Lstep{Over}
	ldr w8, [x3]
	add x7, x3, #{Out}
	add x7, x7, x8, lsl #2
	ldp x9, x10, [x3, #16]
	ldp x11, x12, [x3, #32]
	ldp x13, x14, [x3, #48]
	ldp x15, x16, [x3, #64]
	ldp w17, w19, [x3, #80]
	ldp w20, w21, [x3, #88]

	.balign 32
.Lstep{Over}:
	next {Next}
"""

# What is not a sine: Copy (the feedback operator's output added to a bus),
# Mix (a bus to the mix) and the note's end
Others = """
	.balign 32
.Lcopy{Over}:						// out += in, or mix += in >> 13
	mov w22, #{Loops}
2:	ldp q0, q1, [x3], #32
	ldp q4, q5, [x4]
	add v4.4s, v4.4s, v0.4s
	add v5.4s, v5.4s, v1.4s
	stp q4, q5, [x4], #32
	ldp q2, q3, [x3], #32
	ldp q6, q7, [x4]
	add v6.4s, v6.4s, v2.4s
	add v7.4s, v7.4s, v3.4s
	stp q6, q7, [x4], #32
	subs w22, w22, #1
	b.ne 2b
	next {Next}
	.balign 32
.Lmix{Over}:
	mov w22, #{Loops}
3:	ldp q0, q1, [x3], #32
	ldp q4, q5, [x2]
	ssra v4.4s, v0.4s, #13
	ssra v5.4s, v1.4s, #13
	stp q4, q5, [x2], #32
	ldp q2, q3, [x3], #32
	ldp q6, q7, [x2]
	ssra v6.4s, v2.4s, #13
	ssra v7.4s, v3.4s, #13
	stp q6, q7, [x2], #32
	subs w22, w22, #1
	b.ne 3b
	sub x2, x2, #{Bytes}
	next {Next}

	.balign 32
.Lnote{Over}:						// (its last step done: the next note)
	add x1, x1, #112
	cmp x1, x29
	b.eq .Lend{Over}
	ldr x0, [x1]
	next {Next}
.Lend{Over}:
	ldr x3, [sp, #160]
	cbz x3, 1f
	str w8, [x3]
	stp x9, x10, [x3, #16]
	stp x11, x12, [x3, #32]
1:
	ldp x19, x20, [sp, #16]
	ldp x21, x22, [sp, #32]
	ldp x23, x24, [sp, #48]
	ldp x25, x26, [sp, #64]
	ldp x27, x28, [sp, #80]
	ldp d8, d9, [sp, #96]
	ldp d10, d11, [sp, #112]
	ldp d12, d13, [sp, #128]
	ldp d14, d15, [sp, #144]
	ldp x29, x30, [sp], #176
	ret
"""

Chains = """
	.size fm_fast_play{Over}, . - fm_fast_play{Over}

	.balign 64
	.global fm_fast_chains{Over}
	.type fm_fast_chains{Over}, %function
// x0: chains, to be done to the block's end; x1: their table
fm_fast_chains{Over}:
	stp x29, x30, [sp, #-96]!
	stp x19, x20, [sp, #16]
	stp x21, x22, [sp, #32]
	stp x23, x24, [sp, #48]
	stp x25, x26, [sp, #64]
	stp x27, x28, [sp, #80]
	mov x6, x1
	ldr w8, [x0]
	add x7, x0, #{Out}
	add x7, x7, x8, lsl #2
	ldp x9, x10, [x0, #16]
	ldp x11, x12, [x0, #32]
	ldp x13, x14, [x0, #48]
	ldp x15, x16, [x0, #64]
	ldp w17, w19, [x0, #80]
	ldp w20, w21, [x0, #88]
	mov x5, x0
"""

# (at 1x: the last two samples of each, held)
ChainsHeld = """	ldp w22, w0, [x7, #-8]
	add x4, x7, #{Stride}
	ldp w23, w1, [x4, #-8]
	add x4, x4, #{Stride}
	ldp w24, w2, [x4, #-8]
	add x4, x4, #{Stride}
	ldp w25, w3, [x4, #-8]
"""

ChainsEnd = """	add x7, x7, #{AtOnce} * 4
	add w8, w8, #{AtOnce}
	cmp w8, #{Run}
	b.ne 1b
	str w8, [x5]
	ldp x19, x20, [sp, #16]
	ldp x21, x22, [sp, #32]
	ldp x23, x24, [sp, #48]
	ldp x25, x26, [sp, #64]
	ldp x27, x28, [sp, #80]
	ldp x29, x30, [sp], #96
	ret
	.size fm_fast_chains{Over}, . - fm_fast_chains{Over}
"""


def main():
    out = ["// FastUnit's loops. Written by fm_fast_loops.py at build time: change that",
           '#ifdef __aarch64__', Next]

    def code(lines):
        out.append('\n'.join('\t' + i for i in lines))

    def to_next(over):
        return '%d, %d, %d' % (over, run(over), run(over).bit_length() + 1)

    def text(t, over, **more):
        for k, v in dict(more, Over=over, Out=out_at(over), Stride=stride(over), Run=run(over), Next=to_next(over),
                         Bytes=4 * run(over), Loops=run(over) // 16).items():
            t = t.replace('{%s}' % k, str(v))
        out.append(t)
    alone = {}                          # (the steps without the chains, by their length: whose)
    for over in Overs:
        # (4 KB past a 16 KB boundary, where the cache has them beside Dx7Note::plan, not in its place)
        text(Play, over, Place='.balign 16384\n\t.skip 4096' if over == 1 else '.balign 64')
        whose = alone.setdefault(run(over), over)
        for kind in range(16):
            for ticks in (False, True) if whose == over else (True,):
                # (32: a Pi 4's branches to them were predicted worse from 64s)
                out.append(f'\n\t.balign 32\n.Lkind{kind}_{over}{"t" * ticks}:')
                # (once the chains are done they stay so: any over's table will do)
                code(step(kind, ticks, over) + ([f'add w8, w8, #{run(over) // 16}'] if ticks else []) + ['next ' + to_next(over)])
        text(Others, over)
        # by kind, then the same with the chains; Ramp's bit is any for the others
        others = {16: '.Lcopy', 17: '.Lmix', 18: '.Lnote'}
        out.append('\t.balign 16\n.Llanes%d:\t.word 0, 1, 2, 3\n.Ltable%d:' % (over, over))
        for tag in (str(whose), f'{over}t'):
            code('.word %s - .Ltable%d' % (f'.Lkind{k}_{tag}' if k < 16 else others.get(k & ~Ramp, '.Lnote') + str(over),
                                           over) for k in range(32))
        text(Chains, over)
        if over == 1:
            text(ChainsHeld, over)
        out.append('\t.balign 32\n1:')
        n = 2 if over == 1 else 4
        code(chains_alone(0, 0) + chains_alone(1, 1) if over == 1 else [i for k in range(n) for i in chains(k, over)])
        text(ChainsEnd, over, AtOnce=n)
    out.append('#endif\n')
    with open(sys.argv[1], 'w') as f:
        f.write('\n'.join(out))


if __name__ == '__main__':
    main()
