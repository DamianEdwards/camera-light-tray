[CmdletBinding()]
param([string] $PlanPath = 'artifacts/release-plan/plan.json')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'ReleasePlan.ps1')

if ($env:GITHUB_REF -cne 'refs/heads/main') { throw 'Release must be dispatched from main.' }
$repository = $env:GITHUB_REPOSITORY
$source = $env:GITHUB_SHA
$runId = $env:GITHUB_RUN_ID
$bump = $env:RELEASE_BUMP
if ($env:PRERELEASE -cnotin @('true', 'false')) { throw 'Invalid release inputs.' }
$prerelease = $env:PRERELEASE -ceq 'true'
$retry = [int]$env:GITHUB_RUN_ATTEMPT -gt 1

function Invoke-Gh {
    $output = gh @args
    if ($LASTEXITCODE -ne 0) { throw "gh $($args -join ' ') failed." }
    $output
}

$pages = (Invoke-Gh api "repos/$repository/releases?per_page=100" --paginate --slurp) -join "`n"
$releases = @($pages | ConvertFrom-Json | ForEach-Object { $_ })
$tags = @{}
$tagLines = @(git for-each-ref '--format=%(refname:strip=2) %(objectname) %(*objectname)' refs/tags)
if ($LASTEXITCODE -ne 0) { throw 'Could not read tags.' }
foreach ($line in $tagLines) {
    $fields = $line -split ' '
    $tags[$fields[0]] = if ($fields.Count -ge 3 -and $fields[2]) { $fields[2] } else { $fields[1] }
}

if ($retry) {
    if (-not (Test-Path -LiteralPath $PlanPath -PathType Leaf)) {
        throw 'The original release-plan artifact is missing. Start a new dispatch; reruns never recalculate versions.'
    }
    $plan = Get-Content -LiteralPath $PlanPath -Raw | ConvertFrom-Json
    Assert-SavedReleasePlan -Plan $plan -Repository $repository -SourceCommit $source -RunId $runId -Prerelease $prerelease -Bump $bump
} else {
    if (Test-Path -LiteralPath $PlanPath) { throw 'Refusing to replace an existing release plan.' }
    $plan = New-ReleasePlan -Repository $repository -SourceCommit $source -RunId $runId -Prerelease $prerelease -Bump $bump -Releases $releases
}

$published = Assert-ReleaseSelection -Plan $plan -Releases $releases -Tags $tags -Retry $retry
$action = 'Release'
if ($published) {
    $assets = @($published.assets | Where-Object { $_.name -ceq 'release.json' })
    if ($assets.Count -ne 1 -or ($assets[0].id -isnot [int64] -and $assets[0].id -isnot [int])) {
        throw 'Published release is missing its unique release.json provenance asset.'
    }
    $metadata = (Invoke-Gh api "repos/$repository/releases/assets/$($assets[0].id)" -H 'Accept: application/octet-stream') | ConvertFrom-Json
    Assert-PublishedRelease -Plan $plan -Release $published -Metadata $metadata
    $action = 'Already published by this run'
}

if (-not $retry) {
    New-Item -ItemType Directory -Path (Split-Path $PlanPath -Parent) -Force | Out-Null
    $plan | ConvertTo-Json | Set-Content -LiteralPath $PlanPath -Encoding utf8NoBOM
}
$shouldRelease = ($action -ceq 'Release').ToString().ToLowerInvariant()
@("release=$shouldRelease", "version=$($plan.version)", "tag=$($plan.tag)") |
    Add-Content -LiteralPath $env:GITHUB_OUTPUT -Encoding utf8NoBOM
@('## Release plan', '', '| Choice | Highest published baseline | Version | Preview | Action |', '|---|---|---|---|---|',
    "| $($plan.bump) | $(if ($plan.baseVersion) { $plan.baseVersion } else { '0.0.0 (none)' }) | $($plan.version) | $($plan.prerelease.ToString().ToLowerInvariant()) | $action |") |
    Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Encoding utf8NoBOM
