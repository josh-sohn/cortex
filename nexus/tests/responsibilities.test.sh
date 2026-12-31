#!/usr/bin/env bash
# nexus/tests/responsibilities.test.sh - nothing Nexus adds starts a review,
# a validation pipeline run or a worker, and no script starts a model.
#
# Run from the repository root: bash nexus/tests/responsibilities.test.sh
# Offline. Prints one line per case and exits non-zero when any case fails.
#
# nexus/docs/responsibilities.md says the validation pipeline stays the only
# reviewer and that Nexus adds no model call but the message checks' own,
# which messages.test.sh holds to reading. This test holds the code to that, by
# reading it and running none of it. It reads:
#   - every file under nexus/bin/ and nexus/hooks/;
#   - the lines the working tree adds to upstream's shell scripts, against the
#     original commit that nexus/tests/parity-lib.sh finds from history;
#   - the run steps and the action references of every workflow the working
#     tree adds to that commit.
#
# A command fails the test when it is:
#   - the validation pipeline's command, or a harness command upstream starts a
#     session with, which includes this repository's own launcher (PIPELINE and
#     HARNESSES below);
#   - any of upstream's fm-*.sh commands but the two in UPSTREAM_COMMANDS below,
#     since the others are what launch, promote, relaunch and steer a worker; a
#     library a script sources is not a command;
#   - a forge tool other than gh, or gh with anything but `gh api`, or a
#     `gh api` request that asks for a review or starts a run;
#   - a program that can reach a model or a review service without git or gh
#     (DIRECT below).
#   - a program that opens a session on another machine or copies to one
#     (REMOTE below).
# Four files are admitted more. The two halves of the fleet view get one thing
# each, by their own path and nothing wider (FLEET_GATE and
# FLEET_CALLER below): the gate may run three of upstream's read-only views,
# each with exactly the one argument listed for it, and the caller may run
# ssh. A third, the library that closes finished workers' windows (CLOSER
# below), may run three of upstream's commands, one of which starts a worker
# again that Firstmate had launched. A fourth, the message checks' command,
# may put its own check on the watcher and take it off, with the two upstream
# commands for that and exactly its own name (MESSAGES below). All four stay
# held to every other rule, and so does every other file.
# A command is found wherever the shell would run one: in a substitution, a
# pipeline, a subshell, a condition, a loop, a case branch, a function body,
# by path, as the default of ${NAME:-default}, and behind a command that runs
# its arguments (WRAPPERS below), including the string given to a shell's -c,
# eval or trap, and a here-document fed to a shell. A workflow action is code
# this test cannot read, so each one a Nexus workflow uses must be listed in
# WORKFLOW_ACTIONS. Adding a name to an allow list below is a deliberate
# change to this test: do it only for a command or action known to start no
# review, pipeline run, worker or model.
#
# A harness or pipeline name that is not a command passes: in a comment, a
# message, a comparison, a case pattern, a list, a lookup, the text of a
# here-document, or an assignment.
#
# What it cannot see, so the page does not claim it: a command held in a
# variable (the launcher starts the primary harness that way, which the page
# describes), a command assembled from pieces at run time, and what a sourced
# upstream library does when called.
#
# The scan must read every file to its end. A file whose syntax it cannot
# follow fails the test instead of passing unread, and so does a fixture,
# unless its case is about such a script. A file in which the scan reads no
# command at all fails too, and so does a fixture. The fixture cases show each
# rule failing on a script that breaks it, and passing on the mentions above.
set -u

ROOT=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
# shellcheck source=nexus/tests/parity-lib.sh
. "$ROOT/nexus/tests/parity-lib.sh"

TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/nexus-responsibilities-test.XXXXXX")
TMP_ROOT=$(CDPATH='' cd -P -- "$TMP_ROOT" && pwd -P)
trap 'rm -rf "$TMP_ROOT"' EXIT

# Git reads no configuration of the person running the test.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

# The validation pipeline's command.
PIPELINE='no-mistakes'
# The commands upstream starts a worker or a primary session with, and nexus,
# this repository's own launcher, which starts a primary session.
HARNESSES='claude codex opencode pi pi-signed omp gemini cursor-agent cursor grok kimi agy antigravity'
HARNESSES="$HARNESSES muse rovo acli devin commandcode command-code polytoken cortex kiro kiro-cli hermes abacusai nexus"
# Forge tools other than gh, which is held to `gh api`.
FORGES='gh-axi glab tea'
# Programs that reach a model or a review service directly. Nexus scripts
# reach the network through git and `gh api` alone.
DIRECT='curl wget nc python python3 node'
# Commands that run their arguments: every word of such a command, and every
# word inside its string arguments, is read as a command. SHELLS are the ones
# whose here-document is code.
# shellcheck disable=SC2016 # The names of two variables, not their values.
SHELLS='bash sh zsh dash ksh $BASH ${BASH} ssh'
WRAPPERS="exec command builtin env nohup timeout gtimeout xargs nice sudo doas setsid eval trap find $SHELLS"
WRAPPERS="$WRAPPERS tmux herdr herdr-core zellij cmux orca rex paseo tern hc"
# Upstream fm-*.sh commands a Nexus script may run: the two that bind a watcher
# check to its bytes and take it away again, which start nothing.
UPSTREAM_COMMANDS='fm-check-register.sh fm-check-unregister.sh'
# Upstream fm-*.sh commands a Nexus workflow may run: the two tool installers.
WORKFLOW_UPSTREAM_COMMANDS='fm-install-shellcheck.sh fm-install-actionlint.sh'
# Actions a Nexus workflow may use.
WORKFLOW_ACTIONS='actions/checkout'
# Programs that open a session on another machine or copy to one. A Nexus
# file may run one only as FLEET_CALLER_REMOTE admits.
REMOTE='ssh scp sftp rsync'
# Upstream's bounded runners, bin/fm-timeout-lib.sh, run their arguments too.
WRAPPERS="$WRAPPERS fm_run_timed fm_exec_timed"
# Reading other machines, as nexus/docs/responsibilities.md states it. The
# gate may run these upstream commands, each as "<script>:<word>": that script
# with exactly that first argument, and with no other. The caller may run
# these programs of REMOTE. Each allowance belongs to the one path named.
FLEET_GATE='nexus/bin/nexus-fleet-gate.sh'
FLEET_GATE_READS='fm-inbox.sh:status fm-inbox.sh:ready fm-fleet-snapshot.sh:--contribution-input'
FLEET_CALLER='nexus/bin/nexus-fleet.sh'
FLEET_CALLER_REMOTE='ssh'
# The windows of finished workers, as the same page states it: the stopped
# lane's own action, the look at one backlog item, and the record of a merged
# pull request, which takes only a task and an address.
CLOSER='nexus/bin/nexus-close-finished-lib.sh'
CLOSER_COMMANDS='fm-park.sh:run fm-tasks-axi.sh:show fm-pr-check.sh'
MESSAGES='nexus/bin/nexus-messages.sh'
MESSAGES_RUNS='fm-check-register.sh:nexus-message-checks fm-check-unregister.sh:nexus-message-checks'

FAILURES=0
ok() { printf 'ok - %s\n' "$1"; }
not_ok() {
  printf 'not ok - %s: %s\n' "$1" "$2"
  FAILURES=$((FAILURES + 1))
}

# --- the scan -------------------------------------------------------------------

# Lists the forbidden calls in one shell script. It follows shell syntax far
# enough to know which words are commands: quotes, $( ), backticks, ${ },
# arithmetic, subshells, array literals, case patterns, here-documents,
# comments and continuation lines.
# Variables, each a space-separated list of command names: forbidden, wrappers,
# shells, and allowed (the upstream fm-*.sh commands that may run).
# Output, tab-separated:
#   flag <line> <reason>    a forbidden call
#   lost <line> <what>      the script ended inside the construct opened there
#   commands <n>            how many commands were read
SCAN=$TMP_ROOT/scan.awk
cat > "$SCAN" <<'AWK'
BEGIN {
  SQ = sprintf("%c", 39)
  DQ = "\""
  BT = "`"
  NL = "\n"
  list(forbidden, FORB)
  list(wrappers, WRAP)
  list(shells, SHELLS)
  list(allowed, ALLOW)
  # An allowed entry "<script>:<word>" admits that upstream command with
  # exactly that first argument: the script is allowed, and held to its words.
  for (entry in ALLOW) if (index(entry, ":") > 0) PAIR[entry] = substr(entry, 1, index(entry, ":") - 1)
  for (entry in PAIR) { ALLOW[PAIR[entry]] = 1; WORDED[PAIR[entry]] = 1 }
  list("if then else elif fi do done while until ! { } time coproc", KEYWORD)
  NAME["c"] = "bracket or substitution"; NAME["b"] = "backtick"
  NAME["d"] = "double quote"; NAME["s"] = "single quote"
  NAME["p"] = "parameter expansion"; NAME["a"] = "arithmetic"
  NAME["r"] = "array"; NAME["h"] = "here-document"; NAME["q"] = "here-document"
  src = ""
}

{
  # A request that asks for a review or starts a run, wherever it is written.
  if ($0 !~ /^[ \t]*#/ && $0 ~ /requested_reviewers|\/reviews([^a-z_]|$)|\/dispatches|\/rerun|--(add-)?reviewer/)
    printf "flag\t%d\t%s\n", NR, "names a request that asks for a review or starts a run"
  src = src $0 NL
}

END { scan() }

function list(text, into,    n, part, k) {
  n = split(text, part, " ")
  for (k = 1; k <= n; k++) into[part[k]] = 1
}

function emit(why) {
  if ((lineno SUBSEP why) in SAID) return
  SAID[lineno SUBSEP why] = 1
  printf "flag\t%d\t%s\n", lineno, why
}

# The command a word names: the default of a ${NAME:-default} form, without
# the folders in front of it.
function base(word,    b) {
  b = word
  gsub(/["`]/, "", b)
  if (b ~ /^[$][{][A-Za-z_][A-Za-z0-9_]*:?[-=+]/) {
    sub(/^[$][{][A-Za-z_][A-Za-z0-9_]*:?[-=+]/, "", b)
    sub(/[}]$/, "", b)
  }
  sub(/^.*\//, "", b)
  return b
}

function check_name(b) {
  if (b in FORB) emit("runs " b)
  else if (b ~ /^fm-[a-z0-9-]+[.]sh$/ && !(b in ALLOW)) emit("runs upstream's " b)
}

# gh's first argument must be api, and gh api may not ask through graphql.
function check_gh_argument(b, f) {
  if (needapi[f]) {
    needapi[f] = 0
    if (b == "api") ghapi[f] = 1
    else emit("runs gh " b ", where only gh api is used")
    return 1
  }
  if (ghapi[f] && b == "graphql") emit("runs gh api graphql, which can ask for a review")
  return 0
}

# The first argument of an upstream command that is allowed only with listed
# words must be one of them, written out: a variable or a substitution is not.
function check_word_argument(word, f,    name) {
  if (needword[f] == "") return 0
  name = needword[f]
  needword[f] = ""
  if (!((name ":" word) in ALLOW)) emit("runs upstream's " name " with an argument this file may not give it")
  return 1
}

# Every word inside one argument of a wrapper, read as a command.
function check_tokens(word, f,    n, part, k, b) {
  n = split(word, part, /[ \t\n;|&()<>'"`]+/)
  for (k = 1; k <= n; k++) {
    if (part[k] == "") continue
    b = base(part[k])
    if (check_word_argument(b, f)) continue
    if (check_gh_argument(b, f)) continue
    check_name(b)
    if (b in WORDED) needword[f] = b
    if (b == "gh") needapi[f] = 1
  }
}

function is_redirection(word) {
  return word ~ /^[0-9]*[<>]/ || word ~ /^&>/
}

function reset_command(f) {
  if (needword[f] != "") emit("runs upstream's " needword[f] " without the argument this file must give it")
  needword[f] = ""
  cmdset[f] = 0; cmdword[f] = ""; wrapf[f] = 0; needapi[f] = 0; ghapi[f] = 0
  skipnext[f] = 0; dbl[f] = 0; nargs[f] = 0; casehead[f] = 0
}

function end_command(f) {
  end_word(f)
  reset_command(f)
}

function end_word(f,    word, b) {
  if (!hasw[f]) return
  word = w[f]
  w[f] = ""; hasw[f] = 0
  used[f] = 1
  if (inpat[f]) {
    if (word == "esac") { if (casedepth[f] > 0) casedepth[f]--; inpat[f] = 0 }
    return
  }
  if (casehead[f]) {
    if (word == "in") { casehead[f] = 0; casedepth[f]++; inpat[f] = 1 }
    return
  }
  if (skipnext[f]) { skipnext[f] = 0; return }
  if (dbl[f]) { if (word == "]]") dbl[f] = 0; return }
  if (is_redirection(word)) {
    if (word ~ /^[0-9]*(<|>|>>|<<<|<>|>[|]|&>|&>>|>&|<&)$/) skipnext[f] = 1
    return
  }
  if (!cmdset[f]) {
    if (word in KEYWORD) return
    if (word == "case") { casehead[f] = 1; return }
    if (word == "esac") { if (casedepth[f] > 0) casedepth[f]--; return }
    if (word ~ /^[A-Za-z_][A-Za-z0-9_]*([[][^]]*[]])?[+]?=/) return
    cmdset[f] = 1
    ncommands++
    b = base(word)
    cmdword[f] = b
    if (b == "[[") dbl[f] = 1
    if (b in WRAP) wrapf[f] = 1
    check_name(b)
    if (b in WORDED) needword[f] = b
    if (b == "gh") needapi[f] = 1
    return
  }
  if (check_word_argument(word, f)) { nargs[f]++; return }
  if (wrapf[f]) {
    # command -v only looks a name up.
    if (cmdword[f] == "command" && nargs[f] == 0 && (word == "-v" || word == "-V")) wrapf[f] = 0
    else check_tokens(word, f)
  } else {
    check_gh_argument(word, f)
  }
  nargs[f]++
}

# Contexts: c a command list, b a backtick substitution, d a double-quoted
# string, p a ${ } expansion, a arithmetic, r an array literal, h and q a
# here-document with and without expansion.
function push(what, f) {
  depth++
  ctx[depth] = what
  made_by[depth] = ""
  opened[depth] = lineno
  acount[depth] = 0
  if (what == "c" || what == "b") {
    cf[depth] = depth
    w[depth] = ""; hasw[depth] = 0; used[depth] = 0
    casedepth[depth] = 0; inpat[depth] = 0
    reset_command(depth)
  } else {
    cf[depth] = f
  }
}

function add(f, text) {
  w[f] = w[f] text
  hasw[f] = 1
}

# The here-documents a line opened start after it, the first one on top.
function start_heredocs(f,    k) {
  for (k = nhere; k >= 1; k--) {
    push(here_quoted[k] ? "q" : "h", f)
    hdelim[depth] = here_delim[k]
    hstrip[depth] = here_strip[k]
  }
  nhere = 0
}

# in_double_quotes <k>: whether the context at depth k, read through the
# parameter expansions it is nested in, is a double-quoted string.
function in_double_quotes(k) {
  while (k >= 1 && ctx[k] == "p") k--
  return k >= 1 && ctx[k] == "d"
}

function scan(    n, i, c, c2, c3, f, top, j, k, rest, line, text, quoted, strip, delim, named) {
  n = length(src)
  depth = 0
  lineno = 1
  ncommands = 0
  nhere = 0
  push("c", 0)
  i = 1
  while (i <= n) {
    c = substr(src, i, 1)
    top = ctx[depth]
    f = cf[depth]

    # A here-document: its last line, or text in which only $( ) and
    # backticks run anything.
    if (top == "h" || top == "q") {
      if (i == 1 || substr(src, i - 1, 1) == NL) {
        rest = substr(src, i)
        j = index(rest, NL)
        line = (j > 0) ? substr(rest, 1, j - 1) : rest
        if (hstrip[depth]) sub(/^\t+/, "", line)
        if (line == hdelim[depth]) {
          i += (j > 0) ? j : length(rest)
          lineno++
          depth--
          continue
        }
      }
      if (c == NL) { lineno++; i++; continue }
      if (top == "q") { i++; continue }
      if (c == "\\") { if (substr(src, i + 1, 1) == NL) lineno++; i += 2; continue }
      if (c != "$" && c != BT) { i++; continue }
    }

    if (c == "\\" && top != "a") {
      c2 = substr(src, i + 1, 1)
      if (c2 == NL) lineno++
      else if (top != "r") add(f, c2)
      i += 2
      continue
    }

    if (c == "$") {
      c2 = substr(src, i + 1, 1)
      c3 = substr(src, i + 2, 1)
      named = (top != "r" && top != "h")
      if (c2 == "(" && c3 == "(") { if (named) hasw[f] = 1; push("a", f); i += 3; continue }
      if (c2 == "(") { if (named) hasw[f] = 1; push("c", f); made_by[depth] = "$("; i += 2; continue }
      if (c2 == "{") {
        if (top == "h") { i++; continue }
        if (named) add(f, "${")
        push("p", f)
        i += 2
        continue
      }
      if (c2 == SQ && top != "d" && top != "h") {
        # $'...' ends at the first quote that no backslash escapes.
        j = i + 2
        text = ""
        while (j <= n) {
          c3 = substr(src, j, 1)
          if (c3 == "\\") { text = text substr(src, j, 2); j += 2; continue }
          if (c3 == SQ) break
          if (c3 == NL) lineno++
          text = text c3
          j++
        }
        if (named) add(f, text)
        i = j + 1
        continue
      }
      if (named) add(f, "$")
      i++
      continue
    }

    if (c == BT) {
      for (k = depth; k >= 1; k--) if (ctx[k] == "b") break
      if (k >= 1) {
        end_command(cf[depth])
        depth = k - 1
      } else {
        if (top != "r" && top != "h") hasw[f] = 1
        push("b", f)
      }
      i++
      continue
    }

    if (top == "h") { i++; continue }

    if (top == "d") {
      if (c == DQ) depth--
      else { if (c == NL) lineno++; add(f, c) }
      i++
      continue
    }

    if (top == "p") {
      if (c == "}") { add(f, "}"); depth-- }
      else if (c == DQ) push("d", f)
      else if (c == SQ && !in_double_quotes(depth - 1)) {
        # Outside double quotes a single quote in an expansion quotes up to the
        # next one, as in ${name#'{x}'}: a } in it does not end the expansion,
        # and nothing in it runs. Inside double quotes it is an ordinary
        # character, and a substitution after it still runs.
        rest = substr(src, i + 1)
        j = index(rest, SQ)
        if (j == 0) { push("s", f); break }
        text = substr(rest, 1, j - 1)
        lineno += gsub(/\n/, NL, text)
        add(f, text)
        i += j + 1
        continue
      }
      else { if (c == NL) lineno++; add(f, c) }
      i++
      continue
    }

    if (top == "a") {
      if (c == NL) lineno++
      else if (c == "(") acount[depth]++
      else if (c == ")") {
        if (acount[depth] > 0) acount[depth]--
        else { if (substr(src, i + 1, 1) == ")") i++; depth-- }
      }
      i++
      continue
    }

    # From here on: a command list, or an array literal.
    if (c == SQ) {
      rest = substr(src, i + 1)
      j = index(rest, SQ)
      if (j == 0) { push("s", f); break }
      text = substr(rest, 1, j - 1)
      lineno += gsub(/\n/, NL, text)
      if (top != "r") add(f, text)
      i += j + 1
      continue
    }
    if (c == DQ) {
      if (top != "r") hasw[f] = 1
      push("d", f)
      i++
      continue
    }
    if (c == "#" && !hasw[f]) {
      rest = substr(src, i)
      j = index(rest, NL)
      i += (j > 0) ? j - 1 : length(rest)
      continue
    }

    if (top == "r") {
      if (c == NL) {
        lineno++
        if (nhere > 0) { i++; start_heredocs(f); continue }
      } else if (c == ")") depth--
      i++
      continue
    }

    # Inside [[ ]] only blanks end a word: ( ) | & < > are operators there.
    if (dbl[f] && c != " " && c != "\t" && c != NL) { add(f, c); i++; continue }

    if (c == " " || c == "\t") { end_word(f); i++; continue }
    if (c == NL) {
      end_command(f)
      lineno++
      i++
      if (nhere > 0) start_heredocs(f)
      continue
    }
    if (c == ";") {
      end_command(f)
      c2 = substr(src, i + 1, 1)
      if (c2 == ";" || c2 == "&") {
        # ;; ;& and ;;& end a case branch: a pattern list follows.
        if (casedepth[f] > 0) inpat[f] = 1
        i++
        if (substr(src, i + 1, 1) == "&") i++
      }
      i++
      continue
    }
    if (c == "&") {
      # &> and >& are redirections, not the end of a command.
      c2 = substr(src, i + 1, 1)
      if (c2 == ">" || (i > 1 && substr(src, i - 1, 1) ~ /[<>]/)) { add(f, c); i++; continue }
      end_command(f)
      i++
      continue
    }
    if (c == "|") {
      if (i > 1 && substr(src, i - 1, 1) == ">") { add(f, c); i++; continue }
      end_command(f)
      i++
      continue
    }
    if (c == "<" || c == ">") {
      if (c == "<" && substr(src, i + 1, 1) == "<" && substr(src, i + 2, 1) != "<") {
        # A here-document: << or <<-, then its delimiter.
        end_word(f)
        j = i + 2
        strip = 0
        if (substr(src, j, 1) == "-") { strip = 1; j++ }
        while (substr(src, j, 1) == " " || substr(src, j, 1) == "\t") j++
        quoted = 0
        delim = ""
        while (j <= n) {
          c3 = substr(src, j, 1)
          if (c3 == SQ || c3 == DQ) {
            quoted = 1
            k = index(substr(src, j + 1), c3)
            if (k == 0) break
            delim = delim substr(src, j + 1, k - 1)
            j += k + 1
            continue
          }
          if (c3 == "\\") { quoted = 1; delim = delim substr(src, j + 1, 1); j += 2; continue }
          if (c3 ~ /[ \t\n;|&()<>]/) break
          delim = delim c3
          j++
        }
        # Fed to a shell, the body is code and is read as code.
        if (delim != "" && !(cmdset[f] && (cmdword[f] in SHELLS))) {
          nhere++
          here_delim[nhere] = delim
          here_strip[nhere] = strip
          here_quoted[nhere] = quoted
        }
        i = j
        continue
      }
      if (c == "<" && substr(src, i + 1, 2) == "<<") {
        end_word(f)
        add(f, "<<<")
        end_word(f)
        i += 3
        continue
      }
      if (hasw[f] && w[f] !~ /^[0-9]*[<>&]*$/) end_word(f)
      add(f, c)
      i++
      continue
    }
    if (c == "(") {
      if (inpat[f]) { i++; continue }
      if (!hasw[f] && substr(src, i + 1, 1) == "(") { push("a", f); i += 2; continue }
      if (hasw[f] && w[f] ~ /=$/) { push("r", f); i++; continue }
      end_word(f)
      push("c", f)
      made_by[depth] = "("
      i++
      continue
    }
    if (c == ")") {
      if (inpat[f] && w[f] == "esac") end_word(f)
      if (inpat[f] && casedepth[f] > 0) {
        # The end of a case pattern list: commands follow.
        w[f] = ""; hasw[f] = 0
        inpat[f] = 0
        reset_command(f)
        i++
        continue
      }
      end_command(f)
      if (depth > 1) {
        k = (made_by[depth] == "(" && !used[depth])
        depth--
        # name(): what follows is the function's body, not its arguments.
        if (k) reset_command(cf[depth])
      }
      i++
      continue
    }
    add(f, c)
    i++
  }
  if (ctx[depth] == "c" || ctx[depth] == "b") end_command(cf[depth])
  if (depth != 1) printf "lost\t%d\t%s\n", opened[depth], NAME[ctx[depth]]
  else if (nhere > 0) printf "lost\t%d\t%s\n", lineno, NAME["h"]
  printf "commands\t%d\n", ncommands
}
AWK

# findings <file> <shown name> [<allowed upstream commands> [fragment]]: one
# line per problem, nothing when the file is clean. A fragment is a piece of a
# script: its findings quote the line instead of numbering it, and it may hold
# no command at all.
findings() {
  local file=$1 shown=$2 allowed=${3-} fragment=${4-} kind line what
  # Reading other machines. The awk call below reads DIRECT, so this copy of
  # it is what one file is held to: every program of REMOTE, less those the
  # fleet view's caller may run. The gate alone is admitted its views.
  local DIRECT=$DIRECT program
  for program in $REMOTE; do
    if [ "$shown" = "$FLEET_CALLER" ]; then
      case " $FLEET_CALLER_REMOTE " in *" $program "*) continue ;; esac
    fi
    DIRECT="$DIRECT $program"
  done
  [ "$shown" != "$FLEET_GATE" ] || allowed="$allowed $FLEET_GATE_READS"
  [ "$shown" != "$CLOSER" ] || allowed="$allowed $CLOSER_COMMANDS"
  [ "$shown" != "$MESSAGES" ] || allowed="$allowed $MESSAGES_RUNS"
  while IFS=$'\t' read -r kind line what; do
    case $kind in
      flag)
        if [ -n "$fragment" ]; then
          printf '%s: %s, in: %s\n' "$shown" "$what" "$(sed -n "${line}p" "$file" | sed 's/^[[:space:]]*//')"
        else
          printf '%s:%s: %s\n' "$shown" "$line" "$what"
        fi
        ;;
      lost)
        printf '%s: the scan cannot follow it past the %s opened at line %s, so it proves nothing about it\n' \
          "$shown" "$what" "$line"
        ;;
      commands)
        [ "$line" != 0 ] || [ -n "$fragment" ] ||
          printf '%s: the scan read no command in it, so it proves nothing about it\n' "$shown"
        ;;
    esac
  done < <(awk -v forbidden="$PIPELINE $HARNESSES $FORGES $DIRECT" -v wrappers="$WRAPPERS" \
    -v shells="$SHELLS" -v allowed="$allowed" -f "$SCAN" "$file")
}

# is_shell <file>: named *.sh, or its first line names sh or bash.
is_shell() {
  local first=''
  case $1 in *.sh) return 0 ;; esac
  IFS= read -r first < "$1" 2>/dev/null || true
  case $first in
    '#!'*/sh | '#!'*/bash | '#!'*' sh' | '#!'*' bash') return 0 ;;
    '#!'*/sh' '* | '#!'*/bash' '* | '#!'*' sh '* | '#!'*' bash '*) return 0 ;;
  esac
  return 1
}

# script_findings <repo>: the findings in every file under nexus/bin/ and
# nexus/hooks/. Sets COUNT to the number of files read.
script_findings() {
  local repo=$1 dir file
  COUNT=0
  for dir in "$repo/nexus/bin" "$repo/nexus/hooks"; do
    for file in "$dir"/*; do
      [ -f "$file" ] || continue
      COUNT=$((COUNT + 1))
      findings "$file" "${file#"$repo"/}" "$UPSTREAM_COMMANDS"
    done
  done
}

# added_line_findings <repo> <base>: the findings in the lines the working
# tree adds to the shell scripts of <base>. Sets COUNT to the number of
# scripts that gained a line.
added_line_findings() {
  local repo=$1 base=$2 path added=$TMP_ROOT/added.sh
  COUNT=0
  while IFS= read -r path; do
    [ -n "$path" ] && [ -f "$repo/$path" ] || continue
    is_shell "$repo/$path" || continue
    git -C "$repo" diff --no-color --no-ext-diff --no-textconv -U0 "$base" -- "$path" |
      sed -n -e '/^+++ /d' -e 's/^+//p' > "$added"
    [ -s "$added" ] || continue
    COUNT=$((COUNT + 1))
    findings "$added" "$path, a line Nexus adds" "$UPSTREAM_COMMANDS" fragment
  done < <(git -C "$repo" -c core.quotePath=false diff --no-renames --no-ext-diff --name-only \
    --diff-filter=M "$base" -- . ':(exclude)nexus')
}

# workflow_findings <workflow file> <shown name>: the findings in its run
# steps, and each action it uses that is not on WORKFLOW_ACTIONS.
workflow_findings() {
  local file=$1 shown=$2 doc=$TMP_ROOT/workflow.json step=$TMP_ROOT/step.sh action count i label
  if ! ruby -ryaml -rjson -e 'puts JSON.generate(YAML.load_file(ARGV[0]))' "$file" > "$doc" 2>/dev/null ||
    ! jq -e '.jobs | type == "object"' "$doc" > /dev/null 2>&1; then
    printf '%s: it does not parse as a workflow with jobs, so nothing is known about it\n' "$shown"
    return 0
  fi
  while IFS= read -r action; do
    [ -n "$action" ] || continue
    case " $WORKFLOW_ACTIONS " in
      *" ${action%%@*} "*) ;;
      *) printf '%s: uses %s, an action that is not on WORKFLOW_ACTIONS\n' "$shown" "$action" ;;
    esac
  done < <(jq -r '.jobs[] | (.uses // empty), (.steps // [] | .[] | .uses // empty) | strings' "$doc")
  count=$(jq '[.jobs[] | .steps // [] | .[] | select(has("run"))] | length' "$doc")
  i=0
  while [ "$i" -lt "$count" ]; do
    jq -r --argjson i "$i" '[.jobs[] | .steps // [] | .[] | select(has("run"))][$i].run | tostring' "$doc" > "$step"
    label=$(jq -r --argjson i "$i" '[.jobs | to_entries[] | .key as $job | .value.steps // [] | .[]
      | select(has("run")) | "job \($job), step \(.id // .name // "without a name")"][$i]' "$doc")
    findings "$step" "$shown, $label" "$WORKFLOW_UPSTREAM_COMMANDS" fragment
    i=$((i + 1))
  done
}

# added_workflow_findings <repo> <base>: workflow_findings for every workflow
# the working tree adds to <base>. Sets COUNT to their number.
added_workflow_findings() {
  local repo=$1 base=$2 path
  COUNT=0
  while IFS= read -r path; do
    [ -n "$path" ] && [ -f "$repo/$path" ] || continue
    COUNT=$((COUNT + 1))
    workflow_findings "$repo/$path" "$path"
  done < <(git -C "$repo" -c core.quotePath=false diff --no-renames --no-ext-diff --name-only \
    --diff-filter=A "$base" -- .github/workflows)
}

# join_findings: its input as one line, findings separated by "; ".
join_findings() {
  awk 'NR > 1 { printf "; " } { printf "%s", $0 } END { if (NR) print "" }'
}

# --- the repository ---------------------------------------------------------------

script_findings "$ROOT" > "$TMP_ROOT/found"
FOUND=$(join_findings < "$TMP_ROOT/found")
NAME="no script under nexus/bin/ or nexus/hooks/ starts a review, a pipeline run, a worker or a model"
if [ "$COUNT" -lt 2 ]; then
  not_ok "$NAME" "found only $COUNT files"
elif [ -n "$FOUND" ]; then
  not_ok "$NAME" "$FOUND"
else
  ok "$NAME ($COUNT files)"
fi

BASE=
if parity_original_base "$ROOT"; then
  BASE=$PARITY_BASE
fi

NAME="no line Nexus adds to an upstream script starts one either"
if [ -z "$BASE" ]; then
  not_ok "$NAME" "$PARITY_REASON"
else
  added_line_findings "$ROOT" "$BASE" > "$TMP_ROOT/found"
  FOUND=$(join_findings < "$TMP_ROOT/found")
  if [ -n "$FOUND" ]; then
    not_ok "$NAME" "$FOUND"
  else
    ok "$NAME ($COUNT scripts)"
  fi
fi

NAME="no workflow Nexus adds starts one: its run steps start none, and it uses only listed actions"
if [ -z "$BASE" ]; then
  not_ok "$NAME" "$PARITY_REASON"
elif ! command -v ruby > /dev/null 2>&1 || ! command -v jq > /dev/null 2>&1; then
  not_ok "$NAME" "ruby and jq are required to read the workflows as YAML"
else
  added_workflow_findings "$ROOT" "$BASE" > "$TMP_ROOT/found"
  FOUND=$(join_findings < "$TMP_ROOT/found")
  if [ -n "$FOUND" ]; then
    not_ok "$NAME" "$FOUND"
  else
    ok "$NAME ($COUNT workflows)"
  fi
fi

# --- the scan on fixtures -----------------------------------------------------------

# marks <case> <allowed upstream commands> [cannot-follow], with a script on
# standard input: the scan flags exactly the lines that end with "# flag", and
# follows the script to its end. A fixture the scan loses its place in proves
# nothing about the lines after that place, so it fails the case. A case that
# is about such a script says so with cannot-follow, and then fails when the
# scan does follow it. A fixture in which the scan reads no command at all
# proves nothing about any line, so it fails the case too, as such a file
# fails under nexus/bin/.
marks() {
  local name=$1 allowed=$2 expect=${3-} file=$TMP_ROOT/fixture.sh want got found lost none
  cat > "$file"
  case $expect in
    '' | cannot-follow) ;;
    *)
      not_ok "$name" "marks takes cannot-follow or nothing as its third argument, not '$expect'"
      return
      ;;
  esac
  if ! "$BASH" -n "$file" 2> /dev/null; then
    not_ok "$name" "the fixture is not valid shell"
    return
  fi
  found=$(findings "$file" fixture "$allowed")
  want=$(grep -n ' # flag$' "$file" | cut -d : -f 1 | tr '\n' ' ')
  got=$(printf '%s\n' "$found" | sed -n 's/^fixture:\([0-9][0-9]*\): .*/\1/p' | sort -n -u | tr '\n' ' ')
  lost=$(printf '%s\n' "$found" | grep -e '^fixture: the scan cannot follow it ' || true)
  none=$(printf '%s\n' "$found" | grep -e '^fixture: the scan read no command in it' || true)
  if [ "$got" != "$want" ]; then
    not_ok "$name" "flagged lines [ $got], expected [ $want]: $(printf '%s\n' "$found" | join_findings)"
  elif [ -n "$none" ]; then
    not_ok "$name" "the scan read no command in the fixture, so the case proves nothing: $(printf '%s\n' "$found" | join_findings)"
  elif [ -z "$expect" ] && [ -n "$lost" ]; then
    not_ok "$name" "the scan lost its place in the fixture, so the case proves nothing past it: $(printf '%s\n' "$lost" | join_findings)"
  elif [ -n "$expect" ] && [ -z "$lost" ]; then
    not_ok "$name" "the case expects a fixture the scan cannot follow, and the scan followed it to its end"
  else
    ok "$name"
  fi
}

marks "a direct call is flagged: the pipeline, a harness, the launcher, an upstream command, a network program" '' <<'FIXTURE'
#!/usr/bin/env bash
no-mistakes axi run --skip pr,ci # flag
claude -p "review this change" # flag
codex exec "summarise" # flag
nexus start # flag
bin/fm-spawn.sh task --mode no-mistakes # flag
bin/fm-promote.sh task # flag
curl -s https://example.invalid/v1/messages # flag
python3 -c 'print(1)' # flag
glab mr create # flag
FIXTURE

marks "a call is flagged wherever the shell runs one: substitution, pipeline, subshell, group, condition, loop, case branch, function body" '' <<'FIXTURE'
#!/usr/bin/env bash
out=$(codex exec "summarise") # flag
out=`claude -p x` # flag
echo "the answer is $(claude -p x)" # flag
echo "${x:-'$(claude -p hi)'}" # flag
printf '%s' "$prompt" | claude -p # flag
( cd "$copy" && no-mistakes axi run ) # flag
{ claude -p x; } # flag
true && claude -p x || true # flag
if ! no-mistakes daemon status > /dev/null 2>&1; then :; fi # flag
while claude -p x; do :; done # flag
! claude -p x # flag
case $mode in strict) claude -p x ;; esac # flag
case $mode in
  low) : ;;
  *) pi --print x ;; # flag
esac
value=$(case $mode in (high) kimi run ;; esac) # flag
review() { claude -p x; } # flag
FIXTURE

marks "a call by path, by default value, after assignments or beside a redirection is flagged" '' <<'FIXTURE'
#!/usr/bin/env bash
"$HOME/.local/bin/claude" -p x # flag
/opt/tools/bin/no-mistakes axi status # flag
"${REVIEWER:-claude}" -p x # flag
${REVIEWER:-'claude'} -p x # flag
"$ROOT/bin/fm-spawn.sh" task # flag
"$BIN_DIR/nexus" start # flag
LANG=C TERM=dumb claude -p x # flag
2> /dev/null claude -p x # flag
claude> out.txt -p x # flag
FIXTURE

marks "a call behind a command that runs its arguments is flagged" '' <<'FIXTURE'
#!/usr/bin/env bash
timeout 60 claude -p x # flag
env MODE=fast claude -p x # flag
nohup claude -p x & # flag
xargs -n 1 claude -p < list.txt # flag
bash -c 'claude -p x' # flag
eval "no-mistakes axi run" # flag
trap 'claude -p bye' EXIT # flag
tmux new-window "claude --continue" # flag
ssh build-host 'codex exec x' # flag
find . -name '*.md' -exec claude -p {} + # flag
exec codex # flag
FIXTURE

marks "gh is flagged for anything but gh api, and gh api for a review request or a run start" '' <<'FIXTURE'
#!/usr/bin/env bash
gh pr create --title x # flag
gh pr review 12 --approve # flag
gh workflow run ci.yml # flag
exec gh pr merge 12 # flag
gh api graphql -f query=x # flag
gh api --method POST "repos/$slug/pulls/$number/requested_reviewers" -f 'reviewers[]=someone' # flag
gh api --method POST "repos/$slug/actions/workflows/ci.yml/dispatches" -f ref=main # flag
gh api --method POST "repos/$slug/actions/runs/$run/rerun" # flag
FIXTURE

marks "a substitution inside a here-document, and a here-document fed to a shell, are flagged" '' <<'FIXTURE'
#!/usr/bin/env bash
cat <<EOF
$(claude -p inside) # flag
EOF
bash <<EOF
claude -p fed-to-a-shell # flag
EOF
FIXTURE

marks "a name that is not a command passes: comment, message, comparison, case pattern, list, lookup, here-document text, assignment, sourced library, jq program, arithmetic" '' <<'FIXTURE'
#!/usr/bin/env bash
name=${name#'{QUALITY}'}
echo ${note:-'$(claude -p not-run)'}
# claude -p in a comment
echo "run claude -p yourself" # then claude
printf 'claude\n'
[ "$MODE" != no-mistakes ] || exit 0
[[ $harness =~ ^(claude|codex)$ ]] && echo known
mode=no-mistakes
label="no-mistakes"
: "${MODE:=no-mistakes}"
harness=${1:-claude}
harnesses=(claude codex)
case $harness in claude | codex) echo known ;; pi) echo pi ;; esac
case $harness in
  claude | codex) echo known ;;
  (pi) echo pi ;;
esac
for harness in claude codex pi; do echo "$harness"; done
command -v claude > /dev/null 2>&1
command -v -- "$harness"
type claude
cat <<EOF
usage: thing
       nexus <name>
       claude is one harness
EOF
cat <<'EOF'
$(claude -p not-run)
EOF
cat <<-EOF
	claude in a tab-stripped body
	EOF
. "$ROOT/bin/fm-ff-lib.sh"
source "$ROOT/bin/fm-backend.sh"
jq -r '
  def known: if .claude then "x" else "y" end;
  .[] | claude
' file.json
grep -c claude file.txt
git -C "$dir" grep -l -F -e claude "$tree" -- . ':(exclude)nexus/'
gh api --method GET "repos/$slug/pulls" -f state=open
GH_PROMPT_DISABLED=1 gh api "repos/$slug/compare/a...b"
if gh api "repos/$slug" > /dev/null; then :; fi
exec "$harness" "$@"
"$BASH" "$QUALITY" resolve
"$ROOT/nexus/bin/nexus-quality.sh" resolve
trap 'rm -rf "$TMP"' EXIT
total=$((pi * 2))
(( pi > 3 )) && echo big
while IFS= read -r line; do :; done <<< "claude"
printf '%s\n' "$text" |
  sed 's/claude//'
FIXTURE

marks "an upstream command passes only when it is listed" 'fm-install-shellcheck.sh' <<'FIXTURE'
#!/usr/bin/env bash
bin/fm-install-shellcheck.sh "$tools"
bin/fm-install-actionlint.sh "$tools" # flag
FIXTURE

# Valid shell the scan cannot follow: it reads the shift in an array subscript
# as the start of a here-document. The scan says so, which is what keeps a
# real file of that shape from passing unread, and a fixture of that shape
# passes only in a case that names it.
marks "a fixture the scan cannot follow passes only when the case says it is one: a shift in an array subscript" '' cannot-follow <<'FIXTURE'
#!/usr/bin/env bash
claude -p "before the lost place" # flag
slots[1<<2]=taken
echo "the scan reads nothing from here on"
FIXTURE

# The helper's own verdicts on fixtures it must fail, read back. Each runs in
# a subshell, so the failure it counts there is not counted here.
printf '#!/usr/bin/env bash\nslots[1<<2]=taken\necho "claude is only quoted here"\n' > "$TMP_ROOT/lost.sh"
VERDICT=$( (marks probe '' < "$TMP_ROOT/lost.sh") 2>&1)
case $VERDICT in
  "not ok - probe: the scan lost its place in the fixture"*"cannot follow it past the here-document"*)
    ok "the fixture helper fails a fixture in which the scan loses its place" ;;
  *) not_ok "the fixture helper fails a fixture in which the scan loses its place" "${VERDICT:-no verdict}" ;;
esac
printf '#!/usr/bin/env bash\necho "claude is only quoted here"\n' > "$TMP_ROOT/followed.sh"
VERDICT=$( (marks probe '' cannot-follow < "$TMP_ROOT/followed.sh") 2>&1)
case $VERDICT in
  "not ok - probe: the case expects a fixture the scan cannot follow"*)
    ok "the fixture helper fails a case that expects a lost place when the scan follows the fixture" ;;
  *) not_ok "the fixture helper fails a case that expects a lost place when the scan follows the fixture" "${VERDICT:-no verdict}" ;;
esac

# A fixture of valid shell in which the scan reads no command: a comment, an
# assignment and a case with nothing in its branch. Nothing is flagged in it
# and nothing was expected to be, so only the count of commands tells it from
# a fixture that passed on its merits.
printf '#!/usr/bin/env bash\n# claude is only named in a comment here\nreviewer="codex is only a value here"\ncase codex in claude) ;; esac\n' \
  > "$TMP_ROOT/nothing.sh"
VERDICT=$( (marks probe '' < "$TMP_ROOT/nothing.sh") 2>&1)
case $VERDICT in
  "not ok - probe: the scan read no command in the fixture"*)
    ok "the fixture helper fails a fixture in which the scan reads no command" ;;
  *) not_ok "the fixture helper fails a fixture in which the scan reads no command" "${VERDICT:-no verdict}" ;;
esac

printf '#!/usr/bin/env bash\necho "a string that never ends\nclaude -p x\n' > "$TMP_ROOT/unread.sh"
FOUND=$(findings "$TMP_ROOT/unread.sh" unread.sh)
case $FOUND in
  *"cannot follow it past the double quote opened at line 2"*) ok "a script the scan cannot follow fails instead of passing unread" ;;
  *) not_ok "a script the scan cannot follow fails instead of passing unread" "${FOUND:-no finding}" ;;
esac
printf '# nothing but a comment\n' > "$TMP_ROOT/empty.sh"
FOUND=$(findings "$TMP_ROOT/empty.sh" empty.sh)
case $FOUND in
  *"read no command"*) ok "a script in which the scan reads no command fails" ;;
  *) not_ok "a script in which the scan reads no command fails" "${FOUND:-no finding}" ;;
esac

# A repository whose second commit is a Nexus commit: it adds a line to an
# upstream script and a workflow.
fx_git() {
  git -c user.name=fixture -c user.email=fixture@example.invalid -c init.defaultBranch=main "$@"
}
REPO=$TMP_ROOT/repo
mkdir -p "$REPO/bin" "$REPO/.github/workflows"
printf '#!/usr/bin/env bash\necho upstream\n' > "$REPO/bin/tool.sh"
printf 'name: Upstream\non: push\njobs:\n  test:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: claude -p upstream-owns-this\n' \
  > "$REPO/.github/workflows/ci.yml"
fx_git -C "$REPO" init -q
fx_git -C "$REPO" add -A
fx_git -C "$REPO" commit -q -m upstream
mkdir -p "$REPO/nexus"
printf 'Nexus\n' > "$REPO/nexus/README.md"
# shellcheck disable=SC2016 # Fixture text: the variable belongs to the fixture script.
printf '[ ! -f "$DIR/../nexus/bin/nexus-thing.sh" ] || "$DIR/../nexus/bin/nexus-thing.sh" --task "$ID" || exit 1 # nexus:IP9\n' \
  >> "$REPO/bin/tool.sh"
cat > "$REPO/.github/workflows/nexus-check.yml" <<'FIXTURE'
name: Nexus check
on: pull_request
jobs:
  check:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@0000000000000000000000000000000000000000
      - id: tools
        run: bin/fm-install-shellcheck.sh "$RUNNER_TEMP/tools"
      - id: tests
        run: |
          for test in nexus/tests/*.test.sh; do
            bash "$test"
          done
FIXTURE
fx_git -C "$REPO" add -A
fx_git -C "$REPO" commit -q -m nexus

if ! parity_original_base "$REPO"; then
  not_ok "the fixture repository has an original commit" "$PARITY_REASON"
else
  FOUND=$(added_line_findings "$REPO" "$PARITY_BASE"; added_workflow_findings "$REPO" "$PARITY_BASE")
  if [ -z "$FOUND" ]; then
    ok "a hook line and a workflow that start nothing pass, and upstream's own workflow is not read"
  else
    not_ok "a hook line and a workflow that start nothing pass, and upstream's own workflow is not read" \
      "$(printf '%s\n' "$FOUND" | join_findings)"
  fi

  printf 'claude -p "a second opinion" || true # nexus:IP9\n' >> "$REPO/bin/tool.sh"
  FOUND=$(added_line_findings "$REPO" "$PARITY_BASE")
  case $FOUND in
    *"bin/tool.sh, a line Nexus adds: runs claude, in: claude -p"*)
      ok "a line added to an upstream script that runs a harness is flagged, with the line" ;;
    *) not_ok "a line added to an upstream script that runs a harness is flagged, with the line" "${FOUND:-no finding}" ;;
  esac

  cat >> "$REPO/.github/workflows/nexus-check.yml" <<'FIXTURE'
      - uses: example/review-action@1111111111111111111111111111111111111111
      - id: opinion
        run: |
          claude -p "review the pull request"
  review:
    uses: example/workflows/.github/workflows/review.yml@2222222222222222222222222222222222222222
FIXTURE
  FOUND=$(added_workflow_findings "$REPO" "$PARITY_BASE")
  case $FOUND in
    *"uses example/review-action@"*"job check, step opinion: runs claude"*"uses example/workflows/"* | \
      *"uses example/review-action@"*"uses example/workflows/"*"job check, step opinion: runs claude"*)
      ok "a workflow step that runs a harness, an unlisted action and a called workflow are flagged" ;;
    *) not_ok "a workflow step that runs a harness, an unlisted action and a called workflow are flagged" "${FOUND:-no finding}" ;;
  esac

  printf 'jobs: [\n' > "$REPO/.github/workflows/nexus-check.yml"
  FOUND=$(added_workflow_findings "$REPO" "$PARITY_BASE")
  case $FOUND in
    *"does not parse as a workflow"*) ok "a workflow that cannot be read fails instead of passing unread" ;;
    *) not_ok "a workflow that cannot be read fails instead of passing unread" "${FOUND:-no finding}" ;;
  esac
fi

# --- reading other machines -----------------------------------------------------------

# marks_as <case> <path>, with a script on standard input: the scan, reading
# it as the file at that path, flags exactly the lines that end with "# flag",
# and follows the fixture to its end.
marks_as() {
  local name=$1 shown=$2 file=$TMP_ROOT/fleet-fixture.sh found want got other
  cat > "$file"
  if ! "$BASH" -n "$file" 2> /dev/null; then
    not_ok "$name" "the fixture is not valid shell"
    return
  fi
  found=$(findings "$file" "$shown" "$UPSTREAM_COMMANDS")
  want=$(grep -n ' # flag$' "$file" | cut -d : -f 1 | tr '\n' ' ')
  got=$(printf '%s\n' "$found" | sed -n "s|^$shown:\([0-9][0-9]*\): .*|\1|p" | sort -n -u | tr '\n' ' ')
  other=$(printf '%s\n' "$found" | grep -v "^$shown:[0-9][0-9]*: " | grep -v '^$' || true)
  if [ -n "$other" ]; then
    not_ok "$name" "the scan did not read the fixture through: $(printf '%s\n' "$other" | join_findings)"
  elif [ "$got" = "$want" ]; then
    ok "$name"
  else
    not_ok "$name" "flagged lines [ $got], expected [ $want]: $(printf '%s\n' "$found" | join_findings)"
  fi
}

# The fixture of each file, as that file writes its calls.
gate_fixture() {
  cat << 'FIXTURE'
#!/usr/bin/env bash
. "$HOME_DIR/bin/fm-timeout-lib.sh"
"$HOME_DIR/bin/fm-inbox.sh" status
"$HOME_DIR/bin/fm-inbox.sh" ready < /dev/null 2> /dev/null
"$HOME_DIR/bin/fm-fleet-snapshot.sh" --contribution-input
out=$(fm_run_timed 20 env -i "PATH=$GATE_PATH" "FM_HOME=$HOME_DIR" "$HOME_DIR/bin/fm-inbox.sh" status)
out=$(
  {
    fm_run_timed "$VIEW_SECONDS" env -i "PATH=$GATE_PATH" "HOME=$GATE_HOME" "FM_HOME=$HOME_DIR" \
      "$HOME_DIR/bin/fm-fleet-snapshot.sh" --contribution-input < /dev/null 2> /dev/null
    printf '\n[rc=%s]' "$?"
  } | head -c 100
)
FIXTURE
}

caller_fixture() {
  cat << 'FIXTURE'
#!/usr/bin/env bash
. "$CODE_ROOT/bin/fm-timeout-lib.sh"
ssh -T -o BatchMode=yes -- "$alias" "$REQUEST_WORD" "$home" < /dev/null
fm_run_timed "$TOTAL_SECONDS" ssh -T -o BatchMode=yes -- "$alias" "$REQUEST_WORD" "$home" < /dev/null 2>&7
fm_run_timed "$TOTAL_SECONDS" env -i "HOME=$HOME" "$BASH" "$GATE" "$home" < /dev/null
FIXTURE
}

gate_fixture | marks_as "the fleet gate may run upstream's three read-only views, each with its one argument, bounded or not" "$FLEET_GATE"
caller_fixture | marks_as "the fleet view's caller may run ssh, bounded or not, and the gate" "$FLEET_CALLER"

marks_as "the fleet gate is still flagged for anything else: another argument, none, a variable, another upstream command, a harness, the pipeline, a network program" \
  "$FLEET_GATE" << 'FIXTURE'
#!/usr/bin/env bash
"$HOME_DIR/bin/fm-inbox.sh" status
"$HOME_DIR/bin/fm-inbox.sh" note "from another machine" # flag
"$HOME_DIR/bin/fm-inbox.sh" receipts --all-pending # flag
"$HOME_DIR/bin/fm-inbox.sh" drain --ack "$id" # flag
"$HOME_DIR/bin/fm-inbox.sh" "$verb" # flag
"$HOME_DIR/bin/fm-inbox.sh" "$(pick)" # flag
"$HOME_DIR/bin/fm-inbox.sh" # flag
"$HOME_DIR/bin/fm-inbox.sh" --json status # flag
"$HOME_DIR/bin/fm-fleet-snapshot.sh" --json # flag
"$HOME_DIR/bin/fm-fleet-snapshot.sh" # flag
"$HOME_DIR/bin/fm-fleet-snapshot.sh" status # flag
fm_run_timed 20 env -i "FM_HOME=$HOME_DIR" "$HOME_DIR/bin/fm-inbox.sh" note hello # flag
bash -c "$HOME_DIR/bin/fm-inbox.sh note" # flag
"$HOME_DIR/bin/fm-send.sh" fm-task 'do this' # flag
"$HOME_DIR/bin/fm-spawn.sh" task # flag
"$HOME_DIR/bin/fm-crew-state.sh" task # flag
claude -p "summarise the fleet" # flag
no-mistakes axi run # flag
curl -s https://example.invalid/fleet # flag
ssh other-host true # flag
scp file other-host: # flag
FIXTURE

marks_as "the fleet view's caller is still flagged for anything else: an upstream command, a harness behind ssh, the pipeline, another network program" \
  "$FLEET_CALLER" << 'FIXTURE'
#!/usr/bin/env bash
ssh -T -o BatchMode=yes -- "$alias" "$REQUEST_WORD" "$home"
ssh "$alias" 'claude -p "what is waiting"' # flag
ssh "$alias" bin/fm-send.sh fm-task hello # flag
ssh "$alias" "bin/fm-inbox.sh note hello" # flag
ssh "$alias" bin/fm-inbox.sh status # flag
fm_run_timed 20 ssh "$alias" no-mistakes axi run # flag
"$CODE_ROOT/bin/fm-inbox.sh" status # flag
"$CODE_ROOT/bin/fm-inbox.sh" note hello # flag
"$CODE_ROOT/bin/fm-send.sh" fm-task hello # flag
claude -p "summarise the fleet" # flag
no-mistakes axi status # flag
curl -s https://example.invalid/fleet # flag
scp "$alias:state/x.status" . # flag
rsync -a "$alias:data/" data/ # flag
sftp "$alias" # flag
FIXTURE

# What each fleet file may run, written in any other file, is flagged line
# for line: the allowance is the path's, not the command's.
# shellcheck disable=SC2016 # The sed addresses name the fixture's variables, not this script's.
gate_fixture_flagged() {  # the gate's fixture, each call of an upstream view marked
  gate_fixture | sed -e '/^"\$HOME_DIR\/bin\/fm-/s/$/ # flag/' -e '/^out=\$(fm_run_timed/s/$/ # flag/' \
    -e '/--contribution-input < \/dev\/null 2> \/dev\/null$/s/$/ # flag/'
}
caller_fixture_flagged() {  # the caller's fixture, each ssh call marked
  caller_fixture | sed -e '/ssh -T/s/$/ # flag/'
}
gate_fixture_flagged | marks_as "what the fleet gate may run is flagged in any other script" nexus/bin/nexus-status.sh
gate_fixture_flagged | marks_as "and in the fleet view's caller" "$FLEET_CALLER"
caller_fixture_flagged | marks_as "what the fleet view's caller may run is flagged in any other script" nexus/bin/nexus-status.sh
caller_fixture_flagged | marks_as "and in the fleet gate" "$FLEET_GATE"

marks_as "the message checks may put their own check on the watcher and take it off, and are flagged for anything else" "$MESSAGES" << 'FIXTURE'
#!/usr/bin/env bash
FM_STATE_OVERRIDE=$FM_HOME/state "$CODE/bin/fm-check-register.sh" nexus-message-checks > /dev/null
"$CODE/bin/fm-check-unregister.sh" nexus-message-checks
"$CODE/bin/fm-check-unregister.sh" nexus-messages # flag
"$CODE/bin/fm-check-register.sh" another-check # flag
"$CODE/bin/fm-check-register.sh" "$ID" # flag
"$CODE/bin/fm-send.sh" fm-task hello # flag
claude -p "sort my messages" # flag
FIXTURE
closer_fixture() {
  cat << 'FIXTURE'
#!/usr/bin/env bash
FM_HOME=$FM_HOME nohup "$BIN/fm-park.sh" run "$id" resume --trigger "$why" </dev/null >/dev/null 2>&1 &
fm_run_timed 15 "$BIN/fm-tasks-axi.sh" show "$id" --full
fm_run_timed 30 "$BIN/fm-pr-check.sh" "$id" "$pr"
FIXTURE
}
closer_fixture | marks_as "the closing of finished workers' windows may run its three upstream commands" "$CLOSER"
closer_fixture | sed '/BIN/s/$/ # flag/' | marks_as "which are flagged in any other script" nexus/bin/nexus-status.sh
marks_as "and it is still flagged for anything else: another argument, a launch, a stop, a steer, a cleanup, a harness, the pipeline" "$CLOSER" << 'FIXTURE'
#!/usr/bin/env bash
"$BIN/fm-park.sh" land "$id" # flag
"$BIN/fm-tasks-axi.sh" add job # flag
"$BIN/fm-spawn.sh" "$id" # flag
"$BIN/fm-control.sh" "$id" exit # flag
"$BIN/fm-send.sh" "$id" hello # flag
"$BIN/fm-teardown.sh" "$id" --force # flag
claude -p x # flag
no-mistakes axi run # flag
FIXTURE

marks_as "a bounded runner's arguments are read as a command in every file" nexus/bin/nexus-status.sh << 'FIXTURE'
#!/usr/bin/env bash
fm_run_timed 20 git -C "$dir" status
fm_run_timed 20 claude -p x # flag
fm_exec_timed 20 5 no-mistakes axi run # flag
FIXTURE

if [ "$FAILURES" -ne 0 ]; then
  printf '%s case(s) failed\n' "$FAILURES"
  exit 1
fi
