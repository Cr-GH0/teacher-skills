#Requires -Version 7.0
# Synthetic records only. All school calls below are function doubles.
$ErrorActionPreference = 'Stop'
$lib = Join-Path $PSScriptRoot '../skills/jisu-jwgl/scripts'
foreach ($name in 'transport','queries','attendance','venue','native-exports','modules','grade-protocol','grade-ratios') {
    . (Join-Path $lib "$name.ps1")
}
$checks = 0
function Check($ok, $label) {
    if (!$ok) { throw "Failed: $label" }
    $script:checks++
}
function Reject([scriptblock]$action, $pattern) {
    try { & $action | Out-Null } catch {
        if ($_.Exception.Message -notmatch $pattern) { throw }
        $script:checks++
        return
    }
    throw "Accepted invalid case: $pattern"
}
$work = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$null = New-Item $work -ItemType Directory
Push-Location $work
try {
    $file = Join-Path $work '教务系统与学习通账号.txt'
    @('教务系统','账号：demo','密码： p: x ','','学习通','账号：other','密码：other') | Set-Content $file
    $cred = Get-JwglSemesterCredential
    Check ($cred.UserName -ceq 'demo' -and $cred.GetNetworkCredential().Password -ceq ' p: x ') 'semester credentials'
    $cred.Password.Dispose()
    @('教务系统','账号：demo','学习通','密码：other') | Set-Content $file
    Reject { Get-JwglSemesterCredential } '不完整'

    $output = Join-Path $work 'test.xlsx'
    function Invoke-JwglRequest { @{StatusCode=200;Bytes=$script:bytes} }
    $bytes = [byte[]](80,75,3,4)
    $template = @{Summary=@{hasTemplate=$true}}
    Reject { Save-JwglGradeTemplate $template $output } 'Excel'
    $stream = [IO.MemoryStream]::new()
    $zip = [IO.Compression.ZipArchive]::new($stream,'Create',$true)
    $null = $zip.CreateEntry('xl/workbook.xml')
    $null = $zip.CreateEntry('[Content_Types].xml')
    $zip.Dispose()
    $bytes = $stream.ToArray()
    $stream.Dispose()
    $null = Save-JwglGradeTemplate $template $output
    Check ((Get-Item $output).Length -eq $bytes.Length) 'valid workbook archive'
    Reject { Write-JwglFile $output ([byte[]](1,2)) } 'exist|存在'
    $script:Overwrite = $true
    Write-JwglFile $output ([byte[]](1,2))
    Check ((Get-Item $output).Length -eq 2) 'explicit overwrite'
    $script:Overwrite = $false
    function Get-JwglJson($Path,$Form) {
        $page = $Form['queryModel.currentPage']
        $items = @($page)
        if ($page -eq 2 -and $script:stall) { $items = @() }
        [pscustomobject]@{items=$items;totalResult=101;totalPage=101;currentPage=$page}
    }
    Check (@(Get-JwglPages x @{} y 1).Count -eq 101) '101 pages'
    $stall = $true
    Reject { Get-JwglPages x @{} y 1 } '没有进展'
    $loads=0
    function Find-JwglMenu { 'menu' }
    function Get-JwglModulePage { $script:loads++; @{Uri='view';Html=''} }
    function Get-JwglPages { [pscustomobject]@{jxb_id='J';xmblzbh='B'} }
    function Invoke-JwglRequest { @{StatusCode=200;Content='<form action="/jwglxt/cjlrjssz/cjlrjssz_szCjbl.html">'} }
    function Get-JwglJson { return ,@(@{xmblxh='1';xmblmc='X'}) }
    $null = Get-JwglRatioContext @() J '2026-2027' '3' T
    Check ($loads -eq 1) 'reuse ratio page within one round'

    $csv = Join-Path $work 'attendance.csv'
    @('学号,姓名,状态','01,A,1','02,B,2') | Set-Content $csv
    $today = [DateTimeOffset]::UtcNow.ToOffset([TimeSpan]::FromHours(8))
    $ctx = @{
        View=@{Html='<input name="sfjqdjc" value="0"><input name="jcxsfs" value="1"><input name="tbts" value="0">'}
        Session=@{jgh_id='T';jxbrs=2;rq=$today.ToString('yyyy-MM-dd')}
        Records=@(@{xh_id='1';xh='01';xm='A'},@{xh_id='2';xh='02';xm='B'})
        Types=@(@{dmlbm='1'},@{dmlbm='2'}); Path='readback'
    }
    function Get-JwglJson($path,$form) {
        if ($path -eq 'readback') { return ,$script:returned }
        @{status='success'}
    }
    $a=@{xh_id=1;dmlbm=1;jxdm_id=1}
    $b=@{xh_id=2;dmlbm=2;jxdm_id=2}
    $returned=@($b,$a)
    $savedRecord = $ctx.Records[1]
    $ctx.Records[1] = @{xh_id='2';xh='01';xm='A'}
    Reject { Submit-JwglAttendance $ctx $csv T -Apply } '名单与 CSV 不匹配'
    $ctx.Records[1] = $savedRecord
    Check ((Submit-JwglAttendance $ctx $csv T -Apply).result -eq 'verified') 'same day, unordered'
    $returned=@($a,$a)
    Reject { Submit-JwglAttendance $ctx $csv T -Apply } '重复学生 1.*缺少学生 2'
    $returned=@($a)
    Reject { Submit-JwglAttendance $ctx $csv T -Apply } '缺少学生 2'
    $returned=@($a,$b,@{xh_id=3;dmlbm=1;jxdm_id=3})
    Reject { Submit-JwglAttendance $ctx $csv T -Apply } '多出学生 3'
    $returned=@($a,@{xh_id=2;dmlbm=1;jxdm_id=2})
    Reject { Submit-JwglAttendance $ctx $csv T -Apply } '状态不符 2'
    $returned=@($a,@{xh_id=2;dmlbm=2})
    Reject { Submit-JwglAttendance $ctx $csv T -Apply } '缺少点名记录标识 2'
    $ctx.Session.rq=$today.AddDays(-1).ToString('yyyy-MM-dd')
    Reject { Submit-JwglAttendance $ctx $csv T } '截止日'

    function Get-JwglRegisteredModule($menus,$module) {
        if ($module -eq 'venue-availability') { return ,@(@{cd_id='room1';cdmc='101';xqh_id='A';sfkjy=1}) }
        $script:venueReads++
        if ($script:venueReads % 2 -eq 0) { return ,@($script:record) }
        return ,@()
    }
    function Invoke-JwglRequest {
        param($url, $Body, $Referer, [switch]$Multipart)
        if ($Multipart -and $script:receipt) { return @{StatusCode=200;Content=$script:receipt} }
        @{StatusCode=200;Content='<input id="syr" value="T"><input id="syrxm" value="T"><input id="cdyysqkz" value="0">成功'} }
    function Get-JwglJson($path) { if ($path -match 'Fjsfbt') {return '0'}; return '1' }
    $filters=@{week=3;weekday=1;period=4;category='01';type='教学类';phone='000000';people='1'}
    $record=@{yyxx_id='new';cd_id='room1';cdmc='101';xqh_id='A';jyly='test';zcd=4;xqj=1;jcd=8}
    $book = { Submit-JwglVenueBooking @() room1 '2026-2027' '3' $filters test T -Apply }
    Check ((& $book).requestId -eq 'new') 'unique booking'
    foreach ($key in 'cd_id','xqh_id','zcd','xqj','jcd','jyly') {
        $saved=$record[$key]
        $record[$key]='wrong'
        Reject $book '无法确认最终状态'
        $record[$key]=$saved
    }
    $receipt='{"message":"成功","yyxx_id":"other"}'
    Reject $book '无法确认最终状态'
    $receipt='{"message":"成功","yyxx_id":"new"}'
    Check ((& $book).requestId -eq 'new') 'receipt matches readback'
    "JWGL operation checks passed: $checks"
} finally {
    Pop-Location
    [IO.Directory]::Delete($work,$true)
}
