# Contributing

Pull requests are welcome, under rules that are not the usual ones. They are strict: one that does not
follow them is sent back, or closed, without its code being looked at.

This is about LuaMiniDexed, <https://github.com/johnhw/LuaMiniDexed>. The original
[MiniDexed](https://github.com/probonopd/MiniDexed) has its own rules.

## The AI policy

**If you have no AI, or do not want to use one, [open an issue](https://github.com/johnhw/LuaMiniDexed/issues) and not a pull request.** The rules below are for
pull requests alone. An issue needs no AI and no form: say in your own words what goes wrong (what you did, what happened, which
Pi and which release) or what you would like. If you have written a patch, you may link to it or put it in the issue: then the maintainer may take it up.

1. **Every pull request must use AI.** An agent has written the change, or has reviewed it (rule 5). It
   also fills in the form.
2. **The model is declared,** with its version and its effort setting: `Opus 5.6 High`, not "Claude" or
   "AI". If several did the work, name each and what it did.
3. **A person is behind every pull request, and says what they did.** They wanted this change, decided
   something about it, and agreed to its being sent. Automated pull requests are not accepted: nothing
   opened by a bot, a schedule, or an agent sweeping through repositories for something to fix.
4. **The agent follows this project's notes strictly.** [`notes/agents.md`](notes/agents.md) first, then
   what [`notes/README.md`](notes/README.md) lists for the change. Where it departed from a rule, the
   form says so and why.
5. **A patch written by a person** is accepted only if an agent that follows the notes has reviewed all of
   it, and filled in the form, before it is sent.
6. **This project's own AI reviews every pull request** before it is considered for merging, as
   [`notes/pr-review.md`](notes/pr-review.md) describes. That is in addition to your agent's review. Passing it
   does not promise a merge: the maintainer decides.

## For the person

- **Is it wanted?** [`notes/philosophy.md`](notes/philosophy.md) says what the project values,
  [`notes/design.md`](notes/design.md#decisions-taken) what is decided, and [`notes/open.md`](notes/open.md) what is
  open. Ask in an issue before a large change. Many wishes need no change here at all: a
  [script](docs/using_lua.md) on the card may do it.
- **One change to a pull request,** as small as it can be.
- **Point your agent at this file.** For example: "Read CONTRIBUTING.md and follow it. I want ...".
- **Read the form before it is sent.** It speaks for you. The part headed "The person" is in your own
  words, not the agent's.
- **Answer the review yourself,** with your agent's help. Don't leave an agent to reply and push on its own.

## For the agent

Read [`notes/agents.md`](notes/agents.md) before the first edit, or before the first line of a review. Its rules hold
for you, with these differences, since you work for a contributor and not for the maintainer:

- **[`claude.md`](claude.md) has the maintainer's own permissions, and they are not yours.** In particular, leave
  the Pi at the address it gives alone: on your person's network that address is some other machine.
- **Push only to your person's fork,** on a branch, and open the pull request only when they have read the
  form and told you to.
- **No Pi?** Say "not tested on a Pi" in the form. That is no reason to refuse a change. A false claim is.

### A change you write

1. Read the notes for it: its row in [`notes/README.md`](notes/README.md#by-what-you-are-changing), and [`notes/coding.md`](notes/coding.md).
2. Start from the newest `main`. Make the change, with its test and its notes in the same commit.
3. Run the tests its row names. A new test is seen to fail without the change.
4. Review your own diff by [`notes/code-review.md`](notes/code-review.md), as if somebody else had written it.
5. Fill in the form.

### A patch your person wrote

1. Read the same notes, then the whole patch, and the code that calls it.
2. Review it by [`notes/code-review.md`](notes/code-review.md) and [`notes/coding.md`](notes/coding.md). Run the tests its row names.
3. What is wrong is put right before it is sent, by them or by you. Don't send a patch you would send back.
4. Fill in the form, with `Written by: a person, reviewed by AI`, and what the review found.

### The form

[`.github/pull_request_template.md`](.github/pull_request_template.md) is the form, and the body of every pull request. GitHub puts it
there for a person; `gh pr create --body` does not, so start from the file:

```
cp .github/pull_request_template.md /tmp/pr.md        # fill it in
tools/pr-form.py /tmp/pr.md                           # is it complete? then show it to your person
gh pr create -R johnhw/LuaMiniDexed --base main --title "..." --body-file /tmp/pr.md
```

[`tools/pr-form.py`](tools/pr-form.py) is what GitHub runs on each pull request too: one whose form is not complete
fails the check "The form is filled in", and is not reviewed until it passes. Editing the text runs it again.

Give `-R`: in a fork, `gh` may offer the original MiniDexed instead.

- **Keep every heading and field,** with its name and in its order. Write
  `none`, and why, rather than leave one empty. Take out the comments (`<!-- -->`).
- **The title** says what is so once it is merged, in one sentence, as the log's messages do.
- **Claim only what you did.** A test you did not run is under "Not tested". Give the commands as you typed
  them, and the last line each printed. The review runs them again.
- **Ask your person for their part;** don't make it up. If you don't know your model's version or effort, ask
  them that too.
- **Nothing private,** in the form or the diff: no names but GitHub's, addresses, networks or keys.
- **When the branch changes, so does the form.**

## Licence

LuaMiniDexed is under the [GPL, version 3](LICENSE), and so is what you send. Code taken from elsewhere needs a
licence that allows it, and is named in the form with where it came from.
