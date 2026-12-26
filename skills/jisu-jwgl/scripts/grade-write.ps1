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
    foreach ($entry in $Draft.entries) {
        if (!$draftStudents.ContainsKey($entry.student)) {
            $draftStudents.Add($entry.student, [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal))
        }
        $draftStudents[$entry.student].Add($entry.component, $entry)
    }
    if (!$Students.Count -or $draftStudents.Count -ne $Students.Count) { throw '草稿须覆盖教学班全部学生。' }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $seenIds = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $plan = @(foreach ($student in $Students) {
        $number = [string]$student.xh
        $id = [string]$student.xh_id
        if (!$number -or !$id -or !$seen.Add($number) -or !$seenIds.Add($id) -or !$draftStudents.ContainsKey($number)) {
            throw '教务名单和草稿中的学号无法唯一匹配。'
        }
        foreach ($flag in 'tjpc','xsbzbj','zxbj','xslybj','xsfxblbj','jffsd_id','kslx','xskccfbj','hkbj') {
            if ([string]$student.$flag -notin '','0') { throw '名单中包含特殊或已提交批次的学生，需单独核对。' }
        }
        if ($student.cjbzmc -or $student.ksbz -or $student.jfcj -or [string]$student.cjxzm -in '16','20','26' -or
            [string]$student.cjlrjb -notin '','4') {
            throw '名单中包含成绩备注、加分、补缓考或不同级制，需单独核对。'
        }
        $entries = $draftStudents[$number]
        if ($entries.Count -ne $Schema.Components.Count -or @($student.fxcjList).Count -ne $Schema.Components.Count) {
            throw '草稿和系统分项数量不一致。'
        }
        $byComponent = Get-JwglComponentIndex $student.fxcjList $Schema.Components.Count
        $total = 0d
        $needsSave = $false
        $hasConflict = $false
        $cells = @(foreach ($component in $Schema.Components) {
            if (!$entries.ContainsKey($component.Name)) { throw '草稿缺少系统中的成绩分项或分项名称不一致。' }
            $entry = $entries[$component.Name]
            if ($entry.name -cne [string]$student.xm) { throw '教务名单与草稿中同一学号的姓名不一致。' }
            $cell = $byComponent[$component.Id]
            if ($null -eq $cell) { throw '系统中缺少计划所需的成绩分项。' }
            if ([string]$cell.jdxbl_id -cne $component.Id -or $cell.sfklrcj -ne '1' -or
                $cell.sfyxlrcj -eq '0' -or $cell.sfzs -eq '0' -or [string]$cell.cjlrfs -notin '','1' -or
                [string]$cell.cjlrjzdm -notin '','4' -or [string]$cell.ksbzbj -notin '','0' -or $cell.xmcjbz -or
                (ConvertTo-JwglScore ([string]$cell.xmbl)) -ne $component.Weight -or
                (ConvertTo-JwglScore ([string]$cell.jdxbl)) -ne $component.Weight) {
                throw '有学生的分项不可录入，或其计分方式与教学班配置不一致。'
            }
            $value = ConvertTo-JwglScore $entry.score
            $max = if (([string]$cell.cjlrmf).Length) { ConvertTo-JwglScore ([string]$cell.cjlrmf) } else { 100d }
            if ($max -ne 100 -or [decimal]::Round($value, $Schema.Decimals) -ne $value) {
                throw '分项须采用百分满分，且成绩须符合系统的小数位数。'
            }
            $savedText = [string]$cell.xmcj
            $saved = if ($savedText.Length) { ConvertTo-JwglScore $savedText } else { $null }
            $expected = [string]$entry.expectedScore
            $changed = $null -eq $saved -or $saved -ne $value
            $conflict = $false
            if ($changed) {
                if ($Submit) { throw '正式提交前须先保存草稿中的全部分项。' }
                if ($expected.Length) {
                    # A re-run already at the target is a no-op. Missing or stale baselines never match.
                    $conflict = !$CorrectExisting -or $null -eq $saved -or (ConvertTo-JwglScore $expected) -ne $saved
                } else {
                    # Correction mode must not fill unrelated empty grades from a full-class draft.
                    $conflict = $CorrectExisting -or $null -ne $saved
                }
                if ($conflict) { $hasConflict = $true } else { $needsSave = $true }
            }
            $total += $value * $component.Weight / 100d
            [pscustomobject]@{
                Id=$component.Id; Name=$component.Name; Last=$component.Last; Score=$value
                Saved=$saved; Expected=$expected; Changed=$changed; Conflict=$conflict
            }
        })
        $total = [decimal]::Round($total, 0, [MidpointRounding]::AwayFromZero)
        if (!$needsSave -and !$hasConflict -and ((ConvertTo-JwglScore ([string]$student.zpcj)) -ne $total -or
            (ConvertTo-JwglScore ([string]$student.bfzcj)) -ne $total)) {
            throw '系统已保存的总评与草稿分项计算不一致。'
        }
        [pscustomobject]@{ Id=$id; Number=$number; Total=$total; Cells=$cells
            Changed=$needsSave; Conflict=$hasConflict; SourceEntries=$entries.Values }
    })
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

function Test-JwglCorrectionBatch {
    param([array]$Rows, [array]$Students, $Schema, [int]$Batch, [int]$Offset)
    # Validate only the upcoming batch. Ordering can change between requests.
    $byId = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($student in $Students) { $byId.Add([string]$student.xh_id, $student) }
    $subset = @(foreach ($row in $Rows) {
        $current = $byId[$row.Id]
        if (!$current -or $current.xh -cne $row.Number) {
            throw "第 $Batch 批名单变化，本批未发送。前 $Offset 人请求已获成功响应。"
        }
        $current
    })
    $draft = @{version=2; entries=@(foreach ($row in $Rows) { $row.SourceEntries }) }
    $fresh = Get-JwglGradePlan $draft $Schema $subset -CorrectExisting
    for ($i = 0; $i -lt $Rows.Count; $i++) {
        for ($k = 0; $k -lt $Rows[$i].Cells.Count; $k++) {
            if ($fresh[$i].Cells[$k].Saved -ne $Rows[$i].Cells[$k].Saved) {
                throw "第 $Batch 批原成绩已变化，本批未发送。前 $Offset 人请求已获成功响应。"
            }
        }
    }
}


function Invoke-JwglGradeWrite {
    param($Context, $Draft, [string]$User, [switch]$Submit, [switch]$Apply, [switch]$CorrectExisting)
    if ($Context.Summary.gradeStatus -in '未设置分项','提交','已提交','锁定') {
        throw "本教学班状态为「$($Context.Summary.gradeStatus)」，无法执行写入。"
    }
    $schema = Get-JwglGradeSchema $Context $User
    $students = Get-JwglGradeStudents $Context $User
    $plan = Get-JwglGradePlan $Draft $schema $students -Submit:$Submit -CorrectExisting:$CorrectExisting
    if ($Submit) { Test-JwglSubmitPrerequisites $Context $User }
    $rows = $plan
    if (!$Submit) { $rows = @($plan.Where({ $_.Changed })) }
    $mode = if ($Submit) { 'submit' } else { 'save' }
    $conflicts = [Collections.Generic.List[object]]::new()
    $corrections = [Collections.Generic.List[object]]::new()
    foreach ($row in $plan) {
        foreach ($cell in $row.Cells) {
            if (!$cell.Changed -or (!$cell.Conflict -and $null -eq $cell.Saved)) { continue }
            $diff = [pscustomobject]@{ student=$row.Number; component=$cell.Name
                current=$cell.Saved; expected=$cell.Expected; target=$cell.Score }
            if ($cell.Conflict) { $conflicts.Add($diff) } else { $corrections.Add($diff) }
        }
    }
    $summary = [ordered]@{ operation=$mode; teachingClass=$Draft.teachingClass; students=$plan.Count
        components=@($schema.Components.Name); studentsToWrite=$rows.Count
        conflicts=$conflicts.ToArray(); corrections=$corrections.ToArray() }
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
    for ($offset = 0; $offset -lt $rows.Count; $offset += $schema.BatchSize) {
        $last = [Math]::Min($rows.Count, $offset + $schema.BatchSize) - 1
        $batch++
        $batchRows = $rows[$offset..$last]
        if ($CorrectExisting -and $offset -gt 0) {
            $live = Get-JwglGradeStudents $Context $User
            Test-JwglCorrectionBatch $batchRows $live $schema $batch $offset
        }
        $form = New-JwglGradeForm $Context $schema $batchRows $User $rows.Count $batch -Submit:$Submit
        try {
            $reply = Get-JwglJson $path $form $Context.Referer
            if ($reply -isnot [string] -or $reply -notmatch '^(?:成绩)?(?:保存|提交)?成功[。！!\s]*$') {
                throw '系统未明确确认成功。'
            }
        } catch {
            # A timeout can occur after the server persisted the batch. Never replay a write.
            $state = '本批结果尚未核实'
            try {
                $live = Get-JwglGradeStudents $Context $User
                $ids = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
                foreach ($item in $batchRows) { [void]$ids.Add($item.Id) }
                $observed = @($live.Where({ $ids.Contains([string]$_.xh_id) }))
                Test-JwglGradeReadback $batchRows $observed
                $state = '本批分数已读回一致'
            } catch {
                $state = '本批分数未能完整核实'
            }
            throw "成绩操作停在第 $batch 批，前 $offset 人请求已获成功响应。$state，未重发。请核对实际录入及提交状态。"
        }
    }
    try {
        Test-JwglGradeReadback $plan (Get-JwglGradeStudents $Context $User)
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
