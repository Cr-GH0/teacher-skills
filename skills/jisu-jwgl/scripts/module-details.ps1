$script:JwglModuleDetails = [ordered]@{
    'class-grade-sheet' = @{Query='class-grade-list'; Key='jxb_id'; Path='/cjcx/cjcx_cxJxbXscj.html'}
    'grade-ratio-detail' = @{Query='grade-ratios'; Key='jxb_id'; Path='/cjlrjssz/cjlrjssz_cxCjblView.html'; Post=$true}
    'textbook-evaluation-detail' = @{Query='textbook-evaluations'; Key='jxb_id'; Path='/jspx/jspjjc_cxJspjjcDisplay.html'; Post=$true; Copy='kch_id','xsdm'}
}

function Get-JwglNamedDetail {
    param([array]$Menus, [string]$Name, [string]$RecordId, [string]$Year, [string]$TermCode, [string]$User)
    if (!$script:JwglModuleDetails.Contains($Name)) { throw '未知的详情查询。请先运行 modules。' }
    if ($RecordId -cnotmatch '^[a-zA-Z0-9_-]{1,128}$') { throw '请提供查询结果中的单条记录标识。' }
    $spec = $script:JwglModuleDetails[$Name]
    $definition = $script:JwglModules[$spec.Query]
    $menu = Find-JwglMenu $Menus $definition.Id
    $referer = Get-JwglModulePath $menu.path $menu.id -Layout
    $records = Get-JwglRegisteredModule $Menus $spec.Query $Year $TermCode @{} $User
    $matches = @($records | Where-Object { [string]$_.$($spec.Key) -ceq $RecordId })
    if ($matches.Count -ne 1) { throw '当前教师数据中未找到唯一匹配记录。' }
    $record = $matches[0]
    $path = Get-JwglModulePath $spec.Path $menu.id
    $body = $null
    if ($spec.Post) {
        $body = @{}; $body[$spec.Key] = $RecordId
        foreach ($field in $spec.Copy) { $body[$field] = [string]$record.$field }
    } else { $path += '&' + $spec.Key + '=' + [uri]::EscapeDataString($RecordId) }
    $result = Invoke-JwglRequest $path -Body $body -Referer $referer
    if ($result.StatusCode -ne 200 -or $result.Content -match '(?is)<form\b[^>]*action="[^"]*login_slogin') {
        throw '无法确认详情结果。'
    }
    $markup = $result.Content -replace '(?is)<(script|style)\b[^>]*>.*?</\1>', ''
    $rows = @(foreach ($tr in [regex]::Matches($markup,'(?is)<tr\b[^>]*>(.*?)</tr>')) {
        $cells = @([regex]::Matches($tr.Groups[1].Value,'(?is)<t[dh]\b[^>]*>(.*?)</t[dh]>') | ForEach-Object {
            ConvertFrom-JwglHtmlText $_.Groups[1].Value
        })
        if ($cells.Count) { ,$cells }
    })
    [pscustomobject]@{detail=$Name; recordId=$RecordId; rows=$rows; text=(ConvertFrom-JwglHtmlText $markup)}
}
