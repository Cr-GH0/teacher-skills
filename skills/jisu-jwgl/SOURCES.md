# 来源清单（待填充）

本目录的目标内容 = GitHub 仓库 `Cr-GH0/jisu-jwgl` 的全部 18 个文件，相对路径原样保留。

填充状态：已填充（2026-11-28 17:35 重试运行）。18 个文件全部取自 GitHub 仓库 `Cr-GH0/jisu-jwgl`，逐个用 git blob SHA-1 与连接器返回的仓库 SHA 核对通过。

公开前处理：`SKILL.md`、`references/grades.md`、`references/modules.md` 三处示例命令中的本机 Windows 用户目录路径要先改为占位符（见根目录 MERGE-MANIFEST.md）。**已处理**：三处各 1 处替换，本机用户目录路径 → `C:/Users/<你的用户名>`，按字节级替换完成（保留原文件 CRLF 行尾；替换后反向还原可逐字节复原仓库 blob SHA，已核对）。替换记录见上级目录 `work/placeholder-replacements.json`（该记录含原始路径原文，仅存本地工作区，不进公开树）。

| 目标文件 | 字节（GitHub） |
|---|---|
| `.gitignore` | 70 |
| `SKILL.md` | 3063 |
| `agents/openai.yaml` | 198 |
| `references/grades.md` | 2601 |
| `references/modules.md` | 6069 |
| `scripts/attendance.ps1` | 6674 |
| `scripts/grade-draft.ps1` | 3049 |
| `scripts/grade-protocol.ps1` | 7696 |
| `scripts/grade-ratios.ps1` | 8239 |
| `scripts/grade-write.ps1` | 10032 |
| `scripts/jwgl.ps1` | 10040 |
| `scripts/module-actions.ps1` | 5613 |
| `scripts/module-details.ps1` | 2361 |
| `scripts/modules.ps1` | 13800 |
| `scripts/native-exports.ps1` | 7978 |
| `scripts/queries.ps1` | 8273 |
| `scripts/transport.ps1` | 5683 |
| `scripts/venue.ps1` | 5107 |
