function Get-JwglComponentIndex {
    param([array]$Cells, [int]$ExpectedCount)
    $index = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($cell in $Cells) {
        $id = [string]$cell.xmbl_id
        if (!$id -or !$index.TryAdd($id, $cell)) { throw '系统中存在缺失或重复的学生成绩分项。' }
    }
    if ($index.Count -ne $ExpectedCount) { throw '系统分项数量与计划不一致。' }
    return $index
}

function Get-JwglGradePlan {
    param($Draft, $Schema, [array]$Students, [switch]$Submit, [switch]$CorrectExisting)
    if ($CorrectExisting -and ($Submit -or $Draft.version -ne 2)) { throw '定向更正只适用于带原成绩的保存草稿。' }
    if ($Schema.Completed) { throw '本教学班成绩已提交或锁定。' }
    $draftStudents = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    $components = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($component in $Schema.Components) { [void]$components.Add($component.Name) }
    foreach ($entry in $Draft.entries) {
        if ($CorrectExisting -and !([string]$entry.expectedScore).Length) { continue }
        if (!$components.Contains($entry.component)) { throw '草稿的分项名称与教务系统不一致。' }
        if (!$draftStudents.ContainsKey($entry.student)) {
            $draftStudents.Add($entry.student, [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal))
        }
        $draftStudents[$entry.student].Add($entry.component, $entry)
    }
    if (!$draftStudents.Count) { throw '未指定要处理的成绩，请核对草稿和原成绩列。' }
    if (!$Students.Count -or ($Submit -and $draftStudents.Count -ne $Students.Count)) { throw '草稿须覆盖教学班全部学生。' }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $seenIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $plan = @(foreach ($student in $Students) {
        $number = [string]$student.xh
        $id = [string]$student.xh_id
        if (!$number -or !$id -or !$seen.Add($number) -or !$seenIds.Add($id)) {
            throw '教务名单和草稿中的学号无法唯一匹配。'
        }
        if (!$draftStudents.ContainsKey($number)) { continue }
        foreach ($flag in 'tjpc','xsbzbj','zxbj','xslybj','xsfxblbj','jffsd_id','kslx','xskccfbj','hkbj') {
            if ([string]$student.$flag -notin '','0') { throw '名单中包含特殊或已提交批次的学生，需单独核对。' }
        }
        if ($student.cjbzmc -or $student.ksbz -or $student.jfcj -or [string]$student.cjxzm -in '16','20','26' -or
            [string]$student.cjlrjb -notin '','4') {
            throw '名单中包含成绩备注、加分、补缓考或不同级制，需单独核对。'
        }
        $entries = $draftStudents[$number]
        if (($Submit -and $entries.Count -ne $Schema.Components.Count) -or @($student.fxcjList).Count -ne $Schema.Components.Count) {
            throw '草稿和系统分项数量不一致。'
        }
        $byComponent = Get-JwglComponentIndex $student.fxcjList $Schema.Components.Count
        $total = 0d
        $needsSave = $false
        $hasConflict = $false
        $cells = @(foreach ($component in $Schema.Components) {
            $entry = $entries[$component.Name]
            if ($entry -and $entry.name -cne [string]$student.xm) { throw '教务名单与草稿中同一学号的姓名不一致。' }
            $cell = $byComponent[$component.Id]
            if ($null -eq $cell) { throw '系统中缺少计划所需的成绩分项。' }
            if ([string]$cell.jdxbl_id -cne $component.Id -or $cell.sfklrcj -ne '1' -or
                $cell.sfyxlrcj -eq '0' -or $cell.sfzs -eq '0' -or [string]$cell.cjlrfs -notin '','1' -or
                [string]$cell.cjlrjzdm -notin '','4' -or [string]$cell.ksbzbj -notin '','0' -or $cell.xmcjbz -or
                (ConvertTo-JwglScore ([string]$cell.xmbl)) -ne $component.Weight -or
                (ConvertTo-JwglScore ([string]$cell.jdxbl)) -ne $component.Weight) {
                throw '有学生的分项不可录入，或其计分方式与教学班配置不一致。'
            }
            # Only explicit targets can change. Use current values for all other
            # components because the server also expects a complete weighted total.
            $savedText = [string]$cell.xmcj
            $saved = if ($savedText.Length) { ConvertTo-JwglScore $savedText } else { $null }
            $value = if ($entry) { ConvertTo-JwglScore $entry.score } else { $saved }
            $max = if (([string]$cell.cjlrmf).Length) { ConvertTo-JwglScore ([string]$cell.cjlrmf) } else { 100d }
            if ($max -ne 100 -or ($null -ne $value -and [decimal]::Round($value, $Schema.Decimals) -ne $value)) {
                throw '分项须采用百分满分，且成绩须符合系统的小数位数。'
            }
            $expected = [string]$entry.expectedScore
            $changed = $entry -and ($null -eq $saved -or $saved -ne $value)
            $conflict = $false
            if ($changed) {
                if ($Submit) { throw '正式提交前须先保存草稿中的全部分项。' }
                if ($expected.Length) {
                    $conflict = !$CorrectExisting -or $null -eq $saved -or (ConvertTo-JwglScore $expected) -ne $saved
                } else {
                    $conflict = $null -ne $saved
                }
                if ($conflict) { $hasConflict = $true } else { $needsSave = $true }
            }
            if ($null -ne $value) { $total += $value * $component.Weight / 100d }
            [pscustomobject]@{
                Id=$component.Id; Name=$component.Name; Last=$component.Last; Score=$value
                Saved=$saved; Expected=$expected; Changed=$changed; Conflict=$conflict
            }
        })
        $total = [decimal]::Round($total, 0, [MidpointRounding]::AwayFromZero)
        $missing = @($cells.Where({ $null -eq $_.Score }))
        $issue = ''
        if ($missing.Count) {
            if ($needsSave) { $issue = "无法计算总评，以下未指定分项尚无成绩：$($missing.Name -join '、')" }
        } elseif (!$needsSave -and !$hasConflict) {
            try {
                $matchesTotal = (ConvertTo-JwglScore ([string]$student.zpcj)) -eq $total -and
                    (ConvertTo-JwglScore ([string]$student.bfzcj)) -eq $total
            } catch { $matchesTotal = $false }
            if (!$matchesTotal) { $issue = '系统已保存的总评缺失或与分项计算不一致。' }
        }
        [pscustomobject]@{ Id=$id; Number=$number; Total=$total; Cells=$cells
            Changed=$needsSave; Conflict=($hasConflict -or [bool]$issue); Issue=$issue
            Complete=($missing.Count -eq 0); SourceEntries=$entries.Values }
    })
    if ($plan.Count -ne $draftStudents.Count) { throw '草稿中有学生未出现在教务名单中。' }
    return ,$plan
}

function New-JwglGradeForm {
    param($Context, $Schema, [array]$Rows, [string]$User, [int]$TotalCount, [int]$Batch, [switch]$Submit)
    $form = @{
        xnm=$Context.YearCode; xqm=$Context.TermCode; jxb_id=$Context.ClassId; kch_id=$Context.CourseId; jgh_id=$User
        cjlrjb='4'; zkzpcjccgs='0'; sfgly='0'; sftj=[int]$Submit.IsPresent; sfzdtskc=''; isFinal='1'
        submitXsNum=$TotalCount; maxSubmitNum=$Schema.BatchSize; submitTime=$Batch
    }
    for ($i = 0; $i -lt $Schema.Components.Count; $i++) {
        $component = $Schema.Components[$i]
        $form["cjfxList[$i].xmbl_id"] = $component.Id
        $form["cjfxList[$i].xmbl"] = $component.Weight.ToString([cultureinfo]::InvariantCulture)
    }
    for ($i = 0; $i -lt $Rows.Count; $i++) {
        $row = $Rows[$i]
        if ($row.Conflict) { throw '成绩计划存在未解决的冲突。' }
        $prefix = "list[$i]"
        $form["$prefix.xh_id"] = $row.Id
        $form["$prefix.zpcj"] = $row.Total.ToString([cultureinfo]::InvariantCulture)
        $form["$prefix.bfzcj"] = $form["$prefix.zpcj"]
        $form["$prefix.cjbzmc"] = ''
        $column = 0
        foreach ($cell in $row.Cells) {
            if (!$Submit -and !$cell.Changed) { continue }
            $fx = "$prefix.fxcjList[$column]"
            $form["$fx.xmbl_id"] = $cell.Id
            $form["$fx.xmcj"] = $cell.Score.ToString([cultureinfo]::InvariantCulture)
            if ($cell.Last) { $form["$fx.xmcjbz"] = '' }
            $column++
        }
    }
    return $form
}

function Test-JwglGradeReadback {
    param([array]$Plan, [array]$Students)
    $byId = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($student in $Students) { $byId.Add([string]$student.xh_id, $student) }
    if ($byId.Count -ne $Plan.Count) { throw '写入后读回的学生人数不一致。' }
    foreach ($row in $Plan) {
        if (!$byId.ContainsKey($row.Id)) { throw '写入后读回的学生标识不一致。' }
        $actual = $byId[$row.Id]
        if ([string]$actual.xh -cne $row.Number -or $actual.cjbzmc -or
            (ConvertTo-JwglScore ([string]$actual.zpcj)) -ne $row.Total -or
            (ConvertTo-JwglScore ([string]$actual.bfzcj)) -ne $row.Total) {
            throw '读回的学号、总评或备注与计划不一致。'
        }
        $byComponent = Get-JwglComponentIndex $actual.fxcjList $row.Cells.Count
        foreach ($cell in $row.Cells) {
            $value = $byComponent[$cell.Id]
            if ($null -eq $value -or (ConvertTo-JwglScore ([string]$value.xmcj)) -ne $cell.Score -or $value.xmcjbz) {
                throw '读回的分项成绩与计划不一致。'
            }
        }
    }
}

function Confirm-JwglWrittenRows {
    param($Context, [string]$User, [array]$Rows)
    if ($Rows.Count -eq $Context.Summary.count) {
        Test-JwglGradeReadback $Rows (Get-JwglGradeStudents $Context $User)
    } else {
        $live = Get-JwglGradeStudents $Context $User -Rows $Rows
        $ids = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($row in $Rows) { [void]$ids.Add($row.Id) }
        Test-JwglGradeReadback $Rows @($live.Where({ $ids.Contains([string]$_.xh_id) }))
    }
}

function Get-JwglFreshBatch {
    param([array]$Rows, [array]$Students, $Schema, [switch]$Submit, [switch]$CorrectExisting,
        [array]$Previous = @())
    $byId = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($student in $Students) { $byId.Add([string]$student.xh_id, $student) }
    if ($Previous.Count) {
        # Verify the previous group and re-plan the next using the same response.
        $written = @(foreach ($row in $Previous) {
            if (!$byId.ContainsKey($row.Id)) { throw '上一组学生不在回读名单中。' }
            $byId[$row.Id]
        })
        Test-JwglGradeReadback $Previous $written
    }
    $subset = @(foreach ($row in $Rows) {
        $current = $byId[$row.Id]
        if (!$current -or $current.xh -cne $row.Number) { throw '名单变化。' }
        $current
    })
    $draft = @{version=2; entries=@(foreach ($row in $Rows) { $row.SourceEntries }) }
    $fresh = Get-JwglGradePlan $draft $Schema $subset -Submit:$Submit -CorrectExisting:$CorrectExisting
    foreach ($row in $fresh) {
        if ($row.Conflict) { throw "学生 $($row.Number) 的原成绩或总评已变化。" }
    }
    for ($i = 0; $i -lt $Rows.Count; $i++) {
        for ($k = 0; $k -lt $Rows[$i].Cells.Count; $k++) {
            $old = $Rows[$i].Cells[$k]
            $now = $fresh[$i].Cells[$k]
            # A concurrent operation may already have completed the intended change.
            # Never turn a formerly unchanged grade into a fresh write.
            if ($now.Saved -ne $old.Saved -and !($old.Changed -and $now.Saved -eq $old.Score)) {
                throw "学生 $($Rows[$i].Number) 的原成绩已变化。"
            }
        }
    }
    if ($Submit) { return ,$fresh }
    return ,@($fresh.Where({ $_.Changed }))
}

function Invoke-JwglGradeWrite {
    param($Context, $Draft, [string]$User, [switch]$Submit, [switch]$Apply, [switch]$CorrectExisting,
        [switch]$SingleWriter)
    if ($Context.Summary.gradeStatus -in '未设置分项','提交','已提交','锁定') {
        throw "本教学班状态为「$($Context.Summary.gradeStatus)」，无法执行写入。"
    }
    $schema = Get-JwglGradeSchema $Context $User
    if ($Submit) { Test-JwglSubmitPrerequisites $Context $User }
    $students = Get-JwglGradeStudents $Context $User
    $plan = Get-JwglGradePlan $Draft $schema $students -Submit:$Submit -CorrectExisting:$CorrectExisting
    $rows = $plan
    if (!$Submit) { $rows = @($plan.Where({ $_.Changed })) }
    $mode = if ($Submit) { 'submit' } else { 'save' }
    $conflicts = [Collections.Generic.List[object]]::new()
    $corrections = [Collections.Generic.List[object]]::new()
    $fills = [Collections.Generic.List[object]]::new()
    foreach ($row in $plan) {
        foreach ($cell in $row.Cells) {
            if (!$cell.Changed) { continue }
            $diff = [pscustomobject]@{ student=$row.Number; component=$cell.Name
                current=$cell.Saved; expected=$cell.Expected; target=$cell.Score }
            if ($cell.Conflict) { $conflicts.Add($diff) }
            elseif ($null -eq $cell.Saved) { $fills.Add($diff) }
            else { $corrections.Add($diff) }
        }
        if ($row.Issue) {
            $conflicts.Add([pscustomobject]@{ student=$row.Number; component='总评'; reason=$row.Issue })
        }
    }
    # Group only the reads. The school still controls the size of each write.
    # Saves default to one writer. Explicit -SingleWriter:$false restores per-batch reads.
    $strict = $Submit -or ($PSBoundParameters.ContainsKey('SingleWriter') -and !$SingleWriter)
    $batchesPerRead = if ($strict) { 1 } else { 5 }
    $plannedWrites = if ($conflicts.Count) { 0 } else { [int][Math]::Ceiling($rows.Count / $schema.BatchSize) }
    $summary = [ordered]@{ operation=$mode; teachingClass=$Draft.teachingClass; students=$plan.Count
        components=@($schema.Components.Name); studentsToWrite=$rows.Count
        conflicts=$conflicts.ToArray(); corrections=$corrections.ToArray(); fills=$fills.ToArray()
        batchesPerRead=$batchesPerRead; plannedWriteRequests=$plannedWrites
        plannedRosterReads=1 + [int][Math]::Ceiling($plannedWrites / $batchesPerRead)
        rosterReads=1; writeRequests=0 }
    if ($batchesPerRead -gt 1 -and $plannedWrites -gt 1) {
        $summary.concurrencyNote = '同组内不会逐批重新读取，其他人同时改动的分数可能被覆盖。'
    }
    if ($conflicts.Count) {
        if ($Apply) { throw "共 $($conflicts.Count) 处分数冲突，未发送写入请求。预览可查看全部差异。" }
        $summary.studentsToWrite = 0
        $summary.result = 'conflict'
        return [pscustomobject]$summary
    }
    if (!$Apply -or !$rows.Count) {
        $summary.result = if (!$Apply) { 'preview' } else { 'already-saved' }
        return [pscustomobject]$summary
    }

    $action = if ($Submit) { 'tj' } else { 'bc' }
    $path = "/jwglxt/cjlrgl/jscjlr_${action}Zkcj.html?gnmkdm=N302505"
    $batch = 0
    $sent = 0
    $skipped = 0
    $success = if ($Submit) { '^(?:成绩)?(?:提交)?成功[。！!\s]*$' } else { '^(?:成绩)?(?:保存)?成功[。！!\s]*$' }
    $groupSize = [int][Math]::Min([long]$rows.Count, [long]$schema.BatchSize * $batchesPerRead)
    $previous = @()
    for ($offset = 0; $offset -lt $rows.Count; $offset += $groupSize) {
        $last = $offset + [Math]::Min($rows.Count - $offset, $groupSize) - 1
        $planned = $rows[$offset..$last]
        $pending = $planned
        if ($offset -gt 0) {
            try {
                $live = Get-JwglGradeStudents $Context $User -Rows ($previous + $planned)
                $summary.rosterReads++
                $pending = Get-JwglFreshBatch $planned $live $schema -Previous $previous `
                    -Submit:$Submit -CorrectExisting:$CorrectExisting
                $skipped += $planned.Count - $pending.Count
            } catch {
                throw "第 $($batch+1) 批复核失败，本批未发送。前 $sent 人请求已获成功响应。$($_.Exception.Message)"
            }
        }
        if ($batchesPerRead -gt 1) { $previous = $planned }
        for ($first = 0; $first -lt $pending.Count; $first += $schema.BatchSize) {
            $stop = $first + [Math]::Min(($pending.Count - $first), $schema.BatchSize) - 1
            $batchRows = $pending[$first..$stop]
            $batch++
            $form = New-JwglGradeForm $Context $schema $batchRows $User ($rows.Count - $skipped) $batch -Submit:$Submit
            try {
                $reply = Get-JwglJson $path $form $Context.Referer
                if ($reply -isnot [string] -or $reply -notmatch $success) {
                    throw '系统未明确确认成功。'
                }
            } catch {
                # A timeout can occur after the server persisted the batch. Never replay a write.
                $state = '本批结果尚未核实'
                try {
                    Confirm-JwglWrittenRows $Context $User $batchRows
                    $state = '本批分数已读回一致'
                } catch {
                    $state = '本批分数未能完整核实'
                }
                throw "成绩操作停在第 $batch 批，前 $sent 人请求已获成功响应。$state，未重发。请核对实际录入及提交状态。"
            }
            $sent += $batchRows.Count
        }
    }
    $summary.writeRequests = $batch
    $summary.studentsWritten = $sent
    $summary.alreadyMatched = $skipped
    try {
        $verify = @($plan.Where({ $_.Complete }))
        Confirm-JwglWrittenRows $Context $User $verify
        $summary.rosterReads++
        if ($Submit) {
            $classes = @(Get-JwglClasses -Year $Draft.year -Term $Draft.term -TermCode $Context.TermCode -Grades |
                Where-Object { $_.Details.jxb_id -ceq $Context.ClassId })
            if ($classes.Count -ne 1 -or $classes[0].Summary.gradeStatus -notin '提交','已提交') {
                throw '系统未显示该班已提交。'
            }
        }
    } catch {
        throw "请求已发出，未能核实全部成绩或最终状态。$($_.Exception.Message)"
    }
    $summary.result = if ($Submit) { 'submitted' } else { 'saved' }
    return [pscustomobject]$summary
}
