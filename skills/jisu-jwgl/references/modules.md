# 教师端其他业务

`modules` 从当前账号的教师菜单生成目录。各条记录的 `query`、`details`、`actions` 和 `exports` 是已接入的查询、详情、写入和原版导出名称。用菜单编号运行 `module-info` 查看支持的筛选字段和页面控件。写入默认先查系统记录和前置条件并输出预览。用户已明确授权实际操作时，才传 `-Apply`。写入后重新读取同一条记录核对状态。结果可用 `-OutFile` 保存为新的本地 JSON 文件。

`$date` 为实际授课日（YYYY-MM-DD）。示例中的 `$year`、`$term`、`$course` 和 `$className` 分别取自本次任务的学年、学期、课程和教务教学班。

```powershell
$jwgl = 'C:/Users/<你的用户名>/.codex/skills/jisu-jwgl/scripts/jwgl.ps1'
& $jwgl modules
& $jwgl module-info -Module N254350
& $jwgl module-query -Module notices
& $jwgl module-query -Module schedule-week -Year $year -Term $term -Filters @{zs=13}
& $jwgl module-query -Module invigilation -Year $year -Term $term
```

## 场地

- `venue-availability` 需要学年、学期和 `-Filters @{week=13;weekday=2;period=1}`。星期一为 1。`venue-bookings` 查已预约场地。`venue-cancellable` 查可申请撤销的场地，`venue-cancellations` 查撤销申请及状态。
- `venue-book-request` 的 `RecordId` 用场地查询返回的 `cd_id`。除学年和学期外，传 `-Reason` 说明用途，并在 `-Filters` 提供 `week`、`weekday`、`period`、`category`、`type`、`phone` 和 `people`，必要时补 `campus`。预约分类为 `01` 教学、`02` 竞赛、`03` 考试。场地类型按系统选项填写。适用于本人预约一个场地的一个节次。
- `venue-cancel-request` 的 `RecordId` 用 `venue-cancellable` 返回的 `yyxx_id`，并传学年、学期和 `-Reason`。学校未启用撤销审批流程时，命令会停在预检。

## 点名

```powershell
& $jwgl module-query -Module attendance-sessions -Filters @{rq=$date}
& $jwgl module-detail -Module attendance-roster -RecordId '查询返回的jxb_id' -Filters @{rq=$date;jc='查询返回的jc'}
& $jwgl module-action -Module attendance-submit -RecordId '查询返回的jxb_id' -Filters @{rq=$date;jc='查询返回的jc'} -InputFile 'D:/指定目录/点名.csv'
```

点名 CSV 使用 UTF-8，表头为 `学号,姓名,状态`。每名学生一行，状态使用课堂名单详情返回的类别名称或代码。初版覆盖本人课次的新点名，提交会核对全班、已有记录和填报期限。点名页的 `tbts` 暂按自然日计算，包含截止日当天，实际受理以学校返回为准。`attendance-statistics` 可按 `tjfw` 查统计，默认按教学班。按学生统计使用 `xs`，按行政班统计使用 `xzb`。

## 已有申请和成绩比例

| 查询 | 已有记录的操作 | 记录标识 |
|---|---|---|
| `competition-awards` | `competition-award-submit`、`competition-award-withdraw`、`competition-award-delete` | `jxhjsqb_id` |
| `student-competition-awards` | `student-award-submit`、`student-award-withdraw`、`student-award-delete` | `xkjssqb_id` |
| `grade-ratios` | `grade-ratio-submit`、`grade-ratio-withdraw` | `jscjblszsqb_id` |
| `exam-eligibility` | `exam-eligibility-delete` | `ksbzxxsq_id` |

先查询并核对唯一记录，再执行 `module-action -Module <操作名> -RecordId <记录标识>`。成绩比例及考试资格操作还需学年和学期。成绩比例详情、教材评价详情和班级成绩表使用 `module-detail` 与列表返回的 `jxb_id`。

## 尚未接入的业务

教师竞赛、指导学生获奖、教学获奖的新增表单及取消考试资格的导入表单，曾返回「没有访问权限」。教材评价和项目报名的指标、记录和权限以当次查询为准。发起取消考试资格申请、特殊点名、多场地与附件预约、其他表单变更和尚未列入原版导出清单的业务仍待接入。教学建设入口指向独立的校内 HTTP 服务，需要另行核对其认证和业务。

查询已向学校实际验证。写入流程使用模拟记录验证，现场的查询预览与权限检查没有提交、删除或更改学校记录。

## 新建或修改成绩比例

先从成绩比例列表取得教学班的 `jxb_id`，再读取学校对应的分项名称、比例范围和可选级制。

```powershell
& $jwgl module-query -Module grade-ratios -Year $year -Term $term
& $jwgl module-detail -Module grade-ratio-options -Year $year -Term $term -RecordId '查询返回的jxb_id'
& $jwgl module-action -Module grade-ratio-set -Year $year -Term $term -RecordId '查询返回的jxb_id' -Weights @{平时=40;期末=60}
```

示例权重仅用于说明参数。提交时提供学校模板中的全部分项，权重合计须为 100。正常情况下沿用现有级制。明确需要初设或修改级制时，增加 `-GradeScales @{平时='4';期末='4'}`，代码以详情返回的 `gradeScales` 为准。收到实际保存授权后加 `-Apply`，命令会保存并逐项读回核对。学校要求审批或班级已有成绩时停止。

教学班与分项模板按目标学期查询。已有成绩时的拦截已实测，新建和修改仅通过模拟数据验证。

## 学校原版导出

```powershell
& $jwgl module-export -Module roster -Year $year -Term $term -Class $className -OutFile 'D:/指定目录/点名册.xlsx'
& $jwgl module-export -Module schedule -Year $year -Term $term -OutFile 'D:/指定目录/课表.pdf'
& $jwgl module-export -Module schedule -Year $year -Term $term -Filters @{layout='list'} -OutFile 'D:/指定目录/课表清单.xls'
```

命令保存教务系统返回的文件原件，校验文件格式，默认新建文件，按要求替换已有文件时传 `-Overwrite`。个人课表原版为 `.xls` 或 `.pdf`。点名册、教学班名册总表（`roster-classes`）、监考（`invigilation`）、点名统计（`attendance-statistics`）和两种获奖申报列表使用 `.xlsx`。班级成绩表（`class-grade-sheet`）须传本学期的 `-RecordId`，该导出未用真实样本验证，班级列表以当次查询为准。成绩录入模板沿用 `grade-template`。

