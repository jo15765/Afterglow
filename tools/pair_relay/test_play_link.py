"""Play on TV through the sync (play_link.py): a phone's sealed message to a
TV of the same sync, over the TV's long-poll. Local only, standard library.

Run from the repository root:
    python -m unittest discover -s tools/pair_relay -p "test_*.py" -v
"""
import base64
import http.client
import json
from pathlib import Path
import tempfile
import threading
import time
import types
import unittest
from unittest.mock import patch

import play_link
import relay


class PlayLinkTests(unittest.TestCase):
    sid = "fixture_play_sync_0123456789"
    token = "fixture_play_token_0123456789012345678901"
    tv = "fixture_play_tv_device_0123"
    phone = "fixture_play_phone_device_01"
    stranger = "fixture_play_stranger_dev_01"
    blob = b"\x01" + bytes(range(63))

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="vesper-play-test-")
        self.addCleanup(self.directory.cleanup)
        self.now = 1_800_000_000
        self.patches = [
            patch.object(relay, "VAULT_DIR", self.directory.name),
            patch.object(relay, "REQUIRE_APP", True),
            # Only relay's own clock (the meta's check-ins).
            patch.object(relay, "time", types.SimpleNamespace(time=lambda: self.now)),
            patch.object(play_link, "POLL_WAIT", 3),
            patch.object(play_link, "TTL", 1),
            patch.object(play_link, "WAIT", 1),
        ]
        for item in self.patches:
            item.start()
            self.addCleanup(item.stop)
        relay._sync_hits.clear()
        play_link._boxes.clear()
        play_link._sends.clear()
        self.server = relay.ThreadingHTTPServer(("127.0.0.1", 0), relay.Handler)
        self.server.daemon_threads = True
        self.thread = threading.Thread(
            target=self.server.serve_forever, kwargs={"poll_interval": .01}, daemon=True)
        self.thread.start()
        self.addCleanup(self.close_server)
        # The sync with two places: the TV and the phone.
        status, _, _ = self.request("PUT", path=self.sync_path(), body=self.blob,
                                    headers={"If-Match": '"0"', "X-Sync-Device": self.tv})
        self.assertEqual(status, 204)
        self.assertEqual(self.request(path=self.sync_path(), device=self.phone)[0], 200)

    def close_server(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=2)

    def sync_path(self, suffix=""):
        return f"/api/sync/{self.sid}{suffix}"

    def request(self, method="GET", *, path=None, body=None, headers=None,
                device=None, token=None):
        connection = http.client.HTTPConnection(*self.server.server_address, timeout=10)
        h = {"X-VesperTV-App": "VesperTV", "X-Vault-Token": token or self.token}
        if device is not None:
            h["X-Sync-Device"] = device
        h.update(headers or {})
        try:
            connection.request(method, path, body=body, headers=h)
            response = connection.getresponse()
            return response.status, dict(response.getheaders()), response.read()
        finally:
            connection.close()

    def poll(self, device=None):
        return self.request(path=self.sync_path("/play"), device=device or self.tv)

    def send(self, slot, body=b"sealed message", device=None, token=None):
        return self.request("POST", path=self.sync_path("/play/" + slot), body=body,
                            device=device or self.phone, token=token)

    def answer(self, rid, reply, device=None):
        body = json.dumps({"id": rid, "b": base64.urlsafe_b64encode(reply).decode()})
        return self.request("POST", path=self.sync_path("/play/reply"),
                            body=body.encode(), device=device or self.tv)

    def tv_online(self):
        """Holds the TV's poll open in a thread; returns it and what it got."""
        got = {}

        def run():
            got["poll"] = self.poll()

        t = threading.Thread(target=run)
        t.start()
        key = play_link._key(self.sid, relay._device_hash(self.tv))
        for _ in range(300):
            box = play_link._boxes.get(key)
            if box is not None and box.seen > 0:
                break
            time.sleep(0.01)
        return t, got

    def files(self):
        return sorted(p.name for p in Path(self.directory.name).iterdir())

    def test_phone_message_reaches_the_tv_and_its_answer_comes_back(self):
        before = (self.files(), Path(self.directory.name, f"s.{self.sid}.meta").read_bytes())
        tv_slot = relay._device_hash(self.tv)
        t, got = self.tv_online()
        result = {}

        def phone():
            result["send"] = self.send(tv_slot, b"\x01sealed play")

        p = threading.Thread(target=phone)
        p.start()
        t.join(5)
        status, _, body = got["poll"]
        self.assertEqual(status, 200)
        item = json.loads(body)
        self.assertEqual(item["from"], relay._device_hash(self.phone))
        sealed = base64.urlsafe_b64decode(item["b"] + "=" * (-len(item["b"]) % 4))
        self.assertEqual(sealed, b"\x01sealed play")
        self.assertEqual(self.answer(item["id"], b"\x01sealed answer")[0], 204)
        p.join(5)
        status, _, body = result["send"]
        self.assertEqual((status, body), (200, b"\x01sealed answer"))
        # Memory only: the sync's files are as they were.
        self.assertEqual(before, (self.files(),
                                  Path(self.directory.name, f"s.{self.sid}.meta").read_bytes()))
        # A second answer to the same message goes nowhere.
        self.assertEqual(self.answer(item["id"], b"\x01late")[0], 404)

    def test_tv_not_open_is_offline_at_once(self):
        status, headers, _ = self.send(relay._device_hash(self.tv))
        self.assertEqual((status, headers.get("X-Play-Error")), (409, "offline"))

    def test_devices_list_says_which_tv_takes_messages_now(self):
        tv_slot = relay._device_hash(self.tv)

        def listing():
            status, _, body = self.request(path=self.sync_path("/devices"), device=self.phone)
            self.assertEqual(status, 200)
            return {d["id"]: d.get("play", False) for d in json.loads(body)["devices"]}

        self.assertEqual(listing()[tv_slot], False)
        t, _ = self.tv_online()
        self.assertEqual(listing()[tv_slot], True)
        self.assertEqual(listing()[relay._device_hash(self.phone)], False)
        t.join(5)

    def test_tv_took_it_but_never_answered_is_no_answer(self):
        tv_slot = relay._device_hash(self.tv)
        t, got = self.tv_online()
        status, headers, _ = self.send(tv_slot)
        t.join(5)
        self.assertEqual(got["poll"][0], 200)
        self.assertEqual((status, headers.get("X-Play-Error")), (504, "no-answer"))

    def test_open_tv_that_does_not_poll_again_in_time_is_offline(self):
        tv_slot = relay._device_hash(self.tv)
        with patch.object(play_link, "POLL_WAIT", 0.2):
            self.assertEqual(self.poll()[0], 204)  # seen, then gone
        status, headers, _ = self.send(tv_slot)
        self.assertEqual((status, headers.get("X-Play-Error")), (409, "offline"))
        # The message its phone stopped waiting for is never handed out.
        with patch.object(play_link, "POLL_WAIT", 0.2):
            self.assertEqual(self.poll()[0], 204)

    def test_only_live_places_of_the_sync_with_its_token(self):
        tv_slot = relay._device_hash(self.tv)
        # No device id, a wrong token, a device without a place.
        self.assertEqual(self.request(path=self.sync_path("/play"))[0], 400)
        self.assertEqual(self.poll(device=self.tv)[0], 204)
        status, _, _ = self.request(path=self.sync_path("/play"), device=self.tv,
                                    token="wrong_play_token_0123456789012345678901")
        self.assertEqual(status, 403)
        status, headers, _ = self.poll(device=self.stranger)
        self.assertEqual((status, headers.get("X-Play-Error")), (403, "not-on-sync"))
        status, headers, _ = self.send(tv_slot, device=self.stranger)
        self.assertEqual((status, headers.get("X-Play-Error")), (403, "not-on-sync"))
        # A place that isn't on this sync, and the phone itself.
        status, headers, _ = self.send(relay._device_hash(self.stranger))
        self.assertEqual((status, headers.get("X-Play-Error")), (409, "no-device"))
        status, headers, _ = self.send(relay._device_hash(self.phone))
        self.assertEqual((status, headers.get("X-Play-Error")), (409, "no-device"))
        # A place idle past 30 days is no longer live.
        self.now += relay.SYNC_DEVICE_IDLE
        status, headers, _ = self.poll()
        self.assertEqual((status, headers.get("X-Play-Error")), (403, "not-on-sync"))

    def test_size_and_per_sync_rate_limits(self):
        tv_slot = relay._device_hash(self.tv)
        status, _, _ = self.send(tv_slot, body=b"x" * (play_link.MAX_BODY + 1))
        self.assertEqual(status, 413)
        play_link._sends[play_link._sync_hash(self.sid)] = [time.time()] * play_link.SENDS_PER_HOUR
        self.assertEqual(self.send(tv_slot)[0], 429)

    def test_reset_sync_refuses_play(self):
        self.assertEqual(self.request("PUT", path=self.sync_path(), body=self.blob,
                                      headers={"If-Match": '"1"', "X-Sync-Revoke": "1",
                                               "X-Sync-Device": self.tv})[0], 204)
        self.assertEqual(self.poll()[0], 410)
        self.assertEqual(self.send(relay._device_hash(self.tv))[0], 410)


if __name__ == "__main__":
    unittest.main()
