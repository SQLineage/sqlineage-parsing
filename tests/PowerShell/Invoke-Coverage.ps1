[CmdletBinding()]
param([string]$ModulePath)
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
if (-not $ModulePath) {
    $modules = Join-Path $root 'artifacts/powershell'
    Save-Module -Name Pester -RequiredVersion 5.7.1 -Repository PSGallery -Path $modules -Force
    $ModulePath = Join-Path $modules 'Pester/5.7.1/Pester.psd1'
}
Import-Module $ModulePath -RequiredVersion 5.7.1 -Force
$output = Join-Path $root 'TestResults/powershell'
New-Item -ItemType Directory -Path $output -Force | Out-Null
$configuration = New-PesterConfiguration
$configuration.Run.Path = Join-Path $PSScriptRoot 'Scripts.Tests.ps1'
$configuration.Run.PassThru = $true
$configuration.CodeCoverage.Enabled = $true
$configuration.CodeCoverage.Path = Join-Path $root 'scripts/*.ps1'
$configuration.CodeCoverage.OutputPath = Join-Path $output 'jacoco.xml'
$configuration.CodeCoverage.OutputFormat = 'JaCoCo'
# Sonar way enforces coverage on the combined measured C#/PowerShell sources.
$configuration.CodeCoverage.CoveragePercentTarget = 0
$configuration.TestResult.Enabled = $true
$configuration.TestResult.OutputPath = Join-Path $output 'pester.xml'
$configuration.Output.Verbosity = 'Normal'
$result = Invoke-Pester -Configuration $configuration
if ($result.FailedCount -or $result.Result -ne 'Passed') { throw 'PowerShell regression tests failed.' }
[xml]$coverage = Get-Content -LiteralPath (Join-Path $output 'jacoco.xml') -Raw
$settings = [Xml.XmlWriterSettings]::new()
$settings.Indent = $true
$writer = [Xml.XmlWriter]::Create((Join-Path $output 'sonar.xml'), $settings)
try {
    $writer.WriteStartElement('coverage')
    $writer.WriteAttributeString('version', '1')
    foreach ($package in $coverage.report.package) {
        foreach ($file in $package.sourcefile) {
            $relative = 'scripts/' + $file.name
            if (-not (Test-Path -LiteralPath (Join-Path $root $relative))) { throw "Unmapped coverage source: $relative" }
            $writer.WriteStartElement('file')
            $writer.WriteAttributeString('path', $relative)
            foreach ($line in $file.line) {
                $writer.WriteStartElement('lineToCover')
                $writer.WriteAttributeString('lineNumber', [string]$line.nr)
                $writer.WriteAttributeString('covered', ([int]$line.ci -gt 0).ToString().ToLowerInvariant())
                $writer.WriteEndElement()
            }
            $writer.WriteEndElement()
        }
    }
    $writer.WriteEndElement()
} finally { $writer.Dispose() }
Write-Host 'Exported measured PowerShell line hits to Sonar generic coverage; no inferred coverage.'
