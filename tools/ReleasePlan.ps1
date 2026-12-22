# Pure release-planning functions. They never touch the network, git or the environment so
# tools\test-release-tooling.ps1 can exercise every decision offline.
Set-StrictMode -Version Latest

function ConvertTo-ReleaseVersion {
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyString()][AllowNull()][string] $Value)
    if ($Value -cnotmatch '\A(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\z') { throw "Invalid release version: '$Value'." }
    foreach ($part in $Value.Split('.')) {
        if ($part.Length -gt 5 -or [int]$part -gt 65535) { throw "Release version $Value exceeds the MSIX component limit of 65535." }
    }
    if ($Value -eq '0.0.0') { throw 'Release version must be greater than zero.' }
    [version]$Value
}

function Get-TagVersion {
    [CmdletBinding()]
    param([AllowNull()][AllowEmptyString()][string] $Tag)
    if ($Tag -cmatch '\Av((0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*))\z') { return $Matches[1] }
    return $null
}

function Get-NextReleaseVersion {
    [CmdletBinding()]
    param(
        [AllowNull()][AllowEmptyString()][string] $BaseVersion,
        [Parameter(Mandatory)][ValidateSet('Major', 'Minor', 'Patch', IgnoreCase = $false)][string] $Bump
    )
    $parts = @(0, 0, 0)
    if ($BaseVersion) {
        $base = ConvertTo-ReleaseVersion $BaseVersion
        $parts = @($base.Major, $base.Minor, $base.Build)
    }
    $index = @('Major', 'Minor', 'Patch').IndexOf($Bump)
    $parts[$index]++
    for ($i = $index + 1; $i -lt 3; $i++) { $parts[$i] = 0 }
    $result = $parts -join '.'
    [void](ConvertTo-ReleaseVersion $result)
    $result
}

# The baseline is the highest published (non-draft) release, previews included.
function Get-BaselineVersion {
    [CmdletBinding()]
    param([AllowEmptyCollection()][object[]] $Releases)
    $versions = @()
    foreach ($release in $Releases) {
        $value = Get-TagVersion $release.tag_name
        if ($null -eq $value) { continue }
        if ($release.draft -isnot [bool] -or $release.prerelease -isnot [bool]) {
            throw 'GitHub returned a release without valid draft/preview flags.'
        }
        if (-not $release.draft) { $versions += ConvertTo-ReleaseVersion $value }
    }
    if (-not $versions.Count) { return $null }
    ($versions | Sort-Object -Descending | Select-Object -First 1).ToString()
}

function New-ReleasePlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $Repository,
        [Parameter(Mandatory)][string] $SourceCommit,
        [Parameter(Mandatory)][string] $RunId,
        [Parameter(Mandatory)][bool] $Prerelease,
        [Parameter(Mandatory)][string] $Bump,
        [AllowEmptyCollection()][object[]] $Releases
    )
    $base = Get-BaselineVersion $Releases
    $version = Get-NextReleaseVersion $base $Bump
    [pscustomobject][ordered]@{
        schemaVersion = 1
        repository = $Repository
        sourceCommit = $SourceCommit
        runId = $RunId
        prerelease = $Prerelease
        bump = $Bump
        baseVersion = $base
        version = $version
        tag = "v$version"
    }
}

# A rerun reuses the saved plan so versions never move once a run has started.
function Assert-SavedReleasePlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Plan,
        [Parameter(Mandatory)][string] $Repository,
        [Parameter(Mandatory)][string] $SourceCommit,
        [Parameter(Mandatory)][string] $RunId,
        [Parameter(Mandatory)][bool] $Prerelease,
        [Parameter(Mandatory)][string] $Bump
    )
    $names = @($Plan.PSObject.Properties.Name)
    foreach ($required in @('schemaVersion', 'repository', 'sourceCommit', 'runId', 'prerelease', 'bump', 'baseVersion', 'version', 'tag')) {
        if ($required -notin $names) { throw "Saved release plan is missing $required." }
    }
    if ($Plan.schemaVersion -ne 1 -or $Plan.repository -cne $Repository -or $Plan.sourceCommit -cne $SourceCommit -or
        "$($Plan.runId)" -cne $RunId -or $Plan.prerelease -isnot [bool] -or $Plan.prerelease -ne $Prerelease) {
        throw 'Saved release plan does not match this workflow run, source commit or preview option.'
    }
    $version = Get-NextReleaseVersion $Plan.baseVersion $Bump
    if ($Plan.bump -cne $Bump -or $Plan.version -cne $version -or $Plan.tag -cne "v$version") {
        throw 'Saved release selection does not match the requested bump.'
    }
}

# Refuses to reuse or go below any existing tag or release (drafts and previews included). Returns the
# already-published release when a retry of the same run may resume after publication.
function Assert-ReleaseSelection {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] $Plan,
        [AllowEmptyCollection()][object[]] $Releases,
        [Parameter(Mandatory)][AllowEmptyCollection()][hashtable] $Tags,
        [Parameter(Mandatory)][bool] $Retry
    )
    $target = ConvertTo-ReleaseVersion $Plan.version
    $existing = @($Releases | Where-Object { $_.tag_name -ceq $Plan.tag }) | Select-Object -First 1
    $occupied = @($Tags.Keys) + @($Releases | ForEach-Object { $_.tag_name }) | Sort-Object -Unique
    foreach ($other in $occupied) {
        $value = Get-TagVersion $other
        if ($null -eq $value -or (ConvertTo-ReleaseVersion $value) -lt $target) { continue }
        if ($other -ceq $Plan.tag -and $Retry -and $Tags.ContainsKey($other) -and $Tags[$other] -ceq $Plan.sourceCommit) { continue }
        throw ("$($Plan.bump) from $(if ($Plan.baseVersion) { $Plan.baseVersion } else { 'no release' }) selects $($Plan.tag), " +
            "but $other already occupies that version or a higher one. Drafts and previews count as collisions. " +
            'Choose a larger bump; existing tags and releases are never overwritten.')
    }
    if ($existing -and $existing.draft -eq $false) { return $existing }
    return $null
}

function Assert-PublishedRelease {
    [CmdletBinding()]
    param([Parameter(Mandatory)] $Plan, [Parameter(Mandatory)] $Release, [Parameter(Mandatory)] $Metadata)
    $expected = [ordered]@{ version = $Plan.version; sourceCommit = $Plan.sourceCommit; releaseRunId = $Plan.runId; signed = $true }
    $mismatch = $Release.prerelease -ne $Plan.prerelease
    foreach ($key in $expected.Keys) {
        if (-not ($Metadata.PSObject.Properties.Name -contains $key) -or "$($Metadata.$key)" -cne "$($expected[$key])") { $mismatch = $true }
    }
    if ($mismatch) { throw 'The public release was not published by this run with the planned source and version.' }
}
