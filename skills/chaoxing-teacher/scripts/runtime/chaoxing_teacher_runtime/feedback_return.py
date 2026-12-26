"""Return one PDF with the grade through the teacher's single-question review form."""
import base64
import hashlib
import json
import re
from decimal import Decimal
from html import escape
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import parse_qs, quote, urljoin, urlsplit

from .api import ChaoxingAPIError, resolve_class


class ReviewForm(HTMLParser):
    def __init__(self, html):
        super().__init__()
        self.active = False
        self.action = ""
        self.fields = {}
        self.textarea = None
        self.feed(html)

    def handle_starttag(self, tag, attrs):
        item = dict(attrs)
        if tag == "form":
            self.active = item.get("id") == "form1"
            if self.active:
                self.action = item.get("action", "")
        name = item.get("name")
        if not self.active or not name or "disabled" in item:
            return
        if tag == "input":
            if item.get("type") in ("checkbox", "radio") and "checked" not in item:
                return
            self.fields[name] = item.get("value", "")
        if tag == "textarea":
            self.textarea = name
            self.fields[name] = ""

    def handle_endtag(self, tag):
        if tag == "form":
            self.active = False
        if tag == "textarea":
            self.textarea = None

    def handle_data(self, data):
        if self.active and self.textarea:
            self.fields[self.textarea] += data


def return_report(api, params):
    course = api.get_course(params["course"])
    clazz = resolve_class(course, params["clazz"])
    def read():
        return api.read_homework_submission(course, clazz, params["homework"], params["submission"], max_chars=20000)
    info = read()
    row = info["submission"]
    name = params["student_name"]
    path = Path(params["file"])
    data = path.read_bytes()
    score = str(params["score"])
    # Bind by the selected answer and immutable content, not a naming convention.
    answer_id = str(row.get("answer_id") or "")
    if not answer_id or answer_id != str(params["submission"]) or row["student_name"] != name:
        raise ChaoxingAPIError("作答 ID 或学生姓名不符")
    for key in ("person_id", "student_no"):
        if params.get(key) and str(row.get(key)) != str(params[key]):
            raise ChaoxingAPIError("学生标识不符")
    if str(info["review"].get("work_answer_id") or answer_id) != answer_id:
        raise ChaoxingAPIError("作答与批阅页不符")
    if not (path.suffix.lower() == ".pdf" and data.startswith(b"%PDF-")
            and hashlib.sha256(data).hexdigest() == params["sha256"]):
        raise ChaoxingAPIError("报告文件校验不符")
    live_text = ' '.join(x['text'] for x in info['review']['student_answers']).strip()
    if hashlib.sha256(live_text.encode()).hexdigest() != params["answer_sha256"]:
        raise ChaoxingAPIError("作答已变更")
    if row["status"] != "待批阅" or not 0 <= Decimal(score) <= Decimal(info["review"]["full_score"]):
        raise ChaoxingAPIError("提交状态或分数范围已变更")
    session = api._session()
    url = info["review_url"]
    def load_form():
        response = session.get(url,timeout=api.timeout)
        response.raise_for_status()
        html = api._decode(response)
        form = ReviewForm(html)
        if form.action != "/mooc2-ans/work/library/save-review" or form.fields.get("workAnswerId") != str(row["answer_id"]):
            raise ChaoxingAPIError("个人批阅表单与作答不匹配")
        return form, html
    form, html = load_form()
    fields = form.fields
    questions = [n[5:] for n in fields if re.fullmatch(r'score\d+', n)]
    if len(questions) != 1 or fields.get("comment","").strip() or fields.get("score"+questions[0],"").strip():
        raise ChaoxingAPIError("作业题目数量或已有批阅内容不符合本次返还条件")
    hidden = dict(re.findall(r'<input\b[^>]*\bid="(uploadUid|uploadEnc|uploadTimeStamp|uploadtype)"[^>]*\bvalue="([^"]+)"',html))
    if set(hidden) != {"uploadUid","uploadEnc","uploadTimeStamp","uploadtype"}:
        raise ChaoxingAPIError("未读取到此批语编辑器的附件设置")
    response=session.post("https://mooc1.chaoxing.com/upload-ans/ueditorupload/attachment",
        params=dict(source="1",enc2=hidden["uploadEnc"],t=hidden["uploadTimeStamp"],uploadtype=hidden["uploadtype"],uid=hidden["uploadUid"]),
        files={"upfile":(path.name,data,"application/pdf")},headers={"Referer":url},timeout=90)
    response.raise_for_status()
    uploaded=api._resource_json(response,"feedback PDF upload")
    obj=parse_qs(urlsplit(str(uploaded.get("url",""))).query).get("objectId",[""])[0]
    if uploaded.get("state")!="SUCCESS" or not re.fullmatch(r'[\w-]+',obj) or int(uploaded.get("size",-1))!=len(data):
        raise ChaoxingAPIError("未核实附件上传结果")
    size=f"{len(data)/1024:.2f}K"
    meta={"objectid":obj,"name":path.name,"type":"pdf","size":size}
    code=base64.b64encode(quote(json.dumps(meta,ensure_ascii=False,separators=(',',':')),safe="").encode()).decode()
    attachment=(f'<div class="editor-iframe" contenteditable="false"><iframe frameborder="0" scrolling="no" '
        f'src="/ananas/common-modules/attachment/insertCloud.html" class="attach-iframe" module="insertAttach" '
        f'objectid="{obj}" filename="{escape(path.name,quote=True)}" filetype="pdf" filesize="{size}" name="{code}" '
        'style="display:block;max-width:620px;width:100%;height:74px;"></iframe></div>')
    q=questions[0]
    fields.update(comment=attachment,score=score,markType="1",answerwqbid=q+",")
    fields["score"+q]=score
    response=session.post(urljoin(url,form.action),params={"score":score,"markType":"1"},data=fields,
                          headers={"Referer":url,"X-Requested-With":"XMLHttpRequest"},timeout=api.timeout)
    response.raise_for_status()
    reply=response.json()
    if not reply.get("status"):
        raise ChaoxingAPIError(str(reply.get("msg") or "批阅表单未保存"))
    check=read()
    saved,_=load_form()
    if (str(check["review"].get("work_answer_id") or answer_id) != answer_id
        or any(check["submission"].get(k) != row.get(k)
            for k in ("answer_id", "student_name", "person_id", "student_no"))
        or Decimal(str(check["submission"]["score"])) != Decimal(score)
        or check["submission"]["status"] == "待批阅"
        or obj not in saved.fields.get("comment","") or path.name not in saved.fields.get("comment","")):
        raise ChaoxingAPIError("平台已接收提交，成绩或个人批语附件尚未完整回读；重新检查后再决定是否重试")
    return {"student":name,"score":score,"file":path.name,"verification":"个人批语附件及成绩已回读核对"}
