<!-- The form for every pull request. An agent fills it in and a person reads it before it is sent:
https://github.com/johnhw/MiniDexed/blob/main/CONTRIBUTING.md
Keep every heading and field, in this order. Write "none", and why, rather than leave one empty.
Take out these comments. A check fails until the form is complete: tools/pr-form.py FILE runs it before you send it. -->

## What and why

<!-- What is so once this is merged, and what was wrong or missing before. A few sentences. -->

## AI

- **Model:** <!-- name, version and effort: Opus 5.6 High. If several, each and what it did -->
- **Tool:** <!-- Claude Code, Codex, ... -->
- **Written by:** <!-- "AI", "a person, reviewed by AI", or "both", and which parts -->

## The person

<!-- In the person's own words. The agent asks for it, and does not make it up. -->

- **Who:** <!-- @ and your GitHub name -->
- **What I did:** <!-- what you wanted, decided, wrote, tried or listened to -->
- **Automated:** <!-- "no": I asked for this change, have read this form, and chose to send it -->

## Notes followed

- **Read:** <!-- notes/agents.md, notes/coding.md, and each other note read for this change -->
- **Rows of the index:** <!-- the rows of notes/README.md, "By what you are changing", that apply -->
- **Departures:** <!-- each rule not followed, and why; or none -->

## What it touches

- **If it fails, a player hears:** <!-- the sound, a held note, the way back -->
- **Saved performances and voices:** <!-- do they sound and load as before? how is that known? -->
- **Settings and names:** <!-- new, changed, their defaults -->
- **Speed:** <!-- measured (how, on which Pi), or why it cannot matter -->
- **Submodules, build, CI, tools:** <!-- what changed there, and the diffs in src/patches/ -->
- **Notes and docs:** <!-- which were changed to match -->
- **Code from elsewhere:** <!-- where from, and its licence -->

## Tests

<!-- Each command as typed, and the last line it printed. Which test is new, and that it failed without
the change. A screenshot for a change to the screen. -->

| Command | Result |
|---|---|
|  |  |

**Not tested:** <!-- what was not run or could not be, such as a Pi; and what only ears can judge -->

## The agent's review

<!-- The whole diff, reviewed by notes/code-review.md: what was found, what was put right, and what is
left. Not "looks good". -->
