# `engine/`: an electric piano's note

A physical model of a tine piano, cut out of Frodhes by Leonardo Mirabal, and made to play at any sample rate. It is C99, takes no memory, has no state but what it is given, and needs nothing but the C library's arithmetic (and GCC's or Clang's vectors).
Any synth whose licence allows GPL-3.0-only code may use it: this folder is all there is.

```c
epiano_rate (&rate, 48000);			/* once */
epiano_body_init (&body, &rate, type);		/* one for all the notes of an instrument */
epiano_knobs (&knobs, &params);			/* when a knob moves */

epiano_strike (&voice, &knobs, 60, 100, seed);	/* a key goes down; a voice that is all 0 to begin with */
epiano_render (&voice, &rate, 1, out, 64, 1, 1);	/* each block: adds the note to out; 0 once it is over */
epiano_body_render (&body, &rate, type, out, 64);	/* and then what the pickups and the cabinet do to the sum */
epiano_release (&voice, &knobs);		/* the key goes up */
```

| File | What |
|---|---|
| [`epiano.h`](epiano.h) | all that is called, and what each number is |
| [`epiano.c`](epiano.c) | the strike, as the original has it; and the sound |
| [`tables.h`](tables.h) | for each key: its modes, its hammer's push, and what makes the instrument even |
| [`tools/tables.py`](tools/tables.py) | takes them out of the original's |
| [`PROVENANCE.md`](PROVENANCE.md) | where it is from, what was changed, what was left out |
| [`LICENSE`](LICENSE) | GPL version 3; this folder is under that one only |
