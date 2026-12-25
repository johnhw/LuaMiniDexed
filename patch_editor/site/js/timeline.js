// timeline.js: calls to the engine kept for a time (the AudioContext's, in
// seconds), for the MIDI file player: the worklet (worklet.js) runs each
// batch at the start of the 128-frame quantum it falls in, so a file plays
// in time whatever the page's timers do.
//
//   const q = createTimeline(run)    run(calls): runs a batch
//   q.add(at, calls)                 a batch, for time at (in the order
//                                    added, at the same time)
//   q.due(end)                       runs every batch due before end
//   q.cancel()                       drops what waits, but runs its calls
//                                    other than note ons now (its note
//                                    offs and controllers), so nothing
//                                    that sounds is left held
//   q.length                         the batches waiting

export function createTimeline(run) {
	const q = [];
	return {
		add(at, calls) {
			let i = q.length;
			while (i > 0 && q[i - 1].at > at) i--;
			q.splice(i, 0, { at, calls });
		},
		due(end) {
			let n = 0;
			while (n < q.length && q[n].at < end) n++;
			for (const b of q.splice(0, n)) run(b.calls);
		},
		cancel() {
			const rest = q.splice(0).flatMap(b => b.calls).filter(c => !c[0].startsWith('ed_keydown'));
			if (rest.length) run(rest);
		},
		get length() { return q.length; },
	};
}
