// midiin.js: MIDI in from the computer's MIDI devices (Web MIDI: Chrome,
// Edge, Firefox; the browser asks first). Every input is listened to, as
// the Pi listens to every device; devices plugged in later are taken too.
//
//   const m = createMidiIn({ onMessage(data, inputName), onChange(),
//                            onLost(), request })
//                     onLost: an input has gone (unplugged), with what it
//                     held; request: navigator.requestMIDIAccess
//   m.enable()        asks for access (a promise); then m.state is
//                     'on', 'denied' (with m.error) or 'unsupported'
//   m.disable()       'off': no input listened to
//   m.state, m.inputs (the inputs' names), m.error

export function createMidiIn({ onMessage, onChange = () => {}, onLost = () => {}, request }) {
	request ??= globalThis.navigator?.requestMIDIAccess?.bind(globalThis.navigator);
	let access = null, heard = [];		// (heard: the ids of the inputs listened to)
	const m = { state: request ? 'off' : 'unsupported', inputs: [], error: null };
	function attach() {
		m.inputs = [];
		if (!access) return;
		for (const input of access.inputs.values()) {
			if (m.state === 'on') {
				input.onmidimessage = e => onMessage(e.data, input.name);
				m.inputs.push(input.name || 'MIDI input');
			} else input.onmidimessage = null;
		}
		const before = heard;
		heard = m.state === 'on' ? [...access.inputs.keys()] : [];
		if (m.state === 'on' && before.some(id => !heard.includes(id))) onLost();
	}
	m.enable = async () => {
		if (!request) { m.state = 'unsupported'; onChange(); return; }
		m.state = 'asking';
		onChange();
		try {
			access ??= await request({ sysex: false });
			access.onstatechange = () => { attach(); onChange(); };
			m.state = 'on';
			m.error = null;
		} catch (e) {
			m.state = 'denied';
			m.error = e?.message || String(e);
		}
		attach();
		onChange();
	};
	m.disable = () => {
		if (m.state === 'unsupported') return;
		m.state = 'off';
		attach();
		onChange();
	};
	return m;
}
