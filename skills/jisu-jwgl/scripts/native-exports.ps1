$script:JwglNativeExports = [ordered]@{
    'schedule' = @{Id='N2150'; Formats=@('.xls','.pdf')}
    'roster' = @{Id='N255005'; Formats=@('.xlsx')}
    'roster-classes' = @{Id='N255002'; Path='/xkcx/xsdmccx_dcList.html'; Formats=@('.xlsx')}
    'invigilation' = @{Id='N358125'; Path='/kwgl/jkcx_dcJsjkxxList.html'; Code='JW_N358125_JKCX'; Formats=@('.xlsx')}
    'attendance-statistics' = @{Id='N254305'; Path='/jxdmgl/jxdmqk_dcJxdmqkList.html'; Code='JW_N254305_JXDMQKCX'; Formats=@('.xlsx')}
    'competition-awards' = @{Id='N609100'; Path='/jxhjgl/jxhjgl_dcSqList.html'; Code='JW_N609200_XKJS'; Formats=@('.xlsx')}
    'student-competition-awards' = @{Id='N609200'; Path='/xkjsgl/xkjsgl_dcSqList.html'; Code='JW_N609200_XKJS'; Formats=@('.xlsx')}
    'class-grade-sheet' = @{Id='N305090'; Path='/cjcx/cjcx_dcListByJxb.html'; Code='JW_N305010_JSCXCJ'; Formats=@('.xlsx')}
}

function Test-JwglOriginalFile {
    param([byte[]]$Bytes, [string]$Extension)
    if (!$Bytes -or $Bytes.Length -lt 8) { return $false }
    switch ($Extension) {
        '.xls' { return [BitConverter]::ToString($Bytes,0,8) -eq 'D0-CF-11-E0-A1-B1-1A-E1' }
        '.pdf' { return [Text.Encoding]::ASCII.GetString($Bytes,0,5) -ceq '%PDF-' }
        '.xlsx' {
            if ([BitConverter]::ToString($Bytes,0,4) -ne '50-4B-03-04') { return $false }
            $stream = [IO.MemoryStream]::new($Bytes,$false)
            $zip = $null
            try {
                $zip = [IO.Compression.ZipArchive]::new($stream,[IO.Compression.ZipArchiveMode]::Read,$true)
                return $null -ne $zip.GetEntry('xl/workbook.xml') -and $null -ne $zip.GetEntry('[Content_Types].xml')
            } catch { return $false }
            finally { if ($zip) { $zip.Dispose() }; $stream.Dispose() }
        }
    }
    return $false
}

function Get-JwglScheduleExport {
    param([array]$Menus,[string]$Year,[string]$TermCode,[hashtable]$Filters,[string]$User,[string]$Extension)
    if (!$Year -or !$TermCode) { throw '课表原版导出需要 -Year 和 -Term。' }
    if (@($Filters.Keys | Where-Object { $_ -cne 'layout' }).Count -or
        ($Filters.layout -and $Filters.layout -cnotin 'table','list')) {
        throw '课表导出的 layout 使用 table（课表）或 list（清单）。'
    }
    $layout = if ($Filters.layout) { $Filters.layout } else { 'table' }
    $view = Get-JwglRegisteredModule $Menus 'schedule' $Year $TermCode @{} $User -FormOnly
    $data = Get-JwglJson '/jwglxt/kbcx/jskbcx_cxJsKb1.html?gnmkdm=N2150' $view.Form $view.Page.Uri
    if (!$data.jsxx.XM -or !$data.jsxx.XNMC -or [string]$data.jsxx.XQM -ne $TermCode -or
        ($data.xkkg -eq $false -or [string]$data.xkkg -eq '0')) {
        throw '无法确认所选学年学期的个人课表开放。'
    }
    $campuses = @($data.xqh_ids | Where-Object { $_ })
    if (!$campuses.Count -and $data.xqh_id) { $campuses = @($data.xqh_id) }
    if (!$campuses.Count) { throw '课程表没有可核对的校区。' }
    $institution = if ($view.Page.Html -match '(?is)<input\b[^>]*\bid="jskbysjjgxskz"[^>]*\bvalue="0"') {
        $data.jsxx.RKXY
    } else { $data.jsxx.JGMC }
    $form = @{
        xnm=$data.jsxx.XNM; xqm=$data.jsxx.XQM; xnmc=$data.jsxx.XNMC; xqmmc=$data.jsxx.XQMMC
        jgmc=$institution; xm=$data.jsxx.XM; kzlx='dy'; djsktkb='0'; xsewkbnr='0'; xsdm=''
    }
    foreach ($key in 'xnm','xqm','xnmc','xqmmc','jgmc','xm','djsktkb','xsewkbnr','xsdm') { $form["modelList[0].$key"]=$form[$key] }
    $form['modelList[0].xqh_id']=$campuses -join ','
    $form['modelList[0].ccdm']=''
    $flags = Get-JwglJson '/jwglxt/kbdy/bjkbdy_cxKbzdxsxx.html?gnmkdm=N2150' @{kbzl='jsgr';doType='query'} $view.Page.Uri
    foreach ($column in $flags) {
        if ($column.ZDM -match '^[a-zA-Z0-9_]+$') { $form['xszd.'+$column.ZDM]=([string]($column.SFXS -eq '1')).ToLowerInvariant() }
    }
    $printing = Get-JwglJson '/jwglxt/kbdy/bjkbdy_cxXnxqsfkz.html?gnmkdm=N2150' $form $view.Page.Uri
    if ([string]$printing -ne 'false') { throw '学校未确认该学期课表可导出。' }
    $path = if ($Extension -eq '.pdf') { "/kbcx/jskbcx_cxJsShcPdf.html?doType=$layout" }
        else { "/kbcx/jskbcx_cxDcExcelJskb.html?doType=$layout&bj=1" }
    return Invoke-JwglRequest (Get-JwglModulePath $path 'N2150') -Body $form -Referer $view.Page.Uri -Binary
}

function Save-JwglNativeExport {
    param([array]$Menus,[string]$Module,[string]$Year,[string]$Term,[string]$TermCode,[hashtable]$Filters,
        [string]$Class,[string]$RecordId,[string]$User,[string]$Path)
    if (!$script:JwglNativeExports.Contains($Module)) { throw '此业务未接入学校原版导出。请用 module-info 查看格式。' }
    $spec = $script:JwglNativeExports[$Module]
    $extension = [IO.Path]::GetExtension($Path).ToLowerInvariant()
    if ($extension -notin $spec.Formats) { throw "此业务的原版格式为 $($spec.Formats -join ' 或 ')。" }
    if ($Module -eq 'schedule') {
        $result = Get-JwglScheduleExport $Menus $Year $TermCode $Filters $User $extension
    } else {
        $menu = Find-JwglMenu $Menus $spec.Id
        switch ($Module) {
            'roster' {
                if (!$Class -or !$Year -or !$Term -or $Filters.Count) { throw '原版点名册须指定学年、学期和 -Class。' }
                $classes = @(Get-JwglClasses -Year $Year -Term $Term -TermCode $TermCode |
                    Where-Object { $_.Summary.teachingClass -ceq $Class -or $_.Summary.className -ceq $Class })
                if ($classes.Count -ne 1 -or !$classes[0].Details.JXB_ID -or $classes[0].Summary.count -lt 1) {
                    throw '当前教师名单中没有唯一匹配且有人数的教学班。'
                }
                $row = $classes[0]
                $page = Get-JwglModulePage $menu
                $form = @{ xnm=$row.Details.XNM; xqm=$row.Details.XQM; jxb_id=$row.Details.JXB_ID; zds='XM,XH,BJ' }
                $endpoint = '/xsxkjk/xsxkcx_dcList.html'
            }
            'class-grade-sheet' {
                if (!$RecordId -or !$Year -or !$TermCode -or $Filters.Count) { throw '原版班级成绩表须指定学年学期和 -RecordId。' }
                $available = Get-JwglRegisteredModule $Menus 'class-grade-list' $Year $TermCode @{} $User
                $hits = @($available | Where-Object { [string]$_.jxb_id -ceq $RecordId })
                if ($hits.Count -ne 1) { throw '班级成绩查询结果没有唯一匹配的记录。' }
                $page = Get-JwglModulePage $menu
                $form = @{jxb_id=$RecordId}
                $endpoint = $spec.Path
            }
            default {
                $view = Get-JwglRegisteredModule $Menus $Module $Year $TermCode $Filters $User -FormOnly
                $page = $view.Page
                $form = $view.Form
                $endpoint = $spec.Path
            }
        }
        $code = $spec.Code
        if (!$code) {
            $code = [regex]::Match($page.Html,'(?is)<input\b[^>]*\bid="dcclbh"[^>]*\bvalue="([^"]+)"').Groups[1].Value
        }
        if ($code -notmatch '^[A-Z0-9_]+$') { throw '无法核对学校原版导出的处理编号。' }
        $form.dcclbh=$code
        $result = Invoke-JwglRequest (Get-JwglModulePath $endpoint $spec.Id) -Body $form -Referer $page.Uri -Binary
    }
    if ($result.StatusCode -ne 200 -or !(Test-JwglOriginalFile $result.Bytes $extension)) {
        $tip = if ($result.Bytes.Length -lt 2048) { [Text.Encoding]::UTF8.GetString($result.Bytes) } else { '' }
        if ($tip -match '没有访问权限|无权限') { throw '学校返回「没有访问权限」。' }
        throw '学校没有返回所选格式的原版文件。请核对业务权限、学期和数据范围。'
    }
    Write-JwglFile $Path $result.Bytes
    [pscustomobject]@{module=$Module;output=$Path;bytes=$result.Bytes.Length;source='school'}
}
