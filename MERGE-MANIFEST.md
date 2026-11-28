# 合并清单（MERGE-MANIFEST）

拟定公开仓名：**teacher-skills**（可改，例如 `cr03-teacher-skills`；改名不影响内部布局）。

## 布局与来源

| 目标路径 | 来源仓库 | 文件数 | 说明 |
|---|---|---|---|
| `skills/chaoxing-teacher/` | `Cr-GH0/chaoxing-teacher`（独立仓） | 122 | 权威版本整体迁入，相对路径不变。逐文件清单见该目录 `SOURCES.md` |
| `skills/jisu-jwgl/` | `Cr-GH0/jisu-jwgl` | 18 | 整体迁入。逐文件清单见该目录 `SOURCES.md` |
| `chaoxing-agent/` | `Cr-GH0/chaoxing-agent`（去掉其 `skills/` 子树） | 47 | CLI/MCP 本体、测试、文档、构建脚本。逐文件清单见该目录 `SOURCES.md` |
| 根目录 | 新写 | 3 | 本文件、README.md、.gitignore |

合计 190 个文件。

## 版本取舍（已定）

- chaoxing-agent 打包的旧版技能（118 个文件）整体丢弃：与独立仓 118 个同名文件一一对应，其中 115 个内容相同，只有 SKILL.md、scripts/run.ps1、runtime.py 三个文件是独立仓更新，且独立仓另多出 comment_pdf.py、exam_mark.py、feedback_return.py 三个新运行时模块和一个 .gitignore。详见上级目录 `inventory.md`。
- 独立仓的源必须取 GitHub 版本：本地已安装副本缺少上述 3 个新模块，且行尾与若干文件大小与 GitHub 版不一致，不能作为合并源。

## 公开前处理项（推送前必须做）

1. jisu-jwgl 三处示例命令中的本机 Windows 用户目录路径（含本机账号名）改为占位符：`SKILL.md`、`references/grades.md`、`references/modules.md`。
2. `chaoxing-agent/scripts/build_teacher_skill.py`：改为把运行时同步到 `skills/chaoxing-teacher/`，或退役并在 README 注明技能来源以独立仓为准。
3. `chaoxing-agent/tests/test_teacher_skill_distribution.py`、`test_portable_skill.py`：查找技能的旧路径要改为公开仓根下的 `skills/chaoxing-teacher/`。
4. 复核一遍根 .gitignore 已覆盖 cookie/会话/确认/状态文件，避免把本机运行时数据带入首个提交。

## 未完成项（本次准备的状态）→ 已补齐（2026-11-28 17:35 重试运行）

本目录的源代码文件已全部填入：187 个源文件（`skills/chaoxing-teacher/` 122 + `skills/jisu-jwgl/` 18 + `chaoxing-agent/` 47）均取自 GitHub，逐个用 git blob SHA-1 与连接器返回的仓库 SHA 核对通过；jisu-jwgl 三处本机路径占位符已按字节级替换完成（保留 CRLF 行尾）。下载记录：上级目录 `work/download-results.json`（+ `../../work-retry/fixup-results.json`）。

补齐方式说明：本次走的是 (b) 路线——连接器逐个取回。连接器对 3 个超大文件（chaoxing-teacher `api.py` 2,226,446 B、chaoxing-agent `src/chaoxing_agent/api.py` 2,157,975 B、mimi 仓 `rtc.esm.min.js` 不属本组）拒收文本显示，按其提示的下载地址取回并用 blob SHA 核对；6 个 0 字节文件按空 blob 核对。本地 chaoxing-agent 克隆未被使用（未复制、未运行其代码）。

以下为本次准备时的原始记录（已过时，仅保留作过程记录）：

本目录目前只有新写的根文件和各目录的 `SOURCES.md`，**源代码文件尚未填入**，原因有二：

1. GitHub 连接器在批量读取文件内容时触发 HTTP 429 限流，本次按规则停止继续请求（chaoxing-teacher 只取回 2/122 个文件，存在上级 `work/fetch-chaoxing-teacher/`，未混入本树）。
2. 本地 chaoxing-agent 克隆的内容未通过运行时的执行风险检查，按安全提示不得复制其文件进仓库，也不得运行其中代码。

补齐方式（任选其一）：(a) 用户明确同意处理本地克隆内容后，从本地副本复制（但独立仓的 3 个新模块本地没有，仍需从 GitHub 补取）；(b) 待连接器限流解除后，用连接器逐个取回四仓 GitHub 文件内容再按本清单组装——推荐这条，来源最干净。
