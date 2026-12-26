$script:RosterView = '/jwglxt/xsxkjk/xsxkcx_cxXsxkIndex.html?gnmkdm=N255005&layout=default'
$script:GradesView = '/jwglxt/cjlrgl/jscjlr_cxJscjlrIndex.html?doType=details&gnmkdm=N302505&layout=default'

function Get-JwglJson {
    param([string]$Path, [hashtable]$Form, [string]$Referer)
    $result = Invoke-JwglRequest $Path -Body $Form -Referer $Referer
    if ($result.StatusCode -ne 200) { throw '教务请求发生跳转。请检查会话和业务权限。' }
    try { ConvertFrom-Json -InputObject $result.Content -NoEnumerate -ErrorAction Stop }
    catch { throw '教务系统未返回预期格式。请核对登录和查询权限。' }
}

function Get-JwglPages {
    param([string]$Path, [hashtable]$Form, [string]$Referer, [int]$PageSize)
    $formData = $Form.Clone()
    $formData['queryModel.showCount'] = $PageSize
    $formData['queryModel.sortOrder'] = 'asc'
    $formData['queryModel.sortName'] = ' '
    $rows = [System.Collections.Generic.List[object]]::new()
    $expectedTotal = $null
    $expectedPages = $null
    $page = 1
    do {
        $formData['queryModel.currentPage'] = $page
        $result = Get-JwglJson $Path $formData $Referer
        if (!$result.PSObject.Properties['items'] -or !$result.PSObject.Properties['totalResult'] -or
            !$result.PSObject.Properties['totalPage'] -or [int]$result.currentPage -ne $page) {
            throw '教学系统返回的分页信息不完整。'
        }
        if ($null -eq $expectedTotal) {
            $expectedTotal = [int]$result.totalResult
            $expectedPages = [int]$result.totalPage
        }
        if ($expectedTotal -ne [int]$result.totalResult -or $expectedPages -ne [int]$result.totalPage) {
            throw '分页期间记录数或页数发生变化。请重新查询。'
        }
        if ($expectedPages -lt 0 -or ($expectedTotal -gt 0 -and $expectedPages -lt 1)) { throw '返回的总页数无效。' }
        $previous = $rows.Count
        foreach ($item in $result.items) { $rows.Add($item) }
        if ($page -ge $expectedPages) { break }
        if ($rows.Count -eq $previous -or $rows.Count -ge $expectedTotal) { throw '分页没有进展或统计不一致。' }
        $page++
    } while ($true)
    if ($rows.Count -ne $expectedTotal) { throw '查询结果数量与教务系统统计不符。' }
    $rows.ToArray()
}

function Get-JwglClasses {
    param([string]$Year, [string]$Term, [string]$TermCode, [string]$Course, [switch]$Grades)
    $filters = @{ xnm=$Year.Substring(0,4); xqm=$TermCode }
    if ($Grades) {
        $path = '/jwglxt/cjlrgl/jscjlr_cxJscjlrIndex.html?doType=query&gnmkdm=N302505'
        $referer = $script:GradesView
    } else {
        $path = '/jwglxt/xsxkjk/xsxkcx_cxJxbxxList.html?doType=query&gnmkdm=N255005'
        $referer = $script:RosterView
    }
    foreach ($item in (Get-JwglPages $path $filters $referer 200)) {
        if ($Grades) {
            $summary = [ordered]@{ schoolYear=$item.xnmmc; semester=$item.xqmmc; courseName=$item.kcmc;
                teachingClass=$item.jxbmc; className=$item.jxbzc; count=[int]$item.jxbrs; gradeStatus=$item.lrztmc }
            $code = $item.kch
        } else {
            $summary = [ordered]@{ schoolYear=$item.XNMMC; semester=$item.XQMMC; courseName=$item.KCMC;
                teachingClass=$item.JXBMC; className=$item.JXBZC; count=[int]$item.RS; schedule=$item.SKSJ; classroom=$item.JXDD }
            $code = $item.KCH_ID
        }
        if ($summary.schoolYear -ne $Year -or $summary.semester -ne $Term) { continue }
        if ($Course) {
            $matchName = ([string]$summary.courseName).Contains($Course, [StringComparison]::OrdinalIgnoreCase)
            $matchCode = ([string]$code).Equals($Course, [StringComparison]::OrdinalIgnoreCase)
            if (!$matchName -and !$matchCode) { continue }
        }
        $summary.courseCode = $code
        [pscustomobject]@{ Summary=$summary; Details=$item }
    }
}

function Write-JwglFile {
    param([string]$Path, [byte[]]$Content)
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Path))
    $temp = Join-Path ([IO.Path]::GetDirectoryName($Path)) ([IO.Path]::GetRandomFileName())
    $file = [IO.File]::Open($temp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
        try { $file.Write($Content,0,$Content.Length) } finally { $file.Dispose() }
        [IO.File]::Move($temp,$Path,[bool]$script:Overwrite)
    } finally { [IO.File]::Delete($temp) }
}

function Save-JwglRoster {
    param($Row, [string]$Path)
    $classInfo = $Row.Details
    if (!$classInfo.JXB_ID -or $Row.Summary.count -lt 1) { throw '该教学班没有已确认的选课人数。' }
    $endpoint = '/jwglxt/xsxkjk/xsxkcx_cxJxbxsList.html?doType=query&gnmkdm=N255005'
    $students = @(Get-JwglPages $endpoint @{jxb_id=$classInfo.JXB_ID; xnm=$classInfo.XNM; xqm=$classInfo.XQM} $script:RosterView 500)
    $ids = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    if ($students.Count -ne $Row.Summary.count) { throw '逐名名单与教学班人数不一致。' }
    $csv = foreach ($student in $students) {
        if (!$student.XH -or !$student.XM -or !$ids.Add($student.XH)) { throw '名单中有缺失字段或重复学号。' }
        [pscustomobject][ordered]@{ '学号'=[string]$student.XH; '姓名'=$student.XM; '班级'=$student.BJ }
    }
    $content = ($csv | ConvertTo-Csv -NoTypeInformation) -join "`r`n"
    $encoding = [Text.UTF8Encoding]::new($true)
    Write-JwglFile $Path ($encoding.GetPreamble() + $encoding.GetBytes($content + "`r`n"))
    [pscustomobject]@{ output=$Path; students=$students.Count; teachingClass=$Row.Summary.teachingClass; className=$Row.Summary.className }
}

function Get-JwglGradeContext {
    param($Row)
    $details = $Row.Details
    if ($details.sfbkbj -ne '0' -or $details.sfgcgl -ne '0' -or [int]$details.sfzdtskc -ne 0 -or !$details.jxb_id -or !$details.kch_id) {
        throw '目前只支持正常教学班的成绩检查及模板下载。'
    }
    $settings = @{ kklxdm='' }
    foreach ($key in 'xnm','xqm','jxb_id','jdxlrbj','sfbkbj','sfzdtskc','sfgcgl','khfsmc') { $settings[$key] = $details.$key }
    $control = Invoke-JwglRequest '/jwglxt/cjlrgl/jscjlr_cxJscjlrkzsz.html?gnmkdm=N302505' -Body $settings -Referer $script:GradesView
    if ($control.StatusCode -ne 200 -or $control.Content -notmatch 'id="btn_qd"') { throw '无法确认本教学班的成绩录入条件。' }
    if ($control.Content -match '(?is)<input\b[^>]+\bid="kcmm"') { throw '系统要求额外的成绩录入密码。当前命令已停止。' }
    $gate = Get-JwglJson '/jwglxt/cjlrgl/jscjlr_cxYzJscjlrsfpx.html?gnmkdm=N302505' @{xnm=$details.xnm;xqm=$details.xqm;jxb_id=$details.jxb_id} $script:GradesView
    if ([string]$gate -ne '1') { throw '学校的教师评学或成绩录入前置检查未通过。' }
    $id = [uri]::EscapeDataString([string]$details.jxb_id)
    $route = "/jwglxt/cjlrgl/jscjlr_cxZkcjlrIndex.html?gnmkdm=N302505&layout=default&jxb_id=$id&xnm=$($details.xnm)&xqm=$($details.xqm)&tjpccjlrbj=0"
    $screen = Invoke-JwglRequest $route -Referer $script:GradesView
    $classField = [regex]::Match($screen.Content, '(?is)<input\b[^>]*\bname="jxb_id"[^>]*\bvalue="([^"]+)"')
    if ($screen.StatusCode -ne 200 -or !$classField.Success -or $classField.Groups[1].Value -cne $details.jxb_id) {
        throw '成绩详情未能匹配到所选教学班。'
    }
    $summary = [pscustomobject]@{
        teachingClass=$Row.Summary.teachingClass
        courseName=$Row.Summary.courseName
        count=$Row.Summary.count
        gradeStatus=$Row.Summary.gradeStatus
        hasTemplate=($screen.Content -match 'id="btn_xzmb"')
    }
    [pscustomobject]@{ Summary=$summary; ClassId=$details.jxb_id; CourseId=$details.kch_id; YearCode=$details.xnm; TermCode=$details.xqm; Referer=$route; Markup=$screen.Content }
}

function Save-JwglGradeTemplate {
    param($Context, [string]$Path)
    if (!$Context.Summary.hasTemplate) { throw '学校没有为该教学班提供成绩模板。' }
    $id = [uri]::EscapeDataString([string]$Context.ClassId)
    $course = [uri]::EscapeDataString([string]$Context.CourseId)
    $route = "/jwglxt/cjlrgl/jscjlr_xzmbForDr.html?gnmkdm=N302505&jxb_id=$id&kch_id=$course&suffix=XLSX"
    $result = Invoke-JwglRequest $route -Referer $Context.Referer -Binary
    if ($result.StatusCode -ne 200 -or !(Test-JwglOriginalFile $result.Bytes '.xlsx')) {
        throw '学校未返回可识别的 Excel 成绩模板。'
    }
    Write-JwglFile $Path $result.Bytes
    [pscustomobject]@{ output=$Path; teachingClass=$Context.Summary.teachingClass; gradeStatus=$Context.Summary.gradeStatus }
}
