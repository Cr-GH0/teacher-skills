"""Read-only inspection of the teacher's overall homework comment editor."""
import ast
import re
from urllib.parse import urljoin, urlsplit

import requests


def inspect_comment_pdf(html, review_url, answer_id, get_asset):
    result = {"pdf": "unknown", "scope": "作业批语", "upload_tested": False}

    def finish(state, evidence):
        return {**result, "pdf": state, "evidence": evidence}

    editor_id = re.escape("comment" + str(answer_id))
    if not re.search(r"<textarea\b[^>]*\bid=[\"']" + editor_id + r"[\"']", html, re.I):
        return finish("unknown", "该作答页未识别到个人作业批语编辑框")
    editor = re.search(r"UE\.getEditor\(['\"]" + editor_id + r"['\"]\s*\)", html)
    if not editor:
        return finish("unknown", "该批语框未使用已识别的编辑器配置")
    prefix = html[:editor.start()]
    def setting(key):
        matches = re.findall(r'\bvar\s+' + key + r'\s*=\s*"([^"]*)"', prefix)
        return matches[-1] if matches else None

    mirror, origin, disabled = (setting(k) for k in ("isMirror", "originType", "moudesArray"))
    if None in (mirror, origin, disabled):
        return finish("unknown", "未识别当前批语工具栏的完整配置")
    if origin == "26" and re.search(r'''if\s*\(originType == "26"\)\s*\{\s*window\.UEDITOR_CONFIG\.toolbars\s*=\s*\[\['insertimage'\]\]''', prefix):
        return finish("unsupported", "该作业批语工具栏仅启用图片")
    if "attachment_new" in disabled.split(",") and "moudesArray.includes(toolBars[toolIndex])" in prefix:
        return finish("unsupported", "该批语工具栏已禁用文件附件")

    scripts = re.findall(r'<script\b[^>]*\bsrc=["\']([^"\']+)', prefix, re.I)
    def asset(ref, base):
        url = urljoin(base, ref)
        parsed = urlsplit(url)
        if parsed.scheme != "https" or parsed.netloc != urlsplit(review_url).netloc:
            raise ValueError("asset origin differs")
        return get_asset(url), url

    try:
        config_ref = next(s for s in scripts if urlsplit(s).path.endswith("/ueditor.config.js"))
        config, _ = asset(config_ref, review_url)
        if mirror == "false":
            config = re.sub(r'/\*[\s\S]*?\*/|(?m:^\s*//[^\n]*)', '', config)
            toolbar = re.search(r'\btoolbars\s*:\s*\[\s*\[([^\]]+)\]', config)
        elif mirror == "true" and origin != "26":
            toolbar = re.search(r'''if\s*\(isMirror == "true" && originType != "26"\)\s*\{\s*window\.UEDITOR_CONFIG\.toolbars\s*=\s*\[\[([^\]]+)\]''', prefix)
        else:
            toolbar = None
        if not toolbar or "'attachment_new'" not in toolbar[1]:
            return finish("unknown", "未确认作业批语的文件附件工具")
        editor_ref = next(s for s in scripts if urlsplit(s).path.endswith("/ueditor.all.min.js"))
        code, base = asset(editor_ref, review_url)
        dialog = re.search(r"""['"]attachment_new['"]\s*:\s*['"]~/([^'"]+)""", code)
        if not dialog:
            return finish("unknown", "未找到该附件按钮绑定的窗口")
        body, _ = asset(dialog[1], base)
        rules = re.search(r'editor\.setOpt\(\s*\{[^}]*?\bfileAllowFiles\s*:\s*(\[[^\]]*\])', body)
        if not rules:
            return finish("unknown", "附件窗口未提供可辨认的文件类型规则")
        allowed = ast.literal_eval(rules[1])
        if not isinstance(allowed, list) or not all(isinstance(s, str) for s in allowed):
            raise ValueError("unexpected filter")
        if any(s.lower() in (".*", "*.*", ".pdf", "*.pdf", "application/pdf") for s in allowed):
            return finish("supported", "该生作业批语启用文件附件，附件窗口的 fileAllowFiles 为 " + str(allowed))
        if allowed and all(re.fullmatch(r'\.[a-zA-Z0-9]+', s) for s in allowed):
            return finish("unsupported", "该附件窗口仅允许 " + str(allowed))
    except (requests.RequestException, ValueError, StopIteration, SyntaxError):
        pass
    return finish("unknown", "附件配置未能完整核实")
