// pi-stand-in.mjs - stands in for Pi 1.12.0: loads the extension, sends it Pi's events and lays its rows out as Pi does.
//
// What Pi draws itself was read in the package it publishes, dist/modes/interactive/interactive-mode.js
// and the components beside it, and no Pi ran. From above: the header between two blank rows, the
// chat, a blank row and the widgets, the input between two rules, whose upper one carries the
// working row while a run lasts, and the footer. The chat ends right above the widgets and gives up
// its first rows when the window is low.
import { cpSync, mkdirSync, mkdtempSync, realpathSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { trueColor } from "../../.agents/skills/nexus-protoss/lib/nexus-protoss-terminal.ts";
import { visibleWidth } from "./pi-tui-stand-in.mjs";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "../..");
const EXTENSION = ".pi/extensions/nexus-protoss.ts";
const LIB = ".agents/skills/nexus-protoss/lib";
const PI_TUI = "node_modules/@earendil-works/pi-tui";

const grey = (text) => trueColor(text, { color: "#808080" });
const rule = (width) => grey("─".repeat(width));

/** A home with the extension, stand-ins for the scripts it runs, and these files. Each script prints what its file holds and notes that it ran. */
export function homeWith(files) {
  const home = realpathSync(mkdtempSync(join(tmpdir(), "nexus-pi-home.")));
  const put = (path, text, mode = 0o644) => {
    mkdirSync(dirname(join(home, path)), { recursive: true });
    writeFileSync(join(home, path), text, { mode });
  };
  cpSync(join(ROOT, EXTENSION), join(home, EXTENSION));
  cpSync(join(ROOT, LIB), join(home, LIB), { recursive: true });
  put(`${PI_TUI}/package.json`, JSON.stringify({ name: "@earendil-works/pi-tui", type: "module", exports: "./index.js" }));
  cpSync(join(ROOT, "nexus/tests/pi-tui-stand-in.mjs"), join(home, PI_TUI, "index.js"));
  put("package.json", '{"type":"module"}');
  const script = (body) => `#!/bin/sh\ncd "$FM_HOME" || exit 1\necho "$(basename "$0") $*" >> ran\n${body}\n`;
  put("nexus/bin/nexus-waiting.sh", script('if [ "$1" = watched ]; then echo "$FM_HOME/cards"; else cat cards; fi'), 0o755);
  put("nexus/bin/nexus-working.sh", script("cat counts"), 0o755);
  for (const [path, text] of Object.entries({ cards: "", counts: "archons 2\nprobes 4\nobservers 0\n", ran: "", ...files })) put(path, text);
  return { home, put };
}

/** Pi with the extension of this home. `session` holds what the extension can ask of a session. */
export async function startPi(home, { appearance = "dark", mode = "tui", rows = 34, settings = {}, session = {} } = {}) {
  const handlers = new Map();
  const pi = {
    on: (event, handler) => handlers.set(event, [...(handlers.get(event) ?? []), handler]),
    getSettings: () => settings,
  };
  const theme = { appearance, style: (text, { fg, bg, bold, dim }) => trueColor(text, { color: fg, backgroundColor: bg, isBold: bold, isDim: dim }) };
  const drawn = { header: undefined, footer: undefined, widgets: new Map(), workingMessage: undefined, draws: 0 };
  const tui = { terminal: { rows }, requestRender: () => (drawn.draws += 1) };
  const input = { text: "" };
  const statuses = new Map();
  const ui = {
    setHeader: (factory) => (drawn.header = factory?.(tui, theme)),
    setFooter: (factory) => (drawn.footer = factory?.(tui, theme, { getExtensionStatuses: () => statuses })),
    setWidget: (key, factory) => (factory === undefined ? drawn.widgets.delete(key) : drawn.widgets.set(key, factory(tui, theme))),
    setWorkingMessage: (message) => (drawn.workingMessage = message),
    getEditorText: () => input.text,
  };
  const state = {
    model: { provider: "openai-codex", id: "gpt-6.2-sol", name: "GPT-6.2 Sol", reasoning: true },
    thinkingLevel: "high",
    usage: { tokens: null, contextWindow: 272_000 },
    isRunning: false,
    chat: [],
    ...session,
  };
  const ctx = {
    mode,
    ui,
    get model() { return state.model; },
    get thinkingLevel() { return state.thinkingLevel; },
    getContextUsage: () => state.usage,
  };
  // A module is loaded once for each address, and every start of Pi is a new one.
  startPi.count = (startPi.count ?? 0) + 1;
  const { default: extension } = await import(`${pathToFileURL(join(home, EXTENSION))}?start=${startPi.count}`);
  extension(pi);

  const emit = async (type, more = {}) => {
    if (type === "agent_start") state.isRunning = true;
    if (type === "agent_settled") state.isRunning = false;
    for (const handler of handlers.get(type) ?? []) await handler({ type, ...more }, ctx);
  };

  /** Pi's own header and footer, which stand where the extension draws none. */
  const stockHeader = () => [" pi v1.12.0", ` ${grey("escape interrupt · ctrl+c/ctrl+d clear/exit · / commands · ! bash · ctrl+o more")}`];
  const stockFooter = (width) => {
    const [left, right] = ["$0.000 (sub) 28.0%/272k (auto)", `${state.model.id} • ${state.thinkingLevel}`];
    return [grey("~/nexus (main)"), grey(`${left}${" ".repeat(Math.max(2, width - left.length - right.length))}${right}`.slice(0, width))];
  };

  /** The rows of the input, wrapped to the window, with the reversed cell Pi draws as its cursor. */
  const inputRows = (width) => {
    const wrapped = input.text.split("\n").flatMap((line) => line.match(new RegExp(`.{1,${width - 1}}`, "gu")) ?? [""]);
    return wrapped.map((line, y) => (y === wrapped.length - 1 ? `${line}\x1b[7m \x1b[0m` : line));
  };
  const upperRule = (width) => {
    if (!state.isRunning) return rule(width);
    const working = `⠋ ${drawn.workingMessage ?? "Working"}`;
    if (width < visibleWidth(working) + 5) return `${grey("───")}${grey("⠋")}${grey("─".repeat(width - 4))}`;
    return `${grey("── ")}${grey(working)}${grey(` ${"─".repeat(width - visibleWidth(working) - 4)}`)}`;
  };

  /** The whole window, as wide as this. */
  const window = (width) => {
    const above = ["", ...(drawn.header?.render(width) ?? stockHeader()), "", ...state.chat];
    const widgets = drawn.widgets.size === 0 ? [""] : ["", ...[...drawn.widgets.values()].flatMap((widget) => widget.render(width))];
    const below = [...widgets, upperRule(width), ...inputRows(width), rule(width), ...(drawn.footer?.render(width) ?? stockFooter(width))];
    const room = tui.terminal.rows - below.length;
    return [...above.slice(-room), ...Array(Math.max(0, room - above.length)).fill(""), ...below];
  };

  return { drawn, emit, input, state, statuses, tui, window };
}
