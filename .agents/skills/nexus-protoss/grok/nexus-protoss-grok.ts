// The Nexus row on Grok: reads the JSON Grok hands to a status line's command, and prints one row.
//
// nexus/bin/nexus-grok.sh runs it for each row and gives it the width in COLUMNS; its header says
// what a person sees and how it is switched. Grok has one row and nothing else to draw in, so the
// row also says how many cards are open and names one.
//
// Grok's setting holds for every session on the machine, so the Nexus row is drawn only where the
// session stands in the checkout this file is in and the screen is on there. A session anywhere
// else, a worker's and a second mate's included, gets a short plain row.
//
// Written against docs.x.ai/build/features/status-line as of 2026-12-30: every field may be absent, and
// what is not there or not as described is left out. Whatever goes wrong, nothing but a row is
// printed. Nothing is written.
import { realpath } from "node:fs/promises";
import { basename, dirname, join, resolve } from "node:path";
import { text as textOf } from "node:stream/consumers";
import { fileURLToPath } from "node:url";
import { isScreenOn, LimitsWatch, readBoardKeys, readWaiting, type Host } from "../lib/nexus-protoss-home.ts";
import { nodeHost } from "../lib/nexus-protoss-node.ts";
import { DARK, energyOf, LIGHT, statusRuns, widthOf, type Palette, type Run } from "../lib/nexus-protoss-screen.ts";
import { rowText } from "../lib/nexus-protoss-terminal.ts";

/** The columns Grok may keep free at the two sides of the row; its page does not say. */
const SIDE_COLUMNS = 4;
const USUAL_COLUMNS = 80;
/** The share of the window at which Grok compacts, in percent, where its settings name no other. */
const COMPACTS_AT = 85;
/** The colors config/nexus-grok-colors can name. */
const PALETTES: Readonly<Record<string, Palette>> = { dark: DARK, light: LIGHT };

/** What Grok says of a session. */
type Session = { model?: string | undefined; folder?: string | undefined; percentUsed?: number | undefined };

function fieldOf(said: unknown, name: string): unknown {
  return typeof said === "object" && said !== null ? (said as Record<string, unknown>)[name] : undefined;
}

/** A text of Grok's as part of a row: a control character in a folder's name must not reach the terminal. */
function wordsOf(said: unknown): string | undefined {
  const words = typeof said === "string" ? said.replaceAll(/\p{Cc}+/gu, " ").trim() : "";
  return words === "" ? undefined : words;
}

function sessionIn(input: string): Session {
  let said: unknown;
  try {
    said = JSON.parse(input);
  } catch {
    return {};
  }
  const folder = [fieldOf(said, "cwd"), fieldOf(fieldOf(said, "workspace"), "current_dir")].find((each) => typeof each === "string" && each !== "");
  const percentUsed = fieldOf(fieldOf(said, "context_window"), "used_percentage");
  return {
    model: wordsOf(fieldOf(fieldOf(said, "model"), "display_name")),
    folder: folder as string | undefined,
    percentUsed: typeof percentUsed === "number" ? percentUsed : undefined,
  };
}

/** The energy left until Grok compacts, by the share its settings file names. */
async function energyIn({ percentUsed }: Session, host: Host): Promise<number | undefined> {
  if (percentUsed === undefined) return undefined;
  const folder = process.env.GROK_HOME || join((await host.env.HOME()) ?? "", ".grok");
  const settings = (await host.read(join(folder, "config.toml"))) ?? "";
  const named = Number(/^[ \t]*(?:session\.)?auto_compact_threshold_percent[ \t]*=[ \t]*(\d+)/m.exec(settings)?.[1] ?? COMPACTS_AT);
  return energyOf({ tokens: percentUsed, window: 100, compactsAt: Math.max(1, named) });
}

/** Whether a folder is part of a checkout and not of another one inside it. */
async function isIn(home: string, folder: string, host: Host): Promise<boolean> {
  for (let at = await realpath(folder).catch(() => "/"); at !== dirname(at); at = dirname(at)) {
    if (await host.exists(join(at, ".git"))) return at === home;
  }
  return false;
}

function plainRow({ model, folder }: Session, energy: number | undefined, columns: number): string {
  const left = energy === undefined ? undefined : `energy ${energy}%`;
  const rows = [[model, wordsOf(basename(folder ?? "")), left], [model, left], [model]].map((parts) => parts.filter((part) => part !== undefined).join(" · "));
  return rows.find((row) => widthOf(row) <= columns) ?? "";
}

async function nexusRow({ model }: Session, energy: number | undefined, columns: number, host: Host): Promise<string> {
  const limits = new LimitsWatch();
  const [waiting, board, colors, now] = await Promise.all([
    readWaiting(host),
    readBoardKeys(host, process.platform === "darwin"),
    host.read(`${host.home}/config/nexus-grok-colors`),
    host.now(),
    limits.refresh(host),
  ]);
  const runs: Run[] = statusRuns({ model, energy, limits: limits.leftOf("grok", now), board, waiting }, columns, now);
  const palette = PALETTES[colors?.trim() ?? ""];
  return palette === undefined ? runs.map(({ text }) => text).join("") : rowText(runs, palette);
}

const host = nodeHost(resolve(dirname(fileURLToPath(import.meta.url)), "../../../.."));
const session = sessionIn(await textOf(process.stdin));
const columns = (Number(process.env.COLUMNS) || USUAL_COLUMNS) - SIDE_COLUMNS;
const energy = await energyIn(session, host);
const isPrimary = session.folder !== undefined && (await isIn(host.home, session.folder, host)) && (await isScreenOn(host));
const row = isPrimary ? await nexusRow(session, energy, columns, host) : plainRow(session, energy, columns);
if (row !== "") console.log(row);
