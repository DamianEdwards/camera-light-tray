[CmdletBinding()]
param(
    [string] $Version = '0.1.0',
    [string] $IdentityName = 'CameraLightTray.Development',
    [string] $Publisher = 'CN=CameraLightTray Development',
    [string] $PublisherDisplayName = 'Camera Light Tray',
    [ValidateSet('x64', 'arm64')][string[]] $Architecture = @('x64', 'arm64'),
    [switch] $SkipPublish
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = Split-Path $PSScriptRoot -Parent
$release = & "$PSScriptRoot\get-release-version.ps1" -Version $Version
if ($IdentityName -notmatch '\A[A-Za-z0-9.-]{3,50}\z' -or $IdentityName -match '^(Microsoft|Windows)\.') {
    throw 'Supply a valid MSIX identity Name (3-50 letters, digits, periods or hyphens).'
}
if ([string]::IsNullOrWhiteSpace($Publisher) -or [string]::IsNullOrWhiteSpace($PublisherDisplayName)) {
    throw 'Publisher and PublisherDisplayName are required.'
}
$makeappx = & "$PSScriptRoot\get-windows-sdk-tool.ps1" -Name makeappx.exe
if (-not $SkipPublish) { & "$PSScriptRoot\publish.ps1" -Version $Version -Architecture $Architecture }
$packageRoot = Join-Path $root 'artifacts\msix'
$bundleRoot = Join-Path $root 'artifacts\release'
foreach ($directory in @($packageRoot, $bundleRoot)) {
    if (Test-Path -LiteralPath $directory) { Remove-Item -LiteralPath $directory -Recurse -Force }
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
}
$packages = Join-Path $packageRoot 'packages'
New-Item -ItemType Directory -Path $packages -Force | Out-Null
foreach ($architectureName in $Architecture) {
    $payload = Join-Path $root "artifacts\payload\win-$architectureName"
    $exe = Join-Path $payload 'CameraLightTray.exe'
    if (-not (Test-Path -LiteralPath $exe)) { throw "Missing published payload: $exe" }
    if ((Get-Item -LiteralPath $exe).VersionInfo.FileVersion -ne $release.PackageVersion) {
        throw "Payload version does not match $($release.PackageVersion). Publish before packaging."
    }
    $layout = Join-Path $packageRoot $architectureName
    New-Item -ItemType Directory -Path $layout -Force | Out-Null
    Get-ChildItem -LiteralPath $payload | Copy-Item -Destination $layout -Recurse
    Copy-Item -Path (Join-Path $root 'packaging\Assets\*') -Destination (Join-Path $layout 'Assets')
    [xml]$manifest = Get-Content -LiteralPath (Join-Path $root 'packaging\AppxManifest.xml') -Raw
    $manifest.Package.Identity.Name = $IdentityName
    $manifest.Package.Identity.Publisher = $Publisher
    $manifest.Package.Identity.Version = $release.PackageVersion
    $manifest.Package.Identity.ProcessorArchitecture = $architectureName
    $manifest.Package.Properties.PublisherDisplayName = $PublisherDisplayName
    $runtime = & "$PSScriptRoot\get-windows-app-runtime.ps1" -Architecture $architectureName
    $dependency = $manifest.CreateElement('PackageDependency', $manifest.DocumentElement.NamespaceURI)
    $dependency.SetAttribute('Name', $runtime.Name)
    $dependency.SetAttribute('Publisher', $runtime.Publisher)
    $dependency.SetAttribute('MinVersion', $runtime.MinVersion)
    [void]$manifest.Package.Dependencies.AppendChild($dependency)
    $manifest.Save((Join-Path $layout 'AppxManifest.xml'))
    & "$PSScriptRoot\new-package-resources.ps1" -Layout $layout
    $package = Join-Path $packages "CameraLightTray-$Version-$architectureName.msix"
    & $makeappx pack /d $layout /p $package /o | Select-Object -Last 5
    if ($LASTEXITCODE -ne 0) { throw "MSIX validation/packaging failed for $architectureName." }
}
$bundle = Join-Path $bundleRoot "CameraLightTray-$Version.msixbundle"
& $makeappx bundle /d $packages /p $bundle /bv $release.PackageVersion /o | Select-Object -Last 5
if ($LASTEXITCODE -ne 0) { throw 'MSIX bundle creation failed.' }
$symbolDirectories = @($Architecture | ForEach-Object { Join-Path $root "artifacts\symbols\win-$_" })
Compress-Archive -Path $symbolDirectories -DestinationPath (Join-Path $bundleRoot "CameraLightTray-$Version-symbols.zip")
& "$PSScriptRoot\test-package.ps1" -Bundle $bundle -Version $Version -IdentityName $IdentityName -Publisher $Publisher `
    -PublisherDisplayName $PublisherDisplayName -Architecture $Architecture
Write-Output "Unsigned bundle (sign before distribution): $bundle"
