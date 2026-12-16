"""Offline contract tests for the standalone skill. No cookies or live recipients."""

import asyncio
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

scripts = Path(__file__).resolve().parents[1] / "skills" / "chaoxing-teacher" / "scripts"
sys.path[:0] = [str(scripts / "runtime"), str(scripts / "vendor")]

from chaoxing_teacher_runtime import api
from chaoxing_teacher_runtime.approval import ConfirmationError
from chaoxing_teacher_runtime.config import Settings
from chaoxing_teacher_runtime.notice_files import verify_files, NoticeFileError
from chaoxing_teacher_runtime.runtime import ActionRuntime, ActionRuntimeError


class NoticeFiles(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.pdf = Path(temp.name) / "复习提纲：客观题.pdf"
        self.pdf.write_bytes(b"%PDF-example")
        self.params = dict(course="C", clazz="1", recipient_classes=["1", "2"],
                           title="通知", content="正文", attachment_files=[str(self.pdf)])
        self.runtime = ActionRuntime(Settings(None, 5))
        self.client = client = object.__new__(api.ChaoxingAPI)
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
            obj = patch.object(api, name, value)
            obj.start()
            self.addCleanup(obj.stop)

    def post(self, url, **kwargs):
        if "files" in kwargs:
            name, fh, mime = kwargs["files"]["file"]
            data = fh.read()
            self.assertEqual(mime, "application/pdf")
            self.assertEqual(data, (self.pdf.parent / name).read_bytes())
            oid = "obj" + str(len(self.disk))
            self.disk[oid] = dict(name=name, resource_id="id"+oid, object_id=oid, is_file=True,
                                  owner_puid="p", suffix="pdf", byte_count=len(data))
            return Mock(content=json.dumps({"state": "SUCCESS", "url": oid}).encode())
        self.assertEqual(url, api.NOTICE_DRAFT_SAVE_URL)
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
        return {"drafts": api.parse_notice_draft_payload({"draftList": values})[0]}

    def notices(self, course, clazz, **kwargs):
        cid = clazz["clazz_id"]
        self.reads.append(cid)
        row = {"title": "通知", "content": "正文", "idCode": "old"}
        values = [row]
        if self.draft and self.draft["sendTime"]:
            row["attachment"] = self.draft["attachment"]
            if not (cid == "2" and self.hide_second):
                values.append(dict(row, idCode="new"+cid))
        return {"notices": api.parse_notice_payload({"notices": {"list": values}})[0]}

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
        with self.assertRaises(ConfirmationError):
            self.run_action(token)

    def test_mutation_invalidates_confirmation(self):
        token = self.confirm()
        self.pdf.write_bytes(b"%PDF-changed")
        with self.assertRaises(ConfirmationError):
            self.run_action(token)
        self.session.post.assert_not_called()

    def test_invalid_input(self):
        for bad in ([], "", [str(self.pdf)]*2, ["/missing.pdf"], [str(self.pdf.parent)]):
            self.params["attachment_files"] = bad
            with self.assertRaises(ActionRuntimeError):
                self.run_action()
        self.session.post.assert_not_called()

    def test_no_attachmentless_fallback(self):
        self.drop = True
        with self.assertRaisesRegex(ActionRuntimeError, "附件数量"):
            self.run_action(self.confirm())
        self.assertEqual([s["sendTime"] for s in self.sent], [""])

    def test_wrong_recipients(self):
        self.wrong_class = True
        with self.assertRaisesRegex(ActionRuntimeError, "收件班级"):
            self.run_action(self.confirm())
        self.assertEqual([s["sendTime"] for s in self.sent], [""])

    def test_old_notice_is_not_delivery(self):
        self.hide_second = True
        with self.assertRaisesRegex(ActionRuntimeError, "班级2"):
            self.run_action(self.confirm())
        self.assertEqual(len(self.sent), 2)

    def test_mismatched_id_or_size(self):
        self.run_action(self.confirm())
        files = json.loads(self.sent[0]["attr_file"])
        for key in ["objectId", "name", "size", "resid"]:
            changed = json.loads(self.sent[0]["attr_file"])
            changed[0]["att_clouddisk"][key] = "changed"
            with self.assertRaises(NoticeFileError):
                verify_files({"attachments": changed}, files)

    def test_text_only_unchanged(self):
        self.params.pop("attachment_files")
        self.client.send_notice = Mock(return_value={"verification": "ok"})
        self.run_action(self.run_action()["confirmation"]["token"])
        self.assertNotIn("attachment_manifest", self.client.send_notice.call_args.kwargs)

    def test_cloud_file_missing(self):
        self.client._find_active_cloud_disk_item_by_object_id.side_effect = lambda *a, **kw: None
        with self.assertRaisesRegex(ActionRuntimeError, "云盘文件"):
            self.run_action(self.confirm())
        self.assertFalse(self.sent)

    def test_existing_draft_blocks_upload(self):
        self.client.list_notice_drafts.side_effect = None
        self.client.list_notice_drafts.return_value = {"drafts": [{"title": "通知"}]}
        with self.assertRaisesRegex(ActionRuntimeError, "同名草稿"):
            self.run_action(self.confirm())
        self.session.post.assert_not_called()

    def test_attachment_missing_from_published_notice(self):
        def missing_file(*args, **kwargs):
            result = self.notices(*args, **kwargs)
            for notice in result["notices"]:
                notice["attachments"] = []
            return result
        self.client.list_notices.side_effect = missing_file
        with self.assertRaisesRegex(ActionRuntimeError, "班级1.*班级2"):
            self.run_action(self.confirm())
        self.assertEqual(len(self.sent), 2)
