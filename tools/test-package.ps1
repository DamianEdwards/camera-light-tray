param(
    [Parameter(Mandatory)][string] $Bundle,
    [Parameter(Mandatory)][string] $Version,
    [Parameter(Mandatory)][string] $IdentityName,
    [Parameter(Mandatory)][string] $Publisher,
    [string] $PublisherDisplayName,
    [ValidateSet('x64', 'arm64')][string[]] $Architecture = @('x64', 'arm64'),
    [switch] $RequireSigned,
    [string] $RuntimeAssetsPath = "$PSScriptRoot\..\artifacts\obj\CameraLightTray.App\project.assets.json"
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Add-Type -AssemblyName System.IO.Compression.FileSystem
$expected = & "$PSScriptRoot\get-release-version.ps1" -Version $Version
$bundlePath = (Resolve-Path -LiteralPath $Bundle).Path
if ($RequireSigned) {
    $signtool = & "$PSScriptRoot\get-windows-sdk-tool.ps1" -Name signtool.exe
    & $signtool verify /pa /all /v $bundlePath
    if ($LASTEXITCODE -ne 0) { throw 'Bundle signature verification failed.' }
}
function Read-ZipText($Archive, [string]$Name) {
    $entry = $Archive.GetEntry($Name)
    if ($null -eq $entry) { throw "Missing package entry: $Name" }
    $reader = [IO.StreamReader]::new($entry.Open())
    try { $reader.ReadToEnd() } finally { $reader.Dispose() }
}
function Assert-Identity($Identity) {
    if ($Identity.Name -cne $IdentityName -or $Identity.Publisher -cne $Publisher -or
        $Identity.Version -ne $expected.PackageVersion) { throw 'Unexpected package identity or version.' }
}
$archive = [IO.Compression.ZipFile]::OpenRead($bundlePath)
try {
    [xml]$bundleManifest = Read-ZipText $archive 'AppxMetadata/AppxBundleManifest.xml'
    Assert-Identity $bundleManifest.Bundle.Identity
    $packages = @($bundleManifest.Bundle.Packages.Package)
    if ((($packages.Architecture | Sort-Object) -join ',') -ne (($Architecture | Sort-Object) -join ',')) {
        throw "The bundle must contain exactly these application packages: $($Architecture -join ', ')."
    }
    foreach ($package in $packages) {
        $entry = $archive.GetEntry($package.FileName)
        if ($null -eq $entry) { throw 'Bundle payload is missing.' }
        $stream = [IO.MemoryStream]::new()
        $source = $entry.Open()
        try { $source.CopyTo($stream) } finally { $source.Dispose() }
        $stream.Position = 0
        $app = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Read)
        try {
            [xml]$manifest = Read-ZipText $app 'AppxManifest.xml'
            Assert-Identity $manifest.Package.Identity
            if ($PublisherDisplayName -and $manifest.Package.Properties.PublisherDisplayName -cne $PublisherDisplayName) {
                throw 'Unexpected publisher display name.'
            }
            if ($manifest.Package.Identity.ProcessorArchitecture -ne $package.Architecture) { throw 'Architecture mismatch.' }
            $ns = [Xml.XmlNamespaceManager]::new($manifest.NameTable)
            $ns.AddNamespace('f', 'http://schemas.microsoft.com/appx/manifest/foundation/windows10')
            $ns.AddNamespace('d', 'http://schemas.microsoft.com/appx/manifest/desktop/windows10')
            $ns.AddNamespace('u10', 'http://schemas.microsoft.com/appx/manifest/uap/windows10/10')
            $ns.AddNamespace('r', 'http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities')
            $runtime = & "$PSScriptRoot\get-windows-app-runtime.ps1" -Architecture $package.Architecture -AssetsPath $RuntimeAssetsPath
            $dependencies = @($manifest.SelectNodes('//f:Dependencies/f:PackageDependency', $ns))
            if ($dependencies.Count -ne 1 -or $dependencies[0].Name -cne $runtime.Name -or
                $dependencies[0].Publisher -cne $runtime.Publisher -or
                $dependencies[0].MinVersion -cne $runtime.MinVersion -or
                $dependencies[0].GetAttribute('ProcessorArchitecture') -cnotin @('', $runtime.Architecture)) {
                throw 'Packages must declare exactly the resolved Windows App Runtime framework dependency.'
            }
            foreach ($name in @('Microsoft.UI.Xaml.dll', 'DWriteCore.dll', 'Microsoft.WindowsAppRuntime.dll',
                'Microsoft.UI.Xaml/Themes/generic.xbf', 'Microsoft.UI.Xaml/Themes/themeresources.xbf')) {
                if ($name -in $app.Entries.FullName) { throw "Packages must not bundle Windows App Runtime payload: $name" }
            }
            $startup = $manifest.SelectSingleNode('//d:StartupTask', $ns)
            if ($null -eq $startup -or $startup.TaskId -ne 'CameraLightTrayStartup' -or $startup.Enabled -ne 'false' -or
                $startup.ParentNode.GetAttribute('Parameters', $ns.LookupNamespace('u10')) -ne '--startup') {
                throw 'Startup must be opt-in and launch with --startup.'
            }
            $application = $manifest.SelectSingleNode('//f:Application', $ns)
            if ($application.Executable -ne 'CameraLightTray.exe' -or
                $application.GetAttribute('TrustLevel', $ns.LookupNamespace('u10')) -ne 'mediumIL') { throw 'Expected a full-trust desktop application.' }
            $capabilities = @($manifest.SelectNodes('//f:Capabilities/*', $ns) | ForEach-Object { $_.Name } | Sort-Object)
            if (($capabilities -join ',') -ne 'packageQuery,runFullTrust,webcam') {
                throw "Unexpected package capabilities: $($capabilities -join ', ')."
            }
            $requiredFiles = @('CameraLightTray.exe', 'CameraLightTray.pri', 'Reactor.pri', 'resources.pri',
                'Reactor/Hosting/ReactorApplication.xbf', 'Assets/AppIcon.ico', 'Assets/TrayLight.ico', 'Assets/TrayDark.ico',
                'Assets/Square44x44Logo.png', 'Assets/Square150x150Logo.png', 'Assets/StoreLogo.png',
                'LICENSE.txt', 'Microsoft.WindowsAppRuntime.Bootstrap.dll')
            foreach ($name in $requiredFiles) {
                if ($name -notin $app.Entries.FullName) { throw "Missing application payload: $name" }
            }
            $layout = Join-Path ([IO.Path]::GetTempPath()) ('CameraLightTray-package-check-' + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path (Join-Path $layout 'Assets') -Force | Out-Null
            try {
                foreach ($resource in $app.Entries | Where-Object {
                    $_.FullName -cmatch '^(AppxManifest\.xml|resources\.pri|Assets/[^/\\]+\.png|Reactor/Hosting/ReactorApplication\.xbf)$'
                }) {
                    $destination = Join-Path $layout $resource.FullName.Replace('/', '\')
                    New-Item -ItemType Directory -Path (Split-Path $destination -Parent) -Force | Out-Null
                    [IO.Compression.ZipFileExtensions]::ExtractToFile($resource, $destination)
                }
                & "$PSScriptRoot\test-package-resources.ps1" -Layout $layout
            }
            finally { Remove-Item -LiteralPath $layout -Recurse -Force }
            if (@($app.Entries | Where-Object { $_.FullName -match '\.pdb$' }).Count -ne 0) { throw 'Debug symbols belong outside the app package.' }
            $exeStream = $app.GetEntry('CameraLightTray.exe').Open()
            $bytesStream = [IO.MemoryStream]::new()
            try { $exeStream.CopyTo($bytesStream); $bytes = $bytesStream.ToArray() }
            finally { $exeStream.Dispose(); $bytesStream.Dispose() }
            $pe = [BitConverter]::ToInt32($bytes, 0x3c)
            $machine = if ($package.Architecture -eq 'x64') { 0x8664 } else { 0xAA64 }
            if ([BitConverter]::ToUInt16($bytes, $pe + 4) -ne $machine -or
                [BitConverter]::ToUInt32($bytes, $pe + 24 + 112 + 14 * 8) -ne 0) {
                throw 'Package executable is not Native AOT for the expected architecture.'
            }
        }
        finally { $app.Dispose(); $stream.Dispose() }
    }
}
finally { $archive.Dispose() }
Write-Output "PASS: bundle identity, architectures ($($Architecture -join ', ')), framework dependency, Native AOT payload, startup XAML, shell resources and opt-in startup ($Version)."
