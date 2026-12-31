#!/usr/bin/env python3
# nexus_sources.py - what each source of messages is asked, and what its answers hold: Slack, Gmail and Linear.
#
# Used by the message checks. A further source is one more class here and its
# line in SOURCES; everything else, the board included, takes it from there.
# Each has:
#   connection, minutes                   its reading tools, and how often it is
#                                         read when nobody says otherwise
#   send, reply                           what a yes to a draft does there, and
#                                         the names of the parts of its place
#   searches(since, until, rules, cards)  the calls a check makes, word for word
#   read(found, since, until)             the messages in what those calls returned
#   conversation(place)                   the calls that show one conversation
#   lines(texts)                          that conversation as (who and when, words)
#
# The small model that makes the calls decides nothing here. Which messages there
# are, whose they are, when they were written and where their links go is read
# from the answers of the connections themselves, and an answer that does not
# have the form this file knows is an error, never an empty one.
#
# A conversation has a name, its place, which is also what a card says to reply to:
#   slack:<channel>:<thread>   a message of a channel with what is under it
#   slack:<channel>            a direct or group conversation
#   gmail:<thread>             a mail thread
#   linear:<issue>             an issue with its comments
import dataclasses
import datetime
import html
import json
import re
import urllib.parse

from nexus_reader import Connection, Stopped

# The most calls one search may take when its answer comes in pages. Slack's searches take one: they
# start with the oldest message, so the next check goes on where one ended, and a session that turns
# pages pays for everything it already read again with each one.
PAGES = 5
UTC = datetime.timezone.utc


@dataclasses.dataclass
class Search:
    tool: str
    given: dict
    page: str = ""       # the argument that asks for the next page
    finds: str = "all"   # "own": what the owner wrote; "tags": where the owner is named
    pages: list = dataclasses.field(default_factory=list)


@dataclasses.dataclass
class Message:
    ref: str             # what the session calls it by
    place: str
    at: datetime.datetime
    who: str
    where: str
    text: str
    link: str
    is_own: bool = False
    is_to_him: bool = False   # said to the owner alone, in a small group, or by name


@dataclasses.dataclass
class Reading:
    messages: list
    own: list
    until: datetime.datetime
    shown: set           # what the session may call a message, also one that is the owner's own or from before
    strange: int = 0     # messages without the form this file knows, and links that lead elsewhere
    has_more: bool = False


def own_link(link, host):
    """The link when it leads to the source itself, or nothing."""
    try:
        parts = urllib.parse.urlsplit(link)
        is_good = (parts.scheme == "https" and parts.netloc == parts.hostname and len(link) <= 500
                   and (parts.hostname == host or host.startswith(".") and parts.hostname.endswith(host))
                   and re.fullmatch(r"[!-~]+", link))
    except ValueError:
        return ""
    return link if is_good else ""


def from_epoch(seconds):
    return datetime.datetime.fromtimestamp(float(seconds), UTC)


def from_iso(words):
    """A UTC time, with or without parts of a second."""
    whole, _, parts = words.rstrip("Z").partition(".")
    moment = datetime.datetime.strptime(whole, "%Y-%m-%dT%H:%M:%S")
    return moment.replace(tzinfo=UTC, microsecond=int(parts[:6].ljust(6, "0")) if parts else 0)


def iso(moment):
    return moment.strftime("%Y-%m-%dT%H:%M:%SZ")


def section(rules, heading):
    """One part of the owner's rules, from its heading to the next."""
    found = re.search(rf"^## {heading}\n(.*?)(?=^## |\Z)", rules, re.MULTILINE | re.DOTALL)
    return found[1] if found else ""


def quoted(block):
    """What somebody wrote, in an answer of Slack: the lines behind `>`, with names in place of Slack's codes."""
    words = "\n".join(re.sub("^> ?", "", line) for line in block.splitlines() if line.startswith(">"))
    words = re.sub(r"<([@#])\w+\|([^<>|]+)>", r"\1\2", words)
    words = re.sub(r"<(https?:[^<>|]+)\|([^<>]+)>", r"\2 (\1)", words)
    return html.unescape(re.sub(r"<(https?:[^<>|]+)>", r"\1", words))


def as_json(text):
    try:
        found = json.loads(text)
    except ValueError:
        raise Stopped("answer") from None
    if not isinstance(found, dict):
        raise Stopped("answer")
    return found


def match(searches, calls, connection):
    """Gives each search the answers to it, and refuses a session that left one out or got none."""
    for search in searches:
        for call in calls:
            asked = {name: value for name, value in call.given.items() if name != search.page}
            if (call.connection, call.tool, asked) == (connection, search.tool, search.given):
                if call.is_error:
                    raise Stopped("connection")
                search.pages.append(call.text)
        if not search.pages:
            raise Stopped("calls")
    return searches


class Slack:
    id, title, minutes = "slack", "Slack", 5
    connection = Connection(id, "claude_ai_Slack", "mcp.slack.com", (
        "slack_search_public_and_private", "slack_read_thread", "slack_read_channel", "slack_read_user_profile"))
    send, reply = ("Send this reply", "goes out in Slack as you, exactly as shown"), ("channel", "thread")
    ref_words = "its channel ID, a slash and its Message_ts, such as C0123ABCD/1712345678.123456"
    HOST = ".slack.com"
    SEARCH = "slack_search_public_and_private"

    @staticmethod
    def channels(rules):
        """The channels to read although the owner may not be in them, and those to leave out."""
        read = re.findall(r"^\s*[-*] #([\w-]+)", section(rules, "Watched channels"), re.MULTILINE)
        return read, sorted(set(re.findall(r"#([\w-]+)", section(rules, "Ignore"))) - set(read))

    def searches(self, since, until, rules, _cards):
        read, left_out = self.channels(rules)
        # A day that is surely before the first message: Slack counts it in the owner's own time.
        day = f"after:{(since - datetime.timedelta(days=2)).date()}"
        # The same form for each: a small model adds to one of them what only the others have.
        same = {"after": str(int(since.timestamp())), "before": str(int(until.timestamp())), "sort": "timestamp",
                "sort_dir": "asc", "content_types": "messages", "include_context": False}
        found = [Search(self.SEARCH, {**same, "filters": day, "channel_types": "im,mpim"}),
                 Search(self.SEARCH, {**same, "filters": f"mentions:me {day}", "include_bots": True}, finds="tags"),
                 Search(self.SEARCH, {**same, "filters": f"from:me {day}"}, finds="own"),
                 Search(self.SEARCH, {**same, "filters": " ".join([day, *(f"-in:#{name}" for name in left_out)]),
                                      "channel_types": "public_channel,private_channel", "only_my_channels": True})]
        if read:
            found.append(Search(self.SEARCH, {**same, "filters": " ".join([day, *(f"in:#{name}" for name in read)])}))
        return found

    def results(self, text):
        """The messages of one page, each as its lines of the form `Label: value`, its text and whether a program wrote it."""
        page = as_json(text)
        words = page.get("results")
        if not isinstance(words, str):
            raise Stopped("answer")
        blocks = re.split(r"^### ", words, flags=re.MULTILINE)
        said = re.search(r"^## Messages \((\d+) results?\)", blocks[0], re.MULTILINE)
        if len(blocks) - 1 != (int(said[1]) if said else 0) or (not said and re.search(r"Message_ts", words)):
            raise Stopped("answer")
        found = []
        for block in blocks[1:]:
            # What somebody wrote stands behind `>`, so it can never pass for one of Slack's own lines, and a
            # name somebody chose stands before the ID at the end of its line, so it can never pass for that.
            own = dict(line.split(": ", 1) for line in reversed(block.splitlines()) if ": " in line and not line.startswith(">"))
            channel = re.fullmatch(r"(.*?) ?\(ID: (\w+)\)\s*", own.get("Channel", ""))
            author = re.fullmatch(r"(.*?)(?: <[^<>]*>)? ?\(ID: (\w+)\)\s*(\[BOT\])?\s*", own.get("From", ""))
            link = re.search(r"\]\((\S+)\)\s*$", own.get("Permalink", ""))
            if channel and author and re.fullmatch(r"\d+\.\d+", own.get("Message_ts", "")):
                found.append((channel, author, own["Message_ts"], link[1] if link else "", quoted(block), bool(author[3])))
        # One strange message is counted; an answer of nothing else has another form than this file knows.
        if len(blocks) > 1 and not found:
            raise Stopped("answer")
        return found, len(blocks) - 1 - len(found), "cursor" in str(page.get("pagination_info") or "").lower()

    def read(self, found, since, until):
        messages, own, own_authors, shown, strange, is_part = {}, [], set(), set(), 0, False
        for search in sorted(found, key=lambda each: each.finds != "own"):
            for text in search.pages[:1]:
                results, without_form, has_more = self.results(text)
                strange += without_form
                for channel, author, moment, link, words, is_program in results:
                    good = own_link(link, self.HOST)
                    thread = re.search(r"[?&]thread_ts=(\d+\.\d+)", good)
                    is_direct = channel[2].startswith("D") or search.given.get("channel_types") == "im,mpim"
                    place = f"slack:{channel[2]}" + (f":{thread[1]}" if thread else "" if is_direct else f":{moment}")
                    message = Message(f"{channel[2]}/{moment}", place, from_epoch(moment), author[1].strip(),
                                      "a direct message" if channel[2].startswith("D") else "a group conversation" if is_direct
                                      else channel[1], words, good)
                    shown.add(message.ref)
                    if search.finds == "own":
                        own_authors.add(author[2])
                        own.append(message)
                        continue
                    # In a channel a program is only heard when it names the owner.
                    is_heard = is_direct or search.finds == "tags" or not is_program
                    if author[2] in own_authors or not is_heard or not since < message.at <= until:
                        continue
                    strange += message.ref not in messages and not good
                    message = messages.setdefault(message.ref, message)
                    message.is_to_him = message.is_to_him or is_direct or search.finds == "tags"
                if has_more:
                    # Oldest first, so what was read ends here, and the next check goes on from it.
                    until, is_part = min(until, from_epoch(results[-1][2])), True
        return Reading([each for each in messages.values() if each.at <= until], own, until, shown, strange, is_part)

    def conversation(self, place):
        _, channel, *thread = place.split(":")
        same = {"channel_id": channel, "limit": 40, "response_format": "detailed"}
        return [Search("slack_read_thread", {**same, "message_ts": thread[0]}) if thread else Search("slack_read_channel", same)]

    @staticmethod
    def lines(texts):
        """Slack names the author and the moment on lines of its own, and puts what they wrote behind `>`."""
        found, name = [], ""
        for line in str(as_json(texts[0]).get("messages") or "").splitlines():
            author = re.match(r"(?:=== Message from|From:) (.*?)(?: <[^<>]*>)? \(\w+\)", line)
            moment = re.fullmatch(r"Message TS: (\d+\.\d+)\s*", line)
            if author:
                name = author[1]
            elif moment:
                found.append((name, from_epoch(moment[1]), []))
            elif line.startswith(">") and found:
                found[-1][2].append(line)
        return sorted(((name, moment, quoted("\n".join(words))) for name, moment, words in found), key=lambda each: each[1])


class Gmail:
    id, title, minutes = "gmail", "Gmail", 60
    connection = Connection(id, "claude_ai_Gmail", "gmailmcp.googleapis.com", ("search_threads", "get_thread"))
    send, reply = ("Put this draft in Gmail", "nothing goes out; you send it from there"), ("thread",)
    ref_words = "the id of its thread"
    HOST = "mail.google.com"

    def searches(self, since, _until, _rules, _cards):
        after = f"after:{int(since.timestamp())}"
        same = {"pageSize": 50, "view": "THREAD_VIEW_MINIMAL"}
        return [Search("search_threads", {**same, "query": f"in:inbox {after} -category:promotions -category:social "
                                                          "-category:updates -category:forums"}, "pageToken"),
                Search("search_threads", {**same, "query": f"in:inbox {after} (invitation OR invite OR reschedule OR availability)"},
                       "pageToken"),
                Search("search_threads", {"pageSize": 50, "view": "THREAD_VIEW_METADATA_ONLY", "query": f"in:sent {after}"},
                       "pageToken", "own")]

    def read(self, found, since, until):
        newest, own, shown = {}, [], set()
        for search in found:
            for text in search.pages:
                page = as_json(text)
                for thread in page.get("threads") or []:
                    for mail in thread.get("messages") or []:
                        message = self.message(thread, mail)
                        shown.add(message.ref)
                        if message.is_own:
                            own.append(message)
                        elif search.finds != "own" and since < message.at <= until:
                            before = newest.get(message.place)
                            if not before or before.at < message.at:
                                newest[message.place] = message
            # Newest first, so nothing says how far back a part of the pages reaches.
            if "nextPageToken" in page and search.finds != "own":
                raise Stopped("calls")
        return Reading(list(newest.values()), own, until, shown, sum(not message.link for message in newest.values()))

    def message(self, thread, mail):
        try:
            moment, ref = from_epoch(int(mail["internalDate"]) / 1000), str(thread["id"])
        except (KeyError, TypeError, ValueError):
            raise Stopped("answer") from None
        sender = str(mail.get("sender") or "")
        address = re.sub(r".*<|>.*", "", sender)
        names = {each.get("emailAddress"): each.get("displayName") for each in mail.get("addressDisplayNames") or []}
        text = "\n".join(filter(None, (str(mail.get("subject") or ""), html.unescape(str(mail.get("snippet") or "")))))
        link = own_link(str(mail.get("viewUrl") or thread.get("viewUrl") or ""), self.HOST)
        return Message(ref, f"gmail:{ref}", moment, names.get(address) or address, "mail", text, link,
                       "SENT" in (mail.get("labelIds") or []))

    @staticmethod
    def conversation(place):
        return [Search("get_thread", {"threadId": place.split(":")[1], "messageFormat": "PLAIN_TEXT"})]

    def lines(self, texts):
        found = as_json(texts[0])
        thread = {"id": "", **found}
        return [(message.who, message.at, str(mail.get("plaintextBody") or message.text))
                for mail in found.get("messages") or [] for message in [self.message(thread, mail)]]


class Linear:
    id, title, minutes = "linear", "Linear", 120
    connection = Connection(id, "claude_ai_Linear", "mcp.linear.app", (
        "ListInboxNotifications", "RetrieveEntities", "GetCurrentUser", "SearchEntities"))
    send, reply = ("I post it in Linear myself", "the card closes once your comment is there"), ("issue",)
    ref_words = "the whole id of the notification"
    HOST = "linear.app"
    COMMENT = {"createdAt": True, "author": True, "body": True}
    WAITING = 10

    def searches(self, since, _until, _rules, cards):
        found = [Search("ListInboxNotifications", {
            "cutoffAt": iso(since), "limit": 50, "categories": ["assignments", "mentions", "commentsAndReplies", "reviews"],
            "select": {name: True for name in ("createdAt", "category", "title", "subtitle", "url", "subject")}}, "skip")]
        issues = [place.split(":")[1] for place in cards if re.fullmatch(r"linear:[A-Z0-9]+-\d+", place)][:self.WAITING]
        if issues:
            found += [Search("GetCurrentUser", {}, finds="own"), self.issues(issues, "own")]
        return found

    def issues(self, names, finds="all"):
        comment = {**self.COMMENT, "replies": {"select": self.COMMENT}}
        return Search("RetrieveEntities", {
            "entities": [{"type": "Issue", "id": name} for name in names],
            "selectByType": {"Issue": {"identifier": True, "title": True, "comments": {"select": comment}}}}, finds=finds)

    def read(self, found, since, until):
        messages, shown = [], set()
        for text in found[0].pages:
            page = as_json(text)
            for each in page.get("notifications") or []:
                try:
                    moment, ref, link = from_iso(each["createdAt"]), str(each["id"]), own_link(str(each["url"]), self.HOST)
                except (KeyError, TypeError, ValueError):
                    raise Stopped("answer") from None
                shown.add(ref)
                if not since < moment <= until:
                    continue
                issue = re.search(r"/issue/([A-Z0-9]+-\d+)", link)
                subject = each.get("subject") if isinstance(each.get("subject"), dict) else {}
                words = [str(each.get("title") or ""), str(subject.get("body") or each.get("subtitle") or "")]
                messages.append(Message(ref, f"linear:{issue[1] if issue else ref}", moment, "", issue[1] if issue else "Linear",
                                        "\n".join(filter(None, words)), link, is_to_him=True))
        if not isinstance(page.get("page"), dict):
            raise Stopped("answer")
        if page["page"].get("hasMore"):
            raise Stopped("calls")
        return Reading(messages, self.own(found[1:]), until, shown, sum(not message.link for message in messages))

    def own(self, found):
        if not found:
            return []
        me = (as_json(found[0].pages[0]).get("user") or {}).get("id")
        return [Message("", f"linear:{issue['identifier']}", from_iso(comment["createdAt"]), "", "", "", "", True)
                for issue in as_json(found[1].pages[0]).get("entities") or []
                for comment in self.comments(issue) if (comment.get("author") or {}).get("id") == me]

    @staticmethod
    def comments(issue):
        for comment in issue.get("comments") or []:
            yield comment
            yield from comment.get("replies") or []

    def conversation(self, place):
        return [self.issues([place.split(":")[1]])]

    def lines(self, texts):
        found = as_json(texts[0]).get("entities") or [{}]
        rows = [((comment.get("author") or {}).get("name") or "", from_iso(comment["createdAt"]), str(comment.get("body") or ""))
                for comment in self.comments(found[0])]
        return [("", None, str(found[0].get("title") or "")), *sorted(rows, key=lambda each: each[1])]


SOURCES = {each.id: each for each in (Slack(), Gmail(), Linear())}
# What the look-up of one message may read besides the sources themselves.
LOOK_UP = (Connection("drive", "claude_ai_Google_Drive", "drivemcp.googleapis.com", ("search_files", "read_file_content")),
           Connection("notion", "claude_ai_Notion", "mcp.notion.com", ("notion-search", "notion-fetch")))


def is_answer(own_place, place):
    """Whether what the owner wrote in one place answers what was asked in the other."""
    if own_place == place or own_place.startswith(f"{place}:"):
        return True
    # In a direct conversation an answer counts wherever it stands.
    return place.startswith("slack:D") and own_place.split(":")[:2] == place.split(":")[:2]
