param([Parameter(Mandatory)][string] $Layout)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$layoutPath = (Resolve-Path -LiteralPath $Layout).Path
[xml]$manifest = Get-Content -LiteralPath (Join-Path $layoutPath 'AppxManifest.xml') -Raw
$ns = [Xml.XmlNamespaceManager]::new($manifest.NameTable)
$ns.AddNamespace('uap', 'http://schemas.microsoft.com/appx/manifest/uap/windows10')
$visual = $manifest.SelectSingleNode('//uap:VisualElements', $ns)
if ($null -eq $visual -or $visual.BackgroundColor -cne 'transparent' -or
    $visual.Square44x44Logo -cne 'Assets\Square44x44Logo.png' -or
    $visual.Square150x150Logo -cne 'Assets\Square150x150Logo.png') {
    throw 'The manifest must select the transparent Square44x44Logo and Square150x150Logo shell resources.'
}
$priPath = Join-Path $layoutPath 'resources.pri'
if (-not (Test-Path -LiteralPath $priPath)) { throw 'Missing package resources.pri.' }
$makepri = & "$PSScriptRoot\get-windows-sdk-tool.ps1" -Name makepri.exe
$dumpPath = Join-Path ([IO.Path]::GetTempPath()) ('CameraLightTray-pri-' + [guid]::NewGuid().ToString('N') + '.xml')
try {
    & $makepri dump /if $priPath /of $dumpPath /dt detailed /o | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect package resources.pri.' }
    [xml]$dump = Get-Content -LiteralPath $dumpPath -Raw
}
finally { if (Test-Path -LiteralPath $dumpPath) { Remove-Item -LiteralPath $dumpPath -Force } }
$identity = $manifest.Package.Identity.Name
$map = $dump.SelectSingleNode('/PriInfo/ResourceMap')
if ($null -eq $map -or $map.name -cne $identity) { throw 'Package PRI identity does not match the package.' }
# File presence alone is insufficient: the package's primary map must resolve startup XAML.
$startupPath = 'Reactor\Hosting\ReactorApplication.xbf'
$startupUri = "ms-resource://$identity/Files/$($startupPath.Replace('\', '/'))"
$startupResource = @($map.SelectNodes('.//NamedResource') | Where-Object { $_.uri -ceq $startupUri })
if ($startupResource.Count -ne 1) { throw "Missing startup PRI resource: $startupPath" }
$startupCandidate = $startupResource[0].SelectNodes('Candidate')
if ($startupCandidate.Count -ne 1 -or $startupCandidate[0].SelectNodes('QualifierSet/Qualifier').Count -ne 0) {
    throw "Invalid startup PRI candidate: $startupPath"
}
if ($startupCandidate[0].type -ceq 'EmbeddedData') {
    $xbf = [Convert]::FromBase64String($startupCandidate[0].Base64Value)
    if ($xbf.Length -lt 4 -or $xbf[0] -ne 0x58 -or $xbf[1] -ne 0x42 -or $xbf[2] -ne 0x46 -or $xbf[3] -ne 0) {
        throw "Invalid embedded startup XAML: $startupPath"
    }
} elseif ($startupCandidate[0].type -ceq 'Path' -and $startupCandidate[0].Value -ceq $startupPath) {
    if (-not (Test-Path -LiteralPath (Join-Path $layoutPath $startupPath) -PathType Leaf)) {
        throw "Missing startup XAML payload: $startupPath"
    }
} else { throw "Invalid startup PRI candidate: $startupPath" }
$uri = "ms-resource://$identity/Files/Assets/Square44x44Logo.png"
$resource = @($map.SelectNodes('.//NamedResource') | Where-Object { $_.uri -ceq $uri })
if ($resource.Count -ne 1) { throw 'Package PRI does not index Files/Assets/Square44x44Logo.png.' }
$candidates = $resource[0].SelectNodes('Candidate')
foreach ($size in @(44, 16, 20, 24, 30, 32, 36, 40, 48, 60, 64, 72, 80, 96, 256)) {
    $forms = if ($size -eq 44) { @('') } else { @('', 'unplated', 'lightunplated') }
    foreach ($form in $forms) {
        $suffix = if ($size -eq 44) { '' } else { ".targetsize-$size" }
        if ($form) { $suffix += "_altform-$form" }
        $relativePath = "Assets\Square44x44Logo$suffix.png"
        if (-not (Test-Path -LiteralPath (Join-Path $layoutPath $relativePath))) { throw "Missing shell icon: $relativePath" }
        $candidate = @($candidates | Where-Object { $_.Value -ceq $relativePath -and $_.type -eq 'Path' })
        if ($candidate.Count -ne 1) { throw "Missing shell PRI candidate: $relativePath" }
        $target = $candidate[0].SelectSingleNode('QualifierSet/Qualifier[@name="TargetSize"]')
        $alternate = $candidate[0].SelectSingleNode('QualifierSet/Qualifier[@name="AlternateForm"]')
        $expectedCount = 0
        if ($size -ne 44) {
            $expectedCount++
            if ($null -eq $target -or $target.value -ne "$size") { throw "Incorrect TargetSize: $relativePath" }
        }
        if ($form) {
            $expectedCount++
            if ($null -eq $alternate -or $alternate.value -ine $form) { throw "Incorrect AlternateForm: $relativePath" }
        }
        if ($candidate[0].SelectNodes('QualifierSet/Qualifier').Count -ne $expectedCount) { throw "Unexpected shell qualifiers: $relativePath" }
    }
}
Write-Output 'PASS: package-identity startup XAML resource and shell icon candidates at all 14 target sizes in both themes.'
