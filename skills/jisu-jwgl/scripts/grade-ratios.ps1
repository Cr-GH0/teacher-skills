function Get-JwglRatioContext {
    param([array]$Menus,[string]$RecordId,[string]$Year,[string]$TermCode,[string]$User)
    if (!$Year -or !$TermCode -or $RecordId -cnotmatch '^[a-zA-Z0-9_-]{1,128}$') {
        throw '须提供学年学期和 grade-ratios 查询中的 jxb_id。'
    }
    $module = Get-JwglRegisteredModule $Menus 'grade-ratios' $Year $TermCode @{} $User -FormOnly
    $page = $module.Page
    $rows = Get-JwglRegisteredModule $Menus 'grade-ratios' $Year $TermCode @{} $User -LoadedPage $page
    $selected = @($rows | Where-Object { [string]$_.jxb_id -ceq $RecordId })
    if ($selected.Count -ne 1) { throw '成绩比例设置列表没有唯一匹配的教学班。' }
    $row = $selected[0]
    $approval = Get-JwglHtmlAttribute (Get-JwglFieldTag $page.Html 'jscjblszshkg') 'value'
    $url = '/jwglxt/cjlrjssz/cjlrjssz_szCjblView.html?gnmkdm=N3031'
    if ($approval -eq '1' -and $row.jscjblszsqb_id) {
        $url += '&jscjblszsqb_id=' + [uri]::EscapeDataString([string]$row.jscjblszsqb_id)
    }
    $definition = Invoke-JwglRequest $url -Body @{xmblzbh=[string]$row.xmblzbh} -Referer $page.Uri
    if ($definition.StatusCode -ne 200 -or $definition.Content -notmatch 'action="/jwglxt/cjlrjssz/cjlrjssz_szCjbl\.html"') {
        throw '学校未返回可识别的比例设置表单。'
    }
    $html = $definition.Content
    $options = [regex]::Match($html,'(?is)<select\b[^>]*\bid="jzdm-hide"[^>]*>(.*?)</select>').Groups[1].Value
    $scales = [ordered]@{}
    foreach ($option in [regex]::Matches($options, '(?is)(<option\b[^>]*>)(.*?)</option>')) {
        $code = Get-JwglHtmlAttribute $option.Groups[1].Value 'value'
        $label = ConvertFrom-JwglHtmlText $option.Groups[2].Value
        if ($code -and $label) { $scales[$code]=$label }
    }
    $form = @{jxb_ids=$RecordId;xmblzbh=[string]$row.xmblzbh}
    $parts = Get-JwglJson '/jwglxt/cjlrjssz/cjlrjssz_szCjblView.html?doType=query&gnmkdm=N3031' $form $url
    if ($parts -isnot [array] -or !$parts.Count -or @($parts | Where-Object { [string]::IsNullOrWhiteSpace([string]$_.xmblxh) -or !$_.xmblmc }).Count) {
        throw '该班没有可核对的学校分项模板。'
    }
    [pscustomobject]@{ Row=$row; Parts=$parts; Scales=$scales; Approval=$approval; Page=$page; FormUri=$url; Html=$html }
}

function Get-JwglRatioOptions {
    param($Context)
    [pscustomobject]@{
        teachingClass=$Context.Row.jxbmc; recordId=$Context.Row.jxb_id
        requiresApproval=($Context.Approval -eq '1'); hasGrades=($Context.Row.sfylcj -eq '1')
        components=@($Context.Parts | Select-Object xmblmc,xmbl,xmblzxfw,xmblzdfw,jzdm)
        gradeScales=$Context.Scales
    }
}

function Set-JwglGradeRatio {
    param([array]$Menus,[string]$RecordId,[string]$Year,[string]$TermCode,[string]$User,
        [hashtable]$Weights,[hashtable]$GradeScales,[switch]$Apply)
    $context = Get-JwglRatioContext $Menus $RecordId $Year $TermCode $User
    if ($context.Approval -ne '0') { throw '当前比例设置需要学校审批，或无法核对审批配置。' }
    if ([string]$context.Row.sfylcj -notin '','0') { throw '该教学班已有成绩，学校不允许修改比例。' }
    $open = Get-JwglJson '/jwglxt/cjlrjssz/cjlrjssz_cxJscjblszsjkz.html?gnmkdm=N3031' @{} $context.Page.Uri
    if ([string]$open -notin 'True','1') { throw '学校尚未开放成绩比例设置。' }
    if ($Weights.Count -ne $context.Parts.Count) { throw '须按学校分项名称提供所有比例，合计为 100。' }
    $changeScales = $GradeScales.Count -gt 0
    if ($changeScales -and $GradeScales.Count -ne $context.Parts.Count) { throw '更改级制时须给出全部分项的级制代码。' }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $order = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $total = 0d
    $targets = @(foreach ($part in $context.Parts) {
        $name = [string]$part.xmblmc
        $index = [string]$part.xmblxh
        if (!$seen.Add($name) -or !$order.Add($index) -or $name -cnotin $Weights.Keys) { throw '提交的分项名称与学校模板不一致。' }
        $value = ConvertTo-JwglScore ([string]$Weights[$name])
        $min = if ([string]$part.xmblzxfw -ne '') { ConvertTo-JwglScore ([string]$part.xmblzxfw) } else { 0d }
        $max = if ([string]$part.xmblzdfw -ne '') { ConvertTo-JwglScore ([string]$part.xmblzdfw) } else { 100d }
        if ($value -lt $min -or $value -gt $max) { throw "分项「$name」的比例须在 $min 至 $max 之间。" }
        $scale = [string]$part.jzdm
        if ($changeScales) {
            if ($name -cnotin $GradeScales.Keys) { throw '级制分项名称与学校模板不一致。' }
            $scale = [string]$GradeScales[$name]
            if (!$context.Scales.Contains($scale)) { throw "分项「$name」未使用学校提供的级制代码。" }
        }
        $total += $value
        [pscustomobject]@{ name=$name; id=$index; oldWeight=[string]$part.xmbl; weight=$value
            oldScale=[string]$part.jzdm; scale=$scale; min=[string]$part.xmblzxfw; max=[string]$part.xmblzdfw }
    })
    if ($total -ne 100) { throw '各成绩分项比例总和必须为 100。' }
    $summary = [ordered]@{operation='grade-ratio-set';recordId=$RecordId;teachingClass=$context.Row.jxbmc;
        components=@($targets | Select-Object name,oldWeight,weight,oldScale,scale); result='preview'}
    if (!$Apply) { return [pscustomobject]$summary }
    $changed = @($targets | Where-Object { $_.oldWeight -eq '' -or [decimal]$_.oldWeight -ne $_.weight -or $_.oldScale -cne $_.scale })
    if (!$changed.Count) { $summary.result='already-set'; return [pscustomobject]$summary }

    $prefix = [ordered]@{
        jxb_ids=$RecordId; xmblzbh=[string]$context.Row.xmblzbh; xgzt=$(if ($changeScales) {'3'} else {'1'})
        xxdm=(Get-JwglHtmlAttribute (Get-JwglFieldTag $context.Html 'xxdm') 'value')
        jscjblszsqb_id=(Get-JwglHtmlAttribute (Get-JwglFieldTag $context.Html 'jscjblszsqb_id') 'value')
        xmblbz=(@($targets | Where-Object { $_.weight -ne 0 } | ForEach-Object {
            $_.name + ':' + $_.weight.ToString('0.####',[cultureinfo]::InvariantCulture)
        }) -join '，')
    }
    if ($prefix.xxdm -ne '10964') { throw '设置表单学校代码不一致。' }
    $fields = [Collections.Generic.List[string]]::new()
    foreach ($key in $prefix.Keys) { $fields.Add("$key=" + [uri]::EscapeDataString([string]$prefix[$key])) }
    $fields.Add('xgnr=1')
    if ($changeScales) { $fields.Add('xgnr=2') }
    foreach ($part in $targets) {
        $fields.Add('xmblxh=' + [uri]::EscapeDataString($part.id))
        $fields.Add('xmblmc=' + [uri]::EscapeDataString($part.name))
        $fields.Add('xmbl=' + $part.weight.ToString('0.####',[cultureinfo]::InvariantCulture))
        $fields.Add('xmblzxfw=' + [uri]::EscapeDataString($part.min))
        $fields.Add('xmblzdfw=' + [uri]::EscapeDataString($part.max))
        if ($changeScales) { $fields.Add('jzdm=' + [uri]::EscapeDataString($part.scale)) }
    }
    try {
        $reply = Invoke-JwglRequest '/jwglxt/cjlrjssz/cjlrjssz_szCjbl.html?gnmkdm=N3031' -Body ($fields -join '&') -Referer $context.FormUri
        if ($reply.StatusCode -ne 200 -or $reply.Content -match '失败|没有访问权限|未成功|不成功') { throw '学校拒绝比例设置。' }
        $after = Get-JwglRatioContext $Menus $RecordId $Year $TermCode $User
        if ($after.Parts.Count -ne $targets.Count) { throw '读回的分项数不一致。' }
        foreach ($part in $targets) {
            $match = @($after.Parts | Where-Object { [string]$_.xmblxh -ceq $part.id -and [string]$_.xmblmc -ceq $part.name })
            if ($match.Count -ne 1 -or (ConvertTo-JwglScore ([string]$match[0].xmbl)) -ne $part.weight -or
                (($changeScales -or $part.oldScale) -and [string]$match[0].jzdm -cne $part.scale)) { throw '读回比例或级制不一致。' }
        }
    } catch { throw '比例设置的结果未能确认。请先重新读取该班比例再决定是否重试。' }
    $summary.result='verified'
    return [pscustomobject]$summary
}
