# shellcheck shell=bash
# nexus/tests/board-lib.sh - a terminal that drives `nexus board`, and a stand-in for herdr with the primary's chat in it.
#
# Usage: . nexus/tests/board-lib.sh
#        board_stand_in <folder>
#          makes <folder>/bin/herdr, for the front of a PATH, and starts the
#          process that stands in for the primary's Claude Code; sets BOARD_PID
#        board_stand_in_stop
#          ends that process
#        board_drive <columns>x<rows> <step>... -- <command>...
#          runs the command in a terminal of that size and takes the steps:
#            see:<text>     waits until the screen shows it
#            gone:<text>    waits until the screen does not show it
#            key:<name>     escape, enter, tab, backtab, up, down, left, right,
#                           end, clear, alt-a, or the characters to type
#            paste:<text>   pastes it, with \n for a line break
#            click:<text>   clicks the first place on the screen that shows it
#            quiet:<secs>   fails when anything is written in that time
#            print          prints the screen
#            ended          waits until the command has ended by itself
#          A step that fails prints the screen and ends the drive with 1.
#
# The stand-in lives in $FAKE_CHAT: `prompt` is the text in the chat's prompt,
# `chat` the lines that were submitted, `dialog` a question it shows instead,
# `calls` every call it got, and `elsewhere` says that the pane runs another
# process. No herdr, Claude Code or model runs.

board_stand_in() {  # <folder>
  mkdir -p "$1/bin"
  cat > "$1/bin/herdr" <<'PY'
#!/usr/bin/env python3
import json, os, sys
chat, words = os.environ["FAKE_CHAT"], sys.argv[1:]
def read(name):
    try:
        with open(os.path.join(chat, name)) as file:
            return file.read()
    except FileNotFoundError:
        return ""
def write(name, text, how="w"):
    with open(os.path.join(chat, name), how) as file:
        file.write(text)
write("calls", " ".join(words) + "\n", "a")
if words[-2:] != ["--session", "lab"]:
    sys.exit("another session")
pid, submitted = int(read("pid")), read("chat")
if words[:2] == ["agent", "list"]:
    print(json.dumps({"result": {"agents": [{"pane_id": "w1:p1", "cwd": "/elsewhere"}, {"pane_id": "w2:p1", "cwd": "/elsewhere"}]}}))
elif words[0] == "status":
    print(json.dumps({"client": {"protocol": 22}, "server": {"running": True, "status": "running", "protocol": 22, "compatible": True}}))
elif words[:2] == ["agent", "get"]:
    status = "working" if submitted else "idle"
    print(json.dumps({"result": {"agent": {"agent": "claude", "agent_status": status}}}))
elif words[:2] == ["pane", "process-info"]:
    pane = words[words.index("--pane") + 1]
    own = pid if pane == "w2:p1" and not read("elsewhere") else os.getppid()
    print(json.dumps({"result": {"type": "pane_process_info", "process_info": {
        "pane_id": pane, "shell_pid": own, "foreground_process_group_id": os.getpgid(own), "foreground_processes": []}}}))
elif words[:2] == ["pane", "read"]:
    rule = "\u2500" * 60
    print("\n".join(read("dialog").splitlines() or [submitted, rule, "\u276f\u00a0" + read("prompt"), rule, "  ? for shortcuts"]))
elif words[:2] == ["pane", "send-text"]:
    write("prompt", words[3], "a")
elif words[:2] == ["pane", "send-keys"] and words[3].lower() == "enter":
    write("chat", read("prompt") + "\n", "a")
    write("prompt", "")
elif words[:2] == ["pane", "get"]:
    print(json.dumps({"result": {"pane": {"pane_id": words[2]}}}))
else:
    sys.exit("unexpected call")
PY
  chmod +x "$1/bin/herdr"
  cat > "$1/drive.py" <<'PY'
import codecs, fcntl, os, pty, re, select, struct, sys, termios, time
size, *steps = sys.argv[1:]
steps, command = steps[:steps.index("--")], steps[steps.index("--") + 1:]
columns, rows = map(int, size.split("x"))
pid, terminal = pty.fork()
if pid == 0:
    # The size has to be there before the command looks.
    while os.get_terminal_size().columns != columns:
        time.sleep(0.01)
    os.execvp(command[0], command)
fcntl.ioctl(terminal, termios.TIOCSWINSZ, struct.pack("HHHH", rows, columns, 0, 0))
KEYS = {"escape": "\x1b", "enter": "\r", "tab": "\t", "backtab": "\x1b[Z", "up": "\x1b[A", "down": "\x1b[B",
        "right": "\x1b[C", "left": "\x1b[D", "clear": "\x15", "home": "\x1b[H", "end": "\x1b[F", "alt-a": "\x1ba"}
raw, screen, has_ended = "", [""] * rows, False
decoder = codecs.getincrementaldecoder("utf-8")("replace")
def listen(seconds):
    """Reads what comes in that time and keeps the screen; the board writes whole lines."""
    global raw, has_ended
    if has_ended or not select.select([terminal], [], [], seconds)[0]:
        return False
    try:
        got = os.read(terminal, 65536)
    except OSError:
        got = b""
    has_ended = not got
    raw += decoder.decode(got)
    for row, line in re.findall(r"\x1b\[(\d+);1H(.*?)\x1b\[0m(?=\x1b\[)", raw, re.S):
        screen[int(row) - 1] = re.sub(r"\x1b\[[0-9;]*m", "", line)
    raw = raw[-60000:]
    return True
def fail(step):
    os.close(terminal)
    sys.exit("\n".join([f"the step {step} failed", *screen, raw[-300:] if not any(screen) else ""]))
def until(test, step):
    end = time.monotonic() + 30
    while not test():
        if time.monotonic() > end or has_ended and not test():
            fail(step)
        listen(0.1)
def send(text):
    os.write(terminal, text.encode())
for step in steps:
    what, _, value = step.partition(":")
    if what == "see":
        until(lambda: any(value in line for line in screen), step)
    elif what == "gone":
        until(lambda: not any(value in line for line in screen), step)
    elif what == "key":
        send(KEYS.get(value, value))
        # An escape that something follows at once would be another key.
        time.sleep(0.12 if value == "escape" else 0)
    elif what == "paste":
        send("\x1b[200~" + value.replace("\\n", "\r") + "\x1b[201~")
    elif what == "click":
        until(lambda: any(value in line for line in screen), step)
        row = next(number for number, line in enumerate(screen) if value in line)
        send(f"\x1b[<0;{screen[row].index(value) + 1};{row + 1}M")
    elif what == "quiet":
        while listen(0.3):
            pass
        if listen(float(value)):
            fail(step)
    elif what == "print":
        while listen(0.2):
            pass
        print("\n".join(line.rstrip() for line in screen))
    elif what == "ended":
        until(lambda: has_ended, step)
os.close(terminal)
os.waitpid(pid, 0)
PY
  # A process that the session lock takes for a Claude Code.
  bash -c 'exec -a claude sleep 600' &
  BOARD_PID=$!
  BOARD_FOLDER=$1
}

board_drive() {
  PYTHONIOENCODING=utf-8 "${BOARD_PYTHON:-python3}" "$BOARD_FOLDER/drive.py" "$@"
}

board_stand_in_stop() {
  [ -z "${BOARD_PID:-}" ] || kill "$BOARD_PID" 2>/dev/null
}
