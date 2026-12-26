# 无浏览器录入、保存和提交成绩

## 准备草稿

用 `grade-status` 核对学年、学期和完整的 `teachingClass`，用 `grade-template` 获取学校模板和分项名。将已指定的成绩整理为 UTF-8 CSV，每名学生每个分项一行。表头和记录的列数应相同。字段含逗号时用双引号包住，字段内的双引号写两次。分项名与学校一致，学号按文本保留前导零。下面是模拟数据。

```csv
学号,姓名,分项,成绩
0001,模拟学生,平时,86
0001,模拟学生,期末,92
```

示例中的 `$year`、`$term`、`$course` 和 `$className` 分别取自本次任务的学年、学期、课程和教务教学班。在线命令复用已有的教务系统凭据对象 `$credential`。

```powershell
$jwgl = 'C:/Users/<你的用户名>/.codex/skills/jisu-jwgl/scripts/jwgl.ps1'
& $jwgl grade-enter -Year $year -Term $term -Class $className -InputFile 'D:/指定目录/成绩.csv' -DraftFile 'D:/指定目录/成绩草稿.json'
& $jwgl grade-save -Credential $credential -DraftFile 'D:/指定目录/成绩草稿.json'
& $jwgl grade-save -Credential $credential -DraftFile 'D:/指定目录/成绩草稿.json' -Apply
& $jwgl grade-submit -Credential $credential -DraftFile 'D:/指定目录/成绩草稿.json'
& $jwgl grade-submit -Credential $credential -DraftFile 'D:/指定目录/成绩草稿.json' -Apply
```

- `grade-enter` 在本地生成新草稿，校验学号、姓名、分项及分数格式，无需登录。草稿包含成绩和学生信息，按课程成绩文件管理。
- `grade-save` 默认登录教务系统并预览。逐人核对学号、姓名、分项、人数和分数。加 `-Apply` 后按系统批量上限保存变化，再读回同一教学班的值以确认保存。常规保存仅填写草稿指定的空白分项，预览的 `fills` 列出学号、分项与目标分数。可只提供部分学生和分项，同一人的其余分项按教务当前值计算总评。缺少计算所需的分数时，`conflicts` 标出对应学号和原因。预览遇到分数冲突时返回 `result=conflict` 和全部冲突明细 `conflicts`，实际保存时若存在冲突则整批不写入。
- `grade-submit` 默认预览。正式提交面向整班。草稿需覆盖该班全部学生、全部分项，系统已保存的分项和总评要与草稿一致。加 `-Apply` 会正式提交，并读回成绩和班级录入状态。只有用户明确授权的实际保存或正式提交才加 `-Apply`。
- 保存和更正在每组开始时复核，正式提交在每批开始时复核。复核时会跳过已达到目标分数且总评一致的保存和更正项。若发现新的冲突则停止写入并报告已发送人数。当前接口返回整班数据，后续复核仅将所需学生的记录转换为 PowerShell 对象。
- 批次响应不明确或超时时，脚本尝试只读核对该批分数并报告停在哪一批，不自动重发。读回分数一致不能证明正式提交已成功。重跑保存会跳过已一致的项目。正式提交是单独操作，即使已有保存授权，也以用户对该班的提交指令为准。

## 保存和更正默认使用单人加速

`grade-save` 和 `grade-save -CorrectExisting` 默认将最多 5 个写入批次合为一组复核，无需另加 `-SingleWriter`。按系统的 `maxSubmitNum` 拆分写入，组间的一次整班读取同时验证上一组结果、核对下一组原值。发现差异会在发送下一组前停止。最后重新核对全部计划项。正式提交 `grade-submit` 始终逐批复核。

```powershell
& $jwgl grade-save -DraftFile $draft
& $jwgl grade-save -DraftFile $draft -Apply
```

定向更正在这两条命令中同时传 `-CorrectExisting`。每条命令独立读取，预览只读一次，不写入。结果中的 `plannedRosterReads` 和 `plannedWriteRequests` 预计执行一次保存或提交所需的成绩册读取和写入次数，`rosterReads` 和 `writeRequests` 统计本次命令实际完成的次数。这些数字不包含登录、配置、班级状态等请求。

例如 101 人均需更正，每批上限 2 人，默认读 12 次、写 51 次。单人加速不会锁定网页版或其他设备，组内其他录入端刚改的成绩可能被覆盖。需要逐批复核时，预览和执行均可显式传 `-SingleWriter:$false`，本例将读 52 次、写 51 次。`grade-submit` 即使传入 `-SingleWriter` 也保持逐批复核。

## 定向更正已录分项

仅在教师已指定更正对象和分数时使用。在四列表头末尾增加 `原成绩` 列。只列需要更正的分项即可，也可沿用全班数据。此例将平时分从 80 更正为 86，期末分沿用教务系统中的当前值。

```csv
学号,姓名,分项,成绩,原成绩
0001,模拟学生,平时,86,80
```

按原方式运行 `grade-enter` 生成新草稿。用 `grade-save -Credential $credential -DraftFile $draft -CorrectExisting` 查看 `corrections` 和 `conflicts`，其中 `$draft` 为草稿路径。按已有授权执行保存时加 `-Apply`。此模式仅处理填写了原成绩的分项，忽略其他分项的草稿值和无关学生的空分。当前值应与指定原成绩相符，零分为有效原成绩，已等于目标值时跳过。普通空白分项另用常规保存处理。

此选项不适用于正式提交。仍按教务系统可编辑状态办理，实际保存后回读核对。校验与写入是两次请求，无法排除其间发生并发更改的可能。定向更正通过了模拟测试，尚未在学校系统实际写入。

首版支持正常教学班，分项按百分制录入、使用普通权重合成整数总评，分项比例合计为 100 且有唯一的最后一次成绩项。遇到阶段分项、不同级制、补缓考、特殊学生标记、成绩备注、加分、审批或额外验证码时区分当前工具能力和系统实际返回的限制。系统要求试卷分析、教师评学等前置业务时，等这些事项完成后再操作。

离线模拟已检查草稿生成、预览不写入、分批保存、提交前已保存校验、正式提交和写入后读回。学校开放录入的教学班尚未用于写入测试。
