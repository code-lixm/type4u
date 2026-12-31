#!/usr/bin/env python3
"""Type4Me mail plugin (id `com.type4u.mail`, slot `agent`).

Speaks NDJSON JSON-RPC 2.0 over stdin/stdout with the Type4Me host
(docs/PLUGIN_SDK.md): one compact JSON object per line, stdout carries nothing
but responses, all diagnostics go to stderr.

Configuration arrives strictly through the environment variable
`TYPE4ME_MAIL_ACCOUNTS_JSON` (a JSON array, built by the host's
MailAccountsStore):

    [{"name":"qiye","address":"me@example.com","display_name":"Work","default":true,
      "imap":{"host":"imap.qiye.163.com","port":993,"ssl":true,"starttls":false,
              "username":"me@example.com","password":"***"},
      "smtp":{"host":"smtp.qiye.163.com","port":465,"ssl":true,"starttls":false,
              "username":"me@example.com","password":"***"},
      "drafts_folder":"Drafts","save_to_sent":true}]

Plugin-owned state lives in ./store (relative to the process cwd, which the
host sets to the plugin directory) and is re-read from disk on every call:

    store/contacts.json       [{"name","emails":[...],"aliases":[...]}]
    store/pending_draft.json  the single draft awaiting user confirmation

Every file write goes through a temp file + os.replace() so a crash never
leaves a truncated JSON document behind.

Standard library only. The plugin never touches the Keychain and the only
network endpoints it contacts are the configured IMAP/SMTP servers.
"""

import email
import html as html_lib
import imaplib
import json
import os
import re
import smtplib
import ssl
import sys
import uuid
from datetime import datetime, timedelta, timezone
from email import policy as email_policy
from email.header import decode_header
from email.message import EmailMessage
from email.parser import BytesHeaderParser, BytesParser
from email.utils import formataddr, formatdate, make_msgid, parseaddr, parsedate_to_datetime
from pathlib import Path

PLUGIN_VERSION = "1.0.0"
SOCKET_TIMEOUT = 20
BODY_LIMIT = 8000
DEFAULT_LIMIT = 10
MAX_LIMIT = 20
CLIENT_SEARCH_SCAN = 200
FALLBACK_NOTE = "qiye unavailable, fell back to mail163"
MONTH_NAMES = ("Jan", "Feb", "Mar", "Apr", "May", "Jun",
               "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")

# Error messages the host matches by exact string (see MailBridge.mapRemoteError).
MSG_NO_ACCOUNTS = "no accounts configured"
MSG_NO_PENDING_DRAFT = "no pending draft"
MSG_UNRESOLVED = "unresolved recipients"


# ---------------------------------------------------------------------------
# Infrastructure
# ---------------------------------------------------------------------------

class MailError(Exception):
    """A JSON-RPC level error carrying a machine-readable message."""

    def __init__(self, code, message, data=None):
        super().__init__(message)
        self.code = int(code)
        self.message = message
        self.data = data


def log(message):
    try:
        sys.stderr.write("[mail-plugin] %s\n" % message)
        sys.stderr.flush()
    except Exception:
        pass


def store_dir():
    return Path.cwd() / "store"


def read_json_file(path, default):
    try:
        with open(path, "r", encoding="utf-8") as handle:
            return json.load(handle)
    except FileNotFoundError:
        return default
    except (OSError, ValueError) as exc:
        log("cannot read %s: %s" % (path, exc))
        return default


def write_json_file(path, payload):
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_name(path.name + ".tmp-" + uuid.uuid4().hex[:8])
    with open(temp, "w", encoding="utf-8") as handle:
        json.dump(payload, handle, ensure_ascii=False, indent=2)
        handle.write("\n")
        handle.flush()
        os.fsync(handle.fileno())
    os.replace(temp, path)


# ---------------------------------------------------------------------------
# Accounts (environment)
# ---------------------------------------------------------------------------

def load_accounts():
    raw = os.environ.get("TYPE4ME_MAIL_ACCOUNTS_JSON", "").strip()
    if not raw:
        return []
    try:
        data = json.loads(raw)
    except ValueError as exc:
        log("TYPE4ME_MAIL_ACCOUNTS_JSON is not valid JSON: %s" % exc)
        return []
    if not isinstance(data, list):
        log("TYPE4ME_MAIL_ACCOUNTS_JSON is not an array")
        return []
    accounts = []
    for entry in data:
        if not isinstance(entry, dict):
            continue
        if not entry.get("address") and not entry.get("name"):
            continue
        accounts.append(entry)
    return accounts


def account_name(account):
    return str(account.get("name") or account.get("address") or "")


def pick_account(accounts, requested):
    if not accounts:
        raise MailError(-32010, MSG_NO_ACCOUNTS)
    if requested:
        wanted = str(requested).strip()
        for account in accounts:
            if account_name(account) == wanted:
                return account
        for account in accounts:
            if account_name(account).casefold() == wanted.casefold():
                return account
        raise MailError(-32602, "unknown account", {"account": wanted})
    for account in accounts:
        if account.get("default"):
            return account
    return accounts[0]


def endpoint_config(account, key):
    cfg = account.get(key)
    if isinstance(cfg, dict) and str(cfg.get("host") or "").strip():
        return cfg
    return None


# ---------------------------------------------------------------------------
# Contacts (store/contacts.json, a top-level JSON array)
# ---------------------------------------------------------------------------

def contacts_path():
    return store_dir() / "contacts.json"


def _clean_str_list(value):
    if not isinstance(value, list):
        return []
    out, seen = [], set()
    for item in value:
        if item is None:
            continue
        text = str(item).strip()
        if not text:
            continue
        key = text.casefold()
        if key in seen:
            continue
        seen.add(key)
        out.append(text)
    return out


def load_contacts():
    data = read_json_file(contacts_path(), [])
    if isinstance(data, dict):
        data = data.get("contacts", [])
    if not isinstance(data, list):
        return []
    contacts = []
    for entry in data:
        if not isinstance(entry, dict):
            continue
        name = str(entry.get("name") or "").strip()
        if not name:
            continue
        contacts.append({
            "name": name,
            "emails": _clean_str_list(entry.get("emails")),
            "aliases": _clean_str_list(entry.get("aliases")),
        })
    return contacts


def save_contacts(contacts):
    payload = [{
        "name": contact["name"],
        "emails": list(contact["emails"]),
        "aliases": list(contact["aliases"]),
    } for contact in contacts]
    write_json_file(contacts_path(), payload)


def merge_contact(contacts, name, emails, aliases):
    """Merge into the contact with the same name (or owning one of the emails)."""
    folded = name.casefold()
    target = None
    for contact in contacts:
        if contact["name"].casefold() == folded:
            target = contact
            break
    if target is None:
        wanted = {email.casefold() for email in emails}
        for contact in contacts:
            existing = {email.casefold() for email in contact["emails"]}
            if wanted & existing:
                target = contact
                break
    if target is None:
        target = {"name": name, "emails": [], "aliases": []}
        contacts.append(target)
    for email_addr in emails:
        if email_addr.casefold() not in {e.casefold() for e in target["emails"]}:
            target["emails"].append(email_addr)
    for alias in aliases:
        cleaned = alias.strip()
        if not cleaned or cleaned.casefold() == name.casefold():
            continue
        if cleaned.casefold() not in {a.casefold() for a in target["aliases"]}:
            target["aliases"].append(cleaned)
    return target


def find_contact(contacts, name):
    needle = name.casefold()
    for contact in contacts:
        if contact["name"].casefold() == needle:
            return contact
    for contact in contacts:
        if any(alias.casefold() == needle for alias in contact["aliases"]):
            return contact
    return None


def resolve_recipients(items, contacts):
    """Split raw inputs into resolved recipients and unresolved original strings."""
    resolved, unresolved, seen = [], [], set()
    for raw in items:
        if raw is None:
            continue
        text = str(raw).strip()
        if not text:
            continue
        if "@" in text:
            entry = {"input": text, "address": text}
        else:
            contact = find_contact(contacts, text)
            if contact is None or not contact["emails"]:
                if text not in unresolved:
                    unresolved.append(text)
                continue
            entry = {"input": text, "address": contact["emails"][0], "name": contact["name"]}
        key = entry["address"].casefold()
        if key in seen:
            continue
        seen.add(key)
        resolved.append(entry)
    return resolved, unresolved


# ---------------------------------------------------------------------------
# Pending draft (store/pending_draft.json)
# ---------------------------------------------------------------------------

def pending_path():
    return store_dir() / "pending_draft.json"


def load_pending():
    data = read_json_file(pending_path(), None)
    if isinstance(data, dict) and data.get("draft_id"):
        return data
    return None


def save_pending(draft):
    write_json_file(pending_path(), draft)


def clear_pending():
    try:
        pending_path().unlink()
    except FileNotFoundError:
        pass
    except OSError as exc:
        log("cannot remove pending draft: %s" % exc)


# ---------------------------------------------------------------------------
# MIME helpers
# ---------------------------------------------------------------------------

def _decode_bytes(raw, charset=None):
    candidates = []
    declared = (charset or "").strip().strip('"\'').lower()
    if declared and declared not in ("unknown-8bit", "x-unknown"):
        if declared.startswith("gb") or declared in ("cp936", "x-gbk", "cp2312"):
            candidates.append("gb18030")
        candidates.append(declared)
    candidates.extend(["utf-8", "gb18030", "gbk", "latin-1"])
    for candidate in candidates:
        try:
            return raw.decode(candidate)
        except (LookupError, UnicodeDecodeError):
            continue
    return raw.decode("utf-8", "replace")


def decode_mime_text(value):
    """Decode RFC 2047 encoded words with utf-8/gb18030/latin-1 fallbacks."""
    if value is None:
        return ""
    try:
        chunks = decode_header(value)
    except Exception:
        chunks = [(str(value), None)]
    parts = []
    for chunk, charset in chunks:
        if isinstance(chunk, bytes):
            parts.append(_decode_bytes(chunk, charset))
        else:
            parts.append(str(chunk))
    return "".join(parts).strip()


def sender_display(raw_from):
    if raw_from is None:
        return ""
    decoded = decode_mime_text(raw_from)
    name, address = parseaddr(decoded)
    return (name or address or decoded).strip()


def date_to_iso(raw_date):
    if raw_date is None:
        return ""
    text = str(raw_date).strip()
    if not text:
        return ""
    try:
        parsed = parsedate_to_datetime(text)
    except (TypeError, ValueError, IndexError):
        return text
    if parsed is None:
        return text
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed.isoformat()


def _strip_html(text):
    if not text:
        return ""
    text = re.sub(r"(?is)<(script|style)\b[^>]*>.*?</\1>", " ", text)
    text = re.sub(r"(?i)<br\s*/?>", "\n", text)
    text = re.sub(r"(?i)</(p|div|tr|li|h[1-6])>", "\n", text)
    text = re.sub(r"(?s)<[^>]+>", "", text)
    text = html_lib.unescape(text)
    text = re.sub(r"[ \t\u00a0]+", " ", text)
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip()


def _part_text(part):
    try:
        payload = part.get_payload(decode=True)
    except Exception:
        payload = None
    if payload is None:
        raw = part.get_payload()
        return raw if isinstance(raw, str) else ""
    try:
        charset = part.get_content_charset()
    except Exception:
        charset = None
    return _decode_bytes(payload, charset)


def extract_body(message):
    """Prefer text/plain; fall back to tag-stripped text/html."""
    plain_parts, html_parts = [], []
    for part in message.walk():
        if part.is_multipart():
            continue
        try:
            disposition = (part.get_content_disposition() or "").lower()
        except Exception:
            disposition = ""
        if disposition == "attachment":
            continue
        try:
            content_type = part.get_content_type()
        except Exception:
            continue
        if content_type not in ("text/plain", "text/html"):
            continue
        text = _part_text(part)
        if text is None:
            continue
        if content_type == "text/plain":
            plain_parts.append(text)
        else:
            html_parts.append(text)
    if plain_parts:
        return "\n".join(plain_parts).strip("\n")
    if html_parts:
        return "\n".join(_strip_html(part) for part in html_parts).strip("\n")
    return ""


# ---------------------------------------------------------------------------
# IMAP
# ---------------------------------------------------------------------------

def _imap_open(account):
    cfg = endpoint_config(account, "imap")
    if cfg is None:
        raise MailError(-32010, "imap not configured", {"account": account_name(account)})
    host = str(cfg.get("host")).strip()
    use_ssl = bool(cfg.get("ssl"))
    try:
        port = int(cfg.get("port") or (993 if use_ssl else 143))
    except (TypeError, ValueError):
        port = 993 if use_ssl else 143
    context = ssl.create_default_context()
    if use_ssl:
        conn = imaplib.IMAP4_SSL(host, port, ssl_context=context, timeout=SOCKET_TIMEOUT)
    else:
        conn = imaplib.IMAP4(host, port, timeout=SOCKET_TIMEOUT)
        if cfg.get("starttls"):
            conn.starttls(ssl_context=context)
    username = str(cfg.get("username") or account.get("address") or "")
    password = str(cfg.get("password") or "")
    conn.login(username, password)
    _imap_send_id(conn)
    return conn


def _imap_send_id(conn):
    """NetEase (163/126/qiye) rejects clients that omit ID ("Unsafe Login")."""
    try:
        conn._simple_command("ID", '("name" "type4me" "version" "%s")' % PLUGIN_VERSION)
    except Exception:
        pass


def _imap_session(account, fn, attempts=2):
    """Open a fresh IMAP connection, run fn(conn), logout; retry once on failure."""
    last_exc = None
    for _attempt in range(attempts):
        conn = None
        try:
            conn = _imap_open(account)
            return fn(conn)
        except MailError:
            raise
        except Exception as exc:
            last_exc = exc
            log("imap attempt failed for %s: %s" % (account_name(account), exc))
        finally:
            if conn is not None:
                try:
                    conn.logout()
                except Exception:
                    pass
    raise MailError(-32010, "imap unavailable",
                    {"account": account_name(account), "detail": str(last_exc)[:200]})


def _select_inbox(conn):
    typ, data = conn.select("INBOX", readonly=True)
    if typ != "OK":
        raise RuntimeError("select INBOX failed: %r" % (data,))


def _parse_uid_list(data):
    raw = b""
    if data:
        first = data[0]
        if isinstance(first, bytes):
            raw = first
        elif isinstance(first, str):
            raw = first.encode("ascii", "ignore")
    uids = []
    for token in raw.split():
        if token.isdigit():
            uids.append(int(token))
    uids.sort()
    return uids


def _extract_fetch(data):
    """Pull (meta, literal) out of an imaplib FETCH response."""
    meta = ""
    literal = None
    for item in data or []:
        if isinstance(item, tuple) and len(item) >= 2:
            head, body = item[0], item[1]
            meta = head.decode("utf-8", "replace") if isinstance(head, bytes) else str(head)
            literal = body if isinstance(body, bytes) else None
            break
        if isinstance(item, bytes) and not meta:
            meta = item.decode("utf-8", "replace")
    return meta, literal


def _fetch_summary(conn, uid):
    typ, data = conn.uid("FETCH", str(uid), "(UID FLAGS BODY.PEEK[HEADER.FIELDS (SUBJECT FROM DATE)])")
    if typ != "OK":
        raise RuntimeError("fetch uid %s failed: %r" % (uid, data))
    meta, header_bytes = _extract_fetch(data)
    flags = ""
    match = re.search(r"FLAGS \(([^)]*)\)", meta, re.I)
    if match:
        flags = match.group(1)
    headers = BytesHeaderParser().parsebytes(header_bytes or b"")
    return {
        "email_id": "uid:%d" % uid,
        "subject": decode_mime_text(headers.get("Subject")),
        "sender": sender_display(headers.get("From")),
        "date": date_to_iso(headers.get("Date")),
        "seen": "\\Seen" in flags,
    }


def _folder_name_from_list_line(text):
    match = re.search(r'"([^"]*)"\s*$', text.strip())
    if match:
        return match.group(1)
    parts = text.strip().rsplit(" ", 1)
    return parts[-1].strip('"') if parts else ""


def _find_sent_folder(conn):
    try:
        typ, lines = conn.list()
    except Exception as exc:
        log("LIST folders failed: %s" % exc)
        return None
    if typ != "OK":
        return None
    names = []
    for line in lines or []:
        if isinstance(line, bytes):
            text = line.decode("utf-8", "replace")
        elif isinstance(line, str):
            text = line
        else:
            continue
        name = _folder_name_from_list_line(text)
        if name:
            names.append(name)
        attributes = text.split(")")[0].lower() if ")" in text else text.lower()
        if "\\sent" in attributes:
            return name or "Sent"
    for wanted in ("sent", "sent items", "sent messages", "sent mail", "已发送"):
        for name in names:
            if name.casefold() == wanted:
                return name
    return None


def _since_to_imap_date(value):
    now = datetime.now()
    if value is None or (isinstance(value, str) and not value.strip()):
        target = now - timedelta(days=7)
    elif isinstance(value, str) and value.strip() == "today":
        target = now.replace(hour=0, minute=0, second=0, microsecond=0)
    elif isinstance(value, str) and value.strip() == "7d":
        target = now - timedelta(days=7)
    elif isinstance(value, str) and value.strip() == "30d":
        target = now - timedelta(days=30)
    elif isinstance(value, str):
        try:
            target = datetime.strptime(value.strip()[:10], "%Y-%m-%d")
        except ValueError:
            raise MailError(-32602, "invalid since", {"since": value})
    else:
        raise MailError(-32602, "invalid since")
    return "%02d-%s-%04d" % (target.day, MONTH_NAMES[target.month - 1], target.year)


def _parse_limit(value):
    if value is None:
        return DEFAULT_LIMIT
    if isinstance(value, bool):
        raise MailError(-32602, "invalid limit")
    try:
        limit = int(value)
    except (TypeError, ValueError):
        raise MailError(-32602, "invalid limit")
    if limit <= 0:
        raise MailError(-32602, "invalid limit")
    return min(limit, MAX_LIMIT)


def _server_search(conn, query, since_date):
    """UID SEARCH with CHARSET UTF-8; None when the server rejects it."""
    escaped = query.replace("\\", "\\\\").replace('"', '\\"')
    quoted = ('"' + escaped + '"').encode("utf-8")
    try:
        typ, data = conn.uid(
            "SEARCH", "CHARSET", "UTF-8", "SINCE", since_date,
            "OR", "SUBJECT", quoted,
            "OR", "FROM", quoted,
            "TEXT", quoted,
        )
    except Exception as exc:
        log("charset search failed: %s" % exc)
        return None
    if typ != "OK":
        log("charset search rejected: %r" % (data,))
        return None
    return _parse_uid_list(data)


def _client_search(conn, query, since_date, limit):
    """Fetch the most recent 200 headers and substring-match locally."""
    typ, data = conn.uid("SEARCH", "SINCE", since_date)
    if typ != "OK":
        raise RuntimeError("search failed: %r" % (data,))
    recent = list(reversed(_parse_uid_list(data)))[:CLIENT_SEARCH_SCAN]
    needle = query.casefold()
    summaries = []
    for uid in recent:
        summary = _fetch_summary(conn, uid)
        haystack = (summary["subject"] + " " + summary["sender"]).casefold()
        if needle in haystack:
            summaries.append(summary)
            if len(summaries) >= limit:
                break
    return summaries


def _with_fallback(accounts, account, operation):
    """Run an IMAP operation; retry via mail163 when the qiye account fails."""
    try:
        return account, operation(account), None
    except MailError as exc:
        if exc.code != -32010:
            raise
        if account_name(account) != "qiye":
            raise
        fallback = None
        for candidate in accounts:
            if account_name(candidate) == "mail163" and endpoint_config(candidate, "imap"):
                fallback = candidate
                break
        if fallback is None:
            raise
        log("qiye unavailable (%s); falling back to mail163" % exc.message)
        return fallback, operation(fallback), FALLBACK_NOTE


# ---------------------------------------------------------------------------
# SMTP
# ---------------------------------------------------------------------------

def _build_message(account, draft):
    sender_address = str(account.get("address") or "").strip()
    sender_name = str(account.get("display_name") or "").strip()
    if not sender_address:
        raise MailError(-32010, "smtp sender address missing", {"account": account_name(account)})

    def format_items(items):
        pieces = []
        for item in items or []:
            display = str(item.get("name") or "").strip()
            address = str(item.get("address") or "").strip()
            if not address:
                continue
            pieces.append(formataddr((display, address)) if display else address)
        return ", ".join(pieces)

    message = EmailMessage()
    message["From"] = formataddr((sender_name, sender_address)) if sender_name else sender_address
    message["To"] = format_items(draft.get("to") or [])
    cc_value = format_items(draft.get("cc") or [])
    if cc_value:
        message["Cc"] = cc_value
    message["Subject"] = str(draft.get("subject") or "")
    message["Date"] = formatdate(localtime=True)
    domain = sender_address.split("@", 1)[1] if "@" in sender_address else None
    message["Message-ID"] = make_msgid(domain=domain)
    message.set_content(str(draft.get("body") or ""))
    return message


def _smtp_deliver(account, message, recipients):
    cfg = endpoint_config(account, "smtp")
    if cfg is None:
        raise MailError(-32010, "smtp not configured", {"account": account_name(account)})
    host = str(cfg.get("host")).strip()
    use_ssl = bool(cfg.get("ssl"))
    try:
        port = int(cfg.get("port") or (465 if use_ssl else 587))
    except (TypeError, ValueError):
        port = 465 if use_ssl else 587
    context = ssl.create_default_context()
    server = None
    try:
        if use_ssl:
            server = smtplib.SMTP_SSL(host, port, timeout=SOCKET_TIMEOUT, context=context)
        else:
            server = smtplib.SMTP(host, port, timeout=SOCKET_TIMEOUT)
            try:
                server.ehlo()
            except Exception:
                pass
            if cfg.get("starttls"):
                server.starttls(context=context)
                server.ehlo()
        username = str(cfg.get("username") or account.get("address") or "")
        password = str(cfg.get("password") or "")
        if username:
            server.login(username, password)
        from_address = str(account.get("address") or username)
        server.send_message(message, from_addr=from_address, to_addrs=recipients)
    except MailError:
        raise
    except Exception as exc:
        raise MailError(-32010, "smtp send failed",
                        {"account": account_name(account), "detail": str(exc)[:300]})
    finally:
        if server is not None:
            try:
                server.quit()
            except Exception:
                try:
                    server.close()
                except Exception:
                    pass


def _append_sent_copy(account, raw_message):
    r"""Best-effort APPEND into the \Sent folder; never raises."""
    if endpoint_config(account, "imap") is None:
        return False

    def operation(acct):
        def run(conn):
            folder = _find_sent_folder(conn)
            if not folder:
                log("no Sent folder found for %s" % account_name(acct))
                return False
            stamp = imaplib.Time2Internaldate(datetime.now().astimezone())
            typ, data = conn.append(folder, "(\\Seen)", stamp, raw_message)
            if typ != "OK":
                log("append to %r failed: %r" % (folder, data))
            return typ == "OK"
        return _imap_session(acct, run)

    try:
        return bool(operation(account))
    except Exception as exc:
        log("sent copy failed for %s: %s" % (account_name(account), exc))
        return False


# ---------------------------------------------------------------------------
# Method handlers
# ---------------------------------------------------------------------------

def handle_ping(_params):
    return {"ok": True, "accounts": len(load_accounts()), "version": PLUGIN_VERSION}


def handle_accounts(_params):
    accounts = load_accounts()
    entries = []
    default_name = None
    for account in accounts:
        name = account_name(account)
        is_default = bool(account.get("default"))
        if is_default and default_name is None:
            default_name = name
        entries.append({
            "name": name,
            "address": str(account.get("address") or ""),
            "default": is_default,
            "can_read": endpoint_config(account, "imap") is not None,
            "can_send": endpoint_config(account, "smtp") is not None,
        })
    if default_name is None and entries:
        default_name = entries[0]["name"]
    return {"accounts": entries, "default": default_name}


def _derive_subject(body):
    flat = body.replace("\r", "").replace("\n", "").strip()
    return flat[:20] + "…"


def handle_draft(params):
    accounts = load_accounts()
    account = pick_account(accounts, params.get("account"))
    to_input = params.get("to")
    if not isinstance(to_input, list) or not to_input:
        raise MailError(-32602, "invalid params", {"field": "to"})
    cc_input = params.get("cc")
    if cc_input is None:
        cc_input = []
    if not isinstance(cc_input, list):
        raise MailError(-32602, "invalid params", {"field": "cc"})
    body = params.get("body")
    if not isinstance(body, str) or not body.strip():
        raise MailError(-32602, "invalid params", {"field": "body"})
    subject = params.get("subject")
    if subject is not None and not isinstance(subject, str):
        raise MailError(-32602, "invalid params", {"field": "subject"})

    contacts = load_contacts()
    to_resolved, to_missing = resolve_recipients(to_input, contacts)
    cc_resolved, cc_missing = resolve_recipients(cc_input, contacts)
    unresolved = []
    for name in to_missing + cc_missing:
        if name not in unresolved:
            unresolved.append(name)

    final_subject = (subject or "").strip() or _derive_subject(body)
    draft = {
        "draft_id": uuid.uuid4().hex,
        "account": account_name(account),
        "to": to_resolved,
        "cc": cc_resolved,
        "unresolved": unresolved,
        "subject": final_subject,
        "body": body,
        "created_at": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
    }
    save_pending(draft)
    return {
        "draft_id": draft["draft_id"],
        "account": draft["account"],
        "to": draft["to"],
        "cc": draft["cc"],
        "unresolved": draft["unresolved"],
        "subject": draft["subject"],
        "body": draft["body"],
    }


def handle_send(params):
    draft = load_pending()
    if draft is None:
        raise MailError(-32602, MSG_NO_PENDING_DRAFT)
    draft_id = params.get("draft_id")
    if draft_id is not None and str(draft_id) != str(draft.get("draft_id")):
        raise MailError(-32602, MSG_NO_PENDING_DRAFT,
                        {"expected": draft.get("draft_id"), "received": str(draft_id)})
    unresolved = draft.get("unresolved") or []
    if unresolved:
        raise MailError(-32602, MSG_UNRESOLVED, {"unresolved": unresolved})

    accounts = load_accounts()
    account = pick_account(accounts, draft.get("account"))
    message = _build_message(account, draft)
    to_addresses = [str(item.get("address")) for item in (draft.get("to") or []) if item.get("address")]
    cc_addresses = [str(item.get("address")) for item in (draft.get("cc") or []) if item.get("address")]
    if not to_addresses:
        raise MailError(-32602, MSG_UNRESOLVED, {"unresolved": []})

    _smtp_deliver(account, message, to_addresses + cc_addresses)

    sent_copy_saved = False
    if account.get("save_to_sent", True) and endpoint_config(account, "imap"):
        sent_copy_saved = _append_sent_copy(account, message.as_bytes())

    clear_pending()
    return {
        "ok": True,
        "account": account_name(account),
        "to": to_addresses,
        "subject": str(draft.get("subject") or ""),
        "sent_copy_saved": bool(sent_copy_saved),
    }


def handle_cancel(params):
    draft = load_pending()
    draft_id = params.get("draft_id")
    if draft is not None and draft_id is not None and str(draft_id) != str(draft.get("draft_id")):
        # A stale cancel must not silently discard a newer draft.
        log("ignoring cancel for draft %s (pending is %s)" % (draft_id, draft.get("draft_id")))
        return {"ok": True}
    clear_pending()
    return {"ok": True}


def handle_list(params):
    accounts = load_accounts()
    account = pick_account(accounts, params.get("account"))
    since_date = _since_to_imap_date(params.get("since"))
    limit = _parse_limit(params.get("limit"))

    def operation(acct):
        def run(conn):
            _select_inbox(conn)
            typ, data = conn.uid("SEARCH", "SINCE", since_date)
            if typ != "OK":
                raise RuntimeError("search SINCE failed: %r" % (data,))
            chosen = list(reversed(_parse_uid_list(data)))[:limit]
            return [_fetch_summary(conn, uid) for uid in chosen]
        return _imap_session(acct, run)

    used, emails, note = _with_fallback(accounts, account, operation)
    result = {"account": account_name(used), "emails": emails}
    if note:
        result["note"] = note
    return result


def handle_search(params):
    query = params.get("query")
    if not isinstance(query, str) or not query.strip():
        raise MailError(-32602, "invalid params", {"field": "query"})
    query = re.sub(r"[\x00-\x1f\x7f]", " ", query).strip()
    accounts = load_accounts()
    account = pick_account(accounts, params.get("account"))
    since_date = _since_to_imap_date(params.get("since"))
    limit = _parse_limit(params.get("limit"))

    def operation(acct):
        def run(conn):
            _select_inbox(conn)
            uids = _server_search(conn, query, since_date)
            if uids is None:
                log("server rejected CHARSET search; matching headers client-side")
                return _client_search(conn, query, since_date, limit)
            chosen = list(reversed(uids))[:limit]
            return [_fetch_summary(conn, uid) for uid in chosen]
        return _imap_session(acct, run)

    used, emails, note = _with_fallback(accounts, account, operation)
    result = {"account": account_name(used), "emails": emails}
    if note:
        result["note"] = note
    return result


def handle_read(params):
    email_id = params.get("email_id")
    if not isinstance(email_id, str) or not re.fullmatch(r"uid:\d+", email_id.strip()):
        raise MailError(-32602, "invalid email_id", {"email_id": str(email_id)})
    email_id = email_id.strip()
    uid = int(email_id.split(":", 1)[1])
    accounts = load_accounts()
    account = pick_account(accounts, params.get("account"))

    def operation(acct):
        def run(conn):
            _select_inbox(conn)
            typ, data = conn.uid("FETCH", str(uid), "(UID FLAGS BODY.PEEK[])")
            if typ != "OK":
                raise RuntimeError("fetch body failed: %r" % (data,))
            _meta, raw = _extract_fetch(data)
            if not raw:
                raise MailError(-32010, "email not found", {"email_id": email_id})
            return raw
        return _imap_session(acct, run)

    raw = operation(account)
    message = BytesParser(policy=email_policy.default).parsebytes(raw)
    body = extract_body(message)
    truncated = len(body) > BODY_LIMIT
    if truncated:
        body = body[:BODY_LIMIT]
    return {
        "account": account_name(account),
        "email_id": email_id,
        "subject": decode_mime_text(message.get("Subject")),
        "sender": sender_display(message.get("From")),
        "date": date_to_iso(message.get("Date")),
        "body": body,
        "truncated": truncated,
    }


def handle_contacts_list(_params):
    contacts = load_contacts()
    return {"contacts": [{
        "name": contact["name"],
        "emails": list(contact["emails"]),
        "aliases": list(contact["aliases"]),
    } for contact in contacts]}


def handle_contacts_upsert(params):
    name = params.get("name")
    email_addr = params.get("email")
    if not isinstance(name, str) or not name.strip():
        raise MailError(-32602, "invalid params", {"field": "name"})
    if not isinstance(email_addr, str) or "@" not in email_addr:
        raise MailError(-32602, "invalid params", {"field": "email"})
    aliases = params.get("aliases")
    if aliases is None:
        aliases = []
    if not isinstance(aliases, list):
        raise MailError(-32602, "invalid params", {"field": "aliases"})
    contacts = load_contacts()
    merge_contact(contacts, name.strip(), [email_addr.strip()], [str(a) for a in aliases if a is not None])
    save_contacts(contacts)
    return {"ok": True}


def handle_contacts_remove(params):
    name = params.get("name")
    if not isinstance(name, str) or not name.strip():
        raise MailError(-32602, "invalid params", {"field": "name"})
    wanted = name.strip().casefold()
    contacts = [c for c in load_contacts() if c["name"].casefold() != wanted]
    save_contacts(contacts)
    return {"ok": True}


def handle_contacts_seed(params):
    entries = params.get("contacts")
    if not isinstance(entries, list):
        raise MailError(-32602, "invalid params", {"field": "contacts"})
    contacts = load_contacts()
    count = 0
    for entry in entries:
        if not isinstance(entry, dict):
            continue
        name = str(entry.get("name") or "").strip()
        emails = entry.get("emails") if isinstance(entry.get("emails"), list) else [entry.get("email")]
        emails = _clean_str_list(emails)
        aliases = _clean_str_list(entry.get("aliases") or [])
        if not name or not emails:
            continue
        merge_contact(contacts, name, emails, aliases)
        count += 1
    save_contacts(contacts)
    return {"ok": True, "count": count}


METHODS = {
    "ping": handle_ping,
    "mail.accounts": handle_accounts,
    "mail.draft": handle_draft,
    "mail.send": handle_send,
    "mail.cancel": handle_cancel,
    "mail.list": handle_list,
    "mail.search": handle_search,
    "mail.read": handle_read,
    "mail.contacts.list": handle_contacts_list,
    "mail.contacts.upsert": handle_contacts_upsert,
    "mail.contacts.remove": handle_contacts_remove,
    "mail.contacts.seed": handle_contacts_seed,
}


def dispatch(method, params):
    handler = METHODS.get(method)
    if handler is None:
        raise MailError(-32601, "unknown method", {"method": method})
    if method != "ping" and not load_accounts():
        raise MailError(-32010, MSG_NO_ACCOUNTS)
    return handler(params)


# ---------------------------------------------------------------------------
# JSON-RPC loop
# ---------------------------------------------------------------------------

def _write_response(payload):
    line = json.dumps(payload, ensure_ascii=False)
    try:
        sys.stdout.write(line + "\n")
        sys.stdout.flush()
    except (BrokenPipeError, ValueError) as exc:
        log("stdout closed: %s" % exc)
        raise SystemExit(0)


def _error_payload(request_id, code, message, data=None):
    error = {"code": int(code), "message": message}
    if data is not None:
        error["data"] = data
    return {"jsonrpc": "2.0", "id": request_id, "error": error}


def main():
    for stream, kwargs in ((sys.stdin, {"encoding": "utf-8", "errors": "replace"}),
                           (sys.stdout, {"encoding": "utf-8"})):
        try:
            stream.reconfigure(**kwargs)
        except Exception:
            pass
    log("mail plugin %s starting, accounts=%d" % (PLUGIN_VERSION, len(load_accounts())))

    for raw_line in sys.stdin:
        line = raw_line.strip()
        if not line:
            continue
        try:
            request = json.loads(line)
        except ValueError as exc:
            log("invalid JSON on stdin: %s" % exc)
            _write_response(_error_payload(None, -32700, "parse error"))
            continue
        if not isinstance(request, dict):
            _write_response(_error_payload(None, -32600, "invalid request"))
            continue
        request_id = request.get("id")
        if request_id is None:
            continue  # notification: no response
        method = request.get("method")
        if not isinstance(method, str) or not method:
            _write_response(_error_payload(request_id, -32600, "invalid request"))
            continue
        params = request.get("params")
        if params is None:
            params = {}
        if not isinstance(params, dict):
            _write_response(_error_payload(request_id, -32602, "invalid params"))
            continue
        try:
            result = dispatch(method, params)
        except MailError as exc:
            log("%s failed: %s %s" % (method, exc.message, exc.data if exc.data else ""))
            _write_response(_error_payload(request_id, exc.code, exc.message, exc.data))
            continue
        except Exception as exc:  # never let the process die on a request
            log("unhandled error in %s: %r" % (method, exc))
            _write_response(_error_payload(request_id, -32010, "internal error",
                                           {"detail": str(exc)[:200]}))
            continue
        _write_response({"jsonrpc": "2.0", "id": request_id, "result": result})

    log("stdin closed, exiting")
    return 0


if __name__ == "__main__":
    sys.exit(main())
