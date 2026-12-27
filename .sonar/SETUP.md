# SonarQube Cloud Free project configuration

Existing organization: `sqlineage` in the EU region. Existing project:
`SQLineage_sqlineage-parsing`, bound to `SQLineage/sqlineage-parsing`; expected visibility:
`public`. The user authorized this service and project
configuration; no paid plan, trial, visibility change or new project is needed.
The gate is the existing Sonar way gate. Independent CI thresholds are unchanged.

The scanner/action versions are pinned. OIDC authentication uses the official
SonarSource action, exporting its masked ephemeral token only into the verification
and scanner steps, not the entire job. No permanent SONAR_TOKEN secret is created.
The script checks the action's project/organization/region against reviewed config,
then verifies the existing project, visibility and gate before source submission.
Free analysis is limited to main and PRs targeting main; a migration branch is never
misrepresented as main. The user disabled automatic analysis on all three projects; real CI analysis is now active.

The organization owner enabled Secretless analysis for GitHub Actions; real CI exchanges and scans succeeded on 2026-12-26. This trust applies to all repository-bound projects in the organization
(currently the three migration destinations, and future bound projects). Sonar
permits any workflow/branch of a bound repository to obtain an Execute-analysis
token; it cannot restrict that trust to a particular workflow or branch. Token
lifetime stays at the default 30 minutes. Fork PRs do not receive GitHub OIDC write
permission. The workflow's own Free/main and binding guards are additional checks,
not a claim that the service's organization-wide trust is branch-restricted.

Configured analysis scope: `src/**,scripts/**,.github/workflows/**`.
Third-party generated grammar, model weights/data, build outputs and dependency
checkouts are excluded. The grammar project scans maintained scripts/workflows;
generation, byte hashes and .NET 8 package consumption remain separate gates.
Only real scanner processing and a computed gate count as successful analysis.
The earlier automatic scan of an empty default branch is not a passing baseline.

References:
- https://docs.sonarsource.com/sonarqube-cloud/analyzing-source-code/ci-based-analysis/secretless-analysis
- https://github.com/SonarSource/sonarqube-auth-action

## Processed pull-request analysis

PR #1 passed the unchanged Sonar way gate in GitHub Actions run [52028241871](https://github.com/SQLineage/sqlineage-parsing/actions/runs/52028241871),
with 92.2% measured coverage, security/reliability/maintainability A, 0%
duplication and all security hotspots reviewed. The result is for the migration
PR targeting main, not the earlier empty main-branch automatic scan.

Pester 5.7.1 PowerShell coverage is measured while executing the existing guard
regressions, real package/license validations and independent consumers (parsers)
or source-byte checks and actual pinned ANTLR regeneration (grammar). The JaCoCo
line hits are converted to Sonar generic coverage without inferred hits. External
mutation-process mocks test orchestration failure handling; they do not claim
additional killed mutants or replace the separate full mutation workflow.

The user confirmed revoking the onboarding token. CI uses only short-lived
OIDC tokens; no paid plan, trial, visibility change or gate exemption was used.
The free GitHub Dependency graph was enabled and confirmed. Dependency review and the aggregate quality gate passed after rerunning their failed jobs; no paid feature or gate exemption was used.
