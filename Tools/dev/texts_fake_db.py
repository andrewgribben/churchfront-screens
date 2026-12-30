#!/usr/bin/env python3
"""Adds a made-up incoming message to a made-up Messages database, for trying Text Ask Claude in a test copy.

The database is the one a test copy makes when CUESCREENS_TEXT_DB names a file that isn't there yet (laid out as
Messages lays out its own). Never point this at ~/Library/Messages: it refuses.

  texts_fake_db.py <chat.db> --from +447700900101 "Please add a notice for the supper" [--attach a.png b.heic]
  options: --to <account>  --group  --from-me  --sms  --age <seconds>
"""
import argparse, os, sqlite3, sys, time, uuid

p = argparse.ArgumentParser()
p.add_argument("db"); p.add_argument("text")
p.add_argument("--from", dest="sender", required=True)
p.add_argument("--to", default="screens@example.org")
p.add_argument("--attach", nargs="*", default=[])
p.add_argument("--group", action="store_true"); p.add_argument("--from-me", action="store_true"); p.add_argument("--sms", action="store_true")
p.add_argument("--age", type=float, default=0)
a = p.parse_args()
if "/Library/Messages" in os.path.realpath(a.db): sys.exit("That is the real Messages database. This only writes to a made-up one.")
if not os.path.exists(a.db): sys.exit("No database there yet: start the test copy with CUESCREENS_TEXT_DB set to this path first.")

service = "SMS" if a.sms else "iMessage"
db = sqlite3.connect(a.db, timeout=10)
c = db.cursor()
row = c.execute("SELECT ROWID FROM handle WHERE id = ? AND service = ?", (a.sender, service)).fetchone()
handle = row[0] if row else c.execute("INSERT INTO handle (id, service) VALUES (?, ?)", (a.sender, service)).lastrowid
guid = ("iMessage;+;chat" if a.group else "iMessage;-;") + a.sender
row = c.execute("SELECT ROWID FROM chat WHERE guid = ?", (guid,)).fetchone()
if row: chat = row[0]
else:
    chat = c.execute("INSERT INTO chat (guid, style, chat_identifier, service_name, account_login) VALUES (?, ?, ?, ?, ?)",
                     (guid, 43 if a.group else 45, a.sender, service, "E:" + a.to)).lastrowid
    c.execute("INSERT INTO chat_handle_join (chat_id, handle_id) VALUES (?, ?)", (chat, handle))
# Messages counts nanoseconds from the start of 2001.
stamp = int((time.time() - 978307200 - a.age) * 1_000_000_000)
m = c.execute("""INSERT INTO message (guid, text, handle_id, service, account, date, is_from_me, cache_has_attachments, destination_caller_id)
                 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)""",
              (str(uuid.uuid4()), a.text, handle, service, "E:" + a.to, stamp, int(a.from_me), int(bool(a.attach)), a.to)).lastrowid
c.execute("INSERT INTO chat_message_join (chat_id, message_id, message_date) VALUES (?, ?, ?)", (chat, m, stamp))
for f in a.attach:
    g = str(uuid.uuid4()); ext = os.path.splitext(f)[1].lower().lstrip(".")
    mime = "application/pdf" if ext == "pdf" else "image/" + ext
    att = c.execute("INSERT INTO attachment (guid, original_guid, filename, mime_type, transfer_state, transfer_name) VALUES (?, ?, ?, ?, 5, ?)",
                    (g, g, os.path.abspath(f), mime, os.path.basename(f))).lastrowid
    c.execute("INSERT INTO message_attachment_join (message_id, attachment_id) VALUES (?, ?)", (m, att))
db.commit()
print(m)
