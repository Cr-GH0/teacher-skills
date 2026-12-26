function Get-JwglVenueField {
    param([string]$Html,[string]$Id)
    $tag = [regex]::Match($Html, '(?is)<input\b[^>]*\bid="' + [regex]::Escape($Id) + '"[^>]*>').Value
    return [Net.WebUtility]::HtmlDecode([regex]::Match($tag,'\bvalue="([^"]*)"').Groups[1].Value)
}

function Submit-JwglVenueBooking {
    param([array]$Menus,[string]$RecordId,[string]$Year,[string]$TermCode,[hashtable]$Filters,
        [string]$Reason,[string]$User,[switch]$Apply)
    if (!$Year -or !$TermCode -or $RecordId -cnotmatch '^[a-zA-Z0-9_-]{1,128}$' -or
        [string]::IsNullOrWhiteSpace($Reason) -or $Reason.Length -gt 1000) {
        throw '须提供学年学期、查询结果中的场地 cd_id 和 -Reason。'
    }
    if (@($Filters.Keys | Where-Object { $_ -cnotin 'week','weekday','period','campus','category','type','phone','people' }).Count -or
        [string]$Filters.category -notin '01','02','03' -or [string]$Filters.type -notin '教学类','活动类','计算机机房类' -or
        [string]$Filters.phone -notmatch '^[0-9+() -]{6,30}$' -or [string]$Filters.people -notmatch '^[1-9]\d{0,4}$') {
        throw '预约须提供 week、weekday、period、category、type、phone 和 people。'
    }
    $params = @{week=[string]$Filters.week;weekday=[string]$Filters.weekday;period=[string]$Filters.period;cdjylx=[string]$Filters.type}
    if ($Filters.campus) { $params.xqh_id = [string]$Filters.campus }
    $available = Get-JwglRegisteredModule $Menus 'venue-availability' $Year $TermCode $params $User
    $match = @($available | Where-Object { $_.cd_id -ceq $RecordId -and [string]$_.sfkjy -ne '0' })
    if ($match.Count -ne 1 -or !$match[0].xqh_id) { throw '无法确认所选场地在这个时段可预约。' }
    $room = $match[0]
    if ($Filters.campus -and [string]$room.xqh_id -cne [string]$Filters.campus) { throw '返回场地校区不符。' }
    $view = Get-JwglModulePage (Find-JwglMenu $Menus 'N211205')
    $url = '/jwglxt/cdjy/cdjy_cxKxcdlb.html?ymly=cdjysq&gnmkdm=N211205'
    $child = Invoke-JwglRequest $url -Referer $view.Uri
    $html = $child.Content
    $employee = Get-JwglVenueField $html 'syr'
    $employeeName = Get-JwglVenueField $html 'syrxm'
    if ($child.StatusCode -ne 200 -or !$employee -or !$employeeName -or
        (Get-JwglVenueField $html 'cdyysqkz') -ne '0' -or (Get-JwglVenueField $html 'ksssfbt') -eq '1' -or
        $html -match '(?is)cdyysqxzjbrysh\s*=\s*(?:\$\.founded\()?[''"]?1') {
        throw '该预约需要选经办人、填写特殊字段或超出普通流程。'
    }
    $yearCode = $Year.Substring(0,4)
    $open = Get-JwglJson '/jwglxt/cdjy/cdjy_cxSfkfyuy.html?gnmkdm=N211205' @{xnm=$yearCode;xqm=$TermCode} $url
    $workflow = Get-JwglJson '/jwglxt/query/query_cxSpYwdmExist.html?gnmkdm=N211205' @{ywdm='CDYY'} $url
    $attachment = Get-JwglJson '/jwglxt/cdjy/cdjy_cxFjsfbt.html?gnmkdm=N211205' @{cdjylx=$Filters.type} $url
    if ([string]$open -ne '1' -or !$workflow -or [string]$workflow -eq '0') { throw '学期预约或审批流程未开放。' }
    if ([string]$attachment -ne '0') { throw '本场地类型要求附件，或无法确认附件规则。' }
    $form = @{
        xzfs='0'; syr_id=$employee; jsxm=$employeeName; lxdh=$Filters.phone; jyly=$Reason.Trim(); yylbdm=$Filters.category
        'cdyyModel.sqzt'='1'; 'cdyyModel.jyfs'='0'; 'cdyyModel.xnm'=$yearCode; 'cdyyModel.xqm'=$TermCode
        'cdyyModel.zcd'=(1L -shl ([int]$Filters.week - 1)); 'cdyyModel.xqj'=$Filters.weekday
        'cdyyModel.jcd'=(1L -shl ([int]$Filters.period - 1)); 'cdyyModel.xqh_id'=$room.xqh_id; 'cdyyModel.cdList[0]'=$RecordId
        'cdyyModel.jyly'=$Reason.Trim(); 'cdyyModel.yylbdm'=$Filters.category; 'cdyyModel.lxdh'=$Filters.phone
        'cdyyModel.yyrs'=$Filters.people; 'cdyyModel.cdjylx'=$Filters.type; 'cdyyModel.sfsysb'='0'
    }
    $summary = [ordered]@{operation='venue-book-request'; room=$room.cdmc; recordId=$RecordId;
        week=[int]$Filters.week; weekday=[int]$Filters.weekday; period=[int]$Filters.period; result='preview'}
    if (!$Apply) { return [pscustomobject]$summary }
    $existing = Get-JwglRegisteredModule $Menus 'venue-bookings' $Year $TermCode @{} $User
    $known = @($existing | ForEach-Object yyxx_id)
    try {
        $reply = Invoke-JwglRequest '/jwglxt/cdjy/cdjy_tjKxcd.html?gnmkdm=N211205' -Body $form -Referer $url -Multipart
        if ($reply.StatusCode -ne 200 -or $reply.Content -notmatch '成功' -or $reply.Content -match '失败|不成功|未成功') {
            throw '学校未确认预约申请成功。'
        }
        $receiptId = ''
        if ($reply.Content.TrimStart().StartsWith('{')) {
            $receipt = ConvertFrom-Json -InputObject $reply.Content -ErrorAction Stop
            if ($receipt.success -eq $false) { throw '申请未获确认。' }
            $receiptId = [string]$receipt.yyxx_id
            if (!$receiptId) { $receiptId = [string]$receipt.data.yyxx_id }
        }
        $again = Get-JwglRegisteredModule $Menus 'venue-bookings' $Year $TermCode @{} $User
        $new = @($again | Where-Object { $_.yyxx_id -and $_.yyxx_id -cnotin $known -and
            (!$receiptId -or [string]$_.yyxx_id -ceq $receiptId) -and
            [string]$_.cd_id -ceq $RecordId -and [string]$_.xqh_id -ceq [string]$room.xqh_id -and
            [string]$_.zcd -ceq [string]$form['cdyyModel.zcd'] -and
            [string]$_.xqj -ceq [string]$form['cdyyModel.xqj'] -and
            [string]$_.jcd -ceq [string]$form['cdyyModel.jcd'] -and
            [string]$_.jyly -ceq $Reason.Trim() })
        if ($new.Count -ne 1) { throw '无法读回唯一匹配的新预约申请。' }
        $summary.requestId = [string]$new[0].yyxx_id
    } catch { throw '预约请求可能已发出，但无法确认最终状态。请先查询预约记录。' }
    $summary.result='verified'
    return [pscustomobject]$summary
}
