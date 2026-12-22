$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. "$PSScriptRoot\ReleasePlan.ps1"

function Assert-Throws([scriptblock] $Action, [string] $Message) {
    $threw = $false
    try { & $Action | Out-Null } catch { $threw = $true }
    if (-not $threw) { throw "Expected rejection: $Message" }
}
function Assert-Equal($Actual, $Expected, [string] $Message) {
    if ($Actual -cne $Expected) { throw "$Message (expected '$Expected', got '$Actual')" }
}
function New-TestRelease([string] $Tag, [bool] $Draft = $false, [bool] $Prerelease = $false) {
    [pscustomobject]@{ tag_name = $Tag; draft = $Draft; prerelease = $Prerelease; assets = @() }
}
function New-TestPlan($Releases, [string] $Bump, [bool] $Prerelease = $false) {
    New-ReleasePlan -Repository 'owner/repo' -SourceCommit ('a' * 40) -RunId '42' -Prerelease $Prerelease -Bump $Bump -Releases $Releases
}

# Version mapping used by packaging.
$versionScript = Join-Path $PSScriptRoot 'get-release-version.ps1'
foreach ($version in @('0.1.0', '1.0.0', '65535.65535.65535')) {
    $result = & $versionScript -Version $version
    if ($result.Version -ne $version -or $result.PackageVersion -ne "$version.0" -or $result.Tag -ne "v$version") {
        throw "Incorrect release version mapping: $version"
    }
}
foreach ($version in @('0.0.0', '1.2', '1.2.3.4', 'v1.2.3', '1.2.3-preview.1', '01.2.3', '-1.2.3',
    '65536.0.0', '1.99999999999999999.0', '1.2.3; exit', "1.2.3`n")) {
    Assert-Throws { & $versionScript -Version $version } "release version $version"
    Assert-Throws { ConvertTo-ReleaseVersion $version } "planner version $version"
}

# Bumps with no earlier release.
Assert-Equal (Get-NextReleaseVersion $null 'Major') '1.0.0' 'first Major'
Assert-Equal (Get-NextReleaseVersion $null 'Minor') '0.1.0' 'first Minor'
Assert-Equal (Get-NextReleaseVersion $null 'Patch') '0.0.1' 'first Patch'
Assert-Equal (Get-NextReleaseVersion '1.2.3' 'Major') '2.0.0' 'Major resets lower parts'
Assert-Equal (Get-NextReleaseVersion '1.2.3' 'Minor') '1.3.0' 'Minor resets Patch'
Assert-Equal (Get-NextReleaseVersion '1.2.3' 'Patch') '1.2.4' 'Patch'
Assert-Throws { Get-NextReleaseVersion '65535.0.0' 'Major' } 'Major overflow'
Assert-Throws { Get-NextReleaseVersion '0.65535.5' 'Minor' } 'Minor overflow'
Assert-Throws { Get-NextReleaseVersion '1.2.65535' 'Patch' } 'Patch overflow'
Assert-Throws { Get-NextReleaseVersion '1.2.3' 'major' } 'lower-case bump'

# The baseline is the highest published release; previews count, drafts and foreign tags do not.
$releases = @(
    (New-TestRelease 'v0.2.0'), (New-TestRelease 'v0.3.0' -Prerelease $true), (New-TestRelease 'v0.10.0' -Draft $true),
    (New-TestRelease 'v9.9.9-preview.1'), (New-TestRelease 'macos-v8.0.0'), (New-TestRelease 'latest'))
Assert-Equal (Get-BaselineVersion $releases) '0.3.0' 'baseline includes previews and ignores drafts and foreign tags'
Assert-Equal (Get-BaselineVersion @()) $null 'empty baseline'
Assert-Equal (Get-BaselineVersion @((New-TestRelease 'v0.9.0'), (New-TestRelease 'v0.10.0'))) '0.10.0' 'numeric, not lexical, ordering'
Assert-Throws { Get-BaselineVersion @([pscustomobject]@{ tag_name = 'v1.0.0'; draft = 'false'; prerelease = $false }) } 'malformed release flags'

# Collisions are checked against every tag and release, drafts and previews included.
$plan = New-TestPlan @((New-TestRelease 'v0.2.0')) 'Minor'
Assert-Equal $plan.version '0.3.0' 'planned version'
Assert-Equal $plan.tag 'v0.3.0' 'planned tag'
Assert-Equal ($null -eq (Assert-ReleaseSelection -Plan $plan -Releases @((New-TestRelease 'v0.2.0')) -Tags @{ 'v0.2.0' = ('b' * 40) } -Retry $false)) $true 'clean selection'
Assert-Throws { Assert-ReleaseSelection -Plan $plan -Releases @((New-TestRelease 'v0.2.0'), (New-TestRelease 'v0.5.0' -Draft $true)) -Tags @{} -Retry $false } 'higher draft release'
Assert-Throws { Assert-ReleaseSelection -Plan $plan -Releases @() -Tags @{ 'v0.4.0' = ('b' * 40) } -Retry $false } 'higher orphan tag'
Assert-Throws { Assert-ReleaseSelection -Plan $plan -Releases @() -Tags @{ 'v0.3.0' = ('a' * 40) } -Retry $false } 'same tag on a new dispatch'
Assert-Throws { Assert-ReleaseSelection -Plan $plan -Releases @() -Tags @{ 'v0.3.0' = ('b' * 40) } -Retry $true } 'same tag at a different commit on retry'
Assert-Equal ($null -eq (Assert-ReleaseSelection -Plan $plan -Releases @((New-TestRelease 'v0.3.0' -Draft $true)) -Tags @{ 'v0.3.0' = ('a' * 40) } -Retry $true)) $true 'retry resumes its own draft'
$published = Assert-ReleaseSelection -Plan $plan -Releases @((New-TestRelease 'v0.3.0')) -Tags @{ 'v0.3.0' = ('a' * 40) } -Retry $true
Assert-Equal $published.tag_name 'v0.3.0' 'retry finds its published release'

# A saved plan must match the rerun exactly.
$saved = $plan | ConvertTo-Json | ConvertFrom-Json
$arguments = @{ Plan = $saved; Repository = 'owner/repo'; SourceCommit = ('a' * 40); RunId = '42'; Prerelease = $false; Bump = 'Minor' }
Assert-SavedReleasePlan @arguments
foreach ($change in @(@{ Repository = 'owner/other' }, @{ SourceCommit = ('c' * 40) }, @{ RunId = '43' }, @{ Prerelease = $true }, @{ Bump = 'Patch' })) {
    $changed = $arguments.Clone()
    foreach ($key in $change.Keys) { $changed[$key] = $change[$key] }
    Assert-Throws { Assert-SavedReleasePlan @changed } "saved plan change: $($change.Keys)"
}
$tampered = $plan | ConvertTo-Json | ConvertFrom-Json
$tampered.version = '9.9.9'
$changed = $arguments.Clone(); $changed.Plan = $tampered
Assert-Throws { Assert-SavedReleasePlan @changed } 'tampered saved version'
$incomplete = $plan | ConvertTo-Json | ConvertFrom-Json
$incomplete.PSObject.Properties.Remove('tag')
$changed = $arguments.Clone(); $changed.Plan = $incomplete
Assert-Throws { Assert-SavedReleasePlan @changed } 'incomplete saved plan'

# Retries only resume a release this run published from the planned source.
$release = New-TestRelease 'v0.3.0'
$metadata = [pscustomobject]@{ version = '0.3.0'; sourceCommit = ('a' * 40); releaseRunId = '42'; signed = $true }
Assert-PublishedRelease -Plan $plan -Release $release -Metadata $metadata
foreach ($change in @(@{ version = '0.3.1' }, @{ sourceCommit = ('c' * 40) }, @{ releaseRunId = '41' }, @{ signed = $false })) {
    $changed = $metadata.PSObject.Copy()
    foreach ($key in $change.Keys) { $changed.$key = $change[$key] }
    Assert-Throws { Assert-PublishedRelease -Plan $plan -Release $release -Metadata $changed } "published metadata change: $($change.Keys)"
}
Assert-Throws { Assert-PublishedRelease -Plan $plan -Release (New-TestRelease 'v0.3.0' -Prerelease $true) -Metadata $metadata } 'preview mismatch'
Assert-Throws { Assert-PublishedRelease -Plan $plan -Release $release -Metadata ([pscustomobject]@{ version = '0.3.0' }) } 'missing provenance fields'

# Local packaging defaults to the development identity so it can never masquerade as a release.
$root = Split-Path $PSScriptRoot -Parent
[xml]$manifest = Get-Content -LiteralPath (Join-Path $root 'packaging\AppxManifest.xml') -Raw
if ($manifest.Package.Identity.Name -cne 'CameraLightTray.Development' -or
    $manifest.Package.Applications.Application.Executable -cne 'CameraLightTray.exe') {
    throw 'Local packaging must default to the development identity and CameraLightTray executable.'
}
Write-Output 'PASS: release planning, version boundaries, collision and retry rules, and development identity.'
