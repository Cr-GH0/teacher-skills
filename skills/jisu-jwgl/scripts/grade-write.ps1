function Get-JwglGradePlan {
    param($Draft, $Schema, [array]$Students, [switch]$Submit)
    if ($Schema.Completed) { throw '本教学班成绩已提交或锁定。' }
    $draftStudents = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($entry in $Draft.entries) {
        if (!$draftStudents.ContainsKey($entry.student)) {
            $draftStudents.Add($entry.student, [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal))
        }
        $draftStudents[$entry.student].Add($entry.component, $entry)
    }
    if ($draftStudents.Count -ne $Students.Count) { throw '草稿须覆盖教学班全部学生。' }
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
        $total = 0d
        $cells = @(foreach ($component in $Schema.Components) {
            if (!$entries.ContainsKey($component.Name)) { throw '草稿缺少系统中的成绩分项或分项名称不一致。' }
            $entry = $entries[$component.Name]
            if ($entry.name -cne [string]$student.xm) { throw '教务名单与草稿中同一学号的姓名不一致。' }
            $live = @($student.fxcjList | Where-Object { [string]$_.xmbl_id -ceq $component.Id })
            if ($live.Count -ne 1) { throw '系统中存在缺失或重复的学生成绩分项。' }
            $cell = $live[0]
            if ([string]$cell.jdxbl_id -cne $component.Id -or $cell.sfklrcj -ne '1' -or
                $cell.sfyxlrcj -eq '0' -or $cell.sfzs -eq '0' -or [string]$cell.cjlrfs -notin '','1' -or
                [string]$cell.cjlrjzdm -notin '','4' -or [string]$cell.ksbzbj -notin '','0' -or $cell.xmcjbz -or
                (ConvertTo-JwglScore ([string]$cell.xmbl)) -ne $component.Weight -or
                (ConvertTo-JwglScore ([string]$cell.jdxbl)) -ne $component.Weight) {
                throw '有学生的分项不可录入，或其计分方式与教学班配置不一致。'
            }
            $value = ConvertTo-JwglScore $entry.score
            $max = if ($cell.cjlrmf) { ConvertTo-JwglScore ([string]$cell.cjlrmf) } else { 100d }
            if ($max -ne 100 -or [decimal]::Round($value, $Schema.Decimals) -ne $value) {
                throw '分项须采用百分满分，且成绩须符合系统的小数位数。'
            }
            $savedValue = [string]$cell.xmcj
            $changed = !$savedValue
            if ($savedValue -and (ConvertTo-JwglScore $savedValue) -ne $value) {
                throw '本脚本不覆盖与草稿不同的已录分数，当前写入已停止。'
            }
            if ($Submit -and $changed) { throw '正式提交前须先保存草稿中的全部分项。' }
            $total += $value * $component.Weight / 100d
            [pscustomobject]@{ Id=$component.Id; Last=$component.Last; Score=$value; Changed=$changed }
        })
        $total = [decimal]::Round($total, 0, [MidpointRounding]::AwayFromZero)
        $needsSave = @($cells | Where-Object Changed).Count -gt 0
        if (!$needsSave -and ((ConvertTo-JwglScore ([string]$student.zpcj)) -ne $total -or
            (ConvertTo-JwglScore ([string]$student.bfzcj)) -ne $total)) {
            throw '系统已保存的总评与草稿分项计算不一致。'
        }
        [pscustomobject]@{ Id=$id; Number=$number; Total=$total; Cells=$cells; Changed=$needsSave }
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
        foreach ($cell in $row.Cells) {
            $values = @($actual.fxcjList | Where-Object { [string]$_.xmbl_id -ceq $cell.Id })
            if ($values.Count -ne 1 -or (ConvertTo-JwglScore ([string]$values[0].xmcj)) -ne $cell.Score -or $values[0].xmcjbz) {
                throw '读回的分项成绩与计划不一致。'
            }
        }
    }
}

function Invoke-JwglGradeWrite {
    param($Context, $Draft, [string]$User, [switch]$Submit, [switch]$Apply)
    if ($Context.Summary.gradeStatus -in '未设置分项','提交','已提交','锁定') {
        throw "本教学班状态为「$($Context.Summary.gradeStatus)」，无法执行写入。"
    }
    $schema = Get-JwglGradeSchema $Context $User
    $students = Get-JwglGradeStudents $Context $User
    $plan = Get-JwglGradePlan $Draft $schema $students -Submit:$Submit
    if ($Submit) { Test-JwglSubmitPrerequisites $Context $User }
    $rows = if ($Submit) { $plan } else { @($plan | Where-Object Changed) }
    $rows = @($rows)
    $mode = if ($Submit) { 'submit' } else { 'save' }
    $summary = [ordered]@{ operation=$mode; teachingClass=$Draft.teachingClass; students=$plan.Count
        components=@($schema.Components.Name); studentsToWrite=$rows.Count }
    if (!$Apply -or !$rows.Count) {
        $summary.result = if (!$Apply) { 'preview' } else { 'already-saved' }
        return [pscustomobject]$summary
    }

    $action = if ($Submit) { 'tj' } else { 'bc' }
    $path = "/jwglxt/cjlrgl/jscjlr_${action}Zkcj.html?gnmkdm=N302505"
    for ($offset = 0; $offset -lt $rows.Count; $offset += $schema.BatchSize) {
        $last = [Math]::Min($rows.Count, $offset + $schema.BatchSize) - 1
        $batch = [int]($offset / $schema.BatchSize) + 1
        $form = New-JwglGradeForm $Context $schema $rows[$offset..$last] $User $rows.Count $batch -Submit:$Submit
        try {
            $reply = Get-JwglJson $path $form $Context.Referer
            if ($reply -isnot [string] -or $reply -notmatch '^(?:成绩)?(?:保存|提交)?成功[。！!\s]*$') {
                throw '系统未明确确认成功。'
            }
        } catch {
            throw "成绩操作停在第 $batch 批。服务器状态可能已改变，请先核对已录成绩和录入状态，再决定后续操作。"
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
        throw '请求已发出，但无法核实全部成绩或最终状态。请先查询教务实况，再决定后续操作。'
    }
    $summary.result = if ($Submit) { 'submitted' } else { 'saved' }
    return [pscustomobject]$summary
}
