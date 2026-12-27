[CmdletBinding()]
param(
    [string]$ConfigurationPath = "$PSScriptRoot/../.sonar/target.json",
    [switch]$ValidateConfigurationOnly,
    [switch]$VerifyRemoteOnly,
    # HTTP boundary injected only by offline tests; normal CI uses the built-in client.
    [scriptblock]$Request = {
        param([string]$Uri, [hashtable]$Headers)
        $status = 0
        $body = Invoke-RestMethod -Uri $Uri -Headers $Headers -SkipHttpErrorCheck -StatusCodeVariable status
        @{ StatusCode = [int]$status; Body = $body }
    }
)
$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $ConfigurationPath)) {
    throw 'SonarQube is unconfigured: an explicitly approved .sonar/target.json is required. No analysis was submitted.'
}
$target = Get-Content -LiteralPath $ConfigurationPath -Raw | ConvertFrom-Json
if ($target.approved -ne $true) { throw 'SonarQube destination has not been approved. No analysis was submitted.' }
if ($target.service -notin @('server', 'cloud')) { throw 'Select the approved SonarQube service: server or cloud.' }
$hostUri = $null
if (-not [Uri]::TryCreate($target.hostUrl, [UriKind]::Absolute, [ref]$hostUri) -or
    $hostUri.Scheme -ne 'https' -or $hostUri.UserInfo -or $hostUri.Query -or $hostUri.Fragment) {
    throw 'An approved HTTPS SonarQube URL without embedded credentials is required.'
}
$kind = if ($target.scannerKind) { $target.scannerKind } else { 'dotnet' }
if ($kind -notin @('dotnet', 'cli')) { throw 'Unsupported scanner kind.' }
$required = @('projectKey', 'qualityGateName', 'scannerVersion')
if ($kind -eq 'dotnet') { $required += 'solution' }
foreach ($name in $required) {
    if ([string]::IsNullOrWhiteSpace($target.$name)) { throw "Missing approved SonarQube setting: $name." }
}
if ($target.scannerVersion -notmatch '^\d+\.\d+\.\d+(\.\d+)?$') { throw 'Pin an exact compatible scanner version.' }
if ($target.service -eq 'cloud' -and [string]::IsNullOrWhiteSpace($target.organization)) { throw 'SonarQube Cloud organization is required.' }
if ($env:GITHUB_EVENT_NAME -eq 'pull_request' -and $target.pullRequestAnalysisSupported -ne $true) {
    throw 'The selected SonarQube edition/plan has not been confirmed to support this pull request analysis.'
}
if ($target.plan -eq 'free') {
    if ($target.service -ne 'cloud' -or $target.hostUrl -ne 'https://sonarcloud.io' -or $target.qualityGateName -ne 'Sonar way') {
        throw 'The approved Free destination is EU SonarQube Cloud with the Sonar way gate.'
    }
    if ($env:GITHUB_EVENT_NAME -eq 'pull_request' -and $env:GITHUB_BASE_REF -ne $target.mainBranch) {
        throw 'The Free plan requires pull requests targeting the configured main branch.'
    }
    if ($env:GITHUB_EVENT_NAME -and $env:GITHUB_EVENT_NAME -ne 'pull_request' -and $env:GITHUB_REF_NAME -ne $target.mainBranch) {
        throw 'The Free plan only permits main-branch analysis outside pull requests; never relabel a migration branch as main.'
    }
}
if ($target.authMode -eq 'github-oidc') {
    if ($target.service -ne 'cloud' -or $target.repository -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' -or $target.expectedVisibility -notin @('private', 'public')) {
        throw 'OIDC requires a bound GitHub repository and expected project visibility.'
    }
    if ($env:GITHUB_REPOSITORY -and $env:GITHUB_REPOSITORY -cne $target.repository) { throw 'Repository differs from the approved Sonar binding.' }
}
if ($ValidateConfigurationOnly) { Write-Host 'SonarQube destination configuration validated offline; no analysis submitted.'; return }
if ([string]::IsNullOrWhiteSpace($env:SONAR_TOKEN)) { throw 'SONAR_TOKEN is unavailable. OIDC must be enabled by the organization owner; no analysis was submitted.' }
if ($target.authMode -eq 'github-oidc') {
    if ($env:GITHUB_ACTIONS -ne 'true' -or $env:SONAR_AUTH_ORGANIZATION -cne $target.organization -or
        $env:SONAR_AUTH_PROJECT_KEY -cne $target.projectKey -or $env:SONAR_AUTH_REGION -notin @('', 'eu')) {
        throw 'OIDC action outputs do not match the approved EU project/organization binding.'
    }
}
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
if ($kind -eq 'dotnet') {
    $solution = [IO.Path]::GetFullPath((Join-Path $root $target.solution))
    if (-not $solution.StartsWith($root + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -or
        -not (Test-Path -LiteralPath $solution)) { throw 'The approved analysis solution must exist inside this repository.' }
}
# The official OIDC action verifies that the repository is bound to this existing
# project. Its Execute-analysis token cannot Browse private-project metadata.
$headers = @{ Authorization = 'Bearer ' + $env:SONAR_TOKEN }
$url = $target.hostUrl.TrimEnd('/')
$key = [Uri]::EscapeDataString($target.projectKey)
$org = if ($target.service -eq 'cloud') { '&organization=' + [Uri]::EscapeDataString($target.organization) } else { '' }
$projectUri = "$url/api/components/show?component=$key$org"
$response = & $Request -Uri $projectUri -Headers $headers
if ($response.StatusCode -eq 200) {
    $project = $response.Body
    if ($project.component.key -cne $target.projectKey) { throw 'Unexpected Sonar project identity.' }
    if ($target.expectedVisibility -and $project.component.visibility -cne $target.expectedVisibility) { throw 'Sonar project visibility differs from its approved value; no source submitted.' }
    $response = & $Request -Uri "$url/api/qualitygates/get_by_project?project=$key$org" -Headers $headers
    if ($response.StatusCode -ne 200) { throw 'Cannot verify the project quality gate; no source submitted.' }
    if ($response.Body.qualityGate.name -cne $target.qualityGateName) { throw 'The existing project quality gate differs from the approved gate.' }
} elseif ($response.StatusCode -eq 404 -and $target.expectedVisibility -eq 'private' -and
    $target.authMode -eq 'github-oidc' -and $target.plan -eq 'free') {
    # The successful official OIDC exchange establishes existence and identity.
    # Require the project to remain inaccessible without credentials as well.
    $anonymous = & $Request -Uri $projectUri -Headers @{}
    if ($anonymous.StatusCode -ne 404) { throw 'Private project anonymity check failed; no source submitted.' }
    # Free uses the built-in Sonar way gate. The scanner must still wait for and
    # enforce its computed result; this path never overrides a gate result.
    Write-Host 'Bound private Free project is not anonymously accessible; scanner will enforce Sonar way.'
} else {
    throw 'Cannot verify approved project visibility; no source submitted.'
}
if ($VerifyRemoteOnly) { Write-Host 'Existing project identity, visibility and quality gate verified; no source submitted.'; return }
if ($kind -ne 'dotnet') { throw 'CLI projects must use the pinned official scan action after remote verification.' }
function Invoke-DotNet {
    & dotnet @args
    if ($LASTEXITCODE -ne 0) { throw "Sonar build or test command failed ($LASTEXITCODE)." }
}
$tools = Join-Path $root 'artifacts/sonar-tools'
Push-Location $root
try {
    Invoke-DotNet tool install dotnet-sonarscanner --version $target.scannerVersion --tool-path $tools
    $scanner = Join-Path $tools $(if ($IsWindows) { 'dotnet-sonarscanner.exe' } else { 'dotnet-sonarscanner' })
    $begin = @('begin', "/k:$($target.projectKey)", "/d:sonar.host.url=$url", "/d:sonar.projectBaseDir=$root",
        "/d:sonar.token=$env:SONAR_TOKEN", '/d:sonar.qualitygate.wait=true', '/d:sonar.qualitygate.timeout=600',
        '/d:sonar.cs.opencover.reportsPaths=TestResults/sonar/**/coverage.opencover.xml',
        '/d:sonar.cs.vstest.reportsPaths=TestResults/sonar/**/*.trx',
        '/d:sonar.coverageReportPaths=TestResults/powershell/sonar.xml',
        "/d:sonar.inclusions=$($target.sourceInclusions)", "/d:sonar.exclusions=$($target.sourceExclusions)")
    if ($target.service -eq 'cloud') { $begin += "/o:$($target.organization)" }
    # Never print scanner arguments or enable verbose logging; the official OIDC action masks its token.
    & $scanner @begin
    if ($LASTEXITCODE -ne 0) { throw 'SonarScanner begin failed.' }
    $properties = @()
    if ($target.sourceCoverageBuild -eq $true) { $properties += '-p:CoverageBuild=true' }
    Invoke-DotNet build $solution -c Release --no-incremental --disable-build-servers @properties
    if ($target.coverageSettings) {
        Invoke-DotNet test $solution -c Release --no-build @properties --collect 'XPlat Code Coverage' --settings $target.coverageSettings --results-directory TestResults/sonar --logger trx
        if (@(Get-ChildItem TestResults/sonar -Recurse -Filter coverage.opencover.xml).Count -eq 0) { throw 'No OpenCover coverage report was produced.' }
    }
    & $scanner end "/d:sonar.token=$env:SONAR_TOKEN"
    if ($LASTEXITCODE -ne 0) { throw 'SonarQube analysis or quality gate failed, timed out, or could not complete.' }
} finally {
    Pop-Location
}
