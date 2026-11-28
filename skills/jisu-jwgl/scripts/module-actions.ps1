$script:JwglModuleActions = [ordered]@{
    'competition-award-submit' = @{Query='competition-awards'; Key='jxhjsqb_id'; Path='/jxhjgl/jxhjgl_tjSq.html'; Allowed='0','4'; Result='1','2','3'; SendStatus='1'}
    'competition-award-withdraw' = @{Query='competition-awards'; Key='jxhjsqb_id'; Path='/jxhjgl/jxhjgl_cxtjSq.html'; Allowed='1'; Result='0'; SendStatus='0'}
    'competition-award-delete' = @{Query='competition-awards'; Key='jxhjsqb_id'; Path='/jxhjgl/jxhjgl_scJxhj.html'; Allowed='0'; Delete=$true}
    'student-award-submit' = @{Query='student-competition-awards'; Key='xkjssqb_id'; Path='/xkjsgl/xkjsgl_tjSq.html'; Allowed='0','4'; Result='1','2','3'; SendStatus='1'}
    'student-award-withdraw' = @{Query='student-competition-awards'; Key='xkjssqb_id'; Path='/xkjsgl/xkjsgl_cxtjSq.html'; Allowed='1'; Result='0'; SendStatus='0'}
    'student-award-delete' = @{Query='student-competition-awards'; Key='xkjssqb_id'; Path='/xkjsgl/xkjsgl_scXkjs.html'; Allowed='0'; Delete=$true}
    'grade-ratio-submit' = @{Query='grade-ratios'; Key='jscjblszsqb_id'; Path='/cjlrjssz/cjlrjssz_tjJscjblsz.html'; Allowed='0','4'; Result='1','2','3'}
    'grade-ratio-withdraw' = @{Query='grade-ratios'; Key='jscjblszsqb_id'; Path='/cjlrjssz/cjlrjssz_cxsqJscjblsz.html'; Allowed='1'; Result='0','4'}
    'exam-eligibility-delete' = @{Query='exam-eligibility'; Key='ksbzxxsq_id'; Path='/ksbzgl/qxkszgsq_scQxKszgsq.html'; Allowed='待审核','退回'; Delete=$true; IdInPath=$true}
    'venue-cancel-request' = @{Query='venue-cancellable'; Key='yyxx_id'; Path='/cdjycx/cdjycx_tjSqcx.html'; Cancellation=$true}
}

function Get-JwglActionNames {
    param([string]$MenuId)
    foreach ($name in $script:JwglModuleActions.Keys) {
        $query = $script:JwglModuleActions[$name].Query
        if ($script:JwglModules[$query].Id -eq $MenuId) { $name }
    }
}

function Invoke-JwglModuleAction {
    param([array]$Menus, [string]$Name, [string]$RecordId, [string]$Year, [string]$TermCode,
        [string]$Reason, [string]$User, [switch]$Apply)
    if (!$script:JwglModuleActions.Contains($Name)) { throw '未知的教务写入命令。请先运行 modules。' }
    if ($RecordId -cnotmatch '^[a-zA-Z0-9_-]{1,128}$') { throw '须提供查询结果中的单条记录标识。' }
    $spec = $script:JwglModuleActions[$Name]
    $query = $script:JwglModules[$spec.Query]
    $menu = Find-JwglMenu $Menus $query.Id
    $referer = Get-JwglModulePath $menu.path $menu.id -Layout
    $all = Get-JwglRegisteredModule $Menus $spec.Query $Year $TermCode @{} $User
    $records = @($all | Where-Object { [string]$_.$($spec.Key) -ceq $RecordId })
    if ($records.Count -ne 1) { throw '当前教师查询结果中没有唯一匹配的记录。' }
    $record = $records[0]
    $form = @{}
    $path = Get-JwglModulePath $spec.Path $menu.id
    if ($spec.IdInPath) { $path += '&' + $spec.Key + '=' + [uri]::EscapeDataString($RecordId) }
    else { $form[$spec.Key] = $RecordId }

    if ($spec.Cancellation) {
        if ([string]::IsNullOrWhiteSpace($Reason) -or $Reason.Length -gt 1000) { throw '场地撤销须提供完整的 -Reason。' }
        $workflow = Get-JwglJson '/jwglxt/query/query_cxSpYwdmExist.html?gnmkdm=N211215' @{ywdm='CDYYCX'} $referer
        if ($workflow -ne $true -and [string]$workflow -ne '1') { throw '教务未确认场地撤销审批流程可用。' }
        $requests = Get-JwglRegisteredModule $Menus 'venue-cancellations' $Year $TermCode @{} $User
        if (@($requests | Where-Object { $_.yyxx_id -ceq $RecordId -and [string]$_.shzt -in '1','2','3' }).Count) {
            throw '该预约已有待处理或已生效的撤销申请。'
        }
        $form.xnm = $Year.Substring(0,4)
        $form.xqm = $TermCode
        $form.cxyy = $Reason.Trim()
    } else {
        if ($Reason) { throw '该操作没有原因字段。' }
        if ([string]$record.shzt -notin $spec.Allowed) { throw '记录当前状态不允许执行此操作。' }
        if ($spec.ContainsKey('SendStatus')) { $form.shzt = $spec.SendStatus }
    }

    $summary = [ordered]@{ operation=$Name; recordId=$RecordId; previousStatus=[string]$record.shzt; result='preview' }
    if (!$Apply) { return [pscustomobject]$summary }
    try {
        $reply = Get-JwglJson $path $form $referer
        if ($reply -isnot [string] -or $reply -notmatch '成功' -or $reply -match '失败|不成功|未成功') {
            throw '学校未确认成功。'
        }
        if ($spec.Cancellation) {
            $requests = Get-JwglRegisteredModule $Menus 'venue-cancellations' $Year $TermCode @{} $User
            $same = @($requests | Where-Object { [string]$_.yyxx_id -ceq $RecordId -and [string]$_.shzt -in '1','2','3' })
            if (!$same.Count) { throw '学校未显示撤销申请。' }
        } else {
            $again = Get-JwglRegisteredModule $Menus $spec.Query $Year $TermCode @{} $User
            $same = @($again | Where-Object { [string]$_.$($spec.Key) -ceq $RecordId })
            if ($spec.Delete) {
                if ($same.Count) { throw '删除后仍存在原记录。' }
            } elseif ($same.Count -ne 1 -or [string]$same[0].shzt -notin $spec.Result) {
                throw '查询未确认操作后的状态。'
            } else { $summary.currentStatus = [string]$same[0].shzt }
        }
    } catch {
        throw '请求可能已生效，但无法确认最终状态。请重新查询该条记录后再决定是否重试。'
    }
    $summary.result = 'verified'
    return [pscustomobject]$summary
}
