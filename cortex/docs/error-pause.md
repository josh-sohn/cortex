# Pause after error-ended turns

This applies to a Claude Code primary only.
It lives in Claude Code's Stop and StopFailure hook, so no other harness runs it, and a home whose primary is another harness behaves exactly as Firstmate does.

Firstmate's hook answers a turn that ended in an API error with one more turn, so that supervision keeps going, and spaces those turns at least five minutes apart.
While the error lasts, that is one turn every five minutes with no end: 288 a day, each of which can only fail again.
Cortex keeps the first two of those turns exactly as they are and changes what follows.
[`cortex/bin/cortex-error-pause-lib.sh`](../bin/cortex-error-pause-lib.sh) owns the mechanism, its record and its setting; its header and `--help` are the reference, and this page says what to expect.

## What changes

- **The pause grows.**
  After a second error in a row the pause doubles, from five minutes to ten and then to fifteen, and stays there.
  A full day of errors is about 97 turns instead of 288.
  The ceiling is short on purpose: it is also the longest a held notification can lag behind a recovery.
- **One answered turn resets it.**
  Any turn the API answers puts the pause back to five minutes.
- **A sign-in failure waits for a person.**
  A retry cannot repair an expired sign-in.
  When a retry ends in a sign-in failure, the next retry is the last one, and it carries one line that says so.
  If that retry fails the same way, nothing more fires.
  Supervision starts again with the first turn that ends after somebody signs in and sends any message in that session.

## What does not change

- A notification is still delayed and never dropped by the growing pause.
  The hook waits in the same place as before, for longer, and then delivers.
- Nothing is lost while supervision waits for a person.
  Queued notifications stay in the durable queue and are delivered with the first turn after the wait ends.
- An ordinary turn end is never paused, and it prints and records exactly what it did before.
- Without the Cortex file the hook is Firstmate's, unchanged.
  A Cortex file that cannot be loaded has the same effect.

## Limits to know

- A pause that has already started runs to its end.
  If the API recovers and a person's own turn is answered while the hook is still waiting, the held notification arrives when that pause ends, at most fifteen minutes later.
  A turn that runs a command is told about queued notifications by Firstmate's command guard in the meantime, and the next pause starts from five minutes again.
- After a sign-in failure, recovery needs that one message.
  Signing in from another terminal, or signing in and walking away, leaves the session waiting.
  A second mate in the same state resumes when its parent rings it or when it is sent work.
- The sign-in case is recognized by the `authentication_failed` value Claude Code puts in the hook's input.
  If a later Claude Code release names it differently, a sign-in failure is treated like any other error: retried, with the pause growing to fifteen minutes.
- Other errors that need a person, such as an exhausted balance, are not singled out and get the growing pause.

## Setting

`CORTEX_ERROR_PAUSE_MAX` is the longest pause in seconds, read from the environment of the Claude Code session.
The default is 900.
A longer ceiling means fewer failed turns and a longer wait for a held notification after a recovery.
It is never shorter than Firstmate's own five-minute spacing (`FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN`) and never longer than four hours, half of the time Claude Code allows the hook to run.

## Verify

```sh
bash cortex/tests/error-pause.test.sh
```

The cases run the real hook in a temporary home with a stand-in for Claude Code and for the watcher, and simulate the passing of time.
They do not start Claude Code, so the wording of a real sign-in failure is taken from Firstmate's recorded check of Claude Code 2.1.317 and is not re-checked here.
