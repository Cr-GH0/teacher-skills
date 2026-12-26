function Get-JwglAttendance {
    param([array]$Menus, [string]$RecordId, [hashtable]$Filters, [string]$User)
    if (!$RecordId -or !$Filters.rq -or @($Filters.Keys | Where-Object { $_ -cnotin 'rq','jc' }).Count) {
        throw '点名须提供教学班 jxb_id 和 -Filters @{rq="YYYY-MM-DD"}；重名课次可加 jc。'
    }
    $sessions = Get-JwglRegisteredModule $Menus 'attendance-sessions' '' '' @{rq=$Filters.rq} $User
    $matches = @($sessions | Where-Object { $_.jxb_id -ceq $RecordId -and
        (!$Filters.jc -or [string]$_.jc -ceq [string]$Filters.jc) })
    if ($matches.Count -ne 1) { throw '当天未找到唯一的教学班课次。请先查 attendance-sessions。' }
    $session = $matches[0]
    if (!$session.rq -or !$session.jgh_id -or !$session.zcd -or !$session.jc -or !$session.xqj) {
        throw '该课次缺少点名所需的日期、教师或节次信息。'
    }
    $view = Get-JwglModulePage (Find-JwglMenu $Menus 'N254350')
    $path = '/jwglxt/jxdmgl/jsjxdm_cxJxbxxByJxbid.html?gnmkdm=N254350'
    $form = @{jxb_id=$RecordId; rq=$session.rq; jgh_id=$session.jgh_id; zcd=$session.zcd; jc=$session.jc; xh=''; qdfs=''}
    $records = Get-JwglJson $path $form $view.Uri
    if ($records -isnot [array] -or !$records.Count -or @($records | Where-Object { !$_.xh_id -or !$_.xh }).Count) {
        throw '学校未返回可核对的点名名单。'
    }
    $types = Get-JwglJson '/jwglxt/jxdmgl/jsjxdm_cxDmlbList.html?gnmkdm=N254350' @{} $view.Uri
    [pscustomobject]@{ Session=$session; View=$view; Records=$records; Types=$types; Query=$form; Path=$path }
}

function Get-JwglAttendanceSummary {
    param($Context)
    [pscustomobject]@{
        teachingClass=$Context.Session.jxbmc; date=$Context.Session.rq; periods=$Context.Session.jc
        statusTypes=@($Context.Types | Select-Object dmlbm,dmlbmc)
        students=@($Context.Records | ForEach-Object {
            [pscustomobject]@{ '学号'=$_.xh; '姓名'=$_.xm; '状态'=$_.dmlbm }
        })
    }
}

function Submit-JwglAttendance {
    param($Context, [string]$InputFile, [string]$User, [switch]$Apply)
    if (!$InputFile -or [IO.Path]::GetExtension($InputFile) -ine '.csv') { throw '请用 -InputFile 提供 UTF-8 点名 CSV。' }
    $s = $Context.Session
    if ($s.jgh_id -cne $User) { throw '该次课的教师与当前工号不符。' }
    foreach ($field in @{Name='sfjqdjc';Value='0'},@{Name='jcxsfs';Value='1'}) {
        $tag = [regex]::Match($Context.View.Html, '(?is)<input\b[^>]*\bname="' + $field.Name + '"[^>]*>').Value
        if ($tag -notmatch ('\bvalue="' + $field.Value + '"')) { throw '当前点名设置超出普通按课堂提交的范围。' }
    }
    $limit = [regex]::Match($Context.View.Html, '(?is)<input\b[^>]*\bname="tbts"[^>]*\bvalue="([^"]*)"').Groups[1].Value
    if ($limit -ne '') {
        $days = 0
        $date = [datetime]::ParseExact(([string]$s.rq).Substring(0,10), 'yyyy-MM-dd', [cultureinfo]::InvariantCulture)
        if (![int]::TryParse($limit, [ref]$days) -or $days -lt 0 -or ([DateTimeOffset]::UtcNow.ToOffset([TimeSpan]::FromHours(8))).Date -gt $date.AddDays($days)) {
            throw '按点名页 tbts 计算已过截止日，或无法解析天数。'
        }
    }
    $csv = @(Import-Csv -LiteralPath $InputFile -Encoding utf8)
    if (!$csv.Count -or (@($csv[0].PSObject.Properties.Name) -join ',') -cne '学号,姓名,状态' -or
        $csv.Count -ne $Context.Records.Count -or $csv.Count -ne [int]$s.jxbrs) {
        throw 'CSV 须以 学号,姓名,状态 为表头，并覆盖本次课全部学生。'
    }
    $byNumber = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($entry in $csv) { $byNumber.Add(([string]$entry.学号).Trim(), $entry) }
    $form = @{jxb_id=$s.jxb_id; rq=$s.rq; zc=$s.zcd; jc=$s.jc; xqj=$s.xqj; jgh_id=$s.jgh_id; qssj=$s.qssj; jssj=$s.jssj; sftjjxrz='0'}
    $expected = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    $already = 0
    for ($i=0; $i -lt $Context.Records.Count; $i++) {
        $row = $Context.Records[$i]
        if (!$byNumber.ContainsKey([string]$row.xh) -or [string]$row.sfmt -notin '','0' -or $row.bxlbm -or $row.bz) {
            throw '名单与 CSV 不匹配，或包含特殊点名、课堂表现、备注。'
        }
        $entry = $byNumber[[string]$row.xh]
        [void]$byNumber.Remove([string]$row.xh)
        if (([string]$entry.姓名).Trim() -cne $row.xm) { throw '同一学号的姓名与学校名单不一致。' }
        $selection = @($Context.Types | Where-Object { $_.dmlbm -ceq $entry.状态 -or $_.dmlbmc -ceq $entry.状态 })
        if ($selection.Count -ne 1 -or !$selection[0].dmlbm) { throw '有学生的状态不在学校点名类别列表内。' }
        $status = [string]$selection[0].dmlbm
        if ($row.jxdm_id) {
            if ([string]$row.dmlbm -cne $status) { throw '系统已有不同点名结果。此命令只提交新点名。' }
            $already++
        }
        $expected.Add([string]$row.xh_id,$status)
        $key = "modelList[$i]"
        $form["$key.jxdm_id"] = [string]$row.jxdm_id
        $form["$key.xh_id"] = $row.xh_id
        $form["$key.dmlbm"] = $status
        $form["$key.bxlbm"] = ''
        $form["$key.bz"] = ''
        foreach ($name in 'jxb_id','rq','zc','jc','xqj') { $form["$key.$name"] = $form[$name] }
    }
    if ($already -gt 0 -and $already -ne $csv.Count) { throw '本次课已有部分点名记录，须先核对。' }
    $summary = [ordered]@{operation='attendance-submit'; teachingClass=$s.jxbmc; date=$s.rq; periods=$s.jc; students=$csv.Count; result='preview'}
    if (!$Apply) { return [pscustomobject]$summary }
    if ($already -eq $csv.Count) { $summary.result='already-saved'; return [pscustomobject]$summary }
    try {
        $response = Get-JwglJson '/jwglxt/jxdmgl/jsjxdm_tjDmxx.html?gnmkdm=N254350' $form $Context.View.Uri
        if ($response.status -ne 'success') { throw '学校未确认点名成功。' }
        $readback = Get-JwglJson $Context.Path $Context.Query $Context.View.Uri
    } catch { throw "点名结果未能确认。$($_.Exception.Message) 请先查询 attendance-roster 再决定是否重试。" }

    # A record count alone cannot identify a duplicate hiding another student's absence.
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $problems = [Collections.Generic.List[string]]::new()
    foreach ($row in $readback) {
        $id = [string]$row.xh_id
        if (!$seen.Add($id)) { $problems.Add("重复学生 $id"); continue }
        if (!$expected.ContainsKey($id)) { $problems.Add("多出学生 $id"); continue }
        if (!$row.jxdm_id) { $problems.Add("缺少点名记录标识 $id") }
        if ([string]$row.dmlbm -cne $expected[$id]) { $problems.Add("状态不符 $id") }
    }
    foreach ($id in $expected.Keys) {
        if (!$seen.Contains($id)) { $problems.Add("缺少学生 $id") }
    }
    if ($problems.Count) {
        throw "点名结果未能确认。$($problems -join '、')。请先查询 attendance-roster 再决定是否重试。"
    }
    $summary.result='verified'
    return [pscustomobject]$summary
}
