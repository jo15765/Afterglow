"""Play on TV through the sync (lib/services/play_on_tv/, dev-notes/features.md
"Play on TV"): a phone on a sync asks one of the sync's TVs to play something
when the two aren't on the same Wi-Fi.

While VesperTV is open on a TV of the sync (Play on TV on), the TV holds one
long-poll for its own place on the sync. A phone of the same sync posts a
message for that place; the TV takes it, plays, and posts its answer, which
goes back to the phone's waiting request. Message and answer are sealed on the
devices with a key derived from the sync secret: this relay passes opaque
bytes it can't read. Nothing is written anywhere: messages wait in memory for
at most TTL seconds, and the queue's name is a hash of the sync id + place.

relay.py checks every call first (X-Vault-Token of the sync, the caller's own
X-Sync-Device being a live place on that sync, the per-IP sync budget):

    GET  /api/sync/<id>/play          the TV's poll: 200 {"id","from","b"}
                                      (b = the sealed message, base64url) or
                                      204 after POLL_WAIT
    POST /api/sync/<id>/play/<slot>   a phone -> the TV at that place; body =
                                      the sealed message (<= MAX_BODY). 200 +
                                      the TV's sealed answer; 409 X-Play-Error:
                                      offline (VesperTV isn't open there) or
                                      no-device (not a place of this sync);
                                      504 no-answer (the TV took it, no answer)
    POST /api/sync/<id>/play/reply    the TV's answer {"id","b"} -> 204, 404
"""
import base64
import binascii
import hashlib
import json
import threading
import time
import uuid

POLL_WAIT = 50          # seconds the TV's poll is held open (nginx: 60 s)
ONLINE = 70             # a TV that polled this recently counts as open
TTL = 30                # a message waits this long for its TV to take it
WAIT = 25               # then this long for the TV's answer
MAX_BODY = 16 * 1024    # a sealed message is well under 2 KB
MAX_PENDING = 5         # queued messages per TV
SENDS_PER_HOUR = 120    # messages per sync
MAX_POLLERS = 400       # TVs held open at once (each holds a thread)
MAX_WAITERS = 200       # phones waiting for an answer at once
MAX_BOXES = 5000        # memory cap

PLAY_ERROR = "X-Play-Error"


class _Box:
    """One TV's place on one sync."""
    __slots__ = ("queue", "waiting", "seen", "cond")

    def __init__(self):
        self.queue = []      # [(rid, sender slot, body, queued at)]
        self.waiting = {}    # rid -> {"picked": bool, "reply": bytes|None}
        self.seen = 0.0
        self.cond = threading.Condition(_lock)


_lock = threading.Lock()
_boxes = {}
_sends = {}       # sync hash -> [send times in the last hour]
_pollers = 0
_waiters = 0


def _sync_hash(sid):
    return hashlib.sha256(sid.encode()).hexdigest()[:32]


def _key(sid, slot):
    return _sync_hash(sid) + "/" + slot


def _box(key, now):
    box = _boxes.get(key)
    if box is None:
        if len(_boxes) >= MAX_BOXES:
            idle = [k for k, b in _boxes.items()
                    if not b.waiting and not b.queue and now - b.seen > ONLINE]
            for k in idle:
                del _boxes[k]
            if len(_boxes) >= MAX_BOXES and _boxes:
                del _boxes[min(_boxes, key=lambda k: _boxes[k].seen)]
        box = _boxes[key] = _Box()
    return box


def online(sid, slot, clock=time.time):
    """Whether VesperTV is open with Play on TV on at that place (relay.py's
    Devices on this sync list says so)."""
    with _lock:
        box = _boxes.get(_key(sid, slot))
        return box is not None and clock() - box.seen < ONLINE


def _error(h, code, why, retry=None):
    h.send_response(code)
    h.send_header(PLAY_ERROR, why)
    if retry is not None:
        h.send_header("Retry-After", str(retry))
    h.send_header("Content-Length", "0")
    h.send_header("Cache-Control", "no-store")
    h.end_headers()


def _body(h, limit):
    try:
        length = int(h.headers.get("Content-Length", "0"))
    except ValueError:
        return None
    if length <= 0 or length > limit:
        return None
    data = h.rfile.read(length)
    return data if len(data) == length else None


def poll(h, sid, me, clock=time.time):
    """The TV at place [me] waits for a message."""
    global _pollers
    key = _key(sid, me)
    full = False
    item = None
    with _lock:
        if _pollers >= MAX_POLLERS:
            full = True
        else:
            _pollers += 1
            try:
                now = clock()
                box = _box(key, now)
                box.seen = now
                deadline = now + POLL_WAIT
                while True:
                    # A message its phone stopped waiting for is dropped.
                    box.queue = [q for q in box.queue if q[0] in box.waiting]
                    if box.queue:
                        item = box.queue.pop(0)
                        box.waiting[item[0]]["picked"] = True
                        box.cond.notify_all()
                        break
                    left = deadline - clock()
                    if left <= 0:
                        break
                    box.cond.wait(min(left, 5))
                    box.seen = clock()
            finally:
                _pollers -= 1
    if full:
        return _error(h, 503, "busy", retry=60)
    if item is None:
        return h._send(204)
    rid, sender, body, _ = item
    out = {"id": rid, "from": sender,
           "b": base64.urlsafe_b64encode(body).decode().rstrip("=")}
    return h._send(200, json.dumps(out).encode())


def send(h, sid, me, target, clock=time.time):
    """A phone at place [me] sends to the TV at place [target] and waits for
    its answer."""
    global _waiters
    body = _body(h, MAX_BODY)
    if body is None:
        return h._send(413 if h.headers.get("Content-Length") else 400)
    if target == me:
        return _error(h, 409, "no-device")
    now = clock()
    sync = _sync_hash(sid)
    refused = None
    with _lock:
        hits = [t for t in _sends.get(sync, []) if t > now - 3600]
        box = _boxes.get(_key(sid, target))
        if len(hits) >= SENDS_PER_HOUR:
            refused = (429, None)
        elif box is None or now - box.seen >= ONLINE:
            refused = (409, "offline")
        elif _waiters >= MAX_WAITERS or len(box.queue) >= MAX_PENDING:
            refused = (503, "busy")
        else:
            hits.append(now)
        _sends[sync] = hits
        if len(_sends) > MAX_BOXES:
            for k in [k for k, v in _sends.items() if not v or v[-1] < now - 3600]:
                del _sends[k]
    if refused is not None:
        code, why = refused
        if why is None:
            return h._send(code)
        return _error(h, code, why, retry=5 if code == 503 else None)
    with _lock:
        box = _boxes.get(_key(sid, target))
        if box is None:
            return _error(h, 409, "offline")
        rid = uuid.uuid4().hex
        slot = {"picked": False, "reply": None}
        box.waiting[rid] = slot
        box.queue.append((rid, me, body, now))
        box.cond.notify_all()
        _waiters += 1
        try:
            pick_by = now + TTL
            answer_by = None
            while slot["reply"] is None:
                t = clock()
                if not slot["picked"]:
                    if t >= pick_by:
                        break
                    box.cond.wait(min(pick_by - t, 5))
                    continue
                if answer_by is None:
                    answer_by = t + WAIT
                if t >= answer_by:
                    break
                box.cond.wait(min(answer_by - t, 5))
        finally:
            _waiters -= 1
            box.waiting.pop(rid, None)
            box.queue = [q for q in box.queue if q[0] != rid]
        picked, reply = slot["picked"], slot["reply"]
    if reply is not None:
        return h._send(200, reply, "application/octet-stream")
    return _error(h, 504, "no-answer") if picked else _error(h, 409, "offline")


def reply(h, sid, me, clock=time.time):
    """The TV at place [me] answers message "id"."""
    raw = _body(h, MAX_BODY * 2)
    if raw is None:
        return h._send(413 if h.headers.get("Content-Length") else 400)
    try:
        data = json.loads(raw)
        rid = data["id"]
        b = data["b"]
        if not isinstance(rid, str) or not isinstance(b, str):
            raise ValueError
        answer = base64.urlsafe_b64decode(b + "=" * (-len(b) % 4))
        if not answer or len(answer) > MAX_BODY:
            raise ValueError
    except (ValueError, KeyError, TypeError, binascii.Error):
        return h._send(400)
    with _lock:
        box = _boxes.get(_key(sid, me))
        slot = box.waiting.get(rid) if box is not None else None
        if box is not None:
            box.seen = clock()
        if slot is not None:
            slot["reply"] = answer
            box.cond.notify_all()
    return h._send(204 if slot is not None else 404)
