// pistandin.js: a Pi for the live page, in place of the browser's Web MIDI (page.test.mjs puts it in the page, with the
// schema's sysex in it). It answers GET, READ and ASK. window.PI: its values (v), what was set (set), tell(values): one
// changed there; silent: it is gone
(() => { const sysex = SYSEX, H = sysex.header, C = sysex.commands, St = sysex.status;
const num = (v, k) => Array.from({ length: k }, (_, i) => Math.floor(v / 128 ** i) % 128);
const fnv = b => { let h = 0x811C9DC5; for (const x of b) h = Math.imul(h ^ x, 16777619) >>> 0; return h; };
const pack = b => { const o = []; for (let i = 0; i < b.length; i += 7) { const g = b.subarray(i, i + 7); o.push(g.reduce((h, x, k) => h | ((x >> 7) << k), 0)); for (const x of g) o.push(x & 127); } return o; };
const row = (path, more) => ({ path, kind: 'number', default: 0, min: 0, max: 127, label: path, ...more });
const Desc = { format: 'minidexed', kind: 'description', version: 1, core: { name: 'dexed', label: 'DX7' }, build: 'x', tgs: 2, lists: {}, mod: { sources: ['mod_wheel', 'lfo1'], shapes: ['sine'] }, groups: [
 { of: 'voice', name: '', label: 'Voice', prefix: 'tg{tg}.voice.', rows: [row('feedback', { max: 7 })] },
 { of: 'tg', name: '', label: 'TG', prefix: 'tg{tg}.', rows: [row('voice_name', { kind: 'string', default: '', size: 10 }), row('bank', { min: 1 }), row('voice', { min: 1, max: 32 }), row('volume', { default: 100 })] },
 { of: 'effects', name: 'reverb', label: 'Reverb', prefix: 'reverb.', rows: [row('size')] },
 { of: 'host', name: '', label: 'Master', prefix: '', rows: [row('master_volume')] },
 { of: 'mod', name: 'route', label: 'Route {n}', count: 2, prefix: 'mod.route{n}', rows: [row('', { kind: 'route', default: false })] } ] };
const pi = window.PI = { v: { 'master_volume': 90, 'reverb.size': 5, 'mod.route1': false, 'mod.route2': false }, set: [], watch: null, silent: false, delay: 0, lose: 0 };
for (const t of [1, 2]) Object.assign(pi.v, { ['tg' + t + '.voice_name']: 'V' + t, ['tg' + t + '.bank']: 1, ['tg' + t + '.voice']: 1, ['tg' + t + '.volume']: 100, ['tg' + t + '.voice.feedback']: 3 });
const inp = Object.assign(new EventTarget(), { name: 'Pi', open: async () => {} });
const say = b => setTimeout(() => { if (!pi.silent) inp.dispatchEvent(Object.assign(new Event('midimessage'), { data: Uint8Array.from(b) })); }, pi.delay);
const ans = (n, x) => say([...H, C.send, C.ask, ...num(n, 2), ...[...JSON.stringify(x)].map(c => c.charCodeAt(0)), 0xF7]);
pi.tell = values => { Object.assign(pi.v, values); if (pi.watch) ans(pi.watch.n, { values, page: pi.watch.page }); };
let text;
const out = { name: 'Pi', send(m) { m = [...m]; if (pi.silent) return; if (pi.lose > 0) { pi.lose--; return; }
 if (m[4] === C.get) { text = new TextEncoder().encode(JSON.stringify(m[5] === 1 ? Desc : { bank: m[6], name: 'B', voices: ['V1', 'V2', 'V3'], banks: [[1, 'B']] })); say([...H, C.send, C.get, ...num(text.length, 3), ...num(fnv(text), 5), 0xF7]); }
 else if (m[4] === C.read) { const s = m[5] + 128 * m[6]; say([...H, C.send, C.read, m[5], m[6], ...pack(text.subarray(256 * s, 256 * s + 256)), 0xF7]); }
 else if (m[4] === C.ask) { const n = m[5] + 128 * m[6], q = JSON.parse(String.fromCharCode(...m.slice(7, -1))), page = q.page;
  if (q.watch) { const w = JSON.stringify(q), again = pi.watch?.w === w; pi.watch = q.watch.length ? { n, w, page } : null; ans(n, { watching: 1, page }); if (!again && pi.watch) ans(n, { page, values: Object.fromEntries(Object.entries(pi.v).filter(([k]) => q.watch.some(x => k.startsWith(x)))) }); return; }
  const names = q.get ?? q.set.filter((_, i) => i % 2 === 0); if (q.set) for (let i = 0; i < q.set.length; i += 2) { pi.set.push([q.set[i], q.set[i + 1]]); pi.v[q.set[i]] = q.set[i + 1]; }
  ans(n, { page, values: Object.fromEntries(names.map(k => [k, pi.v[k]])) }); } } };
navigator.requestMIDIAccess = async () => Object.assign(new EventTarget(), { inputs: new Map([[1, inp]]), outputs: new Map([[1, out]]) }); })();
