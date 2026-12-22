# Registers the unsigned development layout, launches the packaged app through shell activation and removes the
# registration. Needs Developer Mode and the shared Windows App Runtime (tools\get-windows-app-runtime.ps1).
param(
    [string] $Layout = "$PSScriptRoot\..\artifacts\msix\x64"
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$layoutPath = (Resolve-Path -LiteralPath $Layout).Path
$manifestPath = Join-Path $layoutPath 'AppxManifest.xml'
[xml]$manifest = Get-Content -LiteralPath $manifestPath -Raw
$identity = 'CameraLightTray.Development'
if ($manifest.Package.Identity.Name -cne $identity) { throw 'Only the development package may be registered by this test.' }
if (Get-AppxPackage -Name $identity) { throw 'A development package is already registered. This test never replaces existing registrations.' }
$activationScript = Join-Path $PSScriptRoot 'activate-package-smoke.ps1'
$assertScript = Join-Path $PSScriptRoot 'assert-smoke-result.ps1'
$powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$executable = Join-Path $layoutPath 'CameraLightTray.exe'
$directory = Join-Path ([IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\artifacts'))) ('package-smoke-' + [Guid]::NewGuid().ToString('N'))
if ($directory -match '\s') { throw 'The package smoke diagnostics path must not contain whitespace.' }
New-Item -ItemType Directory -Path $directory -Force | Out-Null
$registered = $false
$activation = $null
$process = $null
try {
    Add-AppxPackage -Register $manifestPath
    $registered = $true
    $package = Get-AppxPackage -Name $identity
    if (-not $package) { throw 'Registration did not produce a development package.' }
    $activationPid = Join-Path $directory 'activation-pid.txt'
    $activationOutput = Join-Path $directory 'activation.log'
    $activationError = Join-Path $directory 'activation-error.log'
    # A separate process keeps a blocked COM activation cancellable.
    $activation = Start-Process -FilePath $powershell -ArgumentList @(
        '-NoProfile', '-NonInteractive', '-STA', '-File', "`"$activationScript`"",
        '-ApplicationId', "`"$($package.PackageFamilyName)!App`"",
        '-AppArguments', "`"--isolated --smoke-test --data-dir $directory`"", '-ProcessIdPath', "`"$activationPid`""
    ) -RedirectStandardOutput $activationOutput -RedirectStandardError $activationError -PassThru
    $null = $activation.Handle
    if (-not $activation.WaitForExit(30000)) { throw 'Packaged activation timed out after 30 seconds.' }
    foreach ($log in @($activationOutput, $activationError)) {
        if (Test-Path -LiteralPath $log) { $content = Get-Content -LiteralPath $log -Raw; if ($content) { Write-Output $content } }
    }
    if ($activation.ExitCode -ne 0) { throw "Packaged activation failed. Exit code: $($activation.ExitCode)" }
    [uint32]$processId = 0
    if (-not (Test-Path -LiteralPath $activationPid) -or
        -not [uint32]::TryParse((Get-Content -LiteralPath $activationPid -Raw), [ref]$processId) -or $processId -eq 0) {
        throw 'Packaged activation returned no valid process ID.'
    }
    $process = Get-Process -Id $processId
    # Retaining the handle keeps ExitCode available after a fast exit.
    $null = $process.Handle
    if (-not $process.WaitForExit(60000)) { throw "Packaged smoke test timed out. Diagnostics: $directory" }
    & $assertScript -Directory $directory -ExitCode $process.ExitCode
    Write-Output 'PASS: packaged activation under identity with package-local data, disabled startup task and package enumeration.'
}
finally {
    if ($null -ne $process) {
        if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force }
        $process.Dispose()
    }
    if ($null -ne $activation) {
        if (-not $activation.HasExited) { Stop-Process -Id $activation.Id -Force }
        $activation.Dispose()
    }
    if ($null -eq $process) {
        # Activation can launch the app without returning its process ID; this layout belongs only to this registration.
        foreach ($orphan in @(Get-Process | Where-Object { $_.ProcessName -eq 'CameraLightTray' -and $_.Path -eq $executable })) {
            try { if (-not $orphan.HasExited) { Stop-Process -Id $orphan.Id -Force } } finally { $orphan.Dispose() }
        }
    }
    if ($registered) {
        $package = Get-AppxPackage -Name $identity
        if ($package -and $package.InstallLocation -eq $layoutPath) {
            Remove-AppxPackage -Package $package.PackageFullName
            if (Get-AppxPackage -Name $identity) { throw 'Development package cleanup failed.' }
        } else { throw 'Development registration changed; refusing to remove a different package.' }
    }
}
