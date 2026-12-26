function Get-JwglHtmlAttribute {
    param([string]$Tag, [string]$Name)
    $pattern = '(?i)\s' + [regex]::Escape($Name) + '\s*=\s*(?:"([^"]*)"|''([^'']*)''|([^\s>]+))'
    $m = [regex]::Match($Tag, $pattern)
    foreach ($group in 1..3) {
        if ($m.Groups[$group].Success) { return [Net.WebUtility]::HtmlDecode($m.Groups[$group].Value) }
    }
    return ''
}

function Get-JwglGradeSetting {
    param([string]$Html, [string]$Name)
    $pattern = '(?m)\bvar\s+' + [regex]::Escape($Name) + '\s*=\s*(?:\$\.founded\(\s*)?(?:''([^'']*)''|"([^"]*)"|([\w-]+))'
    $m = [regex]::Match($Html, $pattern)
    foreach ($group in 1..3) {
        if ($m.Groups[$group].Success) { return $m.Groups[$group].Value }
    }
    return ''
}

function Get-JwglFieldTag {
    param([string]$Html, [string]$Id, [string]$Element = 'input')
    $pattern = '(?is)<' + $Element + '\b[^>]*\sid\s*=\s*["'']' + [regex]::Escape($Id) + '["''][^>]*>'
    return [regex]::Match($Html, $pattern).Value
}

function Get-JwglSelectedValue {
    param([string]$Html, [string]$Id)
    $tag = Get-JwglFieldTag $Html $Id 'select'
    if (!$tag) { return '' }
    $start = $Html.IndexOf($tag, [StringComparison]::Ordinal) + $tag.Length
    $end = $Html.IndexOf('</select', $start, [StringComparison]::OrdinalIgnoreCase)
    if ($end -lt 0) { return '' }
    $options = $Html.Substring($start, $end - $start)
    $selected = [regex]::Match($options, '(?is)<option\b[^>]*\sselected(?=\s|=|>)[^>]*>')
    return Get-JwglHtmlAttribute $selected.Value 'value'
}

function Get-JwglGradeSchema {
    param($Context, [string]$User)
    $html = $Context.Markup
    foreach ($key in 'jxb_id','kch_id','jgh_id','xnm','xqm') {
        $tag = Get-JwglFieldTag $html $key
        $value = Get-JwglHtmlAttribute $tag 'value'
        $expected = switch ($key) {
            'jxb_id' { $Context.ClassId }
            'kch_id' { $Context.CourseId }
            'jgh_id' { $User }
            'xnm'    { $Context.YearCode }
            'xqm'    { $Context.TermCode }
        }
        if (!$value -or $value -cne $expected) { throw '成绩表的教学班、学期或教师身份无法核对。' }
    }
    if ((Get-JwglGradeSetting $html 'xxdm') -ne '10964' -or
        (Get-JwglSelectedValue $html 'cjlrjbSelect') -ne '4' -or
        (Get-JwglHtmlAttribute (Get-JwglFieldTag $html 'cjlrjbSelect' 'select') 'data-old') -ne '4' -or
        (Get-JwglSelectedValue $html 'zkzpcjccgs') -ne '0' -or
        (Get-JwglGradeSetting $html 'zpcjblws') -ne '0') {
        throw '当前命令支持学校的百分制、按系统设置保留整数的普通总评。'
    }
    foreach ($key in 'cjsfabllr','sfzytyk','cjfxsfszzdcj','cjlrqmcjjfkg','sycjbjgzpjsfs') {
        if ((Get-JwglGradeSetting $html $key) -ne '0') { throw "成绩计算配置超出当前支持范围（$key）。" }
    }
    $adjustment = Get-JwglGradeSetting $html 'cjfhbcxgbj'
    if ((Get-JwglGradeSetting $html 'jxbqmjfxs') -or ($adjustment -and !$adjustment.Contains('2'))) {
        throw '当前教学班有额外的计算规则或退回修改限制。'
    }
    $decimals = 0
    $batch = 0
    if (![int]::TryParse((Get-JwglGradeSetting $html 'jdxcjblws'), [ref]$decimals) -or
        $decimals -lt 0 -or $decimals -gt 4 -or
        ![int]::TryParse((Get-JwglGradeSetting $html 'maxSubmitNum'), [ref]$batch) -or
        $batch -lt 1) { throw '无法核对系统的分项小数位数或成绩分批参数。' }

    $header = [regex]::Match($html, '(?is)<table\b[^>]*\bid="cjlrTable_right"[^>]*>.*?<thead\b[^>]*>(.*?)</thead>').Groups[1].Value
    if (!$header -or $header -match '\bdata-parent\s*=|\bdata-jdxbl_id\s*=') { throw '无法识别成绩分项，或此教学班使用阶段成绩。' }
    $ids = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $names = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $weights = 0d
    $finals = 0
    $components = @(foreach ($m in [regex]::Matches($header, '(?is)<td\b[^>]*>')) {
        $td = $m.Value
        if ((Get-JwglHtmlAttribute $td 'data-type') -ne 'title') { continue }
        $id = Get-JwglHtmlAttribute $td 'data-xmbl_id'
        $name = Get-JwglHtmlAttribute $td 'data-xmblmc'
        $weight = ConvertTo-JwglScore (Get-JwglHtmlAttribute $td 'data-xmbl')
        $last = (Get-JwglHtmlAttribute $td 'data-zhyccjxbj') -eq '1'
        $control = Get-JwglFieldTag $header "cjfx_$id"
        if (!$id -or !$name -or !$ids.Add($id) -or !$names.Add($name) -or $weight -le 0 -or
            !$control -or $control -match '(?is)\sdisabled\b' -or (Get-JwglHtmlAttribute $td 'data-fxbjgbj') -eq '1') {
            throw '系统分项缺少标识、不可编辑，或使用特殊计分规则。'
        }
        if ($last) { $finals++ }
        $weights += $weight
        [pscustomobject]@{ Id=$id; Name=$name; Weight=$weight; Last=$last }
    })
    if (!$components.Count -or $weights -ne 100 -or $finals -ne 1) {
        throw '须已设置百分比合计为 100 的成绩分项，并指定唯一的最后一次成绩项。'
    }
    $completed = (Get-JwglGradeSetting $html 'cjsftj') -eq 'true' -or
        (Get-JwglGradeSetting $html 'sflstj') -eq 'true' -or
        $Context.Summary.gradeStatus -in '提交','已提交','锁定'
    [pscustomobject]@{ Components=$components; BatchSize=$batch; Decimals=$decimals; Completed=$completed }
}

function Get-JwglGradeStudents {
    param($Context, [string]$User, [array]$Rows)
    $path = '/jwglxt/cjlrgl/jscjlr_cxZkcj.html?gnmkdm=N302505'
    $form = @{ doType='query'; sfgly='0'; jxb_id=$Context.ClassId; jgh_id=$User; kch_id=$Context.CourseId;
        tjpccjlrbj='0'; sfzdtskc='0'; drfs='' }
    if ($Rows.Count) {
        # The observed endpoint returns the full class. Materialize only requested rows
        # in PowerShell for each fresh checkpoint, including any prior rows to verify.
        $response = Invoke-JwglRequest $path -Body $form -Referer $Context.Referer
        if ($response.StatusCode -ne 200) { throw '无法读取成绩册。' }
        $wanted = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($row in $Rows) { [void]$wanted.Add($row.Id) }
        $doc = [Text.Json.JsonDocument]::Parse([string]$response.Content)
        try {
            $root = $doc.RootElement
            if ($root.GetArrayLength() -ne $Context.Summary.count) { throw '成绩册的学生数与教学班人数不一致。' }
            $subset = @(foreach ($student in $root.EnumerateArray()) {
                if ($wanted.Contains($student.GetProperty('xh_id').ToString())) { $student.GetRawText() }
            })
            if ($subset.Count -ne $Rows.Count) { throw '本批学生标识有重复或缺失。' }
            return ConvertFrom-Json -InputObject ('[' + ($subset -join ',') + ']') -NoEnumerate -ErrorAction Stop
        } finally { $doc.Dispose() }
    }
    $result = Get-JwglJson $path $form $Context.Referer
    if ($result -isnot [array] -or $result.Count -ne $Context.Summary.count -or !$result.Count) {
        throw '成绩册的学生数与教学班人数不一致，或系统拒绝读取。'
    }
    return ,$result
}

function Test-JwglSubmitPrerequisites {
    param($Context, [string]$User)
    $html = $Context.Markup
    foreach ($key in 'cjlrsffsdxyz','cjlrshkg') {
        if ((Get-JwglGradeSetting $html $key) -eq '1') { throw '学校要求短信验证或审批，本命令未办理该前置流程。' }
    }
    if ($html -match '(?is)<a\b[^>]*\b(?:hksqzrs|qxkszgsqzrs)\b[^>]*>(?:(?!</?a\b).)*?<font\b[^>]*>\s*[1-9]\d*\s*</font>' -or
        (Get-JwglFieldTag $html 'btn_ktxj' 'button')) { throw '学校还有待处理的考试申请或课程小结。' }
    $fields = @(
        @{ Name='sjfxgj'; Key='2' }, @{ Name='sjfxjy'; Key='1' }, @{ Name='sjfxsm'; Key='3' },
        @{ Name='zwpj'; Key='4' }, @{ Name='kcxjbz'; Key='5' }
    )
    foreach ($field in $fields) {
        if ((Get-JwglGradeSetting $html ($field.Name + 'kg')) -ne '2') { continue }
        $tag = Get-JwglFieldTag $html $field.Name
        if (!(Get-JwglHtmlAttribute $tag 'value')) { throw '学校要求先完成并保存试卷分析或课程评价。' }
        $form = @{ flag=$field.Key; jxb_id=$Context.ClassId; jgh=$User; xnm=$Context.YearCode; xqm=$Context.TermCode }
        $analysis = Get-JwglJson '/jwglxt/cjlrgl/jscjlr_cxSjfx.html?gnmkdm=N302505' $form $Context.Referer
        if ([string]::IsNullOrWhiteSpace([string]$analysis)) { throw '系统未确认试卷分析或课程评价已保存。' }
    }
    $form = @{ jxb_id=$Context.ClassId }
    $gate = Get-JwglJson '/jwglxt/cjlrgl/jscjlr_cxSfZdzhyccjx.html?gnmkdm=N302505' $form $Context.Referer
    if ([string]$gate -ne '1') { throw '学校未确认已指定最后一次成绩项。' }
}
