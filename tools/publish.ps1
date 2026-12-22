[CmdletBinding()]
param(
    [ValidateSet('x64', 'arm64')][string[]] $Architecture = @('x64', 'arm64'),
    [string] $Version = '0.1.0'
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = Split-Path $PSScriptRoot -Parent
$release = & "$PSScriptRoot\get-release-version.ps1" -Version $Version
$originalPath = $env:PATH
$installerTools = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer"
if (Test-Path (Join-Path $installerTools 'vswhere.exe')) { $env:PATH = "$installerTools;$env:PATH" }
Push-Location $root
try {
    foreach ($arch in $Architecture) {
        $rid = "win-$arch"
        $output = Join-Path $root "artifacts\payload\$rid"
        $symbols = Join-Path $root "artifacts\symbols\$rid"
        foreach ($directory in @($output, $symbols)) {
            if (Test-Path -LiteralPath $directory) { Remove-Item -LiteralPath $directory -Recurse -Force }
        }
        dotnet publish src\CameraLightTray.App\CameraLightTray.App.csproj -c Release -r $rid -o $output --nologo -v:minimal `
            "-p:Version=$Version" "-p:FileVersion=$($release.PackageVersion)"
        if ($LASTEXITCODE -ne 0) { throw "Native AOT publish failed for $rid." }
        $exe = Join-Path $output 'CameraLightTray.exe'
        $bytes = [System.IO.File]::ReadAllBytes($exe)
        $peOffset = [BitConverter]::ToInt32($bytes, 0x3c)
        $machine = [BitConverter]::ToUInt16($bytes, $peOffset + 4)
        $expected = if ($arch -eq 'x64') { 0x8664 } else { 0xAA64 }
        if ($machine -ne $expected) { throw "Unexpected PE architecture for $rid." }
        # The CLR runtime header must be empty in a native executable.
        $clrRva = [BitConverter]::ToUInt32($bytes, $peOffset + 24 + 112 + (14 * 8))
        if ($clrRva -ne 0) { throw "$rid still contains a CLR runtime header." }
        foreach ($required in @('CameraLightTray.pri', 'Reactor.pri', 'Reactor\Hosting\ReactorApplication.xbf',
            'Assets\AppIcon.ico', 'Assets\TrayLight.ico', 'Assets\TrayDark.ico', 'Microsoft.WindowsAppRuntime.Bootstrap.dll')) {
            if (-not (Test-Path (Join-Path $output $required))) { throw "Missing application resource: $required" }
        }
        # The shared Windows App Runtime supplies these; bundling them would defeat the framework dependency.
        foreach ($bundled in @('Microsoft.UI.Xaml.dll', 'DWriteCore.dll', 'Microsoft.WindowsAppRuntime.dll',
            'Microsoft.UI.Xaml\Themes\generic.xbf', 'Microsoft.UI.Xaml\Themes\themeresources.xbf')) {
            if (Test-Path (Join-Path $output $bundled)) { throw "Payload must use the shared Windows App Runtime, not bundle $bundled." }
        }
        $unwanted = @(Get-ChildItem -LiteralPath $output -File | Where-Object {
            $_.Name -match '^(onnxruntime.*|DirectML|Microsoft\.Windows\.(AI|Search|Widgets).*|Microsoft\.Asg\.SemanticIndex.*)\.dll$'
        })
        if ($unwanted.Count) { throw "Unexpected optional SDK payload: $($unwanted.Name -join ', ')." }
        Copy-Item -LiteralPath (Join-Path $root 'LICENSE') -Destination (Join-Path $output 'LICENSE.txt') -Force
        $assets = Get-Content (Join-Path $root 'artifacts\obj\CameraLightTray.App\project.assets.json') -Raw | ConvertFrom-Json
        $unwantedPackages = @($assets.libraries.PSObject.Properties.Name | Where-Object {
            $_ -match '^Microsoft\.WindowsAppSDK(/|\.(AI|ML|Search|Widgets)/)'
        })
        if ($unwantedPackages.Count) {
            throw "The slim build must not reference optional SDK packages: $($unwantedPackages -join ', ')"
        }
        foreach ($library in $assets.libraries.PSObject.Properties) {
            if ($library.Value.type -ne 'package') { continue }
            $package = $null
            foreach ($folder in $assets.packageFolders.PSObject.Properties.Name) {
                $candidate = Join-Path $folder ($library.Value.path.Replace('/', '\'))
                if (Test-Path -LiteralPath $candidate) { $package = $candidate; break }
            }
            if (-not $package) { throw "Resolved package directory missing: $($library.Name)" }
            $notices = Get-ChildItem -LiteralPath $package -File |
                Where-Object { $_.Name -match '^(LICENSE|LICENCE|NOTICE|THIRD.PARTY)' -or $_.Extension -eq '.nuspec' }
            if ($notices) {
                $destination = Join-Path $output ('licenses\' + $library.Name.Replace('/', '-'))
                New-Item -ItemType Directory -Path $destination -Force | Out-Null
                $notices | Copy-Item -Destination $destination -Force
            }
        }
        New-Item -ItemType Directory -Path $symbols -Force | Out-Null
        Get-ChildItem -LiteralPath $output -File -Filter '*.pdb' | Move-Item -Destination $symbols -Force
        Get-FileHash $exe -Algorithm SHA256 | Select-Object Path, Hash
        $payloadBytes = (Get-ChildItem -LiteralPath $output -Recurse -File | Measure-Object Length -Sum).Sum
        Write-Output ("Framework-dependent payload ($rid): $output ({0:N2} MiB); debug symbols: $symbols" -f ($payloadBytes / 1MB))
    }
}
finally { Pop-Location; $env:PATH = $originalPath }
