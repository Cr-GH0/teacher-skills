"""Teacher-side exam marking: set subjective question scores on one exam answer sheet.

Mirrors the platform's own marking page (q_marking.js comfirmMark): serialize the
#submitMarking form, overwrite the chosen score{questionId} inputs, recompute
sumScore over every score input, and POST to the form action with the same
query parameters the page appends. Verifies by re-reading the answer sheet.
"""
from __future__ import annotations

from decimal import Decimal, ROUND_HALF_UP
from html import unescape
from html.parser import HTMLParser
from typing import Any
from urllib.parse import urlencode, urljoin

import requests

from .api import (
    MOOC2_BASE_URL,
    ChaoxingAPIError,
    parse_exam_answer_sheet,
    resolve_exam_submission,
)


class _FormParser(HTMLParser):
    def __init__(self, form_id: str) -> None:
        super().__init__(convert_charrefs=True)
        self.form_id = form_id
        self.depth = 0
        self.action = ""
        self.method = "post"
        self.fields: list[tuple[str, str]] = []
        self._textarea: str | None = None
        self._select: str | None = None
        self._buf: list[str] = []
        self.ids: dict[str, str] = {}

    def handle_starttag(self, tag, attrs):
        a = {k: (v or "") for k, v in attrs}
        if tag == "input" and a.get("id"):
            self.ids.setdefault(a["id"], a.get("value", ""))
        if tag == "form" and a.get("id") == self.form_id:
            self.depth = 1
            self.action = a.get("action", "")
            self.method = (a.get("method") or "post").lower()
            return
        if not self.depth:
            return
        if tag == "form":
            self.depth += 1
        if tag == "input":
            name = a.get("name")
            if not name or "disabled" in a:
                return
            typ = a.get("type", "text").lower()
            if typ in ("checkbox", "radio") and "checked" not in a:
                return
            if typ in ("submit", "button", "file", "image"):
                return
            self.fields.append((name, a.get("value", "")))
        elif tag == "textarea" and a.get("name"):
            self._textarea = a["name"]
            self._buf = []
        elif tag == "select" and a.get("name"):
            self._select = a["name"]

    def handle_data(self, data):
        if self._textarea is not None:
            self._buf.append(data)

    def handle_endtag(self, tag):
        if tag == "textarea" and self._textarea is not None:
            if self.depth:
                self.fields.append((self._textarea, "".join(self._buf)))
            self._textarea = None
        if tag == "form" and self.depth:
            self.depth -= 1


def _fmt(value: Decimal) -> str:
    text = format(value.normalize(), "f")
    return text


def set_exam_scores(api, course: dict[str, Any], clazz: dict[str, Any], exam_query: str,
                    submission_query: str, scores: dict[str, Any], comments: dict[str, Any] | None = None,
                    dry_run: bool = False) -> dict[str, Any]:
    """scores: {question_index(str/int): score}. Only subjective questions should be given."""
    if not scores:
        raise ChaoxingAPIError("scores must map question index to score")
    listing = api.list_exam_submissions(course, clazz, exam_query, state=1, status=-1)
    submission = resolve_exam_submission(listing["submissions"], submission_query)
    review_url = str(submission.get("review_url") or "")
    if not review_url:
        raise ChaoxingAPIError("selected exam submission has no review URL")
    session = api._session()
    referer = str(listing["exam"].get("mark_url") or "")
    try:
        page = session.get(review_url, timeout=api.timeout, allow_redirects=True, headers={"Referer": referer})
        page.raise_for_status()
    except requests.RequestException as exc:
        raise ChaoxingAPIError(f"exam marking page request failed: {exc}") from exc
    if "passport2.chaoxing.com/login" in page.url.lower():
        raise ChaoxingAPIError("exam marking page was redirected to login")
    html = api._decode(page)
    sheet = parse_exam_answer_sheet(html)
    by_index = {str(q["index"]): q for q in sheet["questions"]}

    parser = _FormParser("submitMarking")
    parser.feed(html)
    if not parser.action or "submitmark" not in parser.action:
        raise ChaoxingAPIError("exam marking form was not found on the page")
    fields = parser.fields

    def set_field(name: str, value: str) -> None:
        nonlocal fields
        found = False
        out = []
        for k, v in fields:
            if k == name:
                if not found:
                    out.append((k, value))
                    found = True
                continue
            out.append((k, v))
        if not found:
            out.append((name, value))
        fields = out

    applied = []
    for idx, raw in scores.items():
        q = by_index.get(str(idx))
        if q is None:
            raise ChaoxingAPIError(f"question index {idx} not found on answer sheet")
        val = Decimal(str(raw)).quantize(Decimal("0.1"), rounding=ROUND_HALF_UP)
        full = Decimal(str(q.get("full_score") or "0"))
        if val < 0 or val > full:
            raise ChaoxingAPIError(f"score {val} for question {idx} outside 0..{full}")
        set_field("score" + q["question_id"], _fmt(val))
        applied.append({"index": q["index"], "question_id": q["question_id"], "full_score": str(full),
                        "previous": q.get("score", ""), "score": _fmt(val)})
    for idx, text in (comments or {}).items():
        q = by_index.get(str(idx))
        if q is not None and text:
            set_field("teacherContent" + q["question_id"], str(text))

    total = Decimal("0")
    for k, v in fields:
        if k.startswith("score") and k[5:].isdigit():
            try:
                total += Decimal(v) if v.strip() else Decimal("0")
            except Exception:
                pass
    total = total.quantize(Decimal("0.1"), rounding=ROUND_HALF_UP)

    ids = parser.ids
    params = {
        "markStyle": "0",
        "sumScore": _fmt(total),
        "submitType": "0",
        "checkHiddenTitle": ids.get("checkHiddenTitle", "0") or "0",
        "checkHiddenAnswer": ids.get("checkHiddenAnswer", "0") or "0",
        "checkSubjectAnswerWordNum": ids.get("checkSubjectAnswerWordNum", "0") or "0",
        "checkHiddenObjectQuestion": ids.get("checkHiddenObjectQuestion", "0") or "0",
        "hideRetest": ids.get("hideRetest", "false"),
        "sw": ids.get("sw", ""),
        "sorttype": ids.get("sorttype", "0"),
        "sort": ids.get("sort", ""),
        "updateScore": ids.get("updateScore", "1") or "1",
        "allowAnnotationRedoDownload": ids.get("allowAnnotationRedoDownload", "1") or "1",
        "from": ids.get("from", "list"),
    }
    set_field("sumScore", _fmt(total))
    set_field("submitType", "0")
    set_field("markStyle", "0")
    url = urljoin(MOOC2_BASE_URL, unescape(parser.action)) + "&" + urlencode(params)
    result: dict[str, Any] = {
        "course_id": course["course_id"], "clazz_id": clazz["clazz_id"], "clazz_name": clazz["clazz_name"],
        "exam": listing["exam"], "submission": {k: submission.get(k) for k in ("answer_id", "student_name", "student_no", "score")},
        "applied": applied, "sum_score": _fmt(total),
    }
    if dry_run:
        result["dry_run"] = True
        result["post_url"] = url
        result["field_count"] = len(fields)
        return result
    try:
        resp = session.post(url, data=fields, timeout=api.timeout,
                            headers={"Referer": page.url, "X-Requested-With": "XMLHttpRequest"})
        resp.raise_for_status()
        reply = resp.json()
    except (requests.RequestException, ValueError) as exc:
        raise ChaoxingAPIError(f"exam marking submit failed: {exc}") from exc
    if str(reply.get("status")) == "error":
        raise ChaoxingAPIError(f"exam marking rejected: {reply.get('msg')}")
    result["api_result"] = {k: reply.get(k) for k in ("status", "msg", "answerStatus")}

    # verify
    after = api.read_exam_submission(course, clazz, exam_query, str(submission["answer_id"]))
    after_by_index = {str(q["index"]): q for q in after["answer_sheet"]["questions"]}
    mismatches = []
    for a in applied:
        got = after_by_index.get(str(a["index"]), {}).get("score", "")
        try:
            ok = Decimal(str(got)) == Decimal(a["score"])
        except Exception:
            ok = False
        if not ok:
            mismatches.append({"index": a["index"], "expected": a["score"], "got": got})
    result["after_score"] = after["submission"].get("score")
    result["after_status"] = after["submission"].get("status_label")
    if mismatches:
        raise ChaoxingAPIError(f"exam marking returned but re-read differs: {mismatches}")
    result["verification"] = "every requested question score matched a fresh answer-sheet read"
    return result
