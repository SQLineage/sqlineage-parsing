$ErrorActionPreference = 'Stop'
$runner = Join-Path $PSScriptRoot 'Run-SonarAnalysis.ps1'
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('sqlineage-sonar-guard-' + [Guid]::NewGuid().ToString('N') + '.json')
$previousEvent = $env:GITHUB_EVENT_NAME
$previousBase = $env:GITHUB_BASE_REF
$previousRef = $env:GITHUB_REF_NAME
$previousRepository = $env:GITHUB_REPOSITORY
$runtimeNames = @('SONAR_TOKEN', 'GITHUB_ACTIONS', 'SONAR_AUTH_ORGANIZATION', 'SONAR_AUTH_PROJECT_KEY', 'SONAR_AUTH_REGION')
$previousRuntime = @{}
foreach ($name in $runtimeNames) { $previousRuntime[$name] = [Environment]::GetEnvironmentVariable($name) }
$checks = 0
function Assert-Rejected([hashtable]$Target, [string]$Expected) {
    $Target | ConvertTo-Json | Set-Content -LiteralPath $fixture
    try { & $runner -ConfigurationPath $fixture -ValidateConfigurationOnly }
    catch {
        if ($_.Exception.Message -notlike "*$Expected*") { throw }
        $script:checks++
        return
    }
    throw "Unsafe Sonar configuration was accepted: $Expected"
}
try {
    try { & $runner -ConfigurationPath $fixture -ValidateConfigurationOnly; throw 'Missing configuration was accepted.' }
    catch { if ($_.Exception.Message -notlike '*unconfigured*') { throw }; $checks++ }
    Assert-Rejected @{ approved = $false } 'not been approved'
    Assert-Rejected @{ approved = $true; service = 'unknown' } 'approved SonarQube service'
    Assert-Rejected @{ approved = $true; service = 'server'; hostUrl = 'http://example.invalid' } 'approved HTTPS'
    Assert-Rejected @{ approved = $true; service = 'server'; hostUrl = 'https://user@example.invalid' } 'approved HTTPS'
    Assert-Rejected @{ approved = $true; service = 'server'; hostUrl = 'https://example.invalid' } 'projectKey'
    $valid = @{ approved = $true; service = 'server'; hostUrl = 'https://example.invalid'; projectKey = 'fixture'; qualityGateName = 'fixture'; scannerVersion = '12.0.0'; solution = 'fixture.slnx'; pullRequestAnalysisSupported = $false }
    $env:GITHUB_EVENT_NAME = 'pull_request'
    Assert-Rejected $valid 'not been confirmed to support'
    $valid.pullRequestAnalysisSupported = $true
    $valid | ConvertTo-Json | Set-Content -LiteralPath $fixture
    & $runner -ConfigurationPath $fixture -ValidateConfigurationOnly
    $checks++

    $free = @{ approved = $true; service = 'cloud'; plan = 'free'; hostUrl = 'https://sonarcloud.io'; organization = 'sqlineage'; projectKey = 'SQLineage_fixture'; qualityGateName = 'Sonar way'; scannerVersion = '12.2.0'; scannerKind = 'dotnet'; solution = 'fixture.slnx'; pullRequestAnalysisSupported = $true; mainBranch = 'main'; authMode = 'github-oidc'; repository = 'SQLineage/fixture'; expectedVisibility = 'private' }
    $env:GITHUB_EVENT_NAME = 'pull_request'
    $env:GITHUB_BASE_REF = 'release'
    Assert-Rejected $free 'targeting the configured main'
    $env:GITHUB_BASE_REF = 'main'
    $env:GITHUB_REPOSITORY = 'another/repository'
    Assert-Rejected $free 'differs from the approved Sonar binding'
    $env:GITHUB_REPOSITORY = 'SQLineage/fixture'
    $free | ConvertTo-Json | Set-Content -LiteralPath $fixture
    & $runner -ConfigurationPath $fixture -ValidateConfigurationOnly
    $checks++
    $free.hostUrl = 'https://other.invalid'
    Assert-Rejected $free 'approved Free destination'
    $free.hostUrl = 'https://sonarcloud.io'
    $free.expectedVisibility = 'unknown'
    Assert-Rejected $free 'expected project visibility'
    $free.expectedVisibility = 'private'
    $env:GITHUB_EVENT_NAME = 'workflow_dispatch'
    $env:GITHUB_REF_NAME = 'migration/first-increment'
    Assert-Rejected $free 'never relabel a migration branch as main'
    $env:GITHUB_REF_NAME = 'main'
    $free.scannerKind = 'cli'
    $free.scannerVersion = '8.5.0.16571'
    $free.Remove('solution')
    $free | ConvertTo-Json | Set-Content -LiteralPath $fixture
    & $runner -ConfigurationPath $fixture -ValidateConfigurationOnly
    $checks++

    function Invoke-SonarFixtureRequest { throw 'Unexpected fixture request; no actual network is permitted.' }
    function Assert-RuntimeRejected([string]$Expected) {
        $free | ConvertTo-Json | Set-Content -LiteralPath $fixture
        try { & $runner -ConfigurationPath $fixture -VerifyRemoteOnly -Request ${function:Invoke-SonarFixtureRequest} }
        catch {
            if ($_.Exception.Message -notlike "*$Expected*") { throw }
            $script:checks++
            return
        }
        throw "Unsafe runtime verification was accepted: $Expected"
    }
    $env:SONAR_TOKEN = ''
    Assert-RuntimeRejected 'SONAR_TOKEN is unavailable'
    $env:SONAR_TOKEN = 'offline-fixture-not-a-credential'
    $env:GITHUB_ACTIONS = 'true'
    $env:SONAR_AUTH_ORGANIZATION = 'wrong-organization'
    $env:SONAR_AUTH_PROJECT_KEY = 'SQLineage_fixture'
    $env:SONAR_AUTH_REGION = ''
    Assert-RuntimeRejected 'OIDC action outputs do not match'
    $env:SONAR_AUTH_ORGANIZATION = 'sqlineage'
    function Invoke-SonarFixtureRequest {
        param([string]$Uri, [hashtable]$Headers)
        if ($Headers.Authorization -ne 'Bearer offline-fixture-not-a-credential') { throw 'Unexpected fixture credential.' }
        if ($Uri -like '*/api/components/show?*') { return @{ StatusCode = 200; Body = @{ component = @{ key = 'SQLineage_fixture'; visibility = 'public' } } } }
        throw 'Unexpected fixture request; no actual network is permitted.'
    }
    Assert-RuntimeRejected 'visibility differs'
    function Invoke-SonarFixtureRequest {
        param([string]$Uri, [hashtable]$Headers)
        if ($Headers.Authorization -ne 'Bearer offline-fixture-not-a-credential') { throw 'Unexpected fixture credential.' }
        if ($Uri -like '*/api/components/show?*') { return @{ StatusCode = 200; Body = @{ component = @{ key = 'SQLineage_fixture'; visibility = 'private' } } } }
        if ($Uri -like '*/api/qualitygates/get_by_project?*') { return @{ StatusCode = 200; Body = @{ qualityGate = @{ name = 'unapproved-gate' } } } }
        throw 'Unexpected fixture request; no actual network is permitted.'
    }
    Assert-RuntimeRejected 'quality gate differs'
    function Invoke-SonarFixtureRequest { @{ StatusCode = 404 } }
    & $runner -ConfigurationPath $fixture -VerifyRemoteOnly -Request ${function:Invoke-SonarFixtureRequest}
    $checks++
    function Invoke-SonarFixtureRequest {
        param([string]$Uri, [hashtable]$Headers)
        @{ StatusCode = $(if ($Headers.Count) { 404 } else { 200 }) }
    }
    Assert-RuntimeRejected 'anonymity check failed'
    function Invoke-SonarFixtureRequest { @{ StatusCode = 403 } }
    Assert-RuntimeRejected 'Cannot verify approved project visibility'
    Write-Host "Sonar configuration guards passed: $checks offline cases; no network or scanner invocation."
}
finally {
    foreach ($name in $runtimeNames) { [Environment]::SetEnvironmentVariable($name, $previousRuntime[$name]) }
    $env:GITHUB_EVENT_NAME = $previousEvent
    $env:GITHUB_BASE_REF = $previousBase
    $env:GITHUB_REF_NAME = $previousRef
    $env:GITHUB_REPOSITORY = $previousRepository
    if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture }
}
