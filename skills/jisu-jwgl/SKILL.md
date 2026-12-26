---
name: jisu-jwgl
description: 通过无浏览器的 HTTPS 命令行访问吉林外国语大学本科教务系统（bksjw.jisu.edu.cn）教师端。用于查询教学班、上课时间地点和成绩状态，设置成绩比例，下载原版课表、点名册及已接入的业务报表，办理普通百分制成绩和教师菜单中的场地、点名及申请操作。
---

# 吉林外国语大学本科教务系统

使用 PowerShell 7 的 `scripts/jwgl.ps1` 直接向学校发送 HTTPS 请求。登录、查询、下载和成绩操作均使用命令行。技能使用命令进程内的独立会话。显式传入的 `-Credential` 优先。省略时自动使用学期工作区根目录《教务系统与学习通账号.txt》中的教务系统凭据。没有可用凭据时支持在交互终端输入，密码不回显。学校返回验证码、额外认证或权限限制时，报告实际返回的状态。

已有 `PSCredential` 对象时可用 `& $jwgl status -Credential $credential`，后续在线命令可复用同一对象。示例中的 `$year`、`$term`、`$course` 和 `$className` 分别取自本次任务的学年、学期、课程和教务教学班。

```powershell
$jwgl = 'C:/Users/<你的用户名>/.codex/skills/jisu-jwgl/scripts/jwgl.ps1'
& $jwgl status
& $jwgl classes -Year $year -Term $term -Course $course
& $jwgl roster -Year $year -Term $term -Course $course -Class $className -OutFile 'D:/指定目录/点名册.csv'
& $jwgl grade-status -Year $year -Term $term -Course $course
& $jwgl grade-check -Year $year -Term $term -Course $course -Class $className
& $jwgl grade-template -Year $year -Term $term -Course $course -Class $className -OutFile 'D:/指定目录/成绩模板.xlsx'
```

- `status` 验证教师会话。 `classes` 返回课程、教学班、行政班组成、人数、上课时间和地点。
- `-Course` 支持完整课程代码和按课程名搜索。 `-Class` 支持完整教学班名称，或唯一匹配的完整行政班组成。合班优先传入查询结果中的 `teachingClass`。
- `roster` 保存含学号、姓名和班级的 UTF-8 CSV。人数须与系统统计吻合，学号须唯一。需要在 Excel 中保留前导零时，将学号列按文本导入。
- `grade-status` 查询录入状态。 `grade-check` 检查正常教学班的前置条件和模板入口。 `grade-template` 下载原始 XLSX。
- `grade-enter` 在本地生成成绩草稿。`grade-save` 和 `grade-submit` 默认从教务系统读取并预览，分别加 `-Apply` 才执行保存或正式提交。保存可按人、按分项处理，常规保存只填空白，预览列出填空、更正和冲突。教师指定更正时可用含原成绩的草稿配合 `grade-save -CorrectExisting`，预览列出全部分数冲突。默认逐批复核。同班只有一个录入端时，批量保存或更正可用 `-SingleWriter`，每 5 批共用一次成绩册读取。存在其他录入端或情况不明时沿用逐批复核。正式提交始终逐批复核。输入格式、适用范围和授权规则见[成绩操作](references/grades.md)。
- 下载或生成草稿默认创建新文件，明确需要替换目标文件时传 `-Overwrite`。教学项目有归档约定时按项目约定放置。

## 其他教师业务

用 `modules` 查看当前账号可见的入口和已接入的命令。`module-info` 按菜单编号查看筛选条件。`module-query`、`module-detail` 用于查询。`module-action` 默认预览，经用户授权加 `-Apply` 才写入。`module-export` 下载学校原版文件。`grade-ratio-options` 和 `grade-ratio-set` 用于查询分项与设置比例。各模块命令和当前范围见[教师端其他业务](references/modules.md)。

