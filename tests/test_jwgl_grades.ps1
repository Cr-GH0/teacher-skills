#Requires -Version 7.0
# Run with pwsh -NoProfile -File tests/test_jwgl_grades.ps1. All transport calls are local doubles.
$ErrorActionPreference = 'Stop'
$scripts = Join-Path $PSScriptRoot '../skills/jisu-jwgl/scripts'
. "$scripts/queries.ps1"
. "$scripts/grade-draft.ps1"
. "$scripts/grade-write.ps1"
$checks = 0
function Assert-Grade($Value, $Message) {
    if (!$Value) { throw $Message }
    $script:checks++
}
function Assert-Throws([scriptblock]$Block, $Pattern) {
    try { $null = & $Block } catch {
        if ($_.Exception.Message -notmatch $Pattern) { throw }
        $script:checks++
        return
    }
    throw "Expected failure: $Pattern"
}
function New-Fixture([int]$Count) {
    $script:class = '(2026-2027-2)-TEST'
    $script:context = @{ Summary=@{ gradeStatus='录入'; count=$Count }; ClassId='C'; CourseId='test' }
    $script:schema = @{ Components=@(
        [pscustomobject]@{ Name='平时';Id='p';Weight=50d;Last=$false }
        [pscustomobject]@{ Name='期末';Id='f';Weight=50d;Last=$true }
    ); Decimals=2; BatchSize=2; Completed=$false }
    $script:students = @(foreach ($n in 1..$Count) {
        $cells = @(foreach ($id in 'f','p') {
            [pscustomobject]@{ xmbl_id=$id; jdxbl_id=$id; sfklrcj='1'; xmbl='50'; jdxbl='50'; xmcj='' }
        })
        [pscustomobject]@{ xh=$n.ToString('000');xm="模拟$n";xh_id="ID$n";fxcjList=$cells;zpcj='';bfzcj='' }
    })
    $script:draft = [pscustomobject]@{ version=1; teachingClass=$class; year='2026-2027';term='2'
        entries=@(foreach ($student in $script:students) {
            foreach ($key in '平时','期末') {
                [pscustomobject]@{ student=$student.xh; name=$student.xm; component=$key
                    score=$(if ($key -eq '平时') { '0' } else { '91' }) }
            }
        })
    }
    $script:requests = [Collections.Generic.List[object]]::new()
    $script:reads = 0
    $script:changeAfter = 0
    $script:changedIndex = -1
    $script:changeTo = '35'
    $script:ack = ''
    $script:failAfter = 0
    $script:failBefore = 0
}
function Get-JwglGradeSchema { $script:schema }
function Get-JwglGradeStudents { $script:reads++; return ,$script:students }
function Test-JwglSubmitPrerequisites {}
function Get-JwglClasses { [pscustomobject]@{ Details=@{jxb_id='C'}; Summary=@{gradeStatus='已提交'} } }
function Get-JwglJson($Path, $Form, $Referer) {
    $script:requests.Add($Form)
    if ($script:failBefore -eq $Form.submitTime) { throw 'simulated failure before save' }
    for ($i = 0; $Form.ContainsKey("list[$i].xh_id"); $i++) {
        $prefix = "list[$i]"
        $id = $Form["$prefix.xh_id"]
        $row = $script:students.Where({ $_.xh_id -ceq $id })[0]
        $row.zpcj = $Form["$prefix.zpcj"]
        $row.bfzcj = $Form["$prefix.bfzcj"]
        foreach ($col in 0,1) {
            $key = "$prefix.fxcjList[$col]"
            if (!$Form.ContainsKey("$key.xmbl_id")) { continue }
            $cell = $row.fxcjList.Where({ $_.xmbl_id -ceq $Form["$key.xmbl_id"] })[0]
            $cell.xmcj = $Form["$key.xmcj"]
        }
    }
    if ($script:changeAfter -eq $Form.submitTime) {
        $script:students[$script:changedIndex].fxcjList[1].xmcj = $script:changeTo
        if ($script:changeTo -ceq '0') {
            $script:students[-1].fxcjList[0].xmcj = '91'
            $script:students[-1].zpcj = $script:students[-1].bfzcj = '46'
        }
    }
    if ($script:failAfter -eq $Form.submitTime) { throw 'simulated timeout after save' }
    if ($script:ack) { return $script:ack }
    if ($Form.sftj) { '提交成功' } else { '保存成功' }
}
function Invoke-Fixture([switch]$Apply, [switch]$Submit, [switch]$CorrectExisting, [switch]$SingleWriter) {
    Invoke-JwglGradeWrite $script:context $script:draft 'user' @PSBoundParameters
}

New-Fixture 5
Assert-Grade ((Invoke-Fixture).studentsToWrite -eq 5) 'preview'
Assert-Throws { Invoke-Fixture -Apply -Submit } '先保存'
Assert-Grade ($requests.Count -eq 0) 'preview and unsaved submit must not post'
Assert-Grade ((Invoke-Fixture -Apply).result -eq 'saved') 'first save'
Assert-Grade (($requests.submitTime -join ',') -eq '1,2,3') 'batch order'
Assert-Grade ($students[0].zpcj -eq '46') 'round half away from zero'
Assert-Grade ((Invoke-Fixture -Apply).result -eq 'already-saved' -and $requests.Count -eq 3) 'repeat'
Assert-Grade ((Invoke-Fixture -Apply -Submit).result -eq 'submitted' -and $requests.Count -eq 6) 'submit'
Assert-Grade ($requests[5].sftj -eq 1) 'submit payload'

New-Fixture 2
$students[0].fxcjList[0].xmcj='90'
$students[1].fxcjList[1].xmcj='1'
$preview=Invoke-Fixture
Assert-Grade ($preview.result -eq 'conflict' -and $preview.conflicts.Count -eq 2) 'show all differences'
Assert-Grade ($preview.conflicts[0].student -ceq '001' -and $preview.studentsToWrite -eq 0) 'leading zero and no write'
Assert-Throws { Invoke-Fixture -Apply } '2 处'
Assert-Throws { Invoke-Fixture -CorrectExisting -Apply } '原成绩'
Assert-Grade ($requests.Count -eq 0) 'unresolved conflicts cannot partially save'
$students[0].fxcjList[0].xmbl_id='p'
Assert-Throws { Invoke-Fixture } '重复'

New-Fixture 3
$script:failAfter=1
Assert-Throws { Invoke-Fixture -Apply } '本批分数已读回一致'
Assert-Grade ($requests.Count -eq 1 -and $reads -eq 2) 'reconcile but do not replay'
$script:failAfter=0
Assert-Grade ((Invoke-Fixture -Apply).studentsToWrite -eq 1) 'resume remaining row only'
Assert-Grade ($requests[1]['list[0].xh_id'] -ceq 'ID3') 'correct remaining student'
New-Fixture 3
$script:failBefore=2
Assert-Throws { Invoke-Fixture -Apply } '未能完整核实'
Assert-Grade ($requests.Count -eq 2 -and $reads -eq 2) 'grouped save reconciles without retry'

New-Fixture 1
$tmpDir = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
$null = New-Item -ItemType Directory -Path $tmpDir
try {
    $csv=Join-Path $tmpDir 'grade.csv'
    $path=Join-Path $tmpDir 'grade.json'
    @('学号,姓名,分项,成绩','001,模拟1,平时,0','001,模拟1,期末,91') | Set-Content -LiteralPath $csv -Encoding utf8
    $null = & "$scripts/jwgl.ps1" grade-enter -Year 2026-2027 -Term 2 -Class $class -InputFile $csv -DraftFile $path
    $script:draft = Read-JwglDraft $path
    Assert-Grade ($draft.version -eq 1 -and $draft.entries[0].student -ceq '001') 'legacy CSV'
    $null = Invoke-Fixture -Apply
    $path=Join-Path $tmpDir 'correction.json'
    @('学号,姓名,分项,成绩,原成绩','001,模拟1,平时,20,0','001,模拟1,期末,91,') | Set-Content -LiteralPath $csv -Encoding utf8
    $null = & "$scripts/jwgl.ps1" grade-enter -Year 2026-2027 -Term 2 -Class $class -InputFile $csv -DraftFile $path
    $script:draft = Read-JwglDraft $path
    Assert-Grade ($draft.version -eq 2 -and $draft.entries[0].expectedScore -ceq '0') 'explicit zero'
    Assert-Grade ((Invoke-Fixture).result -eq 'conflict') 'no implicit correction'
    Assert-Throws { Invoke-Fixture -Apply -Submit -CorrectExisting } '定向更正'
    Assert-Grade ((Invoke-Fixture -CorrectExisting).corrections.Count -eq 1) 'preview authorized correction'
    $students[0].fxcjList[1].xmcj='2'
    Assert-Throws { Invoke-Fixture -Apply -CorrectExisting } '冲突'
    $students[0].fxcjList[1].xmcj=''
    Assert-Throws { Invoke-Fixture -Apply -CorrectExisting } '冲突'
    Assert-Grade ($requests.Count -eq 1) 'stale or missing baseline'
    $students[0].fxcjList[1].xmcj='0'
    Assert-Grade ((Invoke-Fixture -Apply -CorrectExisting).result -eq 'saved') 'correct zero'
    Assert-Grade ($requests[1]['list[0].fxcjList[0].xmbl_id'] -ceq 'p' -and !$requests[1].ContainsKey('list[0].fxcjList[1].xmbl_id')) 'only changed cell'
    Assert-Grade ((Invoke-Fixture -Apply -CorrectExisting).result -eq 'already-saved') 'idempotent correction'
    Assert-Grade ($students[0].zpcj -eq '56' -and $requests.Count -eq 2) 'updated total'
    $plan = Get-JwglGradePlan $draft $schema $students
    $students[0].fxcjList += $students[0].fxcjList[0]
    Assert-Throws { Test-JwglGradeReadback $plan $students } '重复'

    $path = Join-Path $tmpDir 'width.json'
    foreach ($case in @(
        ,@('学号,姓名,分项,成绩','001,A,X,89,5')
        ,@('学号,姓名,分项,成绩,原成绩','001,A,X,89')
        ,@('学号,姓名,分项,成绩,原成绩','001,A,X,89,7,0')
    )) {
        $case | Set-Content -LiteralPath $csv -Encoding utf8
        Assert-Throws { Save-JwglDraft $csv $path '2026-2027' '2' $class } '第 2 行'
        Assert-Grade (!(Test-Path $path)) 'malformed CSV left no draft'
    }
    @('学号,姓名,分项,成绩','001,"A,""B""",X,89') | Set-Content -LiteralPath $csv -Encoding utf8
    $null = Save-JwglDraft $csv $path '2026-2027' '2' $class
    Assert-Grade ((Read-JwglDraft $path).entries[0].name -ceq 'A,"B"') 'quoted comma and escaped quotes'
} finally {
    [IO.Directory]::Delete($tmpDir, $true)
}
New-Fixture 3
$script:draft.version = 2
foreach ($row in $students) {
    $row.fxcjList[0].xmcj='91'
    $row.fxcjList[1].xmcj='10'
    $row.zpcj='51'
    $row.bfzcj='51'
}
foreach ($entry in $draft.entries) {
    if ($entry.component -eq '平时') { $entry | Add-Member -NotePropertyName expectedScore -NotePropertyValue '10' }
}
$students[1].fxcjList[0].xmcj=''
Assert-Throws { Invoke-Fixture -CorrectExisting -Apply } '冲突'
Assert-Grade ($requests.Count -eq 0) 'corrections must not fill unrelated blanks'
$students[1].fxcjList[0].xmcj='91'
$script:changeAfter=1
Assert-Throws { Invoke-Fixture -CorrectExisting -Apply -SingleWriter:$false } '第 2 批'
Assert-Grade ($requests.Count -eq 1 -and $students[2].fxcjList[1].xmcj -eq '35') 'concurrent correction preserved'
$script:changeAfter = 0
foreach ($student in $students) {
    $student.fxcjList[1].xmcj='10'
    $student.zpcj='51'
    $student.bfzcj='51'
}
$script:requests.Clear()
Assert-Grade ((Invoke-Fixture -Apply -CorrectExisting).result -eq 'saved') 'multi-batch correction'
Assert-Grade ($requests.Count -eq 2 -and $students[-1].fxcjList[1].xmcj -ceq '0') 'last batch and zero target'
Assert-Grade ((Invoke-Fixture -Apply -CorrectExisting).result -eq 'already-saved') 'repeated batch correction'
New-Fixture 1
$students[0].fxcjList[0] | Add-Member -NotePropertyName cjlrmf -NotePropertyValue 0
Assert-Throws { Invoke-Fixture -Apply } '百分满分'
Assert-Grade ($requests.Count -eq 0) 'invalid maximum'

foreach ($mode in 'save','submit') {
    New-Fixture 3
    if ($mode -eq 'submit') {
        $null = Invoke-Fixture -Apply
        $script:requests.Clear()
    }
    $script:changeAfter = 1
    Assert-Throws { Invoke-Fixture -Submit:($mode -eq 'submit') -Apply -SingleWriter:$false } '第 2 批'
    Assert-Grade ($requests.Count -eq 1 -and $students[-1].fxcjList[1].xmcj -ceq '35') "concurrent $mode"
    New-Fixture 1
    if ($mode -eq 'submit') {
        $null = Invoke-Fixture -Apply
        $script:ack = '保存成功'
    } else { $script:ack = '提交成功' }
    Assert-Throws { Invoke-Fixture -Submit:($mode -eq 'submit') -Apply } '未重发'
}

New-Fixture 3
$script:changeAfter = 1
$script:changeTo = '0'
$result = Invoke-Fixture -Apply -SingleWriter:$false
Assert-Grade ($requests.Count -eq 1 -and $result.studentsWritten -eq 2 -and $result.alreadyMatched -eq 1) 'concurrent fill already at goal'

New-Fixture 2
$students[0].fxcjList[1].xmcj='10'
$students[0].fxcjList[0].xmcj='85'
$students[1].fxcjList[1].xmcj='0'
$students[1].fxcjList[0].xmcj='91'
$preview = Invoke-Fixture
Assert-Grade ($preview.conflicts.Count -eq 3 -and $preview.conflicts[2].component -eq '总评') 'missing total does not hide score conflicts'
$students[1].fxcjList[1].xmcj=''
$preview = Invoke-Fixture
Assert-Grade ($preview.fills.Count -eq 1 -and $preview.fills[0].student -ceq '002' -and $preview.fills[0].target -eq 0) 'preview includes ordinary fills'
$draft.version = 2
$draft.entries[0] | Add-Member -NotePropertyName expectedScore -NotePropertyValue '10'
$result = Invoke-Fixture -CorrectExisting -Apply
Assert-Grade ($result.studentsWritten -eq 1 -and $requests[0]['list[0].xh_id'] -ceq 'ID1') 'unrelated blank does not block correction'
Assert-Grade ($students[1].fxcjList[1].xmcj -ceq '' -and $students[0].fxcjList[0].xmcj -ceq '85' -and $students[0].zpcj -eq '43') 'recompute using current non-target score'
$draft.entries = @($draft.entries[0])
$draft.entries[0].expectedScore = '0'
$draft.entries[0].score = '19'
$result = Invoke-Fixture -CorrectExisting -Apply
Assert-Grade ($students[0].fxcjList[1].xmcj -eq '19' -and $students[0].zpcj -eq '52') 'one student one component draft'
Assert-Throws { Invoke-Fixture -Submit -Apply } '全.*学生'
$draft.entries[0].student = '999'
Assert-Throws { Invoke-Fixture -CorrectExisting -Apply } '未出现在教务名单'

New-Fixture 4
$draft.version = 2
foreach ($student in $students) {
    $student.fxcjList[1].xmcj = '10'
    $student.fxcjList[0].xmcj = '91'
}
foreach ($entry in $draft.entries) {
    if ($entry.component -eq '平时') { $entry | Add-Member -NotePropertyName expectedScore -NotePropertyValue '10' }
}
$script:changeAfter = 1
$script:changeTo = '0'
$result = Invoke-Fixture -CorrectExisting -Apply -SingleWriter:$false
Assert-Grade ($result.studentsWritten -eq 3 -and $result.alreadyMatched -eq 1 -and $requests[1]['list[0].xh_id'] -eq 'ID3' -and !$requests[1].ContainsKey('list[1].xh_id')) 'skip concurrently corrected row'

New-Fixture 2
$draft.entries = @($draft.entries[0])
$preview = Invoke-Fixture
Assert-Grade ($preview.result -eq 'conflict' -and $preview.conflicts[0].reason -match '期末') 'explain missing sibling required for total'
$students[0].fxcjList[0].xmcj = '91'
$result = Invoke-Fixture -Apply
Assert-Grade ($result.studentsWritten -eq 1 -and $students[0].zpcj -eq '46' -and $students[1].zpcj -ceq '') 'partial fill skips unrelated row'
New-Fixture 4
$students[-1].fxcjList[1].xmcj = '0'
$students[-1].fxcjList[0].xmcj = '91'
$students[-1].zpcj = $students[-1].bfzcj = '46'
$script:changeAfter = 1
Assert-Throws { Invoke-Fixture -Apply } '未能核实' # changed an initially matched row

# Exercise the actual protocol locally, with no access to the school server.
& {
    . "$scripts/grade-protocol.ps1"
    function Get-JwglJson { '1' }
    $gate = @{ Markup='<a id="hksqzrs"><font>0</font></a><div><font>5</font></div>' }
    Test-JwglSubmitPrerequisites $gate 'T'
    $gate.Markup = '<a id="qxkszgsqzrs"><span><font>1</font></span></a>'
    Assert-Throws { Test-JwglSubmitPrerequisites $gate 'T' } '待处理'
    function Invoke-JwglRequest { @{StatusCode=200; Content=$bodyJson} }
    $bodyJson = ConvertTo-Json -InputObject $students -Depth 10 -Compress
    $wanted = @(@{Id='ID3'})
    $subset = Get-JwglGradeStudents $context 'T' -Rows $wanted
    Assert-Grade ($subset -is [array] -and $subset.Count -eq 1 -and $subset[0].xh -eq '003') 'one-row materialization'
    $subset = Get-JwglGradeStudents $context 'T' -Rows @(@{Id='ID4'},@{Id='ID2'})
    Assert-Grade ($subset.Count -eq 2 -and $subset[0].xh -eq '002' -and $subset[1].xh -eq '004') 'multiple rows materialized'
    Assert-Throws { Get-JwglGradeStudents $context 'T' -Rows @(@{Id='unknown'}) } '缺失'
    $bodyJson = $bodyJson.Replace('ID2','ID3')
    Assert-Throws { Get-JwglGradeStudents $context 'T' -Rows $wanted } '重复'
}
# Count requests at the transport boundary, including actual roster JSON parsing.
& {
    $mockWrite = ${function:Get-JwglJson}
    . "$scripts/queries.ps1"
    . "$scripts/grade-protocol.ps1"
    function Get-JwglGradeSchema { $script:schema }
    function Invoke-JwglRequest($Path,$Body,$Referer) {
        if ($Path -like '*/jscjlr_cxZkcj.html?*') {
            $script:reads++
            $json = ConvertTo-Json -InputObject $script:students -Depth 10 -Compress
        } elseif ($Path -like '*/jscjlr_bcZkcj.html?*') {
            if ($Body.ContainsKey('list[2].xh_id') -or $Body.maxSubmitNum -ne 2) {
                throw 'write size exceeded'
            }
            $json = ConvertTo-Json -InputObject (& $mockWrite $Path $Body $Referer) -Compress
        } else { throw "Unexpected endpoint $Path" }
        return @{StatusCode=200;Content=$json}
    }
    foreach ($policy in 'default','strict','explicit') {
        $options = @{}
        if ($policy -ne 'default') { $options.SingleWriter = ($policy -eq 'explicit') }
        New-Fixture 101
        $draft.version = 2
        foreach ($row in $students) {
            $row.fxcjList[0].xmcj='91'
            $row.fxcjList[1].xmcj='10'
            $row.zpcj=$row.bfzcj='51'
        }
        foreach ($entry in $draft.entries) {
            if ($entry.component -eq '平时') {
                $entry | Add-Member -NotePropertyName expectedScore -NotePropertyValue '10'
            }
        }
        $expectedReads = if ($policy -eq 'strict') {52} else {12}
        $preview = Invoke-Fixture -CorrectExisting @options
        Assert-Grade ($preview.plannedRosterReads -eq $expectedReads -and $preview.plannedWriteRequests -eq 51) 'request estimate'
        Assert-Grade ($preview.rosterReads -eq 1 -and $reads -eq 1 -and !$requests.Count) 'preview has no writes'
        $script:reads=0
        $result = Invoke-Fixture -Apply -CorrectExisting @options
        Assert-Grade ($result.rosterReads -eq $reads -and $reads -eq $expectedReads) 'observed roster requests'
        Assert-Grade ($result.writeRequests -eq 51 -and $requests.Count -eq 51 -and $result.studentsWritten -eq 101) 'same write count and total'
        Assert-Grade (($requests.submitTime -join ',') -eq ((1..51) -join ',')) 'sequential real batch numbers'
        Assert-Grade ($students.Where({$_.fxcjList[1].xmcj -ne '0' -or $_.zpcj -ne '46'}).Count -eq 0) 'all scores match'
        $again = Invoke-Fixture -Apply -CorrectExisting @options
        Assert-Grade ($again.result -eq 'already-saved' -and $again.plannedRosterReads -eq 1 -and $again.writeRequests -eq 0 -and $requests.Count -eq 51) 'single no-op read'
    }
}

New-Fixture 101
$preview = Invoke-Fixture
Assert-Grade ($preview.batchesPerRead -eq 5 -and $preview.plannedRosterReads -eq 12) 'save preview groups by default'
$script:reads = 0
$result = Invoke-Fixture -Apply
Assert-Grade ($result.batchesPerRead -eq 5 -and $reads -eq 12 -and $requests.Count -eq 51) 'default grouped save'
$preview = Invoke-Fixture -Submit
Assert-Grade ($preview.batchesPerRead -eq 1 -and $preview.plannedRosterReads -eq 52) 'submit preview stays strict'
$script:reads = 0
$script:requests.Clear()
$result = Invoke-Fixture -Apply -Submit
Assert-Grade ($result.result -eq 'submitted' -and $reads -eq 52 -and $requests.Count -eq 51) 'default strict submission'

foreach ($n in 1,2,9,10,11,20,21) {
    New-Fixture $n
    $result=Invoke-Fixture -Apply
    Assert-Grade ($reads -eq 1+[Math]::Ceiling($n/10) -and $requests.Count -eq [Math]::Ceiling($n/2)) "group boundary $n"
}
New-Fixture 14
$script:changeAfter=5
Assert-Throws { Invoke-Fixture -Apply -SingleWriter } '第 6 批'
Assert-Grade ($requests.Count -eq 5 -and $reads -eq 2 -and $students[-1].fxcjList[1].xmcj -eq '35') 'detect conflict before writing any row of next group'

New-Fixture 11
$script:changeAfter=5
$script:changeTo='0'
$result = Invoke-Fixture -SingleWriter -Apply
Assert-Grade ($result.alreadyMatched -eq 1 -and $result.studentsWritten -eq 10 -and $requests.Count -eq 5) 'no empty batch when next group already matched'

New-Fixture 11
$script:failAfter=4
Assert-Throws { Invoke-Fixture -Apply -SingleWriter } '第 4 批.*本批分数已读回一致'
Assert-Grade ($requests.Count -eq 4 -and $reads -eq 2) 'timeout reconciled once, never replayed'

New-Fixture 11
$null = Invoke-Fixture -Apply -SingleWriter
$script:requests.Clear()
$script:reads=0
$script:changeAfter=1
Assert-Throws { Invoke-Fixture -Apply -SingleWriter -Submit } '第 6 批'
Assert-Grade ($reads -eq 6 -and $requests.Count -eq 5) 'formal submission remains strict'

foreach ($n in 10,11) {
    New-Fixture $n
    $script:changeAfter=5
    $script:changedIndex=0
    Assert-Throws { Invoke-Fixture -Apply -SingleWriter } '复核失败|未能核实'
    Assert-Grade ($requests.Count -eq 5 -and $reads -eq 2) 'detect earlier drift at group boundary or final reconciliation'
}

Write-Output "JWGL offline checks passed: $checks"
