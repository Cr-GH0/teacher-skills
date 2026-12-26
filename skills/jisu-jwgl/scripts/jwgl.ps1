#Requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position=0)]
    [ValidateSet('status','classes','roster','grade-status','grade-check','grade-template','grade-enter','grade-save','grade-submit','modules','module-info','module-query','module-detail','module-action','module-export')]
    [string]$Action,
    [ValidatePattern('^\d{4}-\d{4}$')][string]$Year,
    [ValidateSet('1','2','3')][string]$Term,
    [string]$Course,
    [string]$Class,
    [string]$OutFile,
    [switch]$Overwrite,
    [string]$InputFile,
    [string]$DraftFile,
    [switch]$Apply,
    [switch]$CorrectExisting,
    [string]$Module,
    [string]$RecordId,
    [string]$Reason,
    [hashtable]$Filters = @{},
    [hashtable]$Weights = @{},
    [hashtable]$GradeScales = @{},
    [pscredential]$Credential,
    [switch]$SingleWriter
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'transport.ps1')
. (Join-Path $PSScriptRoot 'queries.ps1')

$writing = $Action -in 'grade-save','grade-submit'
if ($CorrectExisting -and $Action -ne 'grade-save') { throw '-CorrectExisting 只适用于 grade-save。' }
if ($Apply -and !$writing -and $Action -ne 'module-action') { throw '-Apply only applies to a write command.' }
if ($writing -or $Action -eq 'grade-enter') {
    . (Join-Path $PSScriptRoot 'grade-draft.ps1')
    if (!$DraftFile -or [IO.Path]::GetExtension($DraftFile) -ine '.json') { throw 'Specify a .json draft with -DraftFile.' }
    $DraftFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($DraftFile)
}
if ($writing) {
    . (Join-Path $PSScriptRoot 'grade-protocol.ps1')
    . (Join-Path $PSScriptRoot 'grade-write.ps1')
    if ($PSBoundParameters.ContainsKey('Year') -or $PSBoundParameters.ContainsKey('Term') -or
        $PSBoundParameters.ContainsKey('Class') -or $PSBoundParameters.ContainsKey('Course')) {
        throw 'Grade save and submit take their target from the draft.'
    }
    $draft = Read-JwglDraft $DraftFile
    if ($CorrectExisting -and $draft.version -ne 2) { throw '定向更正需要含原成绩列的草稿。' }
    $Year = $draft.year
    $Term = $draft.term
    $Class = $draft.teachingClass
}
$moduleAction = $Action -in 'modules','module-info','module-query','module-detail','module-action','module-export'
if ($Action -eq 'grade-template') { . (Join-Path $PSScriptRoot 'native-exports.ps1') }
if ($moduleAction) {
    . (Join-Path $PSScriptRoot 'modules.ps1')
    . (Join-Path $PSScriptRoot 'module-actions.ps1')
    . (Join-Path $PSScriptRoot 'module-details.ps1')
    . (Join-Path $PSScriptRoot 'attendance.ps1')
    . (Join-Path $PSScriptRoot 'venue.ps1')
    . (Join-Path $PSScriptRoot 'native-exports.ps1')
    if ($Module -in 'grade-ratio-options','grade-ratio-set') {
        . (Join-Path $PSScriptRoot 'grade-draft.ps1')
        . (Join-Path $PSScriptRoot 'grade-protocol.ps1')
        . (Join-Path $PSScriptRoot 'grade-ratios.ps1')
    }
    if ($Action -ne 'modules' -and !$Module) { throw 'Specify -Module. Run modules to list menu IDs and query names.' }
    if ($Action -eq 'module-export' -and !$OutFile) { throw 'Specify a new path with -OutFile.' }
    if ($OutFile) {
        if ($Action -ne 'module-export' -and [IO.Path]::GetExtension($OutFile) -ine '.json') { throw 'Specify a new .json path with -OutFile.' }
        $OutFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutFile)
        if (!$Overwrite -and (Test-Path -LiteralPath $OutFile)) { throw '输出文件已存在。可用 -Overwrite 替换。' }
    }
}
if (($Action -ne 'status' -and !$moduleAction) -or $Year -or $Term) {
    if (!$Year -or !$Term) { throw 'Specify -Year and -Term.' }
    $years = $Year.Split('-')
    if ([int]$years[1] -ne (1 + [int]$years[0])) { throw 'Invalid academic year.' }
    $termCode = @{ '1'='3'; '2'='12'; '3'='16' }[$Term]
}
if ($Action -in 'roster','grade-check','grade-template','grade-enter' -and [string]::IsNullOrWhiteSpace($Class)) {
    throw 'Specify an exact -Class from the classes or grade-status output.'
}
if ($Action -eq 'grade-enter') {
    if (!$InputFile -or [IO.Path]::GetExtension($InputFile) -ine '.csv') { throw 'Specify a UTF-8 CSV with -InputFile.' }
    if (!$Overwrite -and (Test-Path -LiteralPath $DraftFile)) { throw '草稿文件已存在。可用 -Overwrite 替换。' }
    Save-JwglDraft $InputFile $DraftFile $Year $Term $Class | ConvertTo-Json -Compress
    return
}
if ($Action -in 'roster','grade-template') {
    $extension = if ($Action -eq 'roster') { '.csv' } else { '.xlsx' }
    if (!$OutFile -or [IO.Path]::GetExtension($OutFile) -ine $extension) { throw "Specify a new $extension path with -OutFile." }
    $OutFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutFile)
    if (!$Overwrite -and (Test-Path -LiteralPath $OutFile)) { throw '输出文件已存在。可用 -Overwrite 替换。' }
}
$ownsPassword = !$Credential
if ($ownsPassword) {
    $Credential = Get-JwglSemesterCredential
    if ($Credential) { $password = $Credential.Password }
}
if (!$Credential) {
    if ([Console]::IsInputRedirected) { throw 'Use an interactive terminal or pass a PSCredential from your secure credential store.' }
    $account = Read-Host 'Teacher account'
    $password = Read-Host 'Password' -AsSecureString
    $Credential = [pscredential]::new($account, $password)
}
try {
    $portal = Connect-Jwgl -User $Credential.UserName -Password $Credential.Password
    if ($moduleAction) {
        $menus = @(Get-JwglTeacherMenus $portal.Content)
        if ($Action -eq 'module-export') {
            Save-JwglNativeExport $menus $Module $Year $Term $termCode $Filters $Class $RecordId $Credential.UserName $OutFile | ConvertTo-Json -Compress
            return
        }
        switch ($Action) {
            'modules' {
                $data = @($menus | Select-Object id,name,query,details,actions,exports,commands,external)
            }
            'module-info' {
                $data = Get-JwglModuleInfo (Find-JwglMenu $menus $Module)
            }
            'module-query' {
                if ($Module -eq 'notices') { $data = @(Get-JwglPortalNotices) }
                else { $data = Get-JwglRegisteredModule $menus $Module $Year $termCode $Filters $Credential.UserName }
            }
            'module-detail' {
                if ($Module -eq 'grade-ratio-options') {
                    $data = Get-JwglRatioOptions (Get-JwglRatioContext $menus $RecordId $Year $termCode $Credential.UserName)
                } elseif ($Module -eq 'attendance-roster') {
                    $data = Get-JwglAttendanceSummary (Get-JwglAttendance $menus $RecordId $Filters $Credential.UserName)
                } else { $data = Get-JwglNamedDetail $menus $Module $RecordId $Year $termCode $Credential.UserName }
            }
            'module-action' {
                if ($Module -eq 'grade-ratio-set') {
                    $data = Set-JwglGradeRatio $menus $RecordId $Year $termCode $Credential.UserName $Weights $GradeScales -Apply:$Apply
                } elseif ($Module -eq 'venue-book-request') {
                    $data = Submit-JwglVenueBooking $menus $RecordId $Year $termCode $Filters $Reason $Credential.UserName -Apply:$Apply
                } elseif ($Module -eq 'attendance-submit') {
                    $context = Get-JwglAttendance $menus $RecordId $Filters $Credential.UserName
                    $data = Submit-JwglAttendance $context $InputFile $Credential.UserName -Apply:$Apply
                } else {
                    $data = Invoke-JwglModuleAction $menus $Module $RecordId $Year $termCode $Reason $Credential.UserName -Apply:$Apply
                }
            }
        }
        $safeData = Remove-JwglResponseInternals $data
        $json = ConvertTo-Json -InputObject $safeData -Depth 15 -Compress
        if ($OutFile) {
            try { Write-JwglFile $OutFile ([Text.Encoding]::UTF8.GetBytes($json)) }
            catch {
                if ($Apply) {
                    Write-Warning '教务操作结果已核实，但本地结果文件写入失败。以下为已核实的结果。'
                    $json
                    return
                }
                throw
            }
            @{ output=$OutFile } | ConvertTo-Json -Compress
        } else { $json }
        return
    }
    if ($Action -eq 'status') {
        [pscustomobject]@{ teacherSession = $true; transport = 'HTTPS' } | ConvertTo-Json -Compress
        return
    }
    $grades = $Action.StartsWith('grade-')
    $rows = @(Get-JwglClasses -Year $Year -Term $Term -TermCode $termCode -Course $Course -Grades:$grades)
    if ($Action -in 'classes','grade-status') {
        ConvertTo-Json -Compress -InputObject @($rows | ForEach-Object { $_.Summary })
        return
    }
    $matches = @($rows | Where-Object { $_.Summary.teachingClass -ceq $Class -or (!$writing -and $_.Summary.className -ceq $Class) })
    if ($matches.Count -ne 1) { throw '未找到唯一的教学班。请传入查询结果中的完整 teachingClass。' }
    $row = $matches[0]
    if ($Action -eq 'roster') {
        Save-JwglRoster $row $OutFile | ConvertTo-Json -Compress
    } else {
        if ($Apply) {
            $key = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
                [Text.Encoding]::UTF8.GetBytes([string]$row.Details.jxb_id)))
            $gradeLock = [Threading.Mutex]::new($false, "JisuJwglGrade-$key")
            try { $ownsGradeLock = $gradeLock.WaitOne(0) }
            catch [Threading.AbandonedMutexException] {
                $ownsGradeLock = $true
                throw '上一个成绩操作中断。请核对实际状态后再执行。'
            }
            if (!$ownsGradeLock) { throw '此教学班已有一个命令正在写入。' }
        }
        $context = Get-JwglGradeContext $row
        switch ($Action) {
            'grade-check' { $context.Summary | ConvertTo-Json -Compress }
            'grade-template' { Save-JwglGradeTemplate $context $OutFile | ConvertTo-Json -Compress }
            default {
                $options = @{ Submit=($Action -eq 'grade-submit'); Apply=$Apply; CorrectExisting=$CorrectExisting }
                if ($PSBoundParameters.ContainsKey('SingleWriter')) { $options.SingleWriter = $SingleWriter }
                Invoke-JwglGradeWrite $context $draft $Credential.UserName @options | ConvertTo-Json -Depth 6 -Compress
            }
        }
    }
} finally {
    if ($ownsGradeLock) { $gradeLock.ReleaseMutex() }
    if ($gradeLock) { $gradeLock.Dispose() }
    if ($null -ne $script:JwglSession) { $script:JwglSession.Dispose() }
    if ($ownsPassword -and $password) { $password.Dispose() }
}
