param([Parameter(Mandatory)][string] $Directory, [int] $ExitCode = 0)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$result = Join-Path $Directory 'smoke-result.txt'
if (-not (Test-Path -LiteralPath $result)) {
    throw "No UI smoke result (exit $ExitCode); check the shared Windows App Runtime prerequisite. Diagnostics: $Directory"
}
Get-Content -LiteralPath $result
if ($ExitCode -ne 0 -or (Get-Content -LiteralPath $result -Raw) -notlike 'PASS:*') { throw 'Synthetic UI smoke failed.' }
$logs = @(Get-ChildItem -LiteralPath (Join-Path $Directory 'logs') -File -Filter 'camera-light-tray-*.log')
if (-not $logs.Count) { throw 'Native UI did not persist diagnostic logs.' }
$text = ($logs | ForEach-Object { Get-Content -LiteralPath $_.FullName -Raw }) -join "`n"
foreach ($required in @('Application starting', 'Activity transition', 'Light write requested', 'Session stopped', 'Application stopped')) {
    if (-not $text.Contains($required)) { throw "Native diagnostic log missing: $required" }
}
