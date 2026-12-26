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
    if ($script:changeAfter -eq $Form.submitTime) { $script:students[-1].fxcjList[1].xmcj = '35' }
    if ($script:failAfter -eq $Form.submitTime) { throw 'simulated timeout after save' }
    '保存成功'
}
function Invoke-Fixture([switch]$Apply, [switch]$Submit, [switch]$CorrectExisting) {
    Invoke-JwglGradeWrite $script:context $script:draft 'user' -Apply:$Apply -Submit:$Submit -CorrectExisting:$CorrectExisting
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
Assert-Grade ($requests.Count -eq 2 -and $reads -eq 2) 'no blind retry'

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
Assert-Throws { Invoke-Fixture -CorrectExisting -Apply } '第 2 批'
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
Write-Output "JWGL offline checks passed: $checks"
