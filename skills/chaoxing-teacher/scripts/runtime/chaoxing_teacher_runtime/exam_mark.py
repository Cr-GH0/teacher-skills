"""Teacher-side exam marking: set subjective question scores on one exam answer sheet.

Mirrors the platform's own marking page (q_marking.js comfirmMark): serialize the
#submitMarking form, overwrite the chosen score{questionId} inputs, recompute
sumScore over every score input, and POST to the form action with the same
query parameters the page appends. Verifies by re-reading the answer sheet.
"""
from __future__ import annotations

from collections import Counter
from decimal import Decimal, InvalidOperation
from html import unescape
from html.parser import HTMLParser
from typing import Any
from urllib.parse import parse_qs, urlencode, urljoin, urlsplit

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


def _number(raw: Any, label: str) -> Decimal:
    try:
        value = Decimal(str(raw))
    except InvalidOperation as exc:
        raise ChaoxingAPIError(f"invalid {label}") from exc
    if not value.is_finite() or value < 0:
        raise ChaoxingAPIError(f"invalid {label}")
    return value


def _questions(sheet: dict, answer_id: str, course: dict, clazz: dict, exam: dict) -> dict:
    if not answer_id or str(sheet.get("answer_id") or "") != answer_id:
        raise ChaoxingAPIError("answer ID differs from selected submission")
    for key, source in (("course_id", course), ("clazz_id", clazz), ("exam_id", exam)):
        if sheet.get(key) and source.get(key) and str(sheet[key]) != str(source[key]):
            raise ChaoxingAPIError(f"answer sheet {key} differs from selection")
    questions = sheet["questions"]
    by_index = {str(q["index"]): q for q in questions}
    ids = {q.get("question_id") for q in questions}
    if not all(ids) or len(ids) != len(questions) or len(by_index) != len(questions):
        raise ChaoxingAPIError("missing or ambiguous question identity")
    return by_index


def _check_readback(after: dict, answer_id: str, course: dict, clazz: dict, exam: dict,
                    questions: dict, scores: dict, comments: dict, total: Decimal) -> None:
    row = after["submission"]
    if str(row.get("answer_id") or "") != answer_id:
        raise ChaoxingAPIError("re-read a different exam submission")
    current = _questions(after["answer_sheet"], answer_id, course, clazz, exam)
    if questions.keys() != current.keys():
        raise ChaoxingAPIError("question list changed after marking")
    mismatches = []
    for index, question in questions.items():
        saved = current[index]
        qid = question["question_id"]
        if saved.get("question_id") != qid:
            mismatches.append(f"question ID {index}")
        if _number(saved.get("score"), f"score {index}") != scores[qid]:
            mismatches.append(f"score {index}")
        if index in comments and saved.get("teacher_comment") != comments[index]:
            mismatches.append(f"comment {index}")
    if _number(row.get("score"), "total") != total:
        mismatches.append("total")
    status = row.get("status_label")
    if status not in ("已完成", "已批阅") and (status or str(row.get("status_code")) != "3"):
        mismatches.append("marking status")
    if mismatches:
        raise ChaoxingAPIError(f"exam marking returned but re-read differs: {mismatches}")


def set_exam_scores(api, course: dict[str, Any], clazz: dict[str, Any], exam_query: str,
                    submission_query: str, scores: dict[str, Any], comments: dict[str, Any] | None = None,
                    dry_run: bool = False) -> dict[str, Any]:
    """scores: {question_index(str/int): score}. Only subjective questions should be given."""
    if not isinstance(scores, dict) or not scores:
        raise ChaoxingAPIError("scores must map question index to score")
    if comments is not None and not isinstance(comments, dict):
        raise ChaoxingAPIError("comments must map question index to text")
    listing = api.list_exam_submissions(course, clazz, exam_query, state=1, status=-1)
    submission = resolve_exam_submission(listing["submissions"], submission_query)
    answer_id = str(submission.get("answer_id") or "")
    if not answer_id or answer_id != str(submission_query).strip():
        raise ChaoxingAPIError("selected answer ID does not match requested submission")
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
    by_index = _questions(sheet, answer_id, course, clazz, listing["exam"])

    if any(not q.get("score_present") for q in by_index.values()):
        raise ChaoxingAPIError("score control missing from its own question")

    parser = _FormParser("submitMarking")
    parser.feed(html)
    action = urljoin(MOOC2_BASE_URL, unescape(parser.action))
    target = urlsplit(action)
    base = urlsplit(MOOC2_BASE_URL)
    if ("submitmark" not in target.path.lower() or target.fragment
            or (target.scheme, target.netloc) != (base.scheme, base.netloc)):
        raise ChaoxingAPIError("exam marking form was not found on the page")
    fields = parser.fields
    # A dictionary of hidden inputs alone can hide conflicting duplicate fields.
    identity = {"answerId": answer_id, "testPaperId": listing["exam"].get("exam_id"),
                "courseId": course.get("course_id"), "classId": clazz.get("clazz_id"),
                "paperId": sheet.get("paper_id")}
    query = parse_qs(target.query, keep_blank_values=True)
    for key, selected in identity.items():
        values = [value for name, value in fields if name == key]
        if key in parser.ids:
            values.append(parser.ids[key])
        values.extend(query.get(key, []))
        if key == "answerId":
            values.extend(query.get("id", []))
        if len(set(values)) > 1 or (selected and any(v != str(selected) for v in values)):
            raise ChaoxingAPIError(f"form answer ID or {key} differs from selected submission")

    counts = Counter(k for k, v in fields if k.startswith("score") and k[5:].isdigit())
    expected = {"score" + q["question_id"] for q in by_index.values()}
    if counts.keys() != expected or any(n != 1 for n in counts.values()):
        raise ChaoxingAPIError("score fields do not uniquely match the answer sheet")

    def editable(idx):
        q = by_index.get(str(idx))
        if q is None:
            raise ChaoxingAPIError(f"question index {idx} not found on answer sheet")
        kind = q["question_type"]
        code = q["question_type_code"]
        if (q["score_readonly"] or code in {"0", "1", "2", "3", "13", "24"}
                or kind in {"单选题", "多选题", "填空题", "判断题", "排序题", "选词填空"}
                or (not kind and code not in {"4", "26"})):
            raise ChaoxingAPIError(f"question {idx} is not an editable subjective question")
        return q

    applied = []
    changes = {}
    for idx, raw in scores.items():
        q = editable(idx)
        val = _number(raw, f"score {idx}")
        full = _number(q["full_score"], f"full score {idx}")
        if val > full or val.as_tuple().exponent < -1:
            raise ChaoxingAPIError(f"score {idx} must be within 0..{full} with at most one decimal")
        changes["score" + q["question_id"]] = _fmt(val)
        applied.append({"index": q["index"], "question_id": q["question_id"], "full_score": str(full),
                        "previous": q.get("score", ""), "score": _fmt(val)})
    requested_comments = {}
    for idx, text in (comments or {}).items():
        q = editable(idx)
        if not isinstance(text, str):
            raise ChaoxingAPIError(f"comment {idx} must be text")
        requested_comments[str(idx)] = text
        changes["teacherContent" + q["question_id"]] = text

    field_values = dict(fields)
    final_scores = {}
    for idx, q in by_index.items():
        qid = q["question_id"]
        name = "score" + qid
        value = _number(changes.get(name, field_values[name]), f"score {idx}")
        if value > _number(q["full_score"], f"full score {idx}"):
            raise ChaoxingAPIError(f"score {idx} exceeds full score")
        final_scores[qid] = value
    total = sum(final_scores.values(), Decimal("0"))
    if sheet["exam_full_score"] and total > _number(sheet["exam_full_score"], "exam full score"):
        raise ChaoxingAPIError("sum of question scores exceeds exam full score")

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
    changes.update(sumScore=_fmt(total), submitType="0", markStyle="0")
    fields = [(key, value) for key, value in fields if key not in changes]
    fields.extend(changes.items())
    url = action + ("&" if target.query else "?") + urlencode(params)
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
    if not isinstance(reply, dict):
        raise ChaoxingAPIError("unexpected exam marking response")
    if str(reply.get("status")).lower() in ("error", "false", "failed", "fail"):
        raise ChaoxingAPIError(f"exam marking rejected: {reply.get('msg')}")
    result["api_result"] = {k: reply.get(k) for k in ("status", "msg", "answerStatus")}

    after = api.read_exam_submission(course, clazz, exam_query, answer_id)
    _check_readback(after, answer_id, course, clazz, listing["exam"], by_index,
                    final_scores, requested_comments, total)
    result["after_score"] = after["submission"].get("score")
    result["after_status"] = after["submission"].get("status_label") or after["submission"].get("status_code")
    result["verification"] = "answer, question IDs, scores, requested comments, total and status matched"
    return result
