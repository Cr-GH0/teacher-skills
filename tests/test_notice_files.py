"""Offline contract tests shared by the standalone skill and MCP. No cookies or live recipients."""

import asyncio
from email.parser import BytesParser
from email.policy import default
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

scripts = Path(__file__).resolve().parents[1] / "skills" / "chaoxing-teacher" / "scripts"
sys.path[:0] = [str(scripts / "runtime"), str(scripts / "vendor")]

sys.path.insert(0, str(scripts.parents[2] / "chaoxing-agent" / "src"))


class NoticeFiles(unittest.TestCase):
    from chaoxing_teacher_runtime import api, notice_files, runtime as actions

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.pdf = Path(temp.name) / "复习提纲：客观题.pdf"
        self.pdf.write_bytes(b"%PDF-example")
        self.params = dict(course="C", clazz="1", recipient_classes=["1", "2"],
                           title="通知", content="正文", attachment_files=[str(self.pdf)])
        self.runtime = self.actions.ActionRuntime(self.actions.Settings(None, 5))
        self.client = client = object.__new__(self.api.ChaoxingAPI)
        client.timeout = 1
        self.runtime._api = Mock(return_value=client)
        self.classes = [dict(clazz_id=str(i), clazz_name=f"班级{i}") for i in (1, 2)]
        client.get_course = Mock(return_value=dict(course_id="C", course_name="课程",
                                                  classes=self.classes))
        self.session = Mock()
        client._session = Mock(return_value=self.session)
        client._resource_context = Mock(return_value={
            "session": self.session, "root_url": "https://mooc1.chaoxing.com/",
            "root_html": "var commonUploadUrl=ServerHost.uploadDomain+'/upload/uploadNew';",
        })
        client._notice_editor_context = Mock(return_value={
            "session": self.session, "uuid": "notice1", "editor_url": "https://notice.chaoxing.com"
        })
        self.disk = {}
        client._find_active_cloud_disk_item_by_object_id = Mock(
            side_effect=lambda session, object_id, name: self.disk.get(object_id))
        self.session.post.side_effect = self.post
        self.sent = []
        self.draft = None
        self.drop = False
        self.wrong_class = False
        self.hide_second = False
        self.reads = []
        client._decode = lambda resp: resp.text
        client.list_notice_drafts = Mock(side_effect=self.drafts)
        client.list_notices = Mock(side_effect=self.notices)
        for name, value in [("sleep", lambda _: None), ("monotonic", iter([0, 1, 301]).__next__)]:
            obj = patch.object(self.api, name, value)
            obj.start()
            self.addCleanup(obj.stop)

    def post(self, url, **kwargs):
        if isinstance(kwargs["data"], self.notice_files.FileUpload):
            body = kwargs["data"]
            self.assertNotIn("files", kwargs)
            mime = kwargs["headers"]["Content-Type"]
            raw = b"".join(body)
            self.assertEqual(len(raw), len(body))
            msg = BytesParser(policy=default).parsebytes(
                f"Content-Type: {mime}\r\n\r\n".encode() + raw
            )
            source, part = msg.iter_parts()
            self.assertEqual(source.get_content(), "1")
            self.assertEqual(part.get_content_type(), "application/pdf")
            name = part.get_filename()
            data = part.get_payload(decode=True)
            self.assertEqual(data, (self.pdf.parent / name).read_bytes())
            oid = "obj" + str(len(self.disk))
            self.disk[oid] = dict(name=name, resource_id="id"+oid, object_id=oid, is_file=True,
                                  owner_puid="p", suffix="pdf", byte_count=len(data))
            return Mock(content=json.dumps({"state": "SUCCESS", "url": oid}).encode())
        self.assertEqual(url, self.api.NOTICE_DRAFT_SAVE_URL)
        form = kwargs["data"]
        self.sent.append(form)
        self.assertNotIn(str(self.pdf.parent), form["attr_file"])
        self.draft = {"title": form["title"], "content": form["content"],
                      "attachment": "[]" if self.drop else form["attr_file"],
                      "toreceiver": "[]" if self.wrong_class else form["puids"],
                      "sendTime": form["sendTime"], "id": 40, "uuid": "d-1", "version": 1,
                      "draftParamVo": {"noticeTarget": form["noticeTarget"], "uuid": "notice1"}}
        return Mock(text='{"status": true, "msg": {"id": 40}}')

    def drafts(self, course, **kwargs):
        values = [self.draft] if self.draft else []
        return {"drafts": self.api.parse_notice_draft_payload({"draftList": values})[0]}

    def notices(self, course, clazz, **kwargs):
        cid = clazz["clazz_id"]
        self.reads.append(cid)
        row = {"title": "通知", "content": "正文", "idCode": "old"}
        values = [row]
        if self.draft and self.draft.get("sendTime"):
            row["attachment"] = self.draft["attachment"]
            if not (cid == "2" and self.hide_second):
                values.append(dict(row, idCode="new"+cid))
        return {"notices": self.api.parse_notice_payload({"notices": {"list": values}})[0]}

    def run_action(self, token=None):
        return asyncio.run(self.runtime.execute("notices.send", self.params, token))

    def confirm(self):
        preview = self.run_action()
        self.assertEqual(preview["status"], "confirmation_required")
        self.runtime._api.assert_not_called()
        self.assertIn(self.pdf.name, preview["confirmation"]["summary"])
        return preview["confirmation"]["token"]

    def test_multi_class_and_files(self):
        second = self.pdf.with_name("B.pdf")
        second.write_bytes(b"%PDF-other")
        self.params["attachment_files"].append(str(second))
        token = self.confirm()
        result = self.run_action(token)
        self.assertEqual(result["result"]["verified_notice_ids"], {"1": "new1", "2": "new2"})
        self.assertEqual(self.reads, ["1", "2", "1", "2"])
        first, scheduled = self.sent
        self.assertEqual(first["sendTime"], "")
        self.assertTrue(scheduled["sendTime"])
        self.assertEqual(scheduled["draft_uuid"], "d-1")
        self.assertEqual(first["attr_file"], scheduled["attr_file"])
        files = json.loads(first["attr_file"])
        self.assertEqual([a["att_clouddisk"]["name"] for a in files], [self.pdf.name, "B.pdf"])
        with self.assertRaises(self.actions.ConfirmationError):
            self.run_action(token)

    def test_mutation_invalidates_confirmation(self):
        token = self.confirm()
        self.pdf.write_bytes(b"%PDF-changed")
        with self.assertRaises(self.actions.ConfirmationError):
            self.run_action(token)
        self.session.post.assert_not_called()

    def test_invalid_input(self):
        for bad in ([], "", [str(self.pdf)]*2, ["/missing.pdf"], [str(self.pdf.parent)]):
            self.params["attachment_files"] = bad
            with self.assertRaises(self.actions.ActionRuntimeError):
                self.run_action()
        self.session.post.assert_not_called()

    def test_no_attachmentless_fallback(self):
        self.drop = True
        with self.assertRaisesRegex(self.actions.ActionRuntimeError, "附件数量"):
            self.run_action(self.confirm())
        self.assertEqual([s["sendTime"] for s in self.sent], [""])

    def test_wrong_recipients(self):
        self.wrong_class = True
        with self.assertRaisesRegex(self.actions.ActionRuntimeError, "收件班级"):
            self.run_action(self.confirm())
        self.assertEqual([s["sendTime"] for s in self.sent], [""])

    def test_old_notice_is_not_delivery(self):
        self.hide_second = True
        with self.assertRaisesRegex(self.actions.ActionRuntimeError, "班级2"):
            self.run_action(self.confirm())
        self.assertEqual(len(self.sent), 2)

    def test_mismatched_id_or_size(self):
        self.run_action(self.confirm())
        files = json.loads(self.sent[0]["attr_file"])
        for key in ["objectId", "name", "size", "resid"]:
            changed = json.loads(self.sent[0]["attr_file"])
            changed[0]["att_clouddisk"][key] = "changed"
            with self.assertRaises(self.notice_files.NoticeFileError):
                self.notice_files.verify_files({"attachments": changed}, files)

    def test_text_only_unchanged(self):
        self.params.pop("attachment_files")
        self.client.send_notice = Mock(return_value={"verification": "ok"})
        self.run_action(self.run_action()["confirmation"]["token"])
        self.assertNotIn("attachment_paths", self.client.send_notice.call_args.kwargs)

    def test_cloud_file_missing(self):
        self.client._find_active_cloud_disk_item_by_object_id.side_effect = lambda *a, **kw: None
        with self.assertRaisesRegex(self.actions.ActionRuntimeError, "云盘文件"):
            self.run_action(self.confirm())
        self.assertFalse(self.sent)

    def test_unrelated_draft_does_not_block_upload(self):
        old = {"id": "1000", "uuid": "other", "title": "通知", "content": "其他"}
        self.draft = old
        self.assertEqual(self.run_action(self.confirm())["status"], "ok")
        self.assertEqual(len(self.sent), 2)

    def test_duplicate_compares_complete_target(self):
        self.run_action(self.confirm())
        draft = self.drafts(None)["drafts"][0]
        files = draft["attachments"]
        ids = ["1", "2"]
        when = draft["send_time"]
        self.assertTrue(self.notice_files.duplicate_draft(draft, "通知", "正文", ids, files, when))
        for key, value in (("content", "另一通知"), ("recipients", []), ("send_time", when+1),
                           ("attachments", []), ("send_time", None)):
            self.assertFalse(self.notice_files.duplicate_draft(dict(draft, **{key: value}), "通知", "正文",
                                             ids, files, when))

    def test_schedule_preserves_time_and_files(self):
        params = dict(self.params, send_at="2099-01-10 10:00")
        schedule = self.runtime.execute
        preview = asyncio.run(schedule("notices.schedule", params))
        self.assertIn(self.pdf.name, preview["confirmation"]["summary"])
        result = asyncio.run(schedule("notices.schedule", params, preview["confirmation"]["token"]))
        self.assertEqual(result["result"]["draft"]["send_time"],
                         self.api.parse_notice_send_time(params["send_at"]))
        self.assertEqual(len(self.sent), 2)
        self.assertEqual(self.sent[0]["attr_file"], self.sent[1]["attr_file"])
        self.assertEqual(self.reads, [])

    def test_no_scheduling_through_draft_or_immediate_send(self):
        self.params.pop("attachment_files")
        self.params.update(send_at="2099-01-10 10:00")
        for action in ("notices.draft.save", "notices.send"):
            with self.assertRaisesRegex(self.actions.ActionRuntimeError, "notices.schedule"):
                asyncio.run(self.runtime.execute(action, self.params))
        self.session.post.assert_not_called()
        self.runtime._api.assert_not_called()

    def test_draft_cannot_silently_drop_files(self):
        with self.assertRaisesRegex(self.actions.ActionRuntimeError, "附件"):
            asyncio.run(self.runtime.execute("notices.draft.save", self.params))
        self.session.post.assert_not_called()

    def test_plain_draft_checks_recipients(self):
        self.wrong_class = True
        self.params.pop("attachment_files")
        with self.assertRaisesRegex(self.actions.ActionRuntimeError, "收件班级"):
            asyncio.run(self.runtime.execute("notices.draft.save", self.params))

    def test_cancel_stuck_schedule_does_not_delete_or_recreate(self):
        self.params.pop("attachment_files")
        self.params.update(draft="40", clear_schedule=True, content="待修改正文")
        self.client.delete_notice_draft = Mock()
        self.draft = {
            "title": "通知", "content": "正文", "id": 40, "uuid": "d-1",
            "attachment": '[{"file":"keep.pdf"}]', "content_imgs": '[{"name":"keep.png"}]',
            "toreceiver": '[{"type":4,"clazzId":"1"},{"type":4,"clazzId":"2"}]',
            "sendTime": 4070934000000,
        }
        def retained(*args, **kwargs):
            result = self.post(*args, **kwargs)
            self.draft["sendTime"] = 4070934000000
            return result
        self.session.post.side_effect = retained
        with self.assertRaisesRegex(self.actions.ActionRuntimeError, "仍有定时"):
            asyncio.run(self.runtime.execute("notices.draft.save", self.params))
        self.assertEqual(len(self.sent), 1)
        self.assertEqual(self.sent[0]["content"], "正文")
        self.assertIn("keep.pdf", self.sent[0]["attr_file"])
        self.assertIn("keep.png", self.sent[0]["imgs"])
        self.client.delete_notice_draft.assert_not_called()

    def test_cancel_before_editing_time_sensitive_content(self):
        self.params.pop("attachment_files")
        self.params.update(draft="40", clear_schedule=True, content="更新")
        self.draft = {
            "title": "通知", "content": "正文", "id": 40, "uuid": "d-1",
            "toreceiver": '[{"type":4,"clazzId":"1"}]', "sendTime": 4070934000000,
        }
        result = asyncio.run(self.runtime.execute("notices.draft.save", self.params))
        self.assertFalse(result["result"]["scheduled"])
        self.assertEqual([p["content"] for p in self.sent], ["正文", "更新"])
        self.assertEqual([len(json.loads(p["puids"])) for p in self.sent], [1, 2])

    def test_scheduled_draft_requires_explicit_schedule_change(self):
        self.params.pop("attachment_files")
        self.params.update(draft="40")
        self.draft = {"title": "通知", "content": "正文", "id": 40, "sendTime": 4070934000000}
        with self.assertRaisesRegex(self.actions.ActionRuntimeError, "原稿仍有定时"):
            asyncio.run(self.runtime.execute("notices.draft.save", self.params))
        self.session.post.assert_not_called()

    def test_plain_notice_does_not_accept_old_record(self):
        self.params.pop("attachment_files")
        self.hide_second = True
        with self.assertRaisesRegex(self.actions.ActionRuntimeError, "班级2"):
            self.run_action(self.run_action()["confirmation"]["token"])
        self.assertEqual(self.reads, ["1", "2", "1", "2"])

    def test_streaming_multipart_is_length_delimited_and_bounded(self):
        import requests
        with self.pdf.open("wb") as stream:
            stream.truncate(16 * 1024 * 1024)
        body = self.notice_files.FileUpload(self.pdf, "application/pdf")
        request = requests.Request("POST", "https://example.invalid/", data=body,
                                   headers={"Content-Type": body.content_type}).prepare()
        self.assertIs(request.body, body)
        self.assertEqual(int(request.headers["Content-Length"]), len(body))
        self.assertNotIn("Transfer-Encoding", request.headers)
        self.assertLessEqual(max(map(len, body)), 256 * 1024)

    def test_attachment_missing_from_published_notice(self):
        def missing_file(*args, **kwargs):
            result = self.notices(*args, **kwargs)
            for notice in result["notices"]:
                notice["attachments"] = []
            return result
        self.client.list_notices.side_effect = missing_file
        with self.assertRaisesRegex(self.actions.ActionRuntimeError, "班级1.*班级2"):
            self.run_action(self.confirm())
        self.assertEqual(len(self.sent), 2)

    def existing_draft(self):
        self.params.pop("attachment_files")
        self.params.pop("recipient_classes")
        self.params["draft"] = "40"
        self.draft = {
            "id": 40, "uuid": "d-1", "title": "通知", "content": "正文",
            "toreceiver": '[{"type":4,"clazzId":"2"}]', "attachment": "[]",
            "sendTime": "2099-01-10 10:00",
        }

    def test_schedule_binds_effective_draft_recipients(self):
        self.existing_draft()
        self.params["send_at"] = "2099-02-10 10:00"
        run = self.runtime.execute
        confirm = asyncio.run(run("notices.schedule", self.params))["confirmation"]
        self.assertIn("['2']", confirm["summary"])
        asyncio.run(run("notices.schedule", self.params, confirm["token"]))
        self.assertEqual(json.loads(self.sent[0]["puids"])[0]["clazzId"], "2")

    def test_changed_draft_cannot_reuse_token(self):
        self.existing_draft()
        self.params["send_at"] = "2099-02-10 10:00"
        run = self.runtime.execute
        confirm = asyncio.run(run("notices.schedule", self.params))["confirmation"]
        self.draft["toreceiver"] = '[{"type":4,"clazzId":"1"}]'
        with self.assertRaises(self.actions.ConfirmationError):
            asyncio.run(run("notices.schedule", self.params, confirm["token"]))
        self.assertFalse(self.sent)

    def test_unrecognized_fields_cannot_be_erased(self):
        self.existing_draft()
        self.params["clear_schedule"] = True
        for name, bad in [("attachment", '{"file":"keep.pdf"}'), ("content_imgs", "{"),
                          ("draftParamVo", "oops"), ("sendTime", "unknown")]:
            with self.subTest(name=name), patch.dict(self.draft, {name: bad}):
                with self.assertRaisesRegex(self.actions.ActionRuntimeError, "原草稿字段"):
                    asyncio.run(self.runtime.execute("notices.draft.save", self.params))
        self.assertFalse(self.sent)

    def test_date_text_is_still_scheduled(self):
        self.existing_draft()
        with self.assertRaisesRegex(self.actions.ActionRuntimeError, "原稿仍有定时"):
            asyncio.run(self.runtime.execute("notices.draft.save", self.params))
        self.assertFalse(self.sent)

    def test_old_timestamp_with_new_id_cannot_confirm_delivery(self):
        def stale(*args, **kwargs):
            result = self.notices(*args, **kwargs)
            for row in result["notices"]:
                row.update(send_time="2020-01-01 00:00", uuid="unrelated")
            return result

        self.client.list_notices.side_effect = stale
        with patch.object(self.api, "sleep") as pause:
            with self.assertRaisesRegex(self.actions.ActionRuntimeError, "未核实"):
                self.run_action(self.confirm())
            self.assertGreater(pause.call_args_list[0].args[0], 120)



class MCPNoticeFiles(NoticeFiles):
    from chaoxing_agent import api, notice_files, runtime as actions
