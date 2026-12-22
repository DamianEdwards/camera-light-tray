[CmdletBinding()]
param([Parameter(Mandatory)] [string] $Executable)
$ErrorActionPreference = 'Stop'
$executablePath = (Resolve-Path -LiteralPath $Executable).Path
$directory = Join-Path (Get-Location) ('artifacts\smoke-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $directory -Force | Out-Null
$process = Start-Process -FilePath $executablePath -ArgumentList @('--isolated', '--smoke-test', '--data-dir', "`"$directory`"") -PassThru
if (-not $process.WaitForExit(45000)) {
    Stop-Process -Id $process.Id
    throw "Synthetic UI smoke timed out. Diagnostics: $directory"
}
& "$PSScriptRoot\assert-smoke-result.ps1" -Directory $directory -ExitCode $process.ExitCode
