// A DX7 bank put together (js/bank.js): its places, what undo takes back, what the browser keeps of it; and its file,
// read by the Pi's own Lua (voices.lua, patch.lua) as a bank on the card is, if this computer has a LuaJIT.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { createBank, Places } from '../site/js/bank.js';
import { fileIO } from '../site/js/files.js';
import { checked } from '../site/js/saving.js';
import { D, DX7, F, read } from './site.mjs';

const rom = read('demo/rom.json').voices, io = fileIO(F, D);
const names = b => b.entries().map(e => e.voice.name);
const steps = b => b.state.history().length;

test('places: put, moved, named, emptied, each a step to undo', () => {
	const b = createBank(undefined, DX7);
	assert.deepEqual([b.count, names(b).length, new Set(names(b)).size, names(b)[0]], [0, 32, 1, 'INIT VOICE']);
	const mine = structuredClone(rom[0]);
	b.put(0, { voice: mine });
	b.put(4, { voice: rom[1], also: ['x'] });
	mine.name = 'CHANGED';
	assert.equal(b.at(0).voice.name, rom[0].name, 'a copy');
	b.swap(0, 4);
	assert.deepEqual([b.at(0).voice.name, b.at(0).also, b.at(4).voice.name], [rom[1].name, ['x'], rom[0].name]);
	b.swap(4, 5);
	assert.deepEqual([b.at(4), b.at(5).voice.name], [null, rom[0].name]);
	b.rename(0, 'MINE');
	b.rename(9, 'NOBODY');
	assert.deepEqual([b.at(0).voice.name, b.at(9), steps(b)], ['MINE', null, 5]);
	b.clear(0);
	b.empty();
	assert.equal(b.count, 0);
	assert.deepEqual([b.fill(30, rom.map(voice => ({ voice }))), b.at(30).voice.name, b.at(31).voice.name, b.count], [2, rom[0].name, rom[1].name, 2]);
	b.state.undo();
	for (const want of [1, 2]) { b.state.undo(); assert.equal(b.count, want); }
	assert.equal(b.at(0).voice.name, 'MINE');
});

test('a bank opened in it: INIT VOICE is an empty place, what is past 32 is left out, and undo has the one before', () => {
	const b = createBank(undefined, DX7);
	b.put(3, { voice: rom[3] });
	const file = D.read(D.toBank([rom[7], null, rom[8]])).bank;
	b.open(file, 'other');
	assert.deepEqual([b.count, b.at(0).voice, b.at(1), b.at(3), b.state.root.name], [2, rom[7], null, null, 'other']);
	b.open([...rom, ...rom].slice(0, 40), 'more');
	assert.equal(b.count, 32);
	b.state.undo();
	b.state.undo();
	assert.deepEqual([b.count, b.at(3).voice, b.state.root.name], [1, rom[3], 'My bank']);
});

test('what the browser kept of it: all; a place that is damaged alone is left out', () => {
	const b = createBank(undefined, DX7);
	b.put(0, { voice: rom[0] });
	b.put(1, { voice: rom[1] });
	const saved = JSON.parse(JSON.stringify({ making: b })), got = checked(saved, 8).making;
	assert.deepEqual(createBank(got, DX7).toJSON(), b.toJSON());
	saved.making.places[1].voice = 5;
	const some = checked(saved, 8);
	assert.deepEqual([some.damaged, some.making.places[0].voice.name, some.making.places[1]], [true, rom[0].name, null]);
	for (const bad of [5, null, { name: 'x', places: [] }]) {
		const all = checked({ making: bad }, 8);
		assert.deepEqual([all.damaged, all.making], [true, undefined]);
	}
	assert.equal(checked({}, 8).making, undefined);
});

function luajit() {
	try { return execFileSync('bash', ['-c', '. "$0" && echo "$LUAJIT"', fileURLToPath(new URL('../../tests/host/luajit.sh', import.meta.url))], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim(); } catch { return null; }
}
// (the Pi's: a bank's file as voices.lua finds it, its checksum, and each voice as patch.lua has it)
const Lua = `
	local repo, maxes = os.getenv("REPO"), {}
	for n in os.getenv("MAXES"):gmatch("%d+") do maxes[#maxes + 1] = tonumber(n) end
	package.path = repo .. "/src/lua/?.lua;" .. repo .. "/src/cores/dexed/lua/?.lua"
	package.preload.lfs = function() return {} end
	package.preload.native = function()
		return setmetatable({ constants = setmetatable({}, { __index = function() return 0 end }), md_voice_byte_max = function(i) return maxes[i + 1] end },
			{ __index = function() return function() return 0 end end })
	end
	local voices, patch = require "voices", require "patch"
	local file = io.read("*a")
	local data, sum = voices.find_bank(file)
	assert(data and #file == voices.FileSize and voices.checksum(data) == sum, "not a bank")
	io.write((require("json").encode(assert(patch.bank(file)))))`;
const lua = luajit();

test('its file, as the Pi reads it', { skip: !lua && 'no host LuaJIT' }, () => {
	const b = createBank(undefined, DX7);
	b.put(0, { voice: rom[10] });
	b.put(31, { voice: rom[5] });
	b.rename(31, 'LAST ONE');
	b.put(2, { voice: { ...rom[1], ops: rom[1].ops.map((o, i) => (i === 2 ? { ...o, on: false, level: 90, right_depth: 50, velocity_sens: 3, wave: 'W5' } : i === 3 ? { ...o, wave: 'W2' } : o)) }, also: ["the TG's detune (+5 cents)"] });
	const entries = b.entries(), file = io.dx7File(entries);
	assert.equal(file.length, 4104);
	const got = JSON.parse(execFileSync(lua, ['-e', Lua], { input: file, encoding: 'utf8', env: { ...process.env, REPO: fileURLToPath(new URL('../..', import.meta.url)), MAXES: [...D.maxes].join() } }));
	assert.equal(got.length, Places);
	assert.deepEqual([got[0], got[31]], [rom[10], { ...rom[5], name: 'LAST ONE' }]);
	assert.deepEqual([got[1], got[30]], [DX7.initVoice(), DX7.initVoice()]);
	assert.deepEqual(got[2], { ...rom[1], ops: rom[1].ops.map((o, i) => (i === 2 ? { ...o, level: 0, left_depth: 0, right_depth: 0, velocity_sens: 0 } : o)) });
	// and what of it is lost is said, by its place
	const [line, ...rest] = io.leftOut(entries);
	assert.ok(!rest.length && line.startsWith(`Place 3 (${rom[1].name}): OP3: off`) && /OP4: .* W2; the TG's detune/.test(line), line);
});
