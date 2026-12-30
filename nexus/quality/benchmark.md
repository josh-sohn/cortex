<!-- Adapted from pstack skills/benchmark-checklist/SKILL.md and skills/principle-explain-the-number/SKILL.md at commit aa9d1dfec8a1e0a24e6cd71fb4f85d8ce66e75cb (MIT License, Copyright (c) 2026 Lauren Tan; see THIRD_PARTY_NOTICES.md). -->
# Benchmark check

Use this before you report or act on a number you measured: a speedup, a regression, a size, a throughput.
Answer each question from a run, not from reading the code.
A number nobody measured is not a claim: say "not measured".

Before running:

- Write the claim in the words you would ship, such as "export is 30% faster at p50 on the 60k-row set", and the result that would change your decision.
- Read the measuring script and note what it times, counts and ignores.
- Treat the baseline as a side: measure it with the same script, machine and data as the change, in the same session.
- Check the machine's load.
  If you cannot quiet it, alternate the sides so both see the same noise, and say so.

Questions:

1. What limits it?
   Name the bottleneck from a profile or counters taken in a run you do not report, because profiling slows the work.
   If the load generator saturates first, you measured the load generator.
2. Was each side run the way production runs it?
   Use the same build type, flags, versions, data, cache state, pool and batch settings.
   A side left on defaults compares configurations, not code.
3. Does it break a limit?
   Removing a piece that takes 10% of the time cannot make the whole more than about 11% faster.
   A result past a limit measured a cache, a no-op or a bug.
4. Did it error?
   Count failures and check that outputs are correct, not just present, because rejections are fast.
   If the script does not count errors, add the count.
5. Does it repeat?
   Run each side at least 5 times, alternating, and report the median and the range.
   A gap smaller than the run-to-run spread is no measurable difference.
6. Does it matter?
   Measure the path a user waits on, with realistic data and concurrency, and report the part as a share of the whole.
7. Did the work happen?
   Confirm it inside the timed region: rows written, bytes read, result used.
8. What did it cost?
   Compare memory, CPU and I/O on both sides, and rerun the neighbouring paths that share the changed code.

Report the verdict first: faster, slower, no measurable difference, or inconclusive.
Then give one primary number with its unit, run count, range and limiter, and keep the runs in a note beside your evidence file.
The verdict is inconclusive when you cannot name the limiter, a side ran untuned, or questions 4 and 7 were not checked.
One run is enough for a ballpark someone asked for, if you say it is one run and still check 4 and 7; a choice between options is never a ballpark.
Record the result as a `benchmark` evidence line whose command reruns the comparison.
