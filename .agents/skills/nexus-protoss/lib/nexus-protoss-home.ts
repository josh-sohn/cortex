// What the Protoss screen reads of the home it stands in, through the few things a tool lets it do.
//
// The switch. The home is the checkout the tool's thin layer is in, and the screen is on only
// when that home's config/nexus-theme holds the word `protoss`. FM_HOME is not asked, because a
// worker started from the primary inherits it: a worker runs these files from its own checkout,
// whose config/ folder is its own. Two more marks keep the screen out of any window but the
// primary's, whatever the file says: FM_TASK_ID, which every worker's session carries, and
// .fm-secondmate-home, which every second mate's home holds.
//
// The cards. `nexus waiting watched` names the paths that change when a card or a home does. A
// look at their times every few seconds starts nothing; only a change has `nexus waiting list`
// read the titles again. A tool that starts the screen anew for each row has no last look to compare
// with, so it asks for the list each time, with when each card was written.
//
// The limits. nexus/bin/nexus-limits.sh writes state/nexus-limits.json on the watcher's rounds, and
// says what is in it.
import { boardKeys, limitsOf, parseCards, parseCounts, THEME_WORD, type Card, type Counts, type Limits, type Reading, type Waiting } from "./nexus-protoss-screen.ts";

/** The variables the screen asks for. Each has a reader of its own, because Claude Code wants every name spelled out where it is read. */
type Variable = "FM_TASK_ID" | "HOME" | "XDG_CONFIG_HOME" | "HERDR_CONFIG_PATH";

/** What a tool does for the screen. */
export type Host = {
  /** The home, without a slash at its end. */
  home: string;
  env: Readonly<Record<Variable, () => Promise<string | undefined>>>;
  exists(path: string): Promise<boolean>;
  /** A file's text, or nothing where it cannot be read. */
  read(path: string): Promise<string | undefined>;
  /** When a path last changed, or nothing where there is none. */
  changedAt(path: string): Promise<number | undefined>;
  /** What a script of the home prints; one that fails, or takes longer than SCRIPT_TIMEOUT_MS, throws. */
  run(path: string, ...given: string[]): Promise<string>;
  now(): Promise<number>;
};

/** How often the cards are looked at, and how long after a read that failed they are read again. */
export const CARDS_EVERY_MS = 3_000;
const CARDS_RETRY_MS = 30_000;
export const SCRIPT_TIMEOUT_MS = 5_000;
/** How long an alert stands. */
export const ALERT_MS = 8_000;

const runScript = (host: Host, name: string, ...given: string[]) => host.run(`${host.home}/nexus/bin/${name}`, ...given);

/** Whether this session is the one the screen draws in, and is switched on. */
export async function isScreenOn(host: Host): Promise<boolean> {
  if ((await host.env.FM_TASK_ID()) || (await host.exists(`${host.home}/.fm-secondmate-home`))) return false;
  return (await host.read(`${host.home}/config/nexus-theme`))?.trim() === THEME_WORD;
}

/** Counts who is working. A count that fails leaves the numbers out. */
export function readCounts(host: Host): Promise<Counts> {
  return runScript(host, "nexus-working.sh").then(parseCounts, () => ({}));
}

/** The keys that open the board, from herdr's settings, where the board's own switch is on. */
export async function readBoardKeys(host: Host, isMac: boolean): Promise<string | undefined> {
  if (!(await host.exists(`${host.home}/config/nexus-board`))) return undefined;
  const folder = (await host.env.XDG_CONFIG_HOME()) || `${await host.env.HOME()}/.config`;
  const path = (await host.env.HERDR_CONFIG_PATH()) || `${folder}/herdr/config.toml`;
  return boardKeys((await host.read(path)) ?? "", isMac);
}

async function looksOf(host: Host, paths: readonly string[]): Promise<string> {
  return (await Promise.all(paths.map(async (path) => (await host.changedAt(path)) ?? "none"))).join(" ");
}

/** The open cards of the homes on this machine, and which of them are new. */
export class CardWatch {
  /** The open cards, the newest first, once they could be read. */
  cards: readonly Card[] | undefined;
  /** The cards that opened since the last turn began, and those of them not said yet. */
  newIds: ReadonlySet<string> = new Set();
  private unsaid = new Set<string>();
  /** The paths to look at for a change, and what they looked like when the cards were read. */
  private watched: readonly string[] = [];
  private readAt: string | undefined;
  private retryAt = 0;

  /** Reads the cards again when one of their folders changed, and says whether they did. The ones there at the first read are not new. */
  async refresh(host: Host): Promise<boolean> {
    if ((await host.now()) < this.retryAt) return false;
    if (this.readAt !== undefined && (await looksOf(host, this.watched)) === this.readAt) return false;
    try {
      const paths = (await runScript(host, "nexus-waiting.sh", "watched")).split("\n").filter((path) => path !== "");
      // Looked at before the read, so a change during it is found the next time.
      const looks = await looksOf(host, paths);
      const read = parseCards(await runScript(host, "nexus-waiting.sh", "list"));
      const before = this.cards ?? read;
      const opened = read.filter((card) => !before.some(({ id }) => id === card.id)).map(({ id }) => id);
      const isSame = JSON.stringify(read) === JSON.stringify(this.cards);
      this.newIds = new Set([...this.newIds, ...opened]);
      for (const id of opened) this.unsaid.add(id);
      this.cards = read;
      this.watched = paths;
      this.readAt = looks;
      return !isSame;
    } catch {
      // The last cards stay: one that cannot be read has not been answered.
      this.retryAt = (await host.now()) + CARDS_RETRY_MS;
      return false;
    }
  }

  get hasUnsaid(): boolean {
    return this.unsaid.size > 0;
  }

  /** The cards that opened and are open still, each given out once to be said. */
  takeUnsaid(): Card[] {
    const opened = (this.cards ?? []).filter(({ id }) => this.unsaid.has(id));
    this.unsaid = new Set();
    return opened;
  }

  /** A turn began: no card is new any more. */
  turnBegan(): void {
    this.newIds = new Set();
  }
}

/** How long a card is new for a tool that keeps nothing between two rows. */
const NEW_MS = 60_000;

/** The open cards for a single row: the one opened or rewritten last while it is new, or else the newest. Nothing where they cannot be read. */
export async function readWaiting(host: Host): Promise<Waiting | undefined> {
  try {
    const cards = (await runScript(host, "nexus-waiting.sh", "list", "--written"))
      .split("\n")
      .flatMap((line) => {
        const [, written, title = ""] = /^[^\t]+\t(\d+)\t(.*)$/.exec(line) ?? [];
        return title.trim() === "" ? [] : [{ writtenAt: Number(written) * 1000, title: title.trim() }];
      });
    const last = cards.reduce<(typeof cards)[number] | undefined>((one, other) => (one !== undefined && one.writtenAt > other.writtenAt ? one : other), undefined);
    const isNew = last !== undefined && (await host.now()) - last.writtenAt < NEW_MS;
    return { count: cards.length, title: (isNew ? last : cards.at(-1))?.title, isNew };
  } catch {
    return undefined;
  }
}

/** How old a reading of the limits may be to be shown. */
const LIMITS_OLD_MS = 30 * 60_000;

function readingIn(said: unknown): Reading | undefined {
  const { percentUsed, resetsAt } = (said ?? {}) as { percentUsed?: unknown; resetsAt?: unknown };
  return typeof percentUsed === "number" ? { percentUsed, resetsAt: typeof resetsAt === "string" ? resetsAt : undefined } : undefined;
}

/** What the home's file says is left of the plans' limits. */
export class LimitsWatch {
  private plans: Record<string, { at?: unknown; weekly?: unknown; fiveHour?: unknown } | undefined> = {};
  private changedAt: number | undefined;

  /** Reads the file again when it changed, and says whether it did. One that cannot be read holds no limit. */
  async refresh(host: Host): Promise<boolean> {
    const path = `${host.home}/state/nexus-limits.json`;
    const changedAt = await host.changedAt(path);
    if (changedAt === this.changedAt) return false;
    this.changedAt = changedAt;
    try {
      this.plans = JSON.parse((await host.read(path)) ?? "{}").providers ?? {};
    } catch {
      this.plans = {};
    }
    return true;
  }

  /** What is left of a plan, as quota-axi names it. Nothing for one without a reading, or with an old one. */
  leftOf(plan: string | undefined, now: number): Limits {
    const said = plan === undefined ? undefined : this.plans[plan];
    const at = Date.parse(String(said?.at));
    if (!(now - at < LIMITS_OLD_MS)) return {};
    return limitsOf(readingIn(said?.weekly), readingIn(said?.fiveHour), now);
  }
}
