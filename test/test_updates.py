"""Offline coverage of release selection, PR updates and notification delivery."""

import base64
from contextlib import redirect_stderr, redirect_stdout
from datetime import date
import hashlib
import hmac
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
from urllib.error import HTTPError

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import check_updates as updates
import notify_feishu as bot

AGENT, JAVA, PYTHON = updates.COMPONENTS
REPO = "example/containers"
BAKE = Path("docker-bake.hcl").read_text()
DAY = "2026-12-30"


def release(tag, **kwargs):
    return dict({"tag_name": tag, "draft": False, "prerelease": False}, **kwargs)


class WorkdayTest(unittest.TestCase):
    calendar = {"year": 2026, "days": [
        {"date": "2026-01-02", "isOffDay": True},
        {"date": "2026-01-04", "isOffDay": False},
    ]}

    def test_holiday_and_makeup_day_override_weekdays(self):
        for day, allowed in [(2, False), (4, True), (5, True), (10, False)]:
            with self.subTest(day=day):
                self.assertEqual(updates.is_workday(date(2026, 1, day), self.calendar), allowed)

    @patch.object(updates, "urlopen")
    def test_cache_refresh_and_year_boundary(self, fetch):
        fetch.side_effect = [io.BytesIO(json.dumps(self.calendar).encode()), TimeoutError(),
                             io.BytesIO(json.dumps(self.calendar).encode()), TimeoutError()]
        with tempfile.TemporaryDirectory() as tmp, patch.dict(os.environ, {"RUNNER_TEMP": tmp}), \
                redirect_stdout(io.StringIO()):
            self.assertFalse(updates.notifications_allowed(date(2026, 1, 2)))
            self.assertFalse(updates.notifications_allowed(date(2026, 1, 2)))
            fetch.assert_called_once()
            self.assertTrue(updates.notifications_allowed(date(2026, 1, 4)))
            self.assertFalse(updates.notifications_allowed(date(2027, 1, 4)))
            self.assertFalse(updates.notifications_allowed(date(2027, 1, 4)))
            self.assertEqual(fetch.call_count, 4)

    @patch.dict(os.environ, {"GITHUB_REF": "refs/heads/main", "GH_TOKEN": "fixture"})
    @patch.object(sys, "argv", ["check_updates.py", "--apply"])
    @patch.object(updates, "COMPONENTS", (JAVA,))
    @patch.object(updates, "notifications_allowed", side_effect=[False, False, True])
    @patch.object(updates, "releases")
    @patch.object(updates, "verified_digest", return_value="a" * 64)
    @patch.object(updates, "ensure_pr")
    @patch.object(updates, "notify_pr")
    @patch.object(updates, "notify_error")
    def test_rest_day_updates_pr_but_only_latest_version_is_notified_on_return(
            self, alert, notify, ensure, verify, releases, calendar):
        releases.side_effect = [[release("java/v50.0.0")], TimeoutError(),
                                [release("java/v50.0.0"), release("java/v51.0.0")]]
        with redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()):
            self.assertEqual(updates.main(), 0)
            ensure.assert_called_once()
            notify.assert_not_called()
            self.assertEqual(updates.main(), 1)
            alert.assert_not_called()
            self.assertEqual(updates.main(), 0)
        self.assertEqual(verify.call_count, 2)
        self.assertEqual(ensure.call_count, 2)
        notify.assert_called_once()
        self.assertEqual(notify.call_args.args[4], "51.0.0")


class UpdateTest(unittest.TestCase):
    @patch.object(updates, "ensure_pr")
    @patch.object(updates, "notify_pr")
    @patch.object(updates, "verified_digest")
    @patch.object(updates, "releases")
    @patch.object(updates, "notifications_allowed", return_value=True)
    def test_dry_run_and_no_update_are_read_only(self, calendar, releases, verify, notify, ensure):
        releases.return_value = [release(c.prefix + "50.0.0") for c in updates.COMPONENTS]
        with patch.object(sys, "argv", ["check_updates.py"]), redirect_stdout(io.StringIO()):
            self.assertEqual(updates.main(), 0)
        calendar.assert_not_called()
        self.assertEqual(verify.call_count, 3)
        self.assertEqual(releases.call_count, 2)
        verify.reset_mock()
        releases.return_value = [release(c.prefix + updates.pin(BAKE, c.variable + "_VERSION"))
                                 for c in updates.COMPONENTS]
        with patch.dict(os.environ, {"GITHUB_REF": "refs/heads/main", "GH_TOKEN": "fixture"}), \
                patch.object(sys, "argv", ["check_updates.py", "--apply"]), redirect_stdout(io.StringIO()):
            self.assertEqual(updates.main(), 0)
        verify.assert_not_called()
        notify.assert_not_called()
        ensure.assert_not_called()

    def test_release_streams_are_independent_and_numeric(self):
        items = [release("java/v0.2.10"), release("java/v0.2.9"), release("python/v0.3.0"),
                 release("java/v1.0.0-rc1"), release("java/v1.0.0", draft=True),
                 release("java/v0.3.0", prerelease=True), release("v2.34.0")]
        for component, target in [(JAVA, "0.2.10"), (PYTHON, "0.3.0"), (AGENT, "2.34.0")]:
            self.assertEqual(updates.latest(component, items)[0], target)

    @patch.object(updates, "urlopen")
    def test_exact_asset_checksum_and_incomplete_release(self, fetch):
        for c in updates.COMPONENTS:
            name = c.filename.format("1.0.0")
            item = {"assets": [{"name": n, "state": "uploaded"} for n in (name, c.checksums)]}
            digest = hashlib.sha256(b"verified").hexdigest()
            checksums = f"{'0'*64}  {name}.asc\n{digest}  {name}\n".encode()
            fetch.side_effect = [io.BytesIO(checksums), io.BytesIO(b"verified"),
                                 io.BytesIO(checksums), io.BytesIO(b"wrong")]
            self.assertEqual(updates.verified_digest(c, "1.0.0", item), digest)
            with self.assertRaises(ValueError):
                updates.verified_digest(c, "1.0.0", item)
            with self.assertRaises(ValueError):
                updates.verified_digest(c, "1.0.0", {"assets": []})

    def test_only_selected_version_and_checksum_change(self):
        for component in updates.COMPONENTS:
            old = updates.pin(BAKE, component.variable + "_VERSION")
            digest = updates.pin(BAKE, component.variable + "_SHA256")
            changed = updates.update(BAKE, component, "9.0.0", "a"*64)
            self.assertNotEqual(BAKE, changed)
            self.assertEqual(BAKE, updates.update(changed, component, old, digest))
        with self.assertRaises(ValueError):
            updates.pin(BAKE + BAKE, "AGENT_VERSION")

    @patch.object(updates, "api")
    def test_create_then_reuse_then_upgrade_open_pr(self, api):
        current = updates.pin(BAKE, JAVA.variable + "_VERSION")
        file = {"sha": "blob", "content": base64.b64encode(BAKE.encode())}
        missing = HTTPError("url", 404, "missing", {}, None)
        api.side_effect = [[], missing, {"object": {"sha": "main"}}, {}, file, {}, {"number": 1}]
        updates.ensure_pr(REPO, JAVA, current, "50.0.0", "a"*64, "url")
        put, create = api.call_args_list[-2:]
        self.assertEqual(put.args[1], "PUT")
        self.assertEqual(put.args[2]["sha"], "blob")
        self.assertEqual(create.args[1], "POST")
        file["content"] = put.args[2]["content"]
        pr = dict(create.args[2], state="open", number=1)
        api.side_effect = [[pr], {}, file]
        self.assertEqual(updates.ensure_pr(REPO, JAVA, current, "50.0.0", "a"*64, "url"), pr)
        api.side_effect = [[pr], {}, file, {}, {"number": 1}]
        updates.ensure_pr(REPO, JAVA, current, "51.0.0", "b"*64, "url")
        self.assertEqual(api.call_args.args[1], "PATCH")
        self.assertIn("51.0.0", api.call_args.args[2]["title"])
        api.side_effect = [[pr], {}, file]
        with self.assertRaises(ValueError):
            updates.ensure_pr(REPO, JAVA, current, "49.0.0", "b"*64, "url")

    @patch.object(updates, "api")
    def test_closed_pr_not_reopened(self, api):
        api.return_value = [{"state": "closed", "title": "Upgrade to 1.0.0"}]
        self.assertIsNone(updates.ensure_pr(REPO, JAVA, "0.2.8", "1.0.0", "a"*64, "url"))
        api.assert_called_once()

    @patch.object(bot, "send")
    @patch.object(updates, "api")
    def test_notification_state_and_ci_failure(self, api, send):
        pr = {"number": 42, "head": {"sha": "head"}, "body": "Release notes"}
        def check(day, target, conclusion=None):
            api.side_effect = [{"workflow_runs": [{"conclusion": conclusion}]}, {}]
            updates.notify_pr(REPO, pr, JAVA, "0.2.8", target, "url", day)
            if api.call_args.args[0].endswith("/pulls/42"):
                pr.update(api.call_args.args[2])

        send.side_effect = bot.DeliveryError()
        with self.assertRaises(bot.DeliveryError):
            check(DAY, "0.2.9")
        api.assert_called_once()
        send.side_effect = None
        send.reset_mock()
        check(DAY, "0.2.9")
        check(DAY, "0.2.9")
        self.assertEqual(send.call_count, 1)
        check(DAY, "0.2.9", "failure")
        check(DAY, "0.2.9", "failure")
        check(DAY, "0.2.9", "success")
        self.assertEqual(send.call_count, 2)
        check(DAY, "0.2.10")
        check("2026-12-31", "0.2.10")
        self.assertEqual(send.call_count, 4)
        self.assertTrue(pr["body"].startswith("Release notes"))

    @patch.object(bot, "send")
    def test_daily_failure_cache_is_scoped_by_component_and_stage(self, send):
        with tempfile.TemporaryDirectory() as directory, patch.dict(os.environ, {
                "RUNNER_TEMP": directory, "GITHUB_RUN_ID": "42",
                "GITHUB_OUTPUT": str(Path(directory) / "out")}):
            for c in (JAVA, JAVA, PYTHON):
                updates.notify_error(REPO, DAY, c, "check")
            updates.notify_error(REPO, DAY, JAVA, "download")
            updates.notify_error(REPO, "2026-12-31", JAVA, "check")
            self.assertEqual(send.call_count, 4)
            self.assertIn("alerted=true", (Path(directory) / "out").read_text())

    @patch.dict(os.environ, {"FEISHU_WEBHOOK_URL": "https://open.feishu.cn/open-apis/bot/v2/hook/test",
                             "FEISHU_WEBHOOK_SECRET": "fixture"})
    @patch.object(bot.time, "sleep")
    @patch.object(bot, "urlopen")
    def test_signing_application_errors_and_bounded_retries(self, post, sleep):
        post.side_effect = [io.BytesIO(b'{"code":1}'), io.BytesIO(b'{"code":0}')]
        bot.send({"msg_type": "interactive"})
        payload = json.loads(post.call_args.args[0].data)
        key = (payload["timestamp"] + "\nfixture").encode()
        self.assertEqual(payload["sign"], base64.b64encode(hmac.digest(key, b"", "sha256")).decode())
        sleep.assert_called_once()
        post.reset_mock()
        post.side_effect = TimeoutError()
        with self.assertRaises(bot.DeliveryError):
            bot.send({})
        self.assertEqual(post.call_count, 4)


if __name__ == "__main__":
    unittest.main()
