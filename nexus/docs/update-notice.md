# Tool update notice: repeat test

Firstmate's watched tool check, `bin/fm-tool-update-check.sh`, announces an available update once and then stays quiet while the same report repeats.
It decides that by comparing the whole text of the report with the last one.
Sometimes a probe fails for one sweep and then answers again, for example an origin that could not be reached, or a sweep that ran out of time before a tool.
The text then changes twice, so an update that was already announced is announced again.

Nexus can keep the stable findings apart from the lines that say a probe failed.
With the fix on, a report is not announced again when it changed only because a failure line went away, or because an update a failing probe had hidden came back.
A new pending version, a new failure line and every other change are announced as before.
The wording of the notice does not change.

## Turning it on and off

The fix is off unless a home opts in.
To turn it on for one home, create the empty file `config/nexus-update-notice-dedupe` in that home.
To turn it off, delete that file, and from the next sweep the check behaves exactly as Firstmate's.
Without that file, or in a copy without `nexus/bin/nexus-update-notice-lib.sh`, the check behaves exactly as Firstmate's.
The flag is not passed on to second-mate homes, so each home opts in for itself.

## The axi tools the daily updates keep

A second switch, `config/nexus-daily-updates`, belongs to the [daily updates](daily-updates.md), which install the axi tools' new versions themselves.
While it is on, an `update available` for one of those five tools is left out of the notice, with or without the switch above.
Everything else about them, such as an older copy that hides the new one on the PATH, is announced as before.

## State

With the fix on, the check keeps its extra state in `state/.tool-updates-nexus`, beside Firstmate's own `state/.tool-updates`, whose format does not change.
That record counts only while Firstmate's record still holds the report it was written with, so removing Firstmate's record also resets the fix.
`bin/fm-tool-update-check.sh disarm` leaves the Nexus record in place, where it is harmless and may be deleted.

## Where it lives

- The full rule is the header of `nexus/bin/nexus-update-notice-lib.sh`.
- The hooks are integration point IP5 in `bin/fm-tool-update-check.sh`, recorded in `nexus/integration-points/IP5`.
- The regression tests are `nexus/tests/update-notice-repeat.test.sh`, run from the repository root with `bash nexus/tests/update-notice-repeat.test.sh`.
