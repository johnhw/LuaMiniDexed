## What and why

The delay keeps its echoes when the tempo changes. Before, they stopped.

## AI

- **Model:** Opus 5.6 High
- **Tool:** Claude Code
- **Written by:** AI

## The person

- **Who:** @some-one
- **What I did:** I heard the echoes stop on stage, asked for this, and listened to it
  on my own Pi.
- **Automated:** no

## Notes followed

- **Read:** notes/agents.md, notes/coding.md, notes/design.md
- **Rows of the index:** effects, the mixer
- **Departures:** none

## What it touches

- **If it fails, a player hears:** no echoes; the notes play on
- **Saved performances and voices:** as before: no default changed
- **Settings and names:** none
- **Speed:** no code at audio rate
- **Submodules, build, CI, tools:** none
- **Notes and docs:** notes/design.md
- **Code from elsewhere:** none

## Tests

| Command | Result |
|---|---|
| `tests/host/run.sh delay` | host tests: 1 passed, 0 skipped, 0 failed |

```
## this is no heading, but a log
```

**Not tested:** on a Pi 5

## The agent's review

One finding, put right: the old time was read after the lock was let go.
