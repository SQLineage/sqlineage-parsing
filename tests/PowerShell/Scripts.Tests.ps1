BeforeAll {
    $root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
}
Describe 'Sonar destination and identity guards' {
    It 'rejects unsafe configuration and HTTP responses without networking' {
        & "$root/scripts/Test-SonarConfiguration.ps1"
    }
}
Describe 'Parser delivery gates' {
    It 'rejects missing and partial coverage metrics' { & "$root/scripts/Test-CliCoverageGate.ps1" }
    It 'builds and consumes actual Apache-2.0 packages' {
        $grammar = if ($env:SQLINEAGE_GRAMMAR_PATH) { $env:SQLINEAGE_GRAMMAR_PATH } else { Join-Path $root '../sql-grammar-plsql' }
        & "$root/scripts/Validate.ps1" -GrammarPath $grammar
    }
    It 'runs both mutation commands and restores process state' {
        Mock dotnet { $global:LASTEXITCODE = 0 }
        $before = $env:CoverageBuild
        $directory = Get-Location
        & "$root/scripts/Run-MutationTests.ps1"
        Should -Invoke dotnet -Times 3 -Exactly
        $env:CoverageBuild | Should -Be $before
        (Get-Location).Path | Should -Be $directory.Path
    }
    It 'fails on tool restore failure and restores process state' {
        Mock dotnet { $global:LASTEXITCODE = 1 }
        $before = $env:CoverageBuild
        { & "$root/scripts/Run-MutationTests.ps1" } | Should -Throw '*Tool restore failed*'
        $env:CoverageBuild | Should -Be $before
    }
    It 'fails on a mutation process failure' {
        Mock dotnet { $global:LASTEXITCODE = $(if ($args[0] -eq 'tool') { 0 } else { 1 }) }
        { & "$root/scripts/Run-MutationTests.ps1" } | Should -Throw '*Mutation run failed*'
    }
}
