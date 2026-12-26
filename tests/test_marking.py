"""Offline regressions for the teacher skill and MCP dispatcher."""

import asyncio
import hashlib
from html import escape
from pathlib import Path
import sys
from unittest.mock import Mock

import pytest

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "skills" / "chaoxing-teacher" / "scripts"
sys.path[:0] = [str(SCRIPTS / "runtime"), str(SCRIPTS / "vendor"), str(ROOT / "chaoxing-agent" / "src")]
from chaoxing_agent.runtime import ActionRuntime as MCPRuntime
from chaoxing_teacher_runtime.api import (
    ChaoxingAPIError, parse_exam_answer_sheet, parse_review_objective_questions,
)
from chaoxing_teacher_runtime.config import Settings
from chaoxing_teacher_runtime.exam_mark import set_exam_scores
from chaoxing_teacher_runtime.feedback_return import return_report
from chaoxing_teacher_runtime.runtime import ActionRuntime

CLAZZ = {"clazz_id": "B", "clazz_name": "班"}
COURSE = {"course_id": "C", "course_name": "课程", "classes": [CLAZZ]}
PAGE = """
<form id="submitMarking" action="/submitmark?id=100">
<input type="hidden" name="answerId" value="100">
<input type="hidden" name="testPaperId" value="10">
<div class="questionWrap" index="1" name="单选题">
<input id="input7" value="5"><input name="score7" value="5" readonly>
</div>
<div class="questionWrap" index="2" name="简答题">
<input id="input8" value="10"><input name="score8" value="">
<textarea name="teacherContent8"></textarea>
</div>
</form>
"""


@pytest.fixture
def client():
    api = Mock(timeout=1)
    api.get_course.return_value = COURSE
    api.list_exam_submissions.return_value = {
        "exam": {"exam_id": "10"},
        "submissions": [{"review_url": "offline", "answer_id": "100"}],
    }
    api._session.return_value.get.return_value.url = "offline"
    api._session.return_value.post.return_value.json.return_value = {"status": "success"}
    api._decode.return_value = PAGE
    saved = PAGE.replace('name="score8" value=""', 'name="score8" value="4"')
    saved = saved.replace("</textarea>", "A &amp; B</textarea>")
    api.read_exam_submission.return_value = {
        "submission": {"answer_id": "100", "score": 9, "status_label": "已完成"},
        "answer_sheet": parse_exam_answer_sheet(saved),
    }
    return api


def mark(client, scores=None, comments=None, **kwargs):
    return set_exam_scores(client, COURSE, CLAZZ, "10", "100", scores or {"2": 4},
                           comments, **kwargs)


@pytest.mark.parametrize("old,new", [
    ('name="answerId" value="100"', 'name="answerId" value="101"'),
    ('?id=100', '?id=101'),
    ('?id=100', '?id=100&courseId=other'),
    ('?id=100', '?id=100&classId=other'),
    ('<form id="submitMarking" action="/submitmark?id=100">',
     '<form id="submitMarking" action="/submitmark?id=100">'
     '<input type="hidden" name="testPaperId" value="11">'),
    ('name="testPaperId" value="10"', 'name="testPaperId" value="21"'),
    ('name="score8"', 'name="score8" readonly'),
    ('name="score8"', 'name="score8" disabled'),
    ('name="简答题"', 'name="多选题"'),
    ('name="score7" value="5"', 'name="score7" value="invalid"'),
    ('index="1"', 'index="2"'),
    ('name="score8"', 'name="score9"'),
])
def test_malformed_or_wrong_sheet_never_posts(client, old, new):
    client._decode.return_value = PAGE.replace(old, new)
    with pytest.raises(ChaoxingAPIError):
        mark(client)
    client._session.return_value.post.assert_not_called()


@pytest.mark.parametrize("scores,comments", [
    ({"1": 4}, None), ({"2": "3.99"}, None), ({"2": 10.04}, None),
    ({"2": "NaN"}, None), ({"2": -0.01}, None), ({"2": "oops"}, None),
    ({"2": 4}, {"99": "unknown question"}), ({"2": 4}, {"1": "objective"}),
])
def test_invalid_score_or_comment_never_posts(client, scores, comments):
    with pytest.raises(ChaoxingAPIError):
        mark(client, scores, comments)
    client._session.return_value.post.assert_not_called()


def test_approved_marking_preserves_objective_score_and_checks_comment(client):
    runtime = ActionRuntime(Settings(None, 1))
    runtime._api = lambda: client
    params = dict(course="C", clazz="B", exam="10", submission="100",
                  scores={"2": 4}, comments={"2": "A & B"})
    first = asyncio.run(runtime.execute("exams.score.set", params))
    assert "A & B" in first["confirmation"]["summary"]
    client._session.return_value.post.assert_not_called()
    result = asyncio.run(runtime.execute("exams.score.set", params, first["confirmation"]["token"]))
    assert result["postcondition"]["observed"]
    data = dict(client._session.return_value.post.call_args.kwargs["data"])
    assert (data["score7"], data["score8"], data["sumScore"]) == ("5", "4", "9")
    assert data["teacherContent8"] == "A & B"


def test_dry_run_zero_score_does_not_post(client):
    assert mark(client, {"2": 0}, dry_run=True)["sum_score"] == "5"
    client._session.return_value.post.assert_not_called()


@pytest.mark.parametrize("section,field,value", [
    ("submission", "answer_id", "101"), ("submission", "score", 0),
    ("submission", "status_label", "待批阅"), ("answer_sheet", "answer_id", "101"),
    ("question", "score", "0"), ("question", "question_id", "88"),
    ("question", "teacher_comment", "wrong"), ("objective", "score", "3"),
])
def test_wrong_readback_never_verifies(client, section, field, value):
    after = client.read_exam_submission.return_value
    if section in ("question", "objective"):
        after["answer_sheet"]["questions"][int(section == "question")][field] = value
    else:
        after[section][field] = value
    with pytest.raises(ChaoxingAPIError):
        mark(client, comments={"2": "A & B"})
    client._session.return_value.post.assert_called_once()


@pytest.mark.parametrize("answer,correct", [("A B", True), ("b、A", True), ("A", False)])
def test_multiple_choice_normalizes_both_sides(answer, correct):
    text = f"1. (多选题,5分) 学生答案：{answer} 正确答案：A B 得分5 客观题得分：5"
    parsed = parse_review_objective_questions(text)
    assert parsed["questions"][0]["correct"] is correct
    assert parsed["objective_score"] == "5"


@pytest.mark.parametrize("runtime_type", [ActionRuntime, MCPRuntime])
def test_dispatch_keeps_numeric_zero_and_password_spaces(runtime_type, client):
    runtime = runtime_type(Settings(None, 1))
    runtime._api = lambda: client
    client.set_homework_score.return_value = {"verification": "offline"}
    params = dict(course="C", clazz="B", homework="H", submission="100", score=0)
    first = asyncio.run(runtime.execute("homework.score.set", params))
    asyncio.run(runtime.execute("homework.score.set", params, first["confirmation"]["token"]))
    assert client.set_homework_score.call_args.args[-1] == "0"
    client.login.return_value = {}
    asyncio.run(runtime._dispatch("session.login", {"username": "demo", "password": " a "}))
    assert client.login.call_args.args[1] == " a "
    for absent in (None, ""):
        with pytest.raises(RuntimeError, match="missing required"):
            runtime._required({"score": absent}, "score")


@pytest.fixture
def pdf_case(client, tmp_path):
    pdf = tmp_path / "report.pdf"
    pdf.write_bytes(b"%PDF-example")
    params = dict(course="C", clazz="B", homework="H", submission="100",
                  student_name="甲", person_id="P", file=str(pdf), score=0,
                  sha256=hashlib.sha256(pdf.read_bytes()).hexdigest(),
                  answer_sha256=hashlib.sha256(b"answer").hexdigest())
    row = dict(student_name="甲", answer_id="100", person_id="P", status="待批阅")
    info = dict(submission=row, review_url="offline",
                review=dict(work_answer_id="100", full_score="5", student_answers=[dict(text="answer")]))
    client.read_homework_submission.side_effect = [info, dict(info, submission=dict(row, score=0, status="已批阅"))]
    return params


def test_pdf_name_does_not_need_personal_information(client, pdf_case):
    html = """
    <form id="form1" action="/mooc2-ans/work/library/save-review">
    <input name="workAnswerId" value="100"><input name="score7" value="">
    <textarea name="comment"></textarea></form>
    """ + "".join(f'<input id="{k}" value="v">' for k in ("uploadUid","uploadEnc","uploadTimeStamp","uploadtype"))
    post = client._session.return_value.post
    client._resource_json.return_value = dict(url="/?objectId=obj", state="SUCCESS", size=12)
    client._decode.side_effect = lambda resp: html if not post.called else html.replace(
        "</textarea>", escape(post.call_args.kwargs["data"]["comment"]) + "</textarea>")
    post.return_value.json.return_value = dict(status=True)
    assert return_report(client, pdf_case)["file"] == "report.pdf"
    assert post.call_count == 2


@pytest.mark.parametrize("field", ["sha256", "answer_sha256", "submission", "student_name", "person_id"])
def test_wrong_pdf_binding_never_uploads(client, pdf_case, field):
    with pytest.raises(ChaoxingAPIError):
        return_report(client, dict(pdf_case, **{field: "different"}))
    client._session.return_value.post.assert_not_called()


def test_rejected_exam_response_cannot_be_masked_by_matching_scores(client):
    client._session.return_value.post.return_value.json.return_value = {"status": False}
    with pytest.raises(ChaoxingAPIError, match="rejected"):
        mark(client)


def test_different_answer_id_in_form_and_hidden_input_never_posts(client):
    client._decode.return_value = PAGE.replace(
        '<input type="hidden" name="answerId"', '<input id="answerId" value="101"><input type="hidden" name="answerId"'
    )
    with pytest.raises(ChaoxingAPIError, match="answer ID"):
        mark(client)
    client._session.return_value.post.assert_not_called()


def test_swapped_score_controls_never_post(client):
    client._decode.return_value = (
        PAGE.replace('name="score7"', 'name="scorex"')
        .replace('name="score8" value=""', 'name="score7" value="5"')
        .replace('name="scorex"', 'name="score8"')
    )
    with pytest.raises(ChaoxingAPIError, match="own question"):
        mark(client)
    client._session.return_value.post.assert_not_called()
