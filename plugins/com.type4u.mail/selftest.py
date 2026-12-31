#!/usr/bin/env python3
"""Offline self-test for the Type4Me mail plugin (no real network).

How it works: this script writes a tiny fake `imaplib`/`smtplib` module into a
temp directory, then launches `plugin.py` in a child process through a runner
that installs those fakes before executing the plugin (runpy). The plugin's
stdin is a batch of JSON-RPC requests; stdout responses and the events the
fakes captured (SMTP sends, IMAP appends, connect attempts) are asserted.

Run: python3 plugins/com.type4u.mail/selftest.py
Exits 0 when every check passes.
"""

import base64
import json
import os
import shutil
import subprocess
import sys
import tempfile
from email.header import decode_header
from email.message import EmailMessage
from pathlib import Path

import email.policy as email_policy
from email import message_from_string

HERE = Path(__file__).resolve().parent
PLUGIN = HERE / "plugin.py"

CHECKS = []


def check(name, condition, detail=""):
    ok = bool(condition)
    CHECKS.append((name, ok))
    if ok:
        print("  ok   %s" % name)
    else:
        print("  FAIL %s %s" % (name, detail))
    return ok


# ---------------------------------------------------------------------------
# RFC822 fixtures
# ---------------------------------------------------------------------------

def encoded_word(text, charset):
    return "=?%s?b?%s?=" % (charset, base64.b64encode(text.encode(charset)).decode("ascii"))


def build_raw(subject, sender, date, body, html=False, gbk_subject=False, charset="utf-8", raw_8bit_subject=False):
    msg = EmailMessage()
    if raw_8bit_subject:
        msg["Subject"] = subject
    elif gbk_subject:
        msg["Subject"] = encoded_word(subject, "gbk")
    else:
        msg["Subject"] = encoded_word(subject, charset) if any(ord(c) > 127 for c in subject) else subject
    msg["From"] = sender
    msg["Date"] = date
    msg["MIME-Version"] = "1.0"
    if html:
        msg.set_content(body, subtype="html", charset=charset)
    else:
        msg.set_content(body, charset=charset)
    return msg.as_bytes(policy=email_policy.SMTP)


def build_fixture():
    long_body = "A" * 9000
    messages = [
        {
            "uid": 101,
            "flags": "\\Seen",
            "subject_text": "项目周报",
            "sender_text": "张三",
            "raw": build_raw(
                "项目周报",
                "%s <a@b.com>" % encoded_word("张三", "utf-8"),
                "Mon, 29 Dec 2025 09:30:00 +0800",
                "本周项目进展顺利。\n第二行",
            ),
        },
        {
            "uid": 102,
            "flags": "",
            "subject_text": "Weekly Report",
            "sender_text": "Boss",
            "raw": build_raw(
                "Weekly Report",
                "%s <boss@example.com>" % encoded_word("Boss", "utf-8"),
                "Tue, 30 Dec 2025 10:00:00 +0800",
                "<html><body><p>你好<br>世界</p><script>var x=1;</script></body></html>",
                html=True,
            ),
        },
        {
            "uid": 103,
            "flags": "\\Seen",
            "subject_text": "会议纪要",
            "sender_text": "lisi@example.com",
            "raw": build_raw(
                "会议纪要",
                "lisi@example.com",
                "Wed, 31 Dec 2025 08:15:00 +0800",
                long_body,
                gbk_subject=True,
            ),
        },
    ]
    for message in messages:
        message["raw_b64"] = base64.b64encode(message.pop("raw")).decode("ascii")
    return {"hosts": {"imap.163.com": messages, "imap.qq.com": messages}}


ACCOUNTS = [
    {
        "name": "qiye",
        "address": "work@example.com",
        "display_name": "工作邮箱",
        "default": True,
        "imap": {"host": "imap.qiye.163.com", "port": 993, "ssl": True, "starttls": False,
                 "username": "work@example.com", "password": "pw"},
        "smtp": {"host": "smtp.qiye.163.com", "port": 465, "ssl": True, "starttls": False,
                 "username": "work@example.com", "password": "pw"},
        "drafts_folder": "Drafts",
        "save_to_sent": True,
    },
    {
        "name": "mail163",
        "address": "a@b.com",
        "display_name": "网易邮箱",
        "default": False,
        "imap": {"host": "imap.163.com", "port": 993, "ssl": True, "starttls": False,
                 "username": "a@b.com", "password": "pw"},
        "smtp": {"host": "smtp.163.com", "port": 465, "ssl": True, "starttls": False,
                 "username": "a@b.com", "password": "pw"},
        "save_to_sent": True,
    },
    {
        "name": "qq",
        "address": "{{EMAIL_9wsdknuz}}",
        "display_name": "QQ邮箱",
        "default": False,
        "imap": {"host": "imap.qq.com", "port": 143, "ssl": False, "starttls": True,
                 "username": "{{EMAIL_9wsdknuz}}", "password": "pw"},
        "smtp": {"host": "smtp.qq.com", "port": 587, "ssl": False, "starttls": True,
                 "username": "{{EMAIL_9wsdknuz}}", "password": "pw"},
        "save_to_sent": False,
    },
]


# ---------------------------------------------------------------------------
# Fake network module written next to the runner
# ---------------------------------------------------------------------------

FAKEMAIL = r'''"""Fake imaplib/smtplib for the mail plugin self-test."""
import base64
import json
import os
from email.parser import BytesHeaderParser

_FIXTURE = json.load(open(os.environ["MAIL_SELFTEST_FIXTURE"], "r", encoding="utf-8"))
_CAPTURE_PATH = os.environ.get("MAIL_SELFTEST_CAPTURE", "")


def _capture(event):
    if not _CAPTURE_PATH:
        return
    with open(_CAPTURE_PATH, "a", encoding="utf-8") as handle:
        handle.write(json.dumps(event, ensure_ascii=False) + "\n")


def _fail_imap_host(host):
    return host.startswith("imap.qiye.163.com") or host.startswith("imap.broken")


def _fail_smtp_host(host):
    return host.startswith("smtp.broken")


class FakeIMAP:
    def __init__(self, host="", port=143, *args, **kwargs):
        self.host = host
        _capture({"kind": "imap_construct", "host": host})
        if _fail_imap_host(host):
            raise OSError("simulated imap connect failure: %s" % host)
        self.messages = _FIXTURE["hosts"].get(host, [])

    # imaplib internals the plugin calls
    def _simple_command(self, name, *args):
        _capture({"kind": "imap_command", "host": self.host, "name": name})
        return ("OK", [b""])

    def login(self, user, password):
        _capture({"kind": "imap_login", "host": self.host, "user": user, "password": password})
        return ("OK", [b"logged in"])

    def starttls(self, *args, **kwargs):
        _capture({"kind": "imap_starttls", "host": self.host})
        return ("OK", [b"starttls ok"])

    def select(self, mailbox="INBOX", readonly=False):
        _capture({"kind": "imap_select", "host": self.host, "mailbox": mailbox, "readonly": readonly})
        return ("OK", [str(len(self.messages)).encode()])

    def list(self, *args):
        _capture({"kind": "imap_list", "host": self.host})
        return ("OK", [b'(\\HasNoChildren \\Sent) "/" "Sent"',
                       b'(\\HasNoChildren) "/" "INBOX"'])

    def append(self, mailbox, flags, date_time, message):
        _capture({"kind": "imap_append", "host": self.host, "mailbox": mailbox,
                  "size": len(message), "head": message[:400].decode("utf-8", "replace")})
        return ("OK", [b"[APPENDUID 1 1]"])

    def logout(self):
        return ("BYE", [b"bye"])

    def close(self):
        return ("OK", [b"closed"])

    def uid(self, command, *args):
        cmd = command.upper()
        if cmd == "SEARCH":
            return self._search(args)
        if cmd == "FETCH":
            return self._fetch(args)
        return ("OK", [b""])

    def _search(self, args):
        joined = " ".join(a.decode("utf-8", "replace") if isinstance(a, bytes) else str(a) for a in args)
        if "CHARSET" in joined and self.host == "imap.qq.com":
            return ("NO", [b"[CANNOT] CHARSET UTF-8 is not supported"])
        if "CHARSET" in joined:
            needle = ""
            for arg in args:
                if isinstance(arg, bytes):
                    text = arg.decode("utf-8", "replace")
                    if text.startswith('"') and text.endswith('"'):
                        needle = text[1:-1].casefold()
                        break
            matched = []
            for message in self.messages:
                haystack = (message.get("subject_text", "") + " " + message.get("sender_text", "")).casefold()
                if needle and needle in haystack:
                    matched.append(str(message["uid"]))
            return ("OK", [" ".join(matched).encode()])
        return ("OK", [" ".join(str(m["uid"]) for m in self.messages).encode()])

    def _fetch(self, args):
        uid = str(args[0]).strip('"')
        spec = " ".join(str(a) for a in args[1:])
        message = None
        for item in self.messages:
            if str(item["uid"]) == uid:
                message = item
                break
        if message is None:
            return ("OK", [None])
        raw = base64.b64decode(message["raw_b64"])
        if "HEADER.FIELDS" in spec.upper():
            literal = raw.split(b"\r\n\r\n", 1)[0] + b"\r\n\r\n"
            label = "HEADER.FIELDS (SUBJECT FROM DATE)"
        else:
            literal = raw
            label = ""
        meta = ("1 (UID %s FLAGS (%s) BODY[%s] {%d}" % (uid, message.get("flags", ""), label, len(literal))).encode()
        return ("OK", [(meta, literal), b")"])


class FakeIMAP_SSL(FakeIMAP):
    pass


class FakeSMTP:
    def __init__(self, host="", port=0, *args, **kwargs):
        self.host = host
        _capture({"kind": "smtp_construct", "host": host})
        if _fail_smtp_host(host):
            raise OSError("simulated smtp connect failure: %s" % host)

    def ehlo(self, *args, **kwargs):
        return (250, b"ok")

    def helo(self, *args, **kwargs):
        return (250, b"ok")

    def starttls(self, *args, **kwargs):
        _capture({"kind": "smtp_starttls", "host": self.host})
        return (220, b"ok")

    def login(self, user, password):
        _capture({"kind": "smtp_login", "host": self.host, "user": user, "password": password})
        return (235, b"ok")

    def send_message(self, message, from_addr=None, to_addrs=None):
        raw = message.as_bytes()
        _capture({"kind": "smtp_send", "host": self.host, "from_addr": from_addr,
                  "to_addrs": list(to_addrs or []),
                  "header_from": str(message.get("From", "")),
                  "header_to": str(message.get("To", "")),
                  "header_cc": str(message.get("Cc", "")),
                  "header_subject": str(message.get("Subject", "")),
                  "raw": raw.decode("utf-8", "replace")})
        return {}

    def quit(self):
        return (221, b"bye")

    def close(self):
        pass


class FakeSMTP_SSL(FakeSMTP):
    pass


def install():
    import imaplib
    import smtplib
    imaplib.IMAP4 = FakeIMAP
    imaplib.IMAP4_SSL = FakeIMAP_SSL
    smtplib.SMTP = FakeSMTP
    smtplib.SMTP_SSL = FakeSMTP_SSL
'''

RUNNER = r'''"""Launch plugin.py with the fake network installed."""
import sys
import runpy

mock_dir, plugin_path = sys.argv[1], sys.argv[2]
sys.path.insert(0, mock_dir)
import fakemail

fakemail.install()
sys.argv = [plugin_path]
runpy.run_path(plugin_path, run_name="__main__")
'''


# ---------------------------------------------------------------------------
# Driver
# ---------------------------------------------------------------------------

class Sandbox:
    def __init__(self):
        self.root = Path(tempfile.mkdtemp(prefix="mail-plugin-selftest-"))
        self.mock_dir = self.root / "mock"
        self.mock_dir.mkdir()
        (self.mock_dir / "fakemail.py").write_text(FAKEMAIL, encoding="utf-8")
        self.runner = self.root / "runner.py"
        self.runner.write_text(RUNNER, encoding="utf-8")
        self.fixture = self.root / "fixture.json"
        self.fixture.write_text(json.dumps(build_fixture(), ensure_ascii=False), encoding="utf-8")
        self.counter = 0

    def new_workdir(self, name):
        workdir = self.root / name
        workdir.mkdir(parents=True, exist_ok=True)
        return workdir

    def new_capture(self):
        self.counter += 1
        return self.root / ("capture-%d.jsonl" % self.counter)

    def run(self, requests, accounts, workdir, capture_path=None):
        if capture_path is None:
            capture_path = self.new_capture()
        env = os.environ.copy()
        env.pop("TYPE4ME_MAIL_ACCOUNTS_JSON", None)
        if accounts is not None:
            env["TYPE4ME_MAIL_ACCOUNTS_JSON"] = json.dumps(accounts, ensure_ascii=False)
        env["MAIL_SELFTEST_FIXTURE"] = str(self.fixture)
        env["MAIL_SELFTEST_CAPTURE"] = str(capture_path)
        payload = "".join(json.dumps(r, ensure_ascii=False) + "\n" for r in requests)
        proc = subprocess.run(
            [sys.executable, str(self.runner), str(self.mock_dir), str(PLUGIN)],
            input=payload.encode("utf-8"),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            cwd=str(workdir),
            env=env,
            timeout=120,
        )
        stdout = proc.stdout.decode("utf-8")
        stderr = proc.stderr.decode("utf-8", "replace")
        responses = {}
        order = []
        for line in stdout.splitlines():
            line = line.strip()
            if not line:
                continue
            message = json.loads(line)
            responses[message.get("id")] = message
            order.append(message)
        events = []
        if capture_path.exists():
            for line in capture_path.read_text(encoding="utf-8").splitlines():
                if line.strip():
                    events.append(json.loads(line))
        return {"code": proc.returncode, "responses": responses, "order": order,
                "events": events, "stderr": stderr}

    def cleanup(self):
        shutil.rmtree(self.root, ignore_errors=True)


def req(rid, method, params=None):
    payload = {"jsonrpc": "2.0", "id": rid, "method": method}
    if params is not None:
        payload["params"] = params
    return payload


def result_of(run, rid):
    message = run["responses"].get(rid)
    if not message:
        return None
    return message.get("result")


def error_of(run, rid):
    message = run["responses"].get(rid)
    if not message:
        return None
    return message.get("error")


def expect_error(run, rid, code, message=None):
    error = error_of(run, rid)
    ok = error is not None and error.get("code") == code
    if ok and message is not None:
        ok = error.get("message") == message
    if not ok:
        print("    detail:", json.dumps(run["responses"].get(rid), ensure_ascii=False)[:400])
    return ok


# ---------------------------------------------------------------------------
# Test cases
# ---------------------------------------------------------------------------

def test_no_accounts(box):
    print("[no accounts]")
    workdir = box.new_workdir("no-accounts")
    run = box.run([
        req("p1", "ping"),
        req("p2", "mail.list"),
        req("p3", "mail.draft", {"to": ["a@b.c"], "body": "hi"}),
        req("p4", "mail.accounts"),
    ], [], workdir)
    check("exit code 0 with empty accounts", run["code"] == 0)
    ping = result_of(run, "p1") or {}
    check("ping ok accounts=0", ping.get("ok") is True and ping.get("accounts") == 0
          and ping.get("version") == "1.0.0", ping)
    check("mail.list -> -32010 no accounts configured",
          expect_error(run, "p2", -32010, "no accounts configured"))
    check("mail.draft -> -32010 no accounts configured",
          expect_error(run, "p3", -32010, "no accounts configured"))
    check("mail.accounts -> -32010 no accounts configured",
          expect_error(run, "p4", -32010, "no accounts configured"))

    # env var entirely absent: still starts and answers ping
    run2 = box.run([req("q1", "ping")], None, workdir)
    ping2 = result_of(run2, "q1") or {}
    check("ping works with env var absent (accounts=0)",
          ping2.get("ok") is True and ping2.get("accounts") == 0, ping2)


def test_main_flow(box):
    print("[main flow]")
    workdir = box.new_workdir("main")
    body = "明天上午十点在三楼会议室讨论项目进度，请准时参加并准备材料"
    draft_body = body
    expected_subject = body.replace("\r", "").replace("\n", "").strip()[:20] + "…"

    requests = [
        req("01", "ping"),
        req("02", "mail.accounts"),
        req("03", "mail.contacts.seed", {"contacts": [
            {"name": "张三", "email": "zhangsan@example.com", "aliases": ["老张"]},
            {"name": "李四", "email": "lisi@example.com"},
        ]}),
        req("04", "mail.contacts.list"),
        req("05", "mail.contacts.upsert", {"name": "张三",
                                           "email": "zhangsan@work.example", "aliases": ["张总"]}),
        req("06", "mail.contacts.list"),
        req("07", "mail.draft", {"to": ["老张", "unknown person", "direct@example.com"],
                                 "body": draft_body, "cc": ["李四"]}),
        req("08", "mail.send", {"draft_id": "garbage"}),
        req("09", "mail.contacts.upsert", {"name": "unknown person", "email": "unknown@example.com"}),
        req("10", "mail.draft", {"to": ["老张", "unknown person", "direct@example.com"],
                                 "body": draft_body, "cc": ["李四"]}),
        req("11", "mail.list", {"account": "mail163", "since": "30d", "limit": 10}),
        req("12", "mail.list", {"since": "7d"}),
        req("13", "mail.search", {"query": "项目", "account": "mail163"}),
        req("14", "mail.search", {"query": "项目", "account": "qq"}),
        req("15", "mail.read", {"email_id": "uid:101", "account": "mail163"}),
        req("16", "mail.read", {"email_id": "uid:102", "account": "mail163"}),
        req("17", "mail.read", {"email_id": "uid:103", "account": "mail163"}),
        req("18", "mail.read", {"email_id": "bogus", "account": "mail163"}),
        req("19", "mail.read", {"email_id": "uid:999", "account": "mail163"}),
        req("20", "mail.list", {"account": "nope"}),
        req("21", "mail.does.not.exist"),
        req("22", "mail.draft", {"to": ["a@b.c"], "body": "   "}),
        req("23", "mail.list", {"account": "mail163", "since": "bogus"}),
    ]
    run = box.run(requests, ACCOUNTS, workdir)
    check("exit code 0", run["code"] == 0, run["stderr"][-500:])

    ping = result_of(run, "01") or {}
    check("ping reports 3 accounts", ping.get("accounts") == 3 and ping.get("ok") is True, ping)

    accounts = result_of(run, "02") or {}
    names = [a.get("name") for a in accounts.get("accounts", [])]
    check("mail.accounts lists 3 accounts, default qiye",
          names == ["qiye", "mail163", "qq"] and accounts.get("default") == "qiye", accounts)
    qiye = next((a for a in accounts.get("accounts", []) if a.get("name") == "qiye"), {})
    check("qiye can_read & can_send", qiye.get("can_read") is True and qiye.get("can_send") is True, qiye)

    seed = result_of(run, "03") or {}
    check("contacts.seed ok count=2", seed.get("ok") is True and seed.get("count") == 2, seed)

    contacts = (result_of(run, "04") or {}).get("contacts", [])
    check("contacts.list returns the seeded contacts",
          len(contacts) == 2 and any(c["name"] == "张三" and c["emails"] == ["zhangsan@example.com"]
                                     and c["aliases"] == ["老张"] for c in contacts), contacts)

    upsert = result_of(run, "05") or {}
    check("contacts.upsert ok", upsert.get("ok") is True, upsert)
    contacts2 = (result_of(run, "06") or {}).get("contacts", [])
    merged = next((c for c in contacts2 if c["name"] == "张三"), {})
    check("upsert merged email+alias into same contact",
          merged.get("emails") == ["zhangsan@example.com", "zhangsan@work.example"]
          and merged.get("aliases") == ["老张", "张总"], merged)

    draft = result_of(run, "07") or {}
    to_items = draft.get("to", [])
    cc_items = draft.get("cc", [])
    check("draft: account defaults to qiye", draft.get("account") == "qiye", draft.get("account"))
    check("draft: alias + address resolve, unknown goes to unresolved",
          len(to_items) == 2
          and to_items[0] == {"input": "老张", "address": "zhangsan@example.com", "name": "张三"}
          and to_items[1] == {"input": "direct@example.com", "address": "direct@example.com"}
          and draft.get("unresolved") == ["unknown person"],
          {"to": to_items, "unresolved": draft.get("unresolved")})
    check("draft: cc resolves 李四",
          cc_items == [{"input": "李四", "address": "lisi@example.com", "name": "李四"}], cc_items)
    check("draft: subject derives from first 20 chars + ellipsis",
          draft.get("subject") == expected_subject and len(draft.get("subject", "")) == 21, draft.get("subject"))
    check("draft: body echoed", draft.get("body") == draft_body)
    check("draft: draft_id present", bool(draft.get("draft_id")))
    check("send with stale draft_id -> -32602 no pending draft",
          expect_error(run, "08", -32602, "no pending draft"))

    redraft = result_of(run, "10") or {}
    check("re-draft after adding contact resolves all recipients",
          redraft.get("unresolved") == [] and len(redraft.get("to", [])) == 3, redraft.get("unresolved"))
    pending_file = workdir / "store" / "pending_draft.json"
    pending_data = json.loads(pending_file.read_text(encoding="utf-8")) if pending_file.exists() else {}
    check("draft: pending_draft.json written on disk",
          pending_data.get("draft_id") == redraft.get("draft_id") and pending_data.get("account") == "qiye"
          and pending_data.get("subject") == expected_subject
          and pending_data.get("unresolved") == [],
          pending_data.get("draft_id"))

    # send the freshly resolved draft via a second process to prove the on-disk
    # pending draft survives a plugin restart
    send_run = box.run([req("s1", "mail.send", {"draft_id": redraft.get("draft_id")}),
                        req("s2", "mail.send", {})], ACCOUNTS, workdir,
                       capture_path=box.new_capture())
    sent = result_of(send_run, "s1") or {}
    check("send after restart ok (pending draft restored from disk)",
          sent.get("ok") is True and sent.get("account") == "qiye", sent)
    check("send result lists to addresses and subject",
          sent.get("to") == ["zhangsan@example.com", "unknown@example.com", "direct@example.com"]
          and sent.get("subject") == expected_subject, sent)
    check("send via qiye: imap down -> sent_copy_saved False, send still succeeds",
          sent.get("sent_copy_saved") is False, sent)
    smtp_sends = [e for e in send_run["events"] if e["kind"] == "smtp_send"]
    check("smtp send captured once", len(smtp_sends) == 1, len(smtp_sends))
    if smtp_sends:
        event = smtp_sends[0]
        check("smtp From carries display name and address",
              "工作邮箱" in event["header_from"] and "work@example.com" in event["header_from"], event["header_from"])
        check("smtp to_addrs includes to + cc",
              event["to_addrs"] == ["zhangsan@example.com", "unknown@example.com", "direct@example.com",
                                    "lisi@example.com"], event["to_addrs"])
        check("smtp raw headers RFC2047-encode the CJK subject",
              "Subject: =?utf-8?" in event["raw"] and event["header_subject"] == expected_subject,
              event["raw"][:300])
        check("smtp To/Cc headers present",
              "zhangsan@example.com" in event["header_to"] and "lisi@example.com" in event["header_cc"],
              {"to": event["header_to"], "cc": event["header_cc"]})
        sent_message = message_from_string(event["raw"])
        decoded_body = sent_message.get_payload(decode=True).decode("utf-8", "replace")
        check("smtp body is utf-8 encoded and round-trips to the draft body",
              "charset=\"utf-8\"" in event["raw"].lower()
              and decoded_body.strip() == draft_body.strip(), decoded_body[:120])
    check("pending draft cleared after successful send",
          not (workdir / "store" / "pending_draft.json").exists())
    check("second send without pending draft -> -32602 no pending draft",
          expect_error(send_run, "s2", -32602, "no pending draft"))

    listed = result_of(run, "11") or {}
    emails = listed.get("emails", [])
    check("mail.list returns newest-first metadata (3 emails)",
          listed.get("account") == "mail163" and len(emails) == 3
          and [e.get("email_id") for e in emails] == ["uid:103", "uid:102", "uid:101"], listed)
    if len(emails) == 3:
        by_id = {e["email_id"]: e for e in emails}
        check("list: utf-8 encoded subject/display name decoded",
              by_id["uid:101"]["subject"] == "项目周报" and by_id["uid:101"]["sender"] == "张三", by_id["uid:101"])
        check("list: gbk encoded subject decoded",
              by_id["uid:103"]["subject"] == "会议纪要" and by_id["uid:103"]["sender"] == "lisi@example.com",
              by_id["uid:103"])
        check("list: \\Seen flag mapped",
              by_id["uid:101"]["seen"] is True and by_id["uid:102"]["seen"] is False, by_id)
        check("list: date is ISO 8601",
              by_id["uid:101"]["date"] == "2025-12-29T09:30:00+08:00", by_id["uid:101"]["date"])
        check("list: no note when account does not fall back", "note" not in listed)

    fallback = result_of(run, "12") or {}
    check("default qiye list falls back to mail163 with note",
          fallback.get("account") == "mail163"
          and fallback.get("note") == "qiye unavailable, fell back to mail163"
          and len(fallback.get("emails", [])) == 3, fallback.get("note"))
    qiye_constructs = [e for e in run["events"] if e["kind"] == "imap_construct" and e["host"] == "imap.qiye.163.com"]
    check("failed qiye imap was tried twice (retry once)", len(qiye_constructs) == 2, len(qiye_constructs))

    search_remote = result_of(run, "13") or {}
    check("mail.search server-side (CHARSET UTF-8) matches 项目周报",
          [e["email_id"] for e in search_remote.get("emails", [])] == ["uid:101"]
          and search_remote.get("emails", [{}])[0].get("subject") == "项目周报", search_remote)
    search_client = result_of(run, "14") or {}
    check("mail.search falls back to client-side matching when CHARSET rejected",
          [e["email_id"] for e in search_client.get("emails", [])] == ["uid:101"], search_client)

    read101 = result_of(run, "15") or {}
    check("mail.read uid:101 returns text/plain body",
          "本周项目进展顺利" in read101.get("body", "") and read101.get("truncated") is False
          and read101.get("subject") == "项目周报" and read101.get("sender") == "张三"
          and read101.get("email_id") == "uid:101" and read101.get("account") == "mail163", read101)

    read102 = result_of(run, "16") or {}
    body102 = read102.get("body", "")
    check("mail.read uid:102 strips HTML tags/script",
          "你好" in body102 and "世界" in body102 and "<" not in body102
          and "var x" not in body102 and read102.get("truncated") is False, body102)

    read103 = result_of(run, "17") or {}
    check("mail.read uid:103 truncates at 8000 chars",
          read103.get("truncated") is True and len(read103.get("body", "")) == 8000, len(read103.get("body", "")))

    check("mail.read invalid email_id -> -32602",
          expect_error(run, "18", -32602, "invalid email_id"))
    check("mail.read missing uid -> -32010 email not found",
          expect_error(run, "19", -32010, "email not found"))
    check("mail.list unknown account -> -32602 unknown account",
          expect_error(run, "20", -32602, "unknown account"))
    check("unknown method -> -32601 unknown method",
          expect_error(run, "21", -32601, "unknown method"))
    check("mail.draft empty body -> -32602 invalid params",
          expect_error(run, "22", -32602, "invalid params"))
    check("mail.list bad since -> -32602 invalid since",
          expect_error(run, "23", -32602, "invalid since"))

    late = box.run([
        req("24", "mail.draft", {"to": ["only@example.com"], "body": "测试发送副本", "account": "mail163"}),
        req("25", "mail.cancel", {}),
        req("26", "mail.contacts.remove", {"name": "李四"}),
        req("27", "mail.contacts.list"),
    ], ACCOUNTS, workdir)
    draft24 = result_of(late, "24") or {}
    check("mail.draft on mail163 succeeds", draft24.get("account") == "mail163", draft24)
    cancel = result_of(late, "25") or {}
    check("mail.cancel ok", cancel.get("ok") is True, cancel)
    check("pending draft removed by cancel", not (workdir / "store" / "pending_draft.json").exists())

    removed = result_of(late, "26") or {}
    check("contacts.remove ok", removed.get("ok") is True, removed)
    contacts3 = (result_of(late, "27") or {}).get("contacts", [])
    check("contacts.remove dropped the contact",
          len(contacts3) == 2 and all(c["name"] != "李四" for c in contacts3), contacts3)
    contacts_file = workdir / "store" / "contacts.json"
    on_disk = json.loads(contacts_file.read_text(encoding="utf-8"))
    check("contacts.json is a top-level array (matches host MailContactsFile)",
          isinstance(on_disk, list) and len(on_disk) == 2, type(on_disk).__name__)


def test_send_mail163_saved_copy(box):
    print("[send via mail163, sent copy]")
    workdir = box.new_workdir("saved-copy")
    run = box.run([
        req("d1", "mail.draft", {"to": ["x@y.com"], "body": "发送副本测试", "account": "mail163"}),
        req("s1", "mail.send", {}),
        req("s2", "mail.cancel", {"draft_id": "whatever"}),
    ], ACCOUNTS, workdir)
    draft = result_of(run, "d1") or {}
    check("mail163 draft created", draft.get("account") == "mail163", draft)
    sent = result_of(run, "s1") or {}
    check("send via mail163 ok, sent_copy_saved True",
          sent.get("ok") is True and sent.get("sent_copy_saved") is True
          and sent.get("to") == ["x@y.com"], sent)
    appends = [e for e in run["events"] if e["kind"] == "imap_append"]
    check("APPEND to \\Sent folder captured",
          len(appends) == 1 and appends[0]["mailbox"] == "Sent" and appends[0]["host"] == "imap.163.com", appends)
    smtp = [e for e in run["events"] if e["kind"] == "smtp_send"]
    check("smtp send via smtp.163.com", len(smtp) == 1 and smtp[0]["host"] == "smtp.163.com", smtp)
    check("pending draft removed after mail163 send",
          not (workdir / "store" / "pending_draft.json").exists())
    check("cancel after send ok", (result_of(run, "s2") or {}).get("ok") is True)


def test_unresolved_blocks_send(box):
    print("[unresolved blocks send]")
    workdir = box.new_workdir("unresolved")
    run = box.run([
        req("d1", "mail.draft", {"to": ["ghost"], "body": "内容"}),
        req("s1", "mail.send", ),
    ], ACCOUNTS, workdir)
    draft = result_of(run, "d1") or {}
    check("draft with unresolved name", draft.get("unresolved") == ["ghost"] and draft.get("to") == [], draft)
    check("send refused -> -32602 unresolved recipients",
          expect_error(run, "s1", -32602, "unresolved recipients"))
    check("no smtp send attempted", not [e for e in run["events"] if e["kind"] == "smtp_send"])
    check("pending draft kept after refused send", (workdir / "store" / "pending_draft.json").exists())


def test_contacts_reloaded_from_disk(box):
    print("[contacts re-read from disk]")
    workdir = box.new_workdir("contacts-disk")
    store = workdir / "store"
    store.mkdir(parents=True, exist_ok=True)
    (store / "contacts.json").write_text(json.dumps([
        {"name": "外部联系人", "emails": ["external@example.com"], "aliases": ["老外"]}
    ], ensure_ascii=False), encoding="utf-8")
    run = box.run([
        req("l1", "mail.contacts.list"),
        req("d1", "mail.draft", {"to": ["老外"], "body": "外部联系人测试"}),
    ], ACCOUNTS, workdir)
    contacts = (result_of(run, "l1") or {}).get("contacts", [])
    check("contacts written directly to disk are listed",
          contacts == [{"name": "外部联系人", "emails": ["external@example.com"], "aliases": ["老外"]}], contacts)
    draft = result_of(run, "d1") or {}
    check("draft resolves alias from direct disk edit",
          draft.get("to") == [{"input": "老外", "address": "external@example.com", "name": "外部联系人"}],
          draft.get("to"))


def test_protocol_robustness(box):
    print("[protocol robustness]")
    workdir = box.new_workdir("robust")
    run = box.run([
        req("p1", "ping"),
        {"jsonrpc": "2.0", "id": "p2", "method": "mail.list", "params": "not-a-dict"},
        {"jsonrpc": "2.0", "method": "ping"},
        req("p3", "ping"),
    ], ACCOUNTS, workdir)
    check("exit 0 despite malformed params / notification",
          run["code"] == 0 and (result_of(run, "p1") or {}).get("ok") is True, run["stderr"][-400:])
    check("non-dict params -> -32602 invalid params",
          expect_error(run, "p2", -32602, "invalid params"))
    check("notification (no id) gets no response",
          all(message.get("id") is not None for message in run["order"]), run["order"])
    check("process keeps serving after errors", (result_of(run, "p3") or {}).get("ok") is True)


def main():
    box = Sandbox()
    try:
        test_no_accounts(box)
        test_main_flow(box)
        test_send_mail163_saved_copy(box)
        test_unresolved_blocks_send(box)
        test_contacts_reloaded_from_disk(box)
        test_protocol_robustness(box)
    finally:
        box.cleanup()
    failed = [name for name, ok in CHECKS if not ok]
    print("\n%d/%d checks passed" % (len(CHECKS) - len(failed), len(CHECKS)))
    if failed:
        print("failed:")
        for name in failed:
            print("  - %s" % name)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
