function ConvertTo-JwglScore {
    param([string]$Text)
    $value = 0d
    if ($Text -cnotmatch '^\d{1,3}(\.\d{1,4})?$' -or
        ![decimal]::TryParse($Text, [Globalization.NumberStyles]::AllowDecimalPoint, [cultureinfo]::InvariantCulture, [ref]$value) -or
        $value -lt 0 -or $value -gt 100) { throw '成绩必须是 0 至 100 之间的数字，空值和文字须先处理。' }
    return $value
}

function ConvertTo-JwglDraftRows {
    param([object[]]$Entries)
    if (!$Entries.Count) { throw '成绩文件中没有记录。' }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    for ($i = 0; $i -lt $Entries.Count; $i++) {
        $entry = $Entries[$i]
        $id = ([string]$entry.student).Trim()
        $name = ([string]$entry.name).Trim()
        $component = ([string]$entry.component).Trim()
        if (!$id -or !$name -or !$component -or ($id + $name + $component) -match '[\x00-\x1f]') {
            throw "第 $($i + 1) 条记录缺少学号、姓名或分项。"
        }
        if (!$seen.Add($id + [char]0 + $component)) { throw "第 $($i + 1) 条记录的学号和分项重复。" }
        $score = ConvertTo-JwglScore ([string]$entry.score)
        $row = [ordered]@{ student=$id; name=$name; component=$component; score=$score.ToString([cultureinfo]::InvariantCulture) }
        $expected = ([string]$entry.expectedScore).Trim()
        if ($expected.Length) {
            $row.expectedScore = (ConvertTo-JwglScore $expected).ToString([cultureinfo]::InvariantCulture)
        }
        [pscustomobject]$row
    }
}

function Save-JwglDraft {
    param([string]$Source, [string]$Path, [string]$Year, [string]$Term, [string]$Class)
    if (!$Class.StartsWith("($Year-$Term)-", [StringComparison]::Ordinal)) {
        throw '成绩草稿须指定包含学年学期的完整教学班名称。'
    }
    $inputRows = @(Import-Csv -LiteralPath $Source -Encoding utf8)
    $header = @($inputRows[0].PSObject.Properties.Name) -join ','
    if (!$inputRows.Count -or $header -cnotin '学号,姓名,分项,成绩','学号,姓名,分项,成绩,原成绩') {
        throw 'CSV 表头为 学号,姓名,分项,成绩，可选末列为 原成绩。文件须有成绩记录。'
    }
    $entries = @($inputRows | ForEach-Object {
        [pscustomobject]@{ student=$_.学号; name=$_.姓名; component=$_.分项; score=$_.成绩; expectedScore=$_.原成绩 }
    })
    $grades = @(ConvertTo-JwglDraftRows $entries)
    $version = if ($header.EndsWith(',原成绩')) { 2 } else { 1 }
    $draft = [ordered]@{ version=$version; year=$Year; term=$Term; teachingClass=$Class; entries=$grades }
    Write-JwglFile $Path ([Text.Encoding]::UTF8.GetBytes(($draft | ConvertTo-Json -Depth 5)))
    [pscustomobject]@{ output=$Path; teachingClass=$Class; entries=$grades.Count }
}

function Read-JwglDraft {
    param([string]$Path)
    $draft = Get-Content -LiteralPath $Path -Raw -Encoding utf8 | ConvertFrom-Json -Depth 8
    if ($draft.version -notin 1,2 -or [string]$draft.year -notmatch '^\d{4}-\d{4}$' -or
        [string]$draft.term -notmatch '^[123]$' -or
        !([string]$draft.teachingClass).StartsWith("($($draft.year)-$($draft.term))-", [StringComparison]::Ordinal)) {
        throw '成绩草稿缺少有效的学年学期或完整教学班名称。请重新生成草稿。'
    }
    $draft.entries = @(ConvertTo-JwglDraftRows $draft.entries)
    return $draft
}
