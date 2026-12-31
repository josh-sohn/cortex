// check.mjs - runs the cases of a Node test the way every Nexus test reports them: one line each.

/** Runs one case, prints `ok - <name>` or `not ok - <name>` with the reason, and goes on. */
export async function check(name, run) {
  try {
    await run();
    console.log(`ok - ${name}`);
  } catch (error) {
    console.log(`not ok - ${name}`);
    console.error(error);
    process.exitCode = 1;
  }
}
