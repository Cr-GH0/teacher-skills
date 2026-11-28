$ErrorActionPreference = "Stop"

$bundledPython = Join-Path $PSScriptRoot "runtime/python-win-x64/python.exe"
$runner = Join-Path $PSScriptRoot "chaoxing_teacher.py"
if (Test-Path -LiteralPath $bundledPython) {
    & $bundledPython -B -S $runner @args
    exit $LASTEXITCODE
}

$launcher = Get-Command py -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if ($launcher) {
    & $launcher.Source -3 -B -S $runner @args
    exit $LASTEXITCODE
}

$python = Get-Command python -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $python) {
    [Console]::Error.WriteLine('{"status":"error","message":"Python 3.11 or newer is required for this source checkout."}')
    exit 1
}
& $python.Source -B -S $runner @args
exit $LASTEXITCODE
