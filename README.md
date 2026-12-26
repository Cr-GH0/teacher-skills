# teacher-skills

教师用 agent 技能与工具代码合集，公开仓。由四个旧仓合并而来：

- [试卷排版与打印](skills/exam-paper-layout/SKILL.md) — 适用于各课程的笔试、口试、卷头页脚检查和 JIS B4 双面编排，附本地打印脚本。
- `skills/chaoxing-teacher/` — 学习通（超星）教师端技能：课程、班级、作业批阅、考试、题库、成绩等教师操作的命令行技能。来源为独立仓 `chaoxing-teacher` 的最新版；旧仓 `chaoxing-agent` 里打包的同名技能是旧版本，合并时已丢弃，不再重复保留。
- `skills/jisu-jwgl/` — 吉林外国语大学本科教务系统（正方）教师端技能：教学班查询、点名册下载、成绩比例与成绩录入等，PowerShell 7 实现。
- `chaoxing-agent/` — 学习通操作的 CLI / MCP 本体（`src/chaoxing_agent/`，含 MCP server）、测试、文档和构建脚本。运行时为纯 HTTP，不启动浏览器；发布、发送、成绩提交、权限变更、删除类操作执行前需要动作级确认。

## 使用前提

- 学习通和教务系统技能均不保存账号密码：学习通技能维护独立会话；教务技能用交互输入或 PSCredential。仓库里不存放 cookie、会话、学生作答、成绩方案等账号运行时数据（见 .gitignore）。
- 中文文本一律 UTF-8。

## 私有资源不在本仓

教学字体文件（宋体、黑体、方正小标宋简体、华文行楷、微软雅黑等有授权限制的字体）、个人签名等个人资源放在私有资源仓，不在本公开仓内。本仓文档做排版时按用途引用字体名，字体文件本身由私有仓的 `fetch_fonts.py` 按清单（fonts.json，含 SHA-256）获取。

## 合并说明

各目录的逐文件来源见各目录内的 `SOURCES.md`；合并规则、版本取舍和公开前处理项见 `MERGE-MANIFEST.md`。
