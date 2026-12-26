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
    # Import-Csv silently drops excess fields. Parse the CSV records before binding columns.
    $sourcePath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Source)
    $reader = [Microsoft.VisualBasic.FileIO.TextFieldParser]::new($sourcePath, [Text.UTF8Encoding]::new($false, $true), $true)
    try {
        $reader.SetDelimiters(',')
        $reader.HasFieldsEnclosedInQuotes = $true
        $header = $reader.ReadFields()
        if ($header.Count -notin 4,5 -or $header[0] -cne '学号' -or $header[1] -cne '姓名' -or
            $header[2] -cne '分项' -or $header[3] -cne '成绩' -or ($header.Count -eq 5 -and $header[4] -cne '原成绩')) {
            throw 'CSV 表头为 学号,姓名,分项,成绩，可选末列为 原成绩。文件须有成绩记录。'
        }
        $entries = @(while (!$reader.EndOfData) {
            $line = $reader.LineNumber
            $fields = $reader.ReadFields()
            if ($fields.Count -ne $header.Count) {
                throw "CSV 第 $line 行有 $($fields.Count) 列，与表头 $($header.Count) 列不符。"
            }
            [pscustomobject]@{ student=$fields[0]; name=$fields[1]; component=$fields[2]
                score=$fields[3]; expectedScore=$(if ($fields.Count -eq 5) { $fields[4] } else { '' }) }
        })
    } catch [Microsoft.VisualBasic.FileIO.MalformedLineException] {
        throw "CSV 第 $($reader.ErrorLineNumber) 行引号或字段格式错误。"
    } finally { $reader.Dispose() }
    $grades = @(ConvertTo-JwglDraftRows $entries)
    $version = if ($header.Count -eq 5) { 2 } else { 1 }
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
