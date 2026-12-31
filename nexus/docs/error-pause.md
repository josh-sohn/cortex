# Pause after error-ended turns

This is off unless a home turns it on, and it applies to a Claude Code primary only.
It lives in Claude Code's Stop and StopFailure hook, so in normal operation no other harness runs it, and a home whose primary is another harness behaves exactly as Firstmate does.
The one way another harness reaches it is a Pi extension that replays Claude Code's hooks while the hook's input cannot be read; [harnesses](harnesses.md#the-error-pause-off-claude-code) says what it can do there.

## Turn it on

Create the empty file `config/nexus-error-pause` in the home.

```sh
touch config/nexus-error-pause
```

- The file's presence turns it on; its content is not read.
- Without the file the hook is Firstmate's, unchanged, and does not read any Nexus code.
- Each home decides for itself: a second mate's home needs its own file.
- The hook looks for the file at every turn end, so no restart is needed.
- Deleting the file turns it off at the next turn end, and turning it on again later starts from a clean count.

## Why

Firstmate's hook answers a turn that ended in an API error with one more turn, so that supervision keeps going, and spaces those turns at least five minutes apart.
While the error lasts, that is one turn every five minutes with no end: 288 a day, each of which can only fail again.
Nexus keeps the first two of those turns exactly as they are and changes what follows.
[`nexus/bin/nexus-error-pause-lib.sh`](../bin/nexus-error-pause-lib.sh) owns the mechanism, its record and its setting; its header and `--help` are the reference, and this page says what to expect.
The hook that loads it is integration point IP6 in `bin/fm-claude-stop-autoarm.sh`, recorded in [`nexus/integration-points/IP6`](../integration-points/IP6).

## What changes

- **The pause grows.**
  After a second error in a row the pause doubles, from five minutes to ten and then to fifteen, and stays there.
  A full day of errors is about 97 turns instead of 288.
  The ceiling is short on purpose: it is also the longest a held notification can lag behind a recovery.
- **One answered turn resets it.**
  Any turn the API answers puts the pause back to five minutes.
- **An error that needs a person is retried at the ceiling, and says so once.**
  A retry alone cannot repair an expired sign-in, so there is no point in building up to the ceiling step by step.
  When a retry ends in such an error, the pause goes straight to fifteen minutes and stays there, and the first retry spaced that way carries one line that names the error and says what to look at first.
  It is still retried, because supervision has to come back by itself: once the cause is put right, every home recovers within fifteen minutes with no message typed into any session.
  [Errors that need a person](#errors-that-need-a-person) lists them.

## What does not change

- A notification is still delayed and never dropped by the growing pause.
  The hook waits in the same place as before, for longer, and then delivers.
- Nothing is ever withheld.
  Nexus only changes how long the hook waits, adds that one line and, with Firstmate's acknowledged hand-back, changes how soon its owner rings; every held notification is delivered when its pause ends.
- An ordinary turn end is never paused, and it prints and records exactly what it did before.
- A home without `config/nexus-error-pause` is Firstmate's, unchanged, whether or not the Nexus file is there.
- In a home that turned it on, a Nexus file that cannot be loaded leaves Firstmate's behavior.

## Errors that need a person

Claude Code names the error that ended a turn in the hook's input.
Four of its values name a cause that no retry removes by itself, and each gets the ceiling and its own line.

| Value | What it stands for | What the line points at |
| --- | --- | --- |
| `authentication_failed` | An expired or revoked sign-in, a session with no credential, a sign-in that would replace an organization's, or a request refused on the way by a firewall or a policy | The session's sign-in first, then whatever else refuses its requests |
| `oauth_org_not_allowed` | The organization does not accept subscription sign-ins for Claude Code | An administrator's setting, or another credential for the session |
| `account_on_hold` | The account behind the sign-in is on hold, and signing in again with it changes nothing | The hold on the account |
| `cloud_credential_error` | AWS, Google Cloud or Azure credentials did not load on the machine | The cloud provider's own sign-in command |

- The line says that a retry is now made only at the ceiling until one is answered, and that supervision then resumes by itself.
  It promises nothing about what ends the error, because the first value alone covers causes as different as an expired sign-in and a firewall.
- When one of the four follows another, the cause changed, and the new one gets its own line.
- **A billing error is left with the growing pause, on purpose.**
  Claude Code's hook documentation lists `billing_error` without saying which condition carries it, and the billing conditions its error reference describes include ones that end without anybody acting, such as a plan window that resets.
  It reaches the same ceiling two retries later and prints no line.
- Every other value is treated the same way, so a value a later Claude Code release adds changes nothing here until somebody decides what it means.
- Where the meanings come from: the [hook documentation](https://code.claude.com/docs/en/hooks) lists the values without describing them, the [error reference](https://code.claude.com/docs/en/errors) describes the last three, and the first is read from the text Claude Code 2.1.353 carries about its own error kinds.

## With Firstmate's acknowledged hand-back

Firstmate has a switch of its own, `config/supervision-handoff-ack`.
With it, whenever supervision hands a notification back to the primary, an owner process rings the primary's idle pane again every five minutes until the hand-back is acknowledged (`FM_SUPERVISION_HANDOFF_RETRY_SECONDS`, 300).
A turn that ends in an API error acknowledges nothing, so in a home with both switches that ring would start a turn in every gap of a longer pause, and the pause would save nothing.

- **What Nexus does.**
  A turn end that follows an API error starts its hand-back with a longer interval: its own pause plus Firstmate's five minutes.
  The ring then comes five minutes after the paused retry was due, and not before it.
  If the retry arrives and fails as well, the next turn end replaces the owner before it rings.
  If the retry never starts a turn, the ring still comes.
- **Only ever longer.**
  An interval the session already sets at least that long is kept.
- **Only for that turn end.**
  The longer interval belongs to the one turn end that set it.
  The turn end after an answered turn starts its hand-back with Firstmate's own interval again.
- **The ring is never switched off.**
  It is the only retry left if a retry after an error-ended turn ever fails to start a turn.
- **What it costs.**
  During an error episode a retry that never starts a turn is rung after the pause plus five minutes, twenty minutes at the default ceiling, where Firstmate alone rings after five.
  A recovery is noticed within one pause, as with the pause alone.
- **What it does not cover.**
  A turn end keeps the interval it started with.
  One that follows a failed turn and then waits a long time for its next notification still hands back with the longer interval, also when turns were answered in the meantime.
- **How far this is shown.**
  By simulation only: the real scripts with a stand-in session and pane, at scaled times, in `nexus/tests/error-pause-handback.test.sh`.
  No home has run with both switches, and what Claude Code does with a ring typed into a session whose turn just failed was not observed.

## With Firstmate's turn-failure stop

Firstmate has another switch for the same trouble, [`config/claude-turn-failure-stop`](../../docs/configuration.md#claude-turn-failure-stop-configclaude-turn-failure-stop), and it answers the other way: it stops the retries instead of spacing them.
An account, credential or configuration error ends them at once and three other errors in a row end them too, one blocker is recorded, and the hook does not wake the session again until somebody types a prompt that is answered.

- **Choose one.**
  The two can be on together and neither breaks the other, but the stop decides.
  The errors that need a person then end the retries instead of getting the ceiling and its line, and any other error has two paused retries before the third ends them.
- **What a home gives up with the stop.**
  It no longer comes back by itself once the cause is put right, which is what the pause is built to keep.
  Held notifications stay queued until the next answered prompt.
- **How far this is shown.**
  By simulation only, in `nexus/tests/error-pause.test.sh`, with the real hook in a temporary home.

## Limits to know

- A pause that has already started runs to its end.
  If the API recovers and a person's own turn is answered while the hook is still waiting, the held notification arrives when that pause ends, at most fifteen minutes later.
  A turn that runs a command is told about queued notifications by Firstmate's command guard in the meantime, and the next pause starts from five minutes again.
- An error that needs a person is recognized only by the value Claude Code puts in the hook's input.
  If a later Claude Code release names one differently, that error is treated like any other: it reaches the same ceiling two retries later and does not print the line.
- None of the four values was seen in a real hook input.
  They are read from Claude Code's documentation and program text, and no failure was provoked to check them.
- With both switches, Firstmate's spacing configured below 150 seconds (`FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN`) and no interval of the session's own (`FM_SUPERVISION_HANDOFF_RETRY_SECONDS` unset), the hand-back interval of the first failures, the pause plus that spacing, is shorter than the 300 seconds Firstmate uses by default.
  The Nexus file holds no copy of that default, so it keeps no floor at it.

## Setting

`NEXUS_ERROR_PAUSE_MAX` is the longest pause in seconds, read from the environment of the Claude Code session.
The default is 900.
A longer ceiling means fewer failed turns and a longer wait for a held notification after a recovery.
It is never shorter than Firstmate's own five-minute spacing (`FM_CLAUDE_STOPFAILURE_REWAKE_COOLDOWN`) and never longer than four hours, half of the time Claude Code allows the hook to run.

## Verify

```sh
bash nexus/tests/error-pause.test.sh
bash nexus/tests/error-pause-handback.test.sh
```

The cases of the first file run the real hook in a temporary home with a stand-in for Claude Code and for the watcher, and simulate the passing of time.
The second file runs the two switches together with Firstmate's real supervision host, hand-back owner and watcher, at four seconds for Firstmate's five minutes; its header says what that scale assumes.
Neither starts Claude Code, so the value a real sign-in failure carries is taken from Firstmate's recorded check of Claude Code 2.1.317 and from the sources named above, and is not re-checked here.
