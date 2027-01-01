# The showcase

Eight performances that show what the instrument can do, each about one thing: for a friend, a shop, a film, or your own first day. On the release card they are bank 126, **Showcase**.

**To begin:** *Performance → Load*, the bank *Showcase*, the first one. After a second it plays a short phrase by itself, and the display says what to try. Strike a key, and the tune is yours; what accompanies it goes on.
Forty seconds after your last key it takes the tune up again. *Showcase → Next*, at the end of the main menu, or the action `showcase_next` on a button, goes on to the next. In a set list, where a pause between songs is no reason to begin again, set *Showcase → Again* to Off and save. Nothing begins by itself unless you load one of these.

| | Performance | It shows | Try, and say | Synths |
|---|---|---|---|---|
| 1 | [Two Hands](<126_Showcase/000001_Two Hands.lua>) | a split and layers | Below middle C a bass, above it tines and a pad: one keyboard, two players | DX7 |
| 2 | [Four Knobs](<126_Showcase/000002_Four Knobs.lua>) | macros | Hold a chord and turn macro 1: a choir comes in. 2 is the depth, 3 the motion, 4 the room | DX7 |
| 3 | [Beyond FM](<126_Showcase/000003_Beyond FM.lua>) | operators that are more than sines | Move the mod wheel slowly: whole series of harmonics open up in two operators. No DX7 had that | DX7 |
| 4 | [Falling Steps](<126_Showcase/000004_Falling Steps.lua>) | a script that comes with the sound | Hold a chord, and let go: it runs on. Another chord, and it follows | DX7 |
| 5 | [Night Drive](<126_Showcase/000005_Night Drive.lua>) | several synths at once | The lead is yours. Bass, pad and a whole drum kit are four parts of thirty-two | `analog`, `drums` |
| 6 | [Frozen Voices](<126_Showcase/000006_Frozen Voices.lua>) | the granular synth | Hold a low chord and go through the vowels with the mod wheel: it is one short sound, held still | `grain` |
| 7 | [Old Friend](<126_Showcase/000007_Old Friend.lua>) | a model of an electric piano, no recording | Softly, then hard: it sings, then it barks | `epiano`, `drums` |
| 8 | [Insert Coin](<126_Showcase/000008_Insert Coin.lua>) | the sound of old consoles | The quick chords are one voice that runs through its notes | `retro` |

A release card has those whose synths its kernel has. In the others the tune and the bass are on channels 1 to 3 and the drums on 10, so your keyboard should send on channel 1, and a pad controller on 10.

The phrases are in [`showcase.lua`](../scripts/showcase.lua), as lines of notes: easy to change, or to write for a performance of your own. The music is ours, and as free as the rest.
