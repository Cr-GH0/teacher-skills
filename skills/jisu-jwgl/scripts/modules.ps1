$script:JwglModules = [ordered]@{
    'venue-availability' = @{Id='N211205'; Path='/cdjy/cdjy_cxKxcdlb.html?doType=query'; Filters='xqh_id cdmc cdjylx week period weekday sfbhkc cdlb_id'; Venue=$true; Defaults=@{jyfs='0'}; Term=$true}
    'venue-bookings' = @{Id='N211205'; Path='/cdjy/cdjy_cxYyyCdlb.html?doType=query'; Filters='shjg shkssj shjssj'; Term=$true; Pkey=$true}
    'venue-cancellable' = @{Id='N211215'; Path='/cdjycx/cdjycx_cxCdjycxIndex.html?doType=query'; Term=$true; Pkey=$true}
    'venue-cancellations' = @{Id='N211215'; Path='/cdjycx/cdjycx_cxPagedYcxList.html'; Term=$true}
    'competition-awards' = @{Id='N609100'; Path='/jxhjgl/jxhjgl_cxJxhjsqIndex.html?doType=query'}
    'student-competition-awards' = @{Id='N609200'; Path='/xkjsgl/xkjsgl_cxXkjssqIndex.html?doType=query'}
    'exam-eligibility' = @{Id='N357370'; Path='/ksbzgl/qxkszgsq_cxQxKszgsqIndex.html?doType=query'; Filters='kch xh shzt'; Term=$true; Pkey=$true}
    'project-enrolments' = @{Id='N250710'; Path='/jxrwbmgl/xmbmsh_cxXmbmshList.html'; Filters='jxxmlbdms kcmc xm nodeStatus'; Term=$true}
    'attendance-courses' = @{Id='N254350'; Path='/jxdmgl/jsjxdm_cxKcListByJgh.html'; Filters='kch_id'; Term=$true; Mode='Json'}
    'attendance-sessions' = @{Id='N254350'; Path='/jxdmgl/jsjxdm_cxKcListByRq.html'; Filters='rq'; Required='rq'; Mode='Json'}
    'grade-ratios' = @{Id='N3031'; Path='/cjlrjssz/cjlrjssz_cxCjlrjssz.html?doType=query'; Filters='kcmc'; Term=$true}
    'teacher-profile' = @{Id='N1585'; Mode='Profile'}
    'teacher-assigned-courses' = @{Id='N1585'; Path='/jsxx/jsxx_cxRkxx.html?doType=query'; OwnId=$true; Filters='zyh'; Term=$true}
    'schedule' = @{Id='N2150'; Path='/kbcx/jskbcx_cxJsKb1.html'; Term=$true; Mode='Json'; Defaults=@{kzlx='ck';djsktkb='0';xsewkbnr='0';xsdm='';ccdm=''}}
    'schedule-adjustments' = @{Id='N2150'; Path='/kbdy/jskbdy_cxTtkxx.html?doType=query'; Term=$true}
    'schedule-week' = @{Id='N2152'; Path='/kbcx/jskbcxMobile_cxJsKb1.html'; Term=$true; Filters='zs'; Required='zs'; Mode='Json'; Defaults=@{doType='app';kblx='1'}}
    'class-grade-list' = @{Id='N305090'; Path='/cjcx/cjcxbj_cxBjXscjIndex.html?doType=query'; Filters='kcmc jsxm cjrsFlg'; Term=$true}
    'roster-classes' = @{Id='N255002'; Path='/xkcx/xsdmccx_cxXsdmccxIndex.html?doType=query'; Filters='kch jxbmc'; Term=$true}
    'invigilation' = @{Id='N358125'; Path='/kwgl/jkcx_cxJsjkxxIndex.html?doType=query'; Filters='ksmcdmb_id ksrq kc kch'; Term=$true}
    'invigilation-alt' = @{Id='N358128'; Path='/kwgl/jkcx_cxJsjkIndex.html?doType=query'; Filters='ksmcdmb_id ksrq kc kch'; Term=$true}
    'teaching-awards' = @{Id='N601510'; Path='/jsfzgl/jxhjxxwh_cxJxhjxxwhIndex.html?doType=query&flag=0'; Filters='hjmc hjdj jljb hjrq hjnd jllx'}
    'attendance-statistics' = @{Id='N254305'; Path='/jxdmgl/jxdmqk_cxJxdmqkIndex.html?doType=query'; Filters='tjfw kch jxbmc dmlbm kssj jssj'; Term=$true; Defaults=@{tjfw='jxb'}}
    'textbook-evaluations' = @{Id='N4016130'; Path='/jspx/jspjjc_cxJspjjcIndex.html?doType=query'}
}

$script:JwglExistingCommands = @{
    N302505=@('grade-status','grade-check','grade-template','grade-enter','grade-save','grade-submit')
    N255005=@('classes','roster')
    N255002=@('roster')
}

function Get-JwglTeacherMenus {
    param([string]$Html)
    $nav = [regex]::Match($Html, '(?is)<nav\b[^>]*\bid\s*=\s*"cdNav"[^>]*>.*?</nav>').Value
    if (!$nav) { throw '教师首页没有可识别的菜单。' }
    $pattern = "(?is)clickMenu\(\s*'(?<id>N\d+)'\s*,\s*'(?<path>/[^']+)'\s*,\s*'(?<label>[^']+)'"
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($item in [regex]::Matches($nav, $pattern)) {
        $id = $item.Groups['id'].Value
        if (!$seen.Add($id)) { continue }
        $queries = @($script:JwglModules.Keys | Where-Object { $script:JwglModules[$_].Id -ceq $id })
        $details = @($script:JwglModuleDetails.Keys | Where-Object { $script:JwglModules[$script:JwglModuleDetails[$_].Query].Id -ceq $id })
        $actions = @(Get-JwglActionNames $id)
        if ($id -eq 'N3031') { $details += 'grade-ratio-options'; $actions += 'grade-ratio-set' }
        if ($id -eq 'N211205') { $actions += 'venue-book-request' }
        if ($id -eq 'N254350') { $details += 'attendance-roster'; $actions += 'attendance-submit' }
        [pscustomobject]@{ id=$id; name=(ConvertFrom-JwglHtmlText $item.Groups['label'].Value); query=$queries
            details=$details
            actions=$actions; exports=@($script:JwglNativeExports.Keys | Where-Object { $script:JwglNativeExports[$_].Id -ceq $id })
            commands=@($script:JwglExistingCommands[$id] | Where-Object { $_ }); external=$false
            path=[Net.WebUtility]::HtmlDecode($item.Groups['path'].Value) }
    }
    $linkPattern = '(?is)<a\b[^>]*\bdata-gnmkdm="(?<id>N\d+)"[^>]*\bdata-dyym="(?<path>/[^"]+)"[^>]*>(?<label>.*?)</a>'
    foreach ($item in [regex]::Matches($nav, $linkPattern)) {
        if (!$seen.Add($item.Groups['id'].Value)) { continue }
        [pscustomobject]@{ id=$item.Groups['id'].Value; name=(ConvertFrom-JwglHtmlText $item.Groups['label'].Value)
            query=@(); details=@(); actions=@(); exports=@(); commands=@(); external=$true; path=[Net.WebUtility]::HtmlDecode($item.Groups['path'].Value) }
    }
}

function ConvertFrom-JwglHtmlText {
    param([string]$Text)
    $plain = $Text -replace '(?is)<!--.*?-->|<[^>]+>', ' '
    return ([Net.WebUtility]::HtmlDecode($plain) -replace '\s+', ' ').Trim()
}

function Get-JwglModulePath {
    param([string]$Path, [string]$MenuId, [switch]$Layout)
    if ($Path -notmatch '^/[a-zA-Z0-9/]+/[a-zA-Z0-9_]+\.html(?:\?|$)') { throw '教务菜单地址格式不受支持。' }
    $separator = if ($Path.Contains('?')) { '&' } else { '?' }
    $route = '/jwglxt' + $Path + $separator + 'gnmkdm=' + $MenuId
    if ($Layout) { $route += '&layout=default' }
    return $route
}

function Find-JwglMenu {
    param([array]$Menus, [string]$Id)
    $match = @($Menus | Where-Object { $_.id -ceq $Id -or $_.name -ceq $Id })
    if ($match.Count -ne 1) { throw '该教师会话没有唯一匹配的菜单。请先运行 modules。' }
    return $match[0]
}

function Get-JwglModulePage {
    param($Menu)
    if ($Menu.external) { throw '该菜单指向独立系统，当前命令只访问本科教务系统。' }
    $uri = Get-JwglModulePath $Menu.path $Menu.id -Layout
    $page = Invoke-JwglRequest $uri -Referer $script:HomePath
    if ($page.StatusCode -ne 200 -or $page.Content -match '(?is)<form\b[^>]*action="[^"]*login_slogin') {
        throw '无法确认已取得菜单页面。请检查会话及权限。'
    }
    [pscustomobject]@{ Uri=$uri; Html=$page.Content }
}

function Get-JwglModuleInfo {
    param($Menu)
    $info = [ordered]@{ id=$Menu.id; name=$Menu.name; queries=@(foreach ($name in $Menu.query) { $definition=$script:JwglModules[$name]; [pscustomobject]@{name=$name; term=[bool]$definition.Term; filters=@($definition.Filters -split ' ' | Where-Object { $_ }); required=$definition.Required} }); details=$Menu.details; actions=$Menu.actions; exports=@(foreach ($name in $Menu.exports) { [pscustomobject]@{name=$name;formats=$script:JwglNativeExports[$name].Formats} }); commands=$Menu.commands; external=$Menu.external }
    if (!$Menu.external) {
        $page = Get-JwglModulePage $Menu
        $info.controls = @(foreach ($node in [regex]::Matches($page.Html,'(?is)<(?:button|a)\b([^>]*)>(.*?)</(?:button|a)>')) {
            $tag = $node.Groups[1].Value
            if ($tag -notmatch '\sid\s*=\s*"((?:btn[_-]|search|to-search|shc|tj-|dc-)[\w-]*)"') { continue }
            $key = $Matches[1]
            $label = ConvertFrom-JwglHtmlText $node.Groups[2].Value
            if ($label) { [pscustomobject]@{ id=$key; label=$label } }
        })
    }
    [pscustomobject]$info
}

function Get-JwglProfile {
    param([string]$Html)
    $result = [ordered]@{}
    $fields = '姓名','教工号','工号','性别','所在单位','院系','部门','学院','职称','学历','学位','教师类别','工作状态','专业技术职务'
    $nodes = [regex]::Matches($Html, '(?is)<td\b[^>]*>(.*?)</td>')
    for ($i=0; $i -lt $nodes.Count - 1; $i++) {
        $key = (ConvertFrom-JwglHtmlText $nodes[$i].Groups[1].Value).TrimEnd('：', ':')
        if ($key -in $fields -and !$result.Contains($key)) { $result[$key] = ConvertFrom-JwglHtmlText $nodes[$i+1].Groups[1].Value }
    }
    if (!$result.Count) { throw '教师信息页缺少可识别的基本资料字段。' }
    [pscustomobject]$result
}

function Get-JwglRegisteredModule {
    param([array]$Menus, [string]$Name, [string]$Year, [string]$TermCode, [hashtable]$Filters, [string]$User, [switch]$FormOnly, $LoadedPage)
    if (!$script:JwglModules.Contains($Name)) { throw '未知的查询名称。请先运行 modules。' }
    $spec = $script:JwglModules[$Name]
    $menu = Find-JwglMenu $Menus $spec.Id
    $page = if ($LoadedPage) { $LoadedPage } else { Get-JwglModulePage $menu }
    if ($spec.Venue) {
        $uri = '/jwglxt/cdjy/cdjy_cxKxcdlb.html?ymly=cdjysq&gnmkdm=N211205'
        $venue = Invoke-JwglRequest $uri -Referer $page.Uri
        if ($venue.StatusCode -ne 200) { throw '学校未打开场地查询。' }
        $page = [pscustomobject]@{ Uri=$uri; Html=$venue.Content }
    }
    if ($spec.Mode -eq 'Profile') {
        if ($Filters.Count) { throw '教师基本资料查询没有筛选字段。' }
        return Get-JwglProfile $page.Html
    }

    $form = @{}
    foreach ($key in $spec.Defaults.Keys) { $form[$key] = $spec.Defaults[$key] }
    if ($spec.Term) {
        if (!$Year -or !$TermCode) { throw '此查询需要 -Year 和 -Term。' }
        $form.xnm = $Year.Substring(0,4)
        $form.xqm = $TermCode
    }
    foreach ($key in $Filters.Keys) {
        if ($key -cnotin ($spec.Filters -split ' ')) { throw "此查询不支持筛选字段 $key。" }
        if ($Filters[$key] -isnot [string] -and $Filters[$key] -isnot [int]) { throw '筛选值须为文本或整数。' }
        $form[$key] = [string]$Filters[$key]
    }
    if ($spec.Required -and !$form[$spec.Required]) { throw "缺少筛选字段 $($spec.Required)。" }
    if ($form.zs -and $form.zs -notmatch '^(?:[1-9]|[1-4][0-9]|5[0-3])$') { throw '周次须为 1 至 53。' }
    if ($form.rq) {
        $date = [datetime]::MinValue
        if (![datetime]::TryParseExact($form.rq, 'yyyy-MM-dd', [cultureinfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$date)) {
            throw '日期须为有效的 YYYY-MM-DD。'
        }
    }
    if ($spec.Venue) {
        if ($form.week -notmatch '^([1-9]|[12][0-9]|3[0-2])$' -or $form.period -notmatch '^([1-9]|1[0-9]|2[0-4])$' -or
            $form.weekday -notmatch '^[1-7]$') { throw '场地查询须提供 week、weekday、period，星期一为 1。' }
        $form.zcd = 1L -shl ([int]$form.week - 1)
        $form.jcd = 1L -shl ([int]$form.period - 1)
        $form.xqj = $form.weekday
        foreach ($key in 'week','period','weekday') { $form.Remove($key) }
        if (!$form.xqh_id) {
            $options = [regex]::Match($page.Html, '(?is)<select\b[^>]*\bid=["'']xqh_id["''][^>]*>(.*?)</select>').Groups[1].Value
            $first = [regex]::Match($options,'(?is)<option\b[^>]*\bvalue=["'']([^"'']+)["''][^>]*>')
            $form.xqh_id = $first.Groups[1].Value
        }
        if (!$form.xqh_id) { throw '请通过 -Filters 指定学校校区编号 xqh_id。' }
    }
    $endpoint = Get-JwglModulePath $spec.Path $spec.Id
    if ($spec.Pkey) {
        $pk = [regex]::Match($page.Html,'(?is)<input\b[^>]*\bid="pkey"[^>]*\bvalue="([^"]*)"').Groups[1].Value
        $endpoint += '&pkey=' + [uri]::EscapeDataString($pk)
    }
    if ($spec.OwnId) { $endpoint += '&jgh_id=' + [uri]::EscapeDataString($User) }
    if ($FormOnly) { return [pscustomobject]@{ Form=$form; Menu=$menu; Page=$page } }
    if ($spec.Mode -eq 'Json') { return ,(Get-JwglJson $endpoint $form $page.Uri) }
    return ,@(Get-JwglPages $endpoint $form $page.Uri 100)
}

function Get-JwglPortalNotices {
    $page = Invoke-JwglRequest '/jwglxt/xtgl/index_cxNews.html?localeKey=zh_CN' -Body @{} -Referer $script:HomePath
    if ($page.StatusCode -ne 200) { throw '无法取得教务首页通知。' }
    foreach ($link in [regex]::Matches($page.Content, '(?is)<a\b[^>]*href="[^"]*/xwck_ckXw\.html\?[^"]*\bxwbh=(?<id>[a-zA-Z\d]+)[^"]*"[^>]*>(?<text>.*?)</a>')) {
        $label = ConvertFrom-JwglHtmlText $link.Groups['text'].Value
        if ($label) { [pscustomobject]@{ id=$link.Groups['id'].Value; notice=$label } }
    }
}

function Remove-JwglResponseInternals {
    param($Value)
    if ($null -eq $Value -or $Value -is [string] -or $Value.GetType().IsValueType) { return $Value }
    if ($Value -is [array] -or $Value -is [Collections.IList]) {
        return ,@(foreach ($entry in $Value) { Remove-JwglResponseInternals $entry })
    }
    if ($Value -is [pscustomobject] -or $Value -is [Collections.IDictionary]) {
        $result = [ordered]@{}
        $keys = if ($Value -is [Collections.IDictionary]) { $Value.Keys } else { $Value.PSObject.Properties.Name }
        foreach ($key in $keys) {
            if ($key -match '(?i)^(?:userModel|queryModel|listnav|dateDigit|dateDigitSeparator|localeKey|jgpxzd|pageTotal|pageable|rangeable|pkey|sessionUserKey|userKey|cookie|jsessionid)$|token|password') { continue }
            if ($Value -is [Collections.IDictionary]) { $child = $Value[$key] }
            else { $child = $Value.$key }
            $result[$key] = Remove-JwglResponseInternals $child
        }
        return [pscustomobject]$result
    }
    return $Value
}
