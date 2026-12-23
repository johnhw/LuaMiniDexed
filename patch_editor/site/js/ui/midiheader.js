// midiheader.js: the header's MIDI in and MIDI file player. They play by
// their channel, as the Pi plays them, or every channel to where the PC
// keyboard plays (the TG shown). Each channel of each is a source of its
// own (sound.js): "midi:3", "file:3". Whether MIDI in is on, where MIDI
// goes and the loop are the page's, kept by the browser.
//
//   const { player, midiIn } = midiHeader({ sound, audio, target })
//     sound    sound.js's; audio: audio.js's
//     target() where the PC keyboard plays ({ channel } or { tg })
//     player   player.js's, midiIn: midiin.js's

import { play as playMidi, readMidiFile } from '../midi.js';
import { createMidiIn } from '../midiin.js';
import { createPlayer } from '../player.js';
import { pickFile } from '../files.js';
import { prefs } from '../util.js';

export function midiHeader({ sound, audio, target }) {
	const midiPrefs = prefs('minidexed-editor-midi', { on: false, route: 'channel', loop: false });
	const routeTo = kind => ch => ({ ...(midiPrefs.route === 'shown' ? target() : { channel: ch }), source: `${kind}:${ch}` });
	const player = createPlayer({
		send: data => playMidi(sound, data, routeTo('file')),
		at: audio.at, cancel: audio.cancel, release: () => sound.release('file:'),
		now: () => audio.context.currentTime,
		onChange: () => showPlayer(),
	});
	player.loop = midiPrefs.loop;
	audio.keepAwake(() => player.playing);		// (its clock is the context's)
	const midiIn = createMidiIn({
		onMessage: data => {
			const what = playMidi(sound, data, routeTo('midi'));
			if (what === 'note') seen();
		},
		onChange: () => showMidiIn(),
		onLost: () => sound.release('midi:'),	// (its keys and pedals will not come up)
	});
	const midiButton = document.getElementById('midiin');
	let seenTimer = null;
	function seen() {
		midiButton.classList.add('seen');
		clearTimeout(seenTimer);
		seenTimer = setTimeout(() => midiButton.classList.remove('seen'), 120);
	}
	function showMidiIn() {
		const m = midiIn;
		const n = m.inputs.length;
		midiButton.textContent = { off: 'MIDI in: off', asking: 'MIDI in…', unsupported: 'No MIDI in', denied: 'MIDI in: refused',
			on: n ? `MIDI in: ${n} input${n > 1 ? 's' : ''}` : 'MIDI in: no inputs' }[m.state];
		midiButton.classList.toggle('on', m.state === 'on');
		midiButton.disabled = m.state === 'unsupported';
		midiButton.title = m.state === 'unsupported' ? 'This browser has no Web MIDI (Chrome, Edge and Firefox have it)'
			: m.state === 'denied' ? `The browser refused MIDI (${m.error}). Click to ask again.`
			: m.state === 'on' ? `Playing from: ${m.inputs.join(', ') || 'no inputs yet (plug one in)'}. Click to stop.`
			: 'Play from the computer\'s MIDI devices (every input; the browser asks first)';
	}
	midiButton.addEventListener('click', () => {
		if (midiIn.state === 'on') { midiIn.disable(); sound.release('midi:'); midiPrefs.on = false; }
		else { midiIn.enable(); midiPrefs.on = true; }
		midiPrefs.save();
	});
	{
		const route = document.getElementById('midiroute');
		route.value = midiPrefs.route;
		route.addEventListener('change', () => {
			sound.release('midi:');
			sound.release('file:');
			midiPrefs.route = route.value;
			midiPrefs.save();
		});
	}
	const playButton = document.getElementById('midiplay'), loopButton = document.getElementById('midiloop');
	const fileName = document.getElementById('midiname'), fileTime = document.getElementById('miditime');
	const clock = s => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, '0')}`;
	function showPlayer() {
		const f = player.file;
		fileName.textContent = f ? f.label : '';
		fileName.title = f ? `${f.label}: type ${f.format}, ${f.tracks} track${f.tracks > 1 ? 's' : ''}, ${f.events.length} messages` : '';
		playButton.disabled = !f;
		playButton.textContent = player.playing ? 'Stop' : 'Play';
		playButton.classList.toggle('on', player.playing);
		loopButton.classList.toggle('on', player.loop);
		fileTime.textContent = f ? `${clock(player.position())} / ${clock(f.duration)}` : '';
		if (player.playing && !ticking) { ticking = true; requestAnimationFrame(tickTime); }
	}
	// the time shown, a frame at a time while playing (only then)
	let ticking = false;
	function tickTime() {
		if (!player.playing) { ticking = false; return; }
		fileTime.textContent = `${clock(player.position())} / ${clock(player.file.duration)}`;
		requestAnimationFrame(tickTime);
	}
	document.getElementById('midifile').addEventListener('click', async () => {
		const picked = await pickFile('.mid,.midi,.smf,audio/midi,audio/x-midi');
		if (!picked) return;
		let f;
		try { f = readMidiFile(picked.bytes); } catch (e) { return alert(`${picked.name}: ${e.message}.`); }
		if (!f.events.length) return alert(`${picked.name}: no notes or controllers to play.`);
		f.label = picked.name.replace(/\.(mid|midi|smf)$/i, '');
		player.load(f);
	});
	playButton.addEventListener('click', async () => {
		if (player.playing) return player.stop();
		try { await audio.started; } catch { return; }	// (no sound: the Sound button says why)
		await audio.wake();
		player.play();
	});
	loopButton.addEventListener('click', () => {
		player.loop = midiPrefs.loop = !player.loop;
		midiPrefs.save();
		showPlayer();
	});
	showMidiIn();
	showPlayer();
	if (midiPrefs.on) midiIn.enable();

	return { player, midiIn };
}
