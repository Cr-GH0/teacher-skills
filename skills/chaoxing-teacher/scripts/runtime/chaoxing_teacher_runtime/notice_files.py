"""Local files for course notices. Never publish a course resource as a fallback."""

from __future__ import annotations

import hashlib
from pathlib import Path
from uuid import uuid4
from typing import Any

Record = dict[str, Any]


class NoticeFileError(ValueError):
    pass


def file_manifest(paths: list[str], stage: Path | None = None) -> list[Record]:
    if not isinstance(paths, list) or not paths:
        raise NoticeFileError("attachment_files must be a non-empty list of local files")
    manifest = []
    seen = set()
    for value in paths:
        if not isinstance(value, str) or not value.strip():
            raise NoticeFileError("附件路径不能为空")
        path = Path(value).expanduser().resolve()
        if not path.is_file() or not path.suffix or not 0 < path.stat().st_size <= 1024**3:
            raise NoticeFileError(f"附件必须是带扩展名的非空文件，最大 1 GB：{path.name}")
        if path.name.casefold() in seen:
            raise NoticeFileError(f"重复的附件名：{path.name}")
        seen.add(path.name.casefold())
        size = path.stat().st_size
        with path.open("rb") as stream:
            if stage is None:
                digest = hashlib.file_digest(stream, "sha256")
            else:
                # The bytes bound to the token are also the bytes uploaded.
                digest = hashlib.sha256()
                with (stage / path.name).open("xb") as snapshot:
                    while chunk := stream.read(256 * 1024):
                        if snapshot.tell() + len(chunk) > size:
                            raise NoticeFileError("确认后附件大小发生变化")
                        snapshot.write(chunk)
                        digest.update(chunk)
                    if snapshot.tell() != size:
                        raise NoticeFileError("确认后附件大小发生变化")
        manifest.append({"path": str(path), "size": size, "sha256": digest.hexdigest()})
    return manifest


class FileUpload:
    """Known-length multipart body, streamed in bounded chunks by requests."""

    def __init__(self, path: Path, content_type: str):
        self.path = path
        boundary = uuid4().hex
        self.content_type = f"multipart/form-data; boundary={boundary}"
        name = path.name.replace('"', "%22").replace("\r", "%0D").replace("\n", "%0A")
        self.head = (
            f'--{boundary}\r\nContent-Disposition: form-data; name="source"\r\n\r\n1\r\n'
            f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="{name}"\r\n'
            f'Content-Type: {content_type}\r\n\r\n'
        ).encode()
        self.tail = f"\r\n--{boundary}--\r\n".encode()
        self.length = len(self.head) + path.stat().st_size + len(self.tail)

    def __len__(self):
        return self.length

    def __iter__(self):
        yield self.head
        with self.path.open("rb") as stream:
            while chunk := stream.read(256 * 1024):
                yield chunk
        yield self.tail


def upload_attachments(api, course: Record, clazz: Record, files: list[Path]) -> list[Record]:
    """Upload the private snapshots made during token validation."""
    context = api._resource_context(api._session(), course, clazz)
    attachments = []
    for path in files:
        upload = api._upload_local_file_object(context, path)
        oid = upload["object_id"]
        item = api._find_active_cloud_disk_item_by_object_id(
            context["session"], object_id=oid, name=path.name
        )
        if not (item and item["is_file"] and item["name"] == path.name
                and item["object_id"] == oid and item["resource_id"]
                and item["byte_count"] == path.stat().st_size):
            raise NoticeFileError(f"已上传但未能核对云盘文件，未发送：{path.name}")
        # Chaoxing Attachment / AttCloudDiskFile. No local paths or session data.
        attachments.append({
            "attachmentType": 18,
            "att_clouddisk": {
                "fileId": item["resource_id"],
                "resid": item["resource_id"],
                "objectId": oid,
                "name": path.name,
                "size": str(item["byte_count"]),
                "suffix": item["suffix"] or upload["suffix"],
                "isfile": True,
                "puid": item["owner_puid"],
            },
        })
    return attachments


def verify_files(record: Record, expected: list[Record], recipients: list[str] | None = None):
    actual = record.get("attachments")
    if not isinstance(actual, list) or len(actual) != len(expected):
        raise NoticeFileError("通知附件数量不符")
    remaining = list(expected)
    for attachment in actual:
        if not isinstance(attachment, dict) or str(attachment.get("attachmentType")) != "18":
            raise NoticeFileError("通知附件类型不符")
        data = attachment.get("att_clouddisk")
        if not isinstance(data, dict):
            raise NoticeFileError("通知缺少云盘文件信息")
        match = next((e for e in remaining if e["att_clouddisk"]["name"] == data.get("name")), None)
        if match is None:
            raise NoticeFileError("通知附件名称不符")
        remaining.remove(match)
        wanted = match["att_clouddisk"]
        identifiers = [k for k in ("objectId", "resid", "fileId") if data.get(k)]
        if (not identifiers or any(str(data[k]) != str(wanted[k]) for k in identifiers)
                or str(data.get("size")) != wanted["size"]):
            raise NoticeFileError("通知附件标识或大小不符")
    if recipients is not None:
        verify_recipients(record, recipients)


def verify_recipients(record: Record, recipients: list[str]):
    entries = record.get("recipients") or []
    classes = [str(r.get("clazzId")) for r in entries
               if isinstance(r, dict) and str(r.get("type")) == "4"]
    if len(classes) != len(entries) or sorted(classes) != sorted(map(str, recipients)):
        raise NoticeFileError("草稿收件班级与确认范围不符")
    targets = record.get("notice_target") or []
    if targets and sorted(str(t.get("classId")) if isinstance(t, dict) else ""
                          for t in targets) != sorted(classes):
        raise NoticeFileError("草稿通知目标与确认范围不符")


def duplicate_draft(draft, title, content, recipients, files, send_time):
    """A common title alone does not identify a previous delivery attempt."""
    if (draft.get("title") != title or draft.get("content") != content
            or draft.get("images") or not draft.get("send_time")
            or (send_time is not None and draft["send_time"] != send_time)):
        return False
    try:
        verify_recipients(draft, recipients)
        verify_files(draft, files)
    except NoticeFileError:
        return False
    return True
