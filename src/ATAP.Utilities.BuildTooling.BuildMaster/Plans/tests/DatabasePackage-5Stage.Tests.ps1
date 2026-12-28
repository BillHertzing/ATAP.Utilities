#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }
# AI assisted using Powershell.instructions.md as guidelines
# Pester 6.2+ static-contract tests for V4-E08 / DBA2-T03: the
# DatabaseChangePackage-5Stage OtterScript plan must be a thin runner plan,
# and the runner script must preserve the contracts the plan depends on.

BeforeAll {
    $script:PlansDir   = Join-Path $PSScriptRoot '..'
    $script:fixtureSource631 = [IO.Path]::GetFullPath((Join-Path $script:PlansDir '../../..'))
    $script:PlanPath   = Join-Path $script:PlansDir 'DatabaseChangePackage-5Stage.otter'
    $script:RunnerPath = Join-Path $script:PlansDir 'Invoke-DatabasePackageBuildMasterStage.ps1'
    $script:PlanText   = Get-Content -LiteralPath $script:PlanPath -Raw
    $script:RunnerText = Get-Content -LiteralPath $script:RunnerPath -Raw
}

Describe 'Stage run-context retention (the LF021 capture/resume exception is retired)' -Tag 'RunContextRetention' {
    BeforeAll {
        $tokens = $null; $errors = $null
        $runnerAst = [Management.Automation.Language.Parser]::ParseFile($script:RunnerPath, [ref]$tokens, [ref]$errors)
        if ($errors.Count) { throw 'Runner parse failed' }
        $initialization = @($runnerAst.FindAll({
            param($node) $node -is [Management.Automation.Language.AssignmentStatementAst] -and
                $node.Left.Extent.Text -ceq '$contextDirectory' -and
                $node.Right.Extent.Text -match '^Initialize-BuildMasterRunContextDirectory\s'
        }, $true))
        if ($initialization.Count -ne 1) { throw 'Expected one actual runner initializer call' }
        $script:retentionInitializerText = $initialization[0].Extent.Text
        $script:retentionInitialization = [scriptblock]::Create($initialization[0].Extent.Text + "`n" + '$contextDirectory')

        # Load the real path/initializer/sweep definitions, without running the stage entrypoint.
        $commonAst = [Management.Automation.Language.Parser]::ParseFile(
            (Join-Path $script:PlansDir 'BuildMasterRunContext.Common.ps1'), [ref]$tokens, [ref]$errors)
        if ($errors.Count) { throw 'Common source parse failed' }
        foreach ($name in @('Resolve-BuildMasterRunContextPath', 'Clear-OldBuildMasterRunContexts', 'Initialize-BuildMasterRunContextDirectory')) {
            $definition = @($commonAst.FindAll({
                param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name
            }, $true))
            if ($definition.Count -ne 1) { throw 'Expected one real Common helper definition' }
            . ([scriptblock]::Create($definition[0].Extent.Text))
        }
        $script:retentionFixtureRoot = $env:ATAP_NO_PRUNE_TEST_ROOT
        if ([string]::IsNullOrWhiteSpace($script:retentionFixtureRoot)) {
            $script:retentionFixtureRoot = Join-Path $script:fixtureSource631 '_generated/tests/RunContextRetention'
        }
        if (-not [IO.Path]::IsPathFullyQualified($script:retentionFixtureRoot) -or
            $script:retentionFixtureRoot -notmatch '[/\\]_generated[/\\]') { throw 'Disposable fixture root must be absolute under _generated' }
    }

    BeforeEach { Mock Write-PSFMessage {} }

    It 'initializes the run context with the fixed 14-day sweep' {
        $script:retentionInitializerText | Should -Match '-RetentionDays 14\s*$'
    }
    It 'sweeps contexts older than 14 days and keeps recent ones through the actual initializer' {
        # Each source root is disposable; the real _generated/buildmaster root is never passed.
        $SourcePath = Join-Path $script:retentionFixtureRoot ([guid]::NewGuid().ToString('N'))
        $BuildMasterBuildId = 'fresh-build'
        $oldPath = Join-Path $SourcePath '_generated/buildmaster/old-build'
        $recentPath = Join-Path $SourcePath '_generated/buildmaster/recent-build'
        [void](New-Item -ItemType Directory -Path $oldPath, $recentPath -Force)
        [IO.Directory]::SetLastWriteTimeUtc($oldPath, [DateTime]::UtcNow.AddDays(-30))
        [IO.Directory]::SetLastWriteTimeUtc($recentPath, [DateTime]::UtcNow.AddDays(-10))
        $contextDirectory = & $script:retentionInitialization

        $contextDirectory | Should -BeExactly ([IO.Path]::GetFullPath((Join-Path $SourcePath '_generated/buildmaster/fresh-build')))
        Test-Path -LiteralPath $contextDirectory -PathType Container | Should -BeTrue
        Test-Path -LiteralPath $recentPath -PathType Container | Should -BeTrue
        Test-Path -LiteralPath $oldPath -PathType Container | Should -BeFalse
    }
    It 'carries no LF release phase, approval or gate helper' {
        $script:RunnerText | Should -Not -Match 'LFRelease|DatabasePackageLFReleaseGate|Enter-DatabaseLFReleaseGate|Complete-DatabaseLFCapture'
        Test-Path -LiteralPath (Join-Path $script:PlansDir 'DatabasePackageLFReleaseGate.ps1') | Should -BeFalse
        @(Get-ChildItem -LiteralPath $script:PlansDir -File -Filter 'DatabaseLF021-*.otter').Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $script:PlansDir 'DatabaseChangePackage-LF021-Gated.pipeline.json') | Should -BeFalse
    }
}
Describe 'Organization boundary stage forwarding' -Tag 'UL1617' {
    BeforeEach {
        $script:seenOrganization1617 = $null
        # The package version is a parameter, never a literal the stage depends on.
        $script:packageVersion1617 = 'synthetic-1617.0-param'
        Mock Write-PSFMessage {}
        Mock Test-Path { $true }
        Mock Invoke-DatabasePackageRehearsal {
            $script:seenOrganization1617 = @{} + $PesterBoundParameters
            [pscustomobject]@{ Success = $true }
        }
    }
    It 'supplies the rehearsal boundary contract and raw immutable identity to the package selector' {
        Invoke-DatabasePackageTierRehearsal -NupkgPath 'C:/mock1617.nupkg' -Application ATAPUtilities -Tier Experimental -BuildId 1617 -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -SourcePath $script:fixtureSource631 -ExpectedPackageName ATAPUtilities.Database -ExpectedPackageVersion $script:packageVersion1617 -Confirm:$false | Out-Null
        $script:seenOrganization1617.FixtureContractPath | Should -BeExactly (Join-Path $script:fixtureSource631 'Database/Verify/RehearsalBoundaries.json')
        $script:seenOrganization1617.ExpectedPackageVersion | Should -BeExactly $script:packageVersion1617
        foreach ($legacyKey1617 in @('LoginFixturePath', 'DecryptFixturePath', 'OrganizationFixturePath')) {
            $script:seenOrganization1617.ContainsKey($legacyKey1617) | Should -BeFalse
        }
        Should -Invoke Invoke-DatabasePackageRehearsal -Times 1 -Exactly
    }
    It 'blocks the stage when incremental rehearsal reports failure' {
        Mock Invoke-DatabasePackageRehearsal { [pscustomobject]@{ Success = $false; ValidateOutput = 'synthetic failure' } }
        { Invoke-DatabasePackageTierRehearsal -NupkgPath 'C:/mock1617.nupkg' -Application ATAPUtilities -Tier Experimental -BuildId 1617 -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -SourcePath $script:fixtureSource631 -ExpectedPackageName ATAPUtilities.Database -ExpectedPackageVersion $script:packageVersion1617 -Confirm:$false } | Should -Throw '*rehearsal FAILED*'
    }
    It 'wires a contract file that exists in this source tree' {
        $contract1617 = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../../../Database/Verify/RehearsalBoundaries.json'))
        Test-Path -LiteralPath $contract1617 -PathType Leaf | Should -BeTrue
        $stageText1617 = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../Invoke-DatabasePackageBuildMasterStage.ps1') -Raw
        $stageText1617 | Should -Match ([regex]::Escape("FixtureContractPath = Join-Path `$validatedFixture.SourcePath 'Database/Verify/RehearsalBoundaries.json'"))
        $stageText1617 | Should -Not -Match 'Verify_(Login|Decrypt|Organization)_V00'
    }
}

Describe 'V4-E08 plan shape: DatabaseChangePackage-5Stage.otter is a thin runner plan' {

    It 'plan and runner files both exist' {
        $script:PlanPath   | Should -Exist
        $script:RunnerPath | Should -Exist
    }

    It 'every pwsh launch passes -NonInteractive as a pwsh option, before -File' {
        # BuildMaster never writes to or closes stdin, so a prompt would hang the stage forever
        # (execution 22999). Arguments after -File go to the script, so the switch must precede -File.
        $fileNames = [regex]::Matches($script:PlanText, '(?im)^\s*FileName:\s*(?<exe>[^,\r\n]+?)\s*,\s*$')
        $fileNames.Count | Should -BeGreaterThan 0 -Because 'the plan must launch at least one process'
        foreach ($m in $fileNames) {
            $m.Groups['exe'].Value | Should -Match '(?i)^"?(pwsh|powershell)(\.exe)?"?$' -Because 'an unrecognized launcher would escape this check'
        }
        $launches = [regex]::Matches($script:PlanText, '(?ims)^\s*FileName:\s*"?(?:pwsh|powershell)(?:\.exe)?"?\s*,\s*\r?\n\s*Arguments:\s*>>(?<args>.*?)>>')
        $launches.Count | Should -Be $fileNames.Count -Because 'every FileName line must be followed by its Arguments block'
        foreach ($l in $launches) {
            $a = $l.Groups['args'].Value
            $fileAt = $a.IndexOf('-File', [StringComparison]::OrdinalIgnoreCase)
            $fileAt | Should -BeGreaterOrEqual 0
            $a.Substring(0, $fileAt) | Should -Match '(?i)(^|\s)-NonInteractive(\s|$)'
            $a | Should -Not -Match '(?i)-NoProfile'
        }
    }

    It 'plan contains no Stage blocks (runner owns stage branching)' {
        $script:PlanText | Should -Not -Match '(?im)^\s*stage\s+\w+\s*\{'
    }

    It 'plan contains exactly one Exec block' {
        $execMatches = [regex]::Matches($script:PlanText, '(?im)^\s*Exec\s*\(')
        $execMatches.Count | Should -Be 1
    }

    It 'the single Exec invokes pwsh -File with the runner script' {
        $script:PlanText | Should -Match 'FileName:\s*pwsh'
        $script:PlanText | Should -Match '-File\s+"\$InvokeDatabasePackageStageScript"'
    }

    It 'plan enables normal PowerShell profiles' {
        $script:PlanText | Should -Not -Match '(?i)-NoProfile\b'
    }

    It 'plan contains no inline pwsh -Command blocks' {
        $script:PlanText | Should -Not -Match '(?i)-NoProfile\s+-Command\s'
    }

    It 'plan does not pass any ApiKey on the command line' {
        $script:PlanText | Should -Not -Match '(?i)-ProGetApiKey\b'
        $script:PlanText | Should -Not -Match '(?i)-ApiKey\s+["\$]'
    }

    It 'plan does not contain a $Decrypt( call' {
        $script:PlanText | Should -Not -Match '\$Decrypt\('
    }

    It 'plan does not assign $env:PROGET_* inside an Arguments block' {
        $script:PlanText | Should -Not -Match '\$\$env:PROGET_[A-Z_]+\s*=\s*[''"]'
    }

    It 'plan does not embed a literal Database application name' {
        # Plan must read $DatabaseApplication from BuildMaster Application
        # Variables, not hard-code names like ATAPUtilities or AceCommander.
        $script:PlanText | Should -Not -Match '(?i)Database\\(ATAPUtilities|AceCommander)\b'
        $script:PlanText | Should -Match '-DatabaseApplication\s+"\$DatabaseApplication"'
    }

    It 'plan passes the BuildMaster stage name explicitly via $PipelineStageName' {
        $script:PlanText | Should -Match '-Stage\s+"\$PipelineStageName"'
    }

    It 'plan passes the required runner parameters' {
        $script:PlanText | Should -Match '-BuildMasterBuildId\s+"\$BuildMasterBuildId"'
        $script:PlanText | Should -Match '-ApplicationName\s+"\$ApplicationName"'
        $script:PlanText | Should -Match '-DatabaseStream\s+"\$DatabaseStream"'
        $script:PlanText | Should -Match '-ProGetUrl\s+"\$ProGetBaseUrl"'
    }

    It 'plan passes the per-tier connection-string secret NAMES (not values) for apply/rehearsal' {
        $script:PlanText | Should -Match '-ExperimentalDatabaseDBConnectionStringSecretName\s+"\$ExperimentalDatabaseDBConnectionStringSecretName"'
        $script:PlanText | Should -Match '-DevelopmentDatabaseDBConnectionStringSecretName\s+"\$DevelopmentDatabaseDBConnectionStringSecretName"'
        $script:PlanText | Should -Match '-IntegrationDatabaseDBConnectionStringSecretName\s+"\$IntegrationDatabaseDBConnectionStringSecretName"'
        $script:PlanText | Should -Match '-QADatabaseDBConnectionStringSecretName\s+"\$QADatabaseDBConnectionStringSecretName"'
        $script:PlanText | Should -Match '-ProductionDatabaseDBConnectionStringSecretName\s+"\$ProductionDatabaseDBConnectionStringSecretName"'
    }

    It 'plan passes the explicit deployment-principal audit policy without credentials' {
        foreach ($name in @(
            'ExperimentalDatabaseDeploymentSqlInstance',
            'DevelopmentDatabaseDeploymentSqlInstance',
            'IntegrationDatabaseDeploymentSqlInstance',
            'QADatabaseDeploymentSqlInstance',
            'ProductionDatabaseDeploymentSqlInstance',
            'DatabaseDeploymentExpectedHostName',
            'DatabaseDeploymentServiceAccount',
            'DatabaseDeploymentExpectedAccountSid',
            'DatabaseDeploymentAllowedInstanceNames',
            'DatabaseDeploymentApprovedDatabaseNames'
        )) {
            $script:PlanText | Should -Match ('-{0}\s+"\${0}"' -f $name)
        }
        $script:PlanText | Should -Not -Match '-DatabaseDeploymentSqlInstance\s'
    }

    It 'plan references the runner script via $BuildMasterPlanScriptDir + Invoke-DatabasePackageBuildMasterStage.ps1' {
        $script:PlanText | Should -Match 'set\s+\$BuildMasterPlanScriptDir\s*=\s*\$PathCombine'
        $script:PlanText | Should -Match 'Invoke-DatabasePackageBuildMasterStage\.ps1'
    }
}

Describe 'V4-E08 runner shape: Invoke-DatabasePackageBuildMasterStage.ps1 contract' {

    It 'runner declares the parameters the plan supplies' {
        foreach ($param in @(
            'BuildToolingModulePath',
            'SourcePath',
            'BuildMasterBuildId',
            'BuildNumber',
            'ExecutionId',
            'ApplicationName',
            'DatabaseApplication',
            'DatabaseStream',
            'ExcludedMigrationFileNames',
            'Branch',
            'Stage',
            'ProGetUrl',
            'ProGetApiKeySecretName'
        )) {
            $script:RunnerText | Should -Match "\[string\]\$\b$param\b"
        }
    }

    It 'runner carries only the canonical BuildMaster SecretName' {
        $script:RunnerText | Should -Match "ProGetApiKeySecretName\s*=\s*'ProGet\.BuildMaster\.API\.Key'"
        $script:RunnerText | Should -Not -Match 'PROGET_(?:BUILDMASTER|ADMIN)_API_KEY'
        $script:RunnerText | Should -Not -Match '\$ProGetApiKey\b'
    }

    It 'runner invokes Publish-DatabaseChangePackageToProGet (no inline dotnet nuget push)' {
        $script:RunnerText | Should -Match 'Publish-DatabaseChangePackageToProGet'
        $script:RunnerText | Should -Match '-ProGetBaseUrl\s+\$ProGetUrl'
        $script:RunnerText | Should -Not -Match 'dotnet\s+nuget\s+push'
    }

    It 'runner always binds the source-tree ProGet database commands' {
        $script:RunnerText | Should -Match "\.\s+\(Resolve-BuildToolingFunctionFile[^\r\n]+Publish-DatabaseChangePackageToProGet\.ps1'\)"
        $script:RunnerText | Should -Match "\.\s+\(Resolve-BuildToolingFunctionFile[^\r\n]+Promote-DatabaseChangePackage\.ps1'\)"
    }

    It 'runner invokes Promote-DatabaseChangePackage for non-Experimental tiers' {
        $script:RunnerText | Should -Match 'Promote-DatabaseChangePackage'
    }

    It 'runner invokes New-DatabaseChangePackage during the Experimental stage' {
        $script:RunnerText | Should -Match 'New-DatabaseChangePackage'
    }

    It 'runner always binds every canonical source-tree database-management command' {
        $script:RunnerText | Should -Match 'foreach\s+\(\$commandName\s+in\s+\$databaseManagementFunctionFiles\.Keys\)'
        $script:RunnerText | Should -Match '\.\s+\$candidate'
        $script:RunnerText | Should -Match 'Required database-management cmdlet'
    }

    It 'runner loads Microsoft.Data.SqlClient before binding typed database-management commands' {
        $typeGuardIdx = $script:RunnerText.IndexOf("'Microsoft.Data.SqlClient.SqlConnection' -as [type]")
        $dbatoolsIdx = $script:RunnerText.IndexOf('Import-Module -Name dbatools')
        $bindingLoopIdx = $script:RunnerText.IndexOf('foreach ($commandName in $databaseManagementFunctionFiles.Keys)')

        $typeGuardIdx | Should -BeGreaterThan 0
        $dbatoolsIdx | Should -BeGreaterThan $typeGuardIdx
        $bindingLoopIdx | Should -BeGreaterThan $dbatoolsIdx
        $script:RunnerText | Should -Match 'Microsoft\.Data\.SqlClient\.SqlConnection remains unavailable after importing dbatools'
    }

    It 'plan passes the exact migration exclusion application variable to the runner' {
        $script:PlanText | Should -Match '-ExcludedMigrationFileNames\s+"\$ExcludedMigrationFileNames"'
    }

    It 'runner parses, validates, records, and forwards exact migration exclusions' {
        $script:RunnerText | Should -Match '\$ExcludedMigrationFileNames\s+-split\s+'';'''
        $script:RunnerText | Should -Match 'GetFileName\(\$excludedMigration\)'
        $script:RunnerText | Should -Match 'ExcludedMigrationFileName''\]\s*=\s*\$excludedMigrations'
        $script:RunnerText | Should -Match 'ExcludedMigrations\s*=\s*\$excludedMigrations'
    }

    It 'runner invokes Get-DatabasePackageBuildContext' {
        $script:RunnerText | Should -Match 'Get-DatabasePackageBuildContext'
    }

    It 'runner binds Get-DatabasePackageBuildContext from the DatabasePackaging module source, where it now lives' {
        $script:RunnerText | Should -Match "\.\s+\(Resolve-BuildToolingFunctionFile\s+-ModuleName\s+'ATAP\.Utilities\.BuildTooling\.DatabasePackaging\.PowerShell'\s+-RelativePath\s+'public/Get-DatabasePackageBuildContext\.ps1'\)"
        $script:RunnerText | Should -Not -Match "Resolve-BuildToolingFunctionFile\s+-RelativePath\s+'public/Get-DatabasePackageBuildContext\.ps1'"
        $srcRoot = Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..')
        Join-Path $srcRoot 'ATAP.Utilities.BuildTooling.DatabasePackaging.PowerShell\public\Get-DatabasePackageBuildContext.ps1' | Should -Exist
    }

    It 'runner does not let an autoloaded installed module shadow the source-tree build context' {
        $script:RunnerText | Should -Match "Test-Path\s+-LiteralPath\s+'Function:\\Get-DatabasePackageBuildContext'"
        $script:RunnerText | Should -Not -Match 'Get-Command\s+-Name\s+Get-DatabasePackageBuildContext'
    }

    It 'runner uses the canonical per-build run-context directory' {
        $script:RunnerText | Should -Match 'Initialize-BuildMasterRunContextDirectory'
        $script:RunnerText | Should -Match "Join-Path[^\r\n]*PSScriptRoot[^\r\n]*BuildMasterRunContext\.Common\.ps1"
    }

    It 'runner writes per-package per-tier completion markers' {
        $script:RunnerText | Should -Match 'Set-DatabasePackageStageCompleted'
        $script:RunnerText | Should -Match 'Test-DatabasePackageStageCompleted'
        $script:RunnerText | Should -Match '\$databasePackageId\.\$Tier\.completed\.tmp'
    }

    It 'runner enforces the version.json ceiling clamp' {
        $script:RunnerText | Should -Match 'Get-BuildMasterAllowDecisions'
        $script:RunnerText | Should -Match 'exceeds version ceiling'
    }

    It 'runner uses the canonical database feed names' {
        $script:RunnerText | Should -Match "ExperimentalFeed\s*=\s*'database-experimental'"
        $script:RunnerText | Should -Match "DevelopmentFeed\s*=\s*'database-development'"
        $script:RunnerText | Should -Match "IntegrationFeed\s*=\s*'database-integration'"
        $script:RunnerText | Should -Match "QAFeed\s*=\s*'database-qa'"
        $script:RunnerText | Should -Match "ProductionFeed\s*=\s*'database-stable'"
    }

    It 'runner is invocable from PowerShell (parser succeeds with no errors)' {
        $tokens = $null
        $parseErrors = $null
        [System.Management.Automation.Language.Parser]::ParseFile(
            $script:RunnerPath, [ref]$tokens, [ref]$parseErrors) | Out-Null
        $parseErrors | Should -BeNullOrEmpty
    }
}

Describe 'Task 9.10 runner contract: per-tier apply + rehearsal-before-promotion are wired' {

    It 'runner declares the per-tier connection-string secret-name parameters' {
        foreach ($param in @(
            'ExperimentalDatabaseDBConnectionStringSecretName',
            'DevelopmentDatabaseDBConnectionStringSecretName',
            'IntegrationDatabaseDBConnectionStringSecretName',
            'QADatabaseDBConnectionStringSecretName',
            'ProductionDatabaseDBConnectionStringSecretName'
        )) {
            $script:RunnerText | Should -Match "\[string\]\$\b$param\b"
        }
    }

    It 'runner exposes -SkipRehearsal and -SkipApply switches' {
        $script:RunnerText | Should -Match '\[switch\]\$SkipRehearsal'
        $script:RunnerText | Should -Match '\[switch\]\$SkipApply'
    }

    It 'runner fails before publish or promotion when the tier database target is absent or apply is bypassed' {
        $script:RunnerText | Should -Match "cannot publish, promote, or complete package '.+': the corresponding connection-string secret name is not configured"
        $script:RunnerText | Should -Match "cannot publish, promote, or complete package '.+' while -SkipApply is supplied"
    }

    It 'runner enforces rehearsal BEFORE promotion (rehearsal call precedes the Promote call)' {
        $rehearsalIdx = $script:RunnerText.IndexOf('Invoke-DatabasePackageTierRehearsal `')
        $promoteIdx   = $script:RunnerText.IndexOf('$promotionResult = Promote-DatabaseChangePackage')
        $rehearsalIdx | Should -BeGreaterThan 0
        $promoteIdx   | Should -BeGreaterThan 0
        $rehearsalIdx | Should -BeLessThan $promoteIdx
    }

    It 'runner blocks the stage action when the rehearsal fails (throws on non-Success)' {
        $script:RunnerText | Should -Match 'rehearsal FAILED'
        $script:RunnerText | Should -Match 'stage action blocked'
    }

    It 'runner applies the package to the tier database via Invoke-Flyway migrate' {
        $script:RunnerText | Should -Match "FlywayCommand\s*=\s*'migrate'"
        $script:RunnerText | Should -Match 'Invoke-Flyway @flywayParameters'
    }

    It 'publishes and rehearses Experimental before applying the exact package to ExpDeveloper' {
        $publishIdx = $script:RunnerText.IndexOf('$publishResult = Publish-DatabaseChangePackageToProGet')
        $rehearsalIdx = $script:RunnerText.IndexOf('$rehearsalResult = Invoke-DatabasePackageTierRehearsal `', $publishIdx)
        $applyIdx   = $script:RunnerText.IndexOf('Invoke-DatabasePackageStageApply `', $rehearsalIdx)
        $publishIdx | Should -BeGreaterThan 0
        $rehearsalIdx | Should -BeGreaterThan $publishIdx
        $applyIdx   | Should -BeGreaterThan $rehearsalIdx
    }

    It 'runner fails closed through a read-only principal audit before any package action' {
        $script:RunnerText | Should -Match 'function\s+Assert-DatabasePackageDeploymentPrincipal'
        $script:RunnerText | Should -Match 'Get-SqlServiceLoginGrantTarget'
        $script:RunnerText | Should -Not -Match 'Set-SqlDatabasePackageDeploymentPrincipal'
        $auditIdx = $script:RunnerText.IndexOf('$principalAudit = Assert-DatabasePackageDeploymentPrincipal')
        $stageActionIdx = $script:RunnerText.IndexOf("if (`$Stage -eq 'Experimental')", $auditIdx)
        $auditIdx | Should -BeGreaterThan 0
        $stageActionIdx | Should -BeGreaterThan $auditIdx
    }

    It 'reuses the captured immutable Experimental package after publish succeeds but apply fails' {
        $resumeIdx = $script:RunnerText.IndexOf("Resume exact published package '")
        $retryRehearsalIdx = $script:RunnerText.IndexOf('$rehearsalResult = Invoke-DatabasePackageTierRehearsal `', $resumeIdx)
        $retryApplyIdx = $script:RunnerText.IndexOf('Invoke-DatabasePackageStageApply `', $retryRehearsalIdx)
        $buildIdx = $script:RunnerText.IndexOf('$nupkgPath = New-DatabaseChangePackage')

        $resumeIdx | Should -BeGreaterThan 0
        $retryRehearsalIdx | Should -BeGreaterThan $resumeIdx
        $retryApplyIdx | Should -BeGreaterThan $retryRehearsalIdx
        $retryRehearsalIdx | Should -BeLessThan $buildIdx
        $buildIdx | Should -BeGreaterThan $resumeIdx
        $script:RunnerText | Should -Match 'Experimental retry package drift'
        $script:RunnerText | Should -Match 'build and publish skipped'
        $script:RunnerText | Should -Match 'Get-FileHash\s+-LiteralPath\s+\$capturedNupkgPath\s+-Algorithm\s+SHA256'
    }

    It 'fails closed on Experimental -SkipRehearsal before build or publish' {
        $guardIdx = $script:RunnerText.IndexOf("if (`$Stage -eq 'Experimental' -and `$SkipRehearsal)")
        $buildIdx = $script:RunnerText.IndexOf('$nupkgPath = New-DatabaseChangePackage')
        $publishIdx = $script:RunnerText.IndexOf('$publishResult = Publish-DatabaseChangePackageToProGet')

        $guardIdx | Should -BeGreaterThan 0
        $guardIdx | Should -BeLessThan $buildIdx
        $guardIdx | Should -BeLessThan $publishIdx
        $script:RunnerText | Should -Match "cannot build, publish, rehearse, apply, or complete package '.+' while -SkipRehearsal is supplied"
    }

    It 'passes the exact Experimental package and configured target to both rehearsal paths' {
        $script:RunnerText | Should -Match '(?s)Rehearsing exact captured package.+?-NupkgPath\s+\$capturedNupkgPath.+?-Application\s+\$DatabaseApplication.+?-Tier\s+\$Stage.+?-BuildId\s+\$BuildMasterBuildId.+?-ConnectionStringSecretName\s+\$tierConnectionSecretName'
        $script:RunnerText | Should -Match '(?s)Rehearsing exact published package.+?-NupkgPath\s+\$nupkgPath.+?-Application\s+\$DatabaseApplication.+?-Tier\s+\$Stage.+?-BuildId\s+\$BuildMasterBuildId.+?-ConnectionStringSecretName\s+\$tierConnectionSecretName'
    }

    It 'promotes each later ProGet tier before applying the exact package to its database' {
        $promoteIdx = $script:RunnerText.IndexOf('$promotionResult = Promote-DatabaseChangePackage')
        $applyIdx   = $script:RunnerText.IndexOf('Invoke-DatabasePackageStageApply `', $promoteIdx)
        $promoteIdx | Should -BeGreaterThan 0
        $applyIdx   | Should -BeGreaterThan $promoteIdx
    }

    It 'writes stage completion only after the corresponding database apply' {
        $promoteIdx  = $script:RunnerText.IndexOf('$promotionResult = Promote-DatabaseChangePackage')
        $applyIdx    = $script:RunnerText.IndexOf('Invoke-DatabasePackageStageApply `', $promoteIdx)
        $completeIdx = $script:RunnerText.IndexOf('Set-DatabasePackageStageCompleted ', $applyIdx)
        $completeIdx | Should -BeGreaterThan $applyIdx
    }

    It 'runner takes a pre-migration snapshot for permanent tiers' {
        $script:RunnerText | Should -Match "permanentTiers\s*=\s*@\('Integration',\s*'QA',\s*'Production'\)"
        $script:RunnerText | Should -Match 'New-DatabasePreMigrationSnapshot'
    }

    It 'runner maps Integration and QA tiers to the Testing Flyway environment' {
        $script:RunnerText | Should -Match "'Integration'\s*\{\s*return 'Testing'"
        $script:RunnerText | Should -Match "'QA'\s*\{\s*return 'Testing'"
    }

    It 'runner writes a per-tier apply completion marker' {
        $script:RunnerText | Should -Match '\$DatabasePackageId\.\$Tier\.applied\.tmp'
        $script:RunnerText | Should -Match 'Get-DatabasePackageApplyMarkerPath'
    }

    It 'runner never passes a connection string or secret VALUE on a command line' {
        $script:RunnerText | Should -Not -Match '(?i)Server\s*=\s*[^;]+;\s*Database\s*='
        # The migrate path uses DBConnectionStringSecretName (a name), never an inline value.
        $script:RunnerText | Should -Match 'DBConnectionStringSecretName\s*=\s*\$ConnectionStringSecretName'
    }
}

Describe 'V4-E08 runner SEC-T1: no secret in command-line arguments or trace output' {

    It 'runner never spawns dotnet with an --api-key argument' {
        $script:RunnerText | Should -Not -Match '--api-key'
    }

    It 'runner does not contain a literal connection-string pattern' {
        $script:RunnerText | Should -Not -Match '(?i)Server\s*=\s*[^;]+;\s*Database\s*='
        $script:RunnerText | Should -Not -Match '(?i)Password\s*=\s*[''"]\w'
    }

    It 'runner never echoes $script:resolvedProGetApiKey into a string' {
        # The API key may appear in env-var assignments but not in interpolated log/trace lines.
        $patterns = @(
            'Write-PSFMessage[^\r\n]*\$script:resolvedProGetApiKey',
            'Add-DatabasePackagePublishTrace[^\r\n]*\$script:resolvedProGetApiKey',
            'Write-Output[^\r\n]*\$script:resolvedProGetApiKey'
        )
        foreach ($pattern in $patterns) {
            $script:RunnerText | Should -Not -Match $pattern
        }
    }
}

Describe 'V4-E08 skip-marker logic: completion marker prevents double-execution' {

    BeforeAll {
        $script:TempContextDir = Join-Path ([System.IO.Path]::GetTempPath()) (
            'DBA2-T03-' + [Guid]::NewGuid().ToString('N')
        )
        New-Item -ItemType Directory -Path $script:TempContextDir -Force | Out-Null

        # Load only the runner's function definitions. Dot-sourcing the whole
        # file would evaluate the mandatory script param block.
        $parseTokens = $null
        $parseErrors = $null
        $runnerAst = [System.Management.Automation.Language.Parser]::ParseFile(
            $script:RunnerPath,
            [ref] $parseTokens,
            [ref] $parseErrors
        )
        if ($parseErrors.Count -gt 0) {
            throw "Failed to parse runner: $($parseErrors[0].Message)"
        }
        $helperScript = (
            $runnerAst.FindAll({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst]
            }, $true) | ForEach-Object { $_.Extent.Text }
        ) -join [Environment]::NewLine

        # Stub Write-PSFMessage so dot-sourcing in a profile-less Pester run
        # does not depend on PSFramework.
        if (-not (Get-Command -Name Write-PSFMessage -ErrorAction SilentlyContinue)) {
            function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments)]$args) }
        }

        # Stub the BuildMasterRunContext.Common.ps1 dependencies; we only care
        # about the marker helpers in this Describe.
        function global:Initialize-BuildMasterRunContextDirectory { param($SourcePath, $BuildMasterBuildId) return $script:TempContextDir }
        function global:Read-BuildMasterRunContextJson { param($ContextDirectory) return $null }
        function global:Get-BuildMasterAllowDecisions { param($CeilingTier) return @{ Experimental = $true; Development = $true; Integration = $true; QA = $true; Production = $true } }
        function global:Write-BuildMasterRunStateFiles { param($StateFiles, $Values) }
        function global:Write-BuildMasterRunContextJson { param([Parameter(ValueFromRemainingArguments)]$args) }

        Invoke-Expression $helperScript
    }

    AfterAll {
        if (Test-Path -LiteralPath $script:TempContextDir) {
            Remove-Item -LiteralPath $script:TempContextDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        Remove-Item -Path Function:\Initialize-BuildMasterRunContextDirectory -ErrorAction SilentlyContinue
        Remove-Item -Path Function:\Read-BuildMasterRunContextJson -ErrorAction SilentlyContinue
        Remove-Item -Path Function:\Get-BuildMasterAllowDecisions -ErrorAction SilentlyContinue
        Remove-Item -Path Function:\Write-BuildMasterRunStateFiles -ErrorAction SilentlyContinue
        Remove-Item -Path Function:\Write-BuildMasterRunContextJson -ErrorAction SilentlyContinue
    }

    It 'Test-DatabasePackageStageCompleted returns $false before the marker exists' {
        (Test-DatabasePackageStageCompleted `
            -ContextDirectory $script:TempContextDir `
            -DatabasePackageId 'ATAPUtilities.Database' `
            -Tier 'Experimental') | Should -BeFalse
    }

    It 'Set-DatabasePackageStageCompleted writes a marker file at the expected path' {
        Set-DatabasePackageStageCompleted `
            -ContextDirectory $script:TempContextDir `
            -DatabasePackageId 'ATAPUtilities.Database' `
            -Tier 'Experimental' `
            -PackageVersion '1.0.0-experimental.42'

        $expectedPath = Join-Path $script:TempContextDir 'ATAPUtilities.Database.Experimental.completed.tmp'
        Test-Path -LiteralPath $expectedPath -PathType Leaf | Should -BeTrue
    }

    It 'Test-DatabasePackageStageCompleted returns $true after the marker exists' {
        (Test-DatabasePackageStageCompleted `
            -ContextDirectory $script:TempContextDir `
            -DatabasePackageId 'ATAPUtilities.Database' `
            -Tier 'Experimental') | Should -BeTrue
    }
}

Describe 'Task 9.10 behavior: per-tier apply + rehearsal helpers' {

    BeforeAll {
        $script:RunnerPath = Join-Path (Join-Path $PSScriptRoot '..') 'Invoke-DatabasePackageBuildMasterStage.ps1'

        # Load only the runner's function definitions (parsing the file would
        # evaluate the mandatory script param block + bottom invocation).
        $parseTokens = $null
        $parseErrors = $null
        $runnerAst = [System.Management.Automation.Language.Parser]::ParseFile(
            $script:RunnerPath, [ref] $parseTokens, [ref] $parseErrors)
        if ($parseErrors.Count -gt 0) { throw "Failed to parse runner: $($parseErrors[0].Message)" }
        $helperScript = (
            $runnerAst.FindAll({
                param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst]
            }, $true) | ForEach-Object { $_.Extent.Text }
        ) -join [Environment]::NewLine

        if (-not (Get-Command -Name Write-PSFMessage -ErrorAction SilentlyContinue)) {
            function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments)]$args) }
        }

        Invoke-Expression $helperScript

        $script:TempDir = Join-Path ([System.IO.Path]::GetTempPath()) ('DBA-T9_10-' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:TempDir -Force | Out-Null
        $script:TracePath = Join-Path $script:TempDir 'trace.log'
        # A real on-disk file standing in for the immutable nupkg.
        $script:FakeNupkg = Join-Path $script:TempDir 'ATAPUtilities.Database.1.0.0.nupkg'
        Set-Content -LiteralPath $script:FakeNupkg -Value 'fake' -Encoding utf8
    }

    AfterAll {
        if (Test-Path -LiteralPath $script:TempDir) {
            Remove-Item -LiteralPath $script:TempDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    Context 'Get-DatabaseTierEnvironment maps tiers to Flyway environments' {
        It '<Tier> -> <Expected>' -ForEach @(
            @{ Tier = 'Experimental'; Expected = 'Experimental' }
            @{ Tier = 'Development';  Expected = 'Development' }
            @{ Tier = 'Integration'; Expected = 'Testing' }
            @{ Tier = 'QA';          Expected = 'Testing' }
            @{ Tier = 'Production';  Expected = 'Production' }
        ) {
            (Get-DatabaseTierEnvironment -Tier $Tier) | Should -BeExactly $Expected
        }
    }

    Context 'Resolve-DatabaseTierConnectionSecretName' {
        It 'returns the configured name for the matching tier' {
            (Resolve-DatabaseTierConnectionSecretName -Tier 'Integration' `
                -IntegrationSecretName 'dbConnectionString-ATAPUtilities-localhost-Integration') |
                Should -BeExactly 'dbConnectionString-ATAPUtilities-localhost-Integration'
        }
        It 'returns empty string when the tier has no name configured' {
            (Resolve-DatabaseTierConnectionSecretName -Tier 'QA') | Should -BeExactly ''
        }
    }

    Context 'Resolve-DatabaseTierDeploymentSqlInstance' {
        It '<Tier> selects <Expected>' -ForEach @(
            @{ Tier = 'Experimental'; Expected = 'UTAT022\Expwhertzing' }
            @{ Tier = 'Development';  Expected = 'UTAT022\Devwhertzing' }
            @{ Tier = 'Integration';  Expected = 'UTAT022\Integration' }
            @{ Tier = 'QA';           Expected = 'UTAT022\QA' }
            @{ Tier = 'Production';   Expected = 'UTAT022\Production' }
        ) {
            (Resolve-DatabaseTierDeploymentSqlInstance -Tier $Tier `
                -ExperimentalSqlInstance 'UTAT022\Expwhertzing' `
                -DevelopmentSqlInstance 'UTAT022\Devwhertzing' `
                -IntegrationSqlInstance 'UTAT022\Integration' `
                -QASqlInstance 'UTAT022\QA' `
                -ProductionSqlInstance 'UTAT022\Production') | Should -BeExactly $Expected
        }

        It 'returns empty when the selected stage variable is not configured' {
            (Resolve-DatabaseTierDeploymentSqlInstance -Tier 'QA' `
                -IntegrationSqlInstance 'UTAT022\Integration') | Should -BeExactly ''
        }
    }

    Context 'Assert-DatabasePackageDeploymentPrincipal' {
        BeforeEach {
            function global:Get-SqlServiceLoginGrantTarget {
                param([Parameter(ValueFromRemainingArguments)]$a)
                $null = $a
                [PSCustomObject]@{
                    DatabaseName = 'ATAPUtilities'
                    Include = $true
                    IsCompliant = $true
                    ExclusionReason = $null
                    DriftReason = $null
                }
            }
        }

        AfterEach {
            Remove-Item Function:\Get-SqlServiceLoginGrantTarget -ErrorAction SilentlyContinue
        }

        It 'returns the one compliant explicitly admitted package target' {
            $result = Assert-DatabasePackageDeploymentPrincipal `
                -SqlInstance 'UTAT022\Integration' -ExpectedHostName 'UTAT022' `
                -ServiceAccount 'UTAT022\SvcBuildMaster' `
                -ExpectedAccountSid 'S-1-5-21-1-2-3-1001' `
                -AllowedInstanceName @('Integration') `
                -ApprovedDatabaseName @('ATAPUtilities') `
                -DatabaseApplication 'ATAPUtilities'
            $result.IsCompliant | Should -BeTrue
        }

        It 'rejects a package target absent from the explicit admission list before querying SQL' {
            { Assert-DatabasePackageDeploymentPrincipal `
                -SqlInstance 'UTAT022\Integration' -ExpectedHostName 'UTAT022' `
                -ServiceAccount 'UTAT022\SvcBuildMaster' `
                -ExpectedAccountSid 'S-1-5-21-1-2-3-1001' `
                -AllowedInstanceName @('Integration') `
                -ApprovedDatabaseName @('SomeOtherDatabase') `
                -DatabaseApplication 'ATAPUtilities' } |
                Should -Throw '*not explicitly admitted*'
        }

        It 'blocks deployment when the database role audit reports drift' {
            Remove-Item Function:\Get-SqlServiceLoginGrantTarget -ErrorAction SilentlyContinue
            function global:Get-SqlServiceLoginGrantTarget {
                param([Parameter(ValueFromRemainingArguments)]$a)
                $null = $a
                [PSCustomObject]@{
                    DatabaseName = 'ATAPUtilities'
                    Include = $true
                    IsCompliant = $false
                    ExclusionReason = $null
                    DriftReason = 'MissingDbOwnerMembership'
                }
            }
            { Assert-DatabasePackageDeploymentPrincipal `
                -SqlInstance 'UTAT022\Integration' -ExpectedHostName 'UTAT022' `
                -ServiceAccount 'UTAT022\SvcBuildMaster' `
                -ExpectedAccountSid 'S-1-5-21-1-2-3-1001' `
                -AllowedInstanceName @('Integration') `
                -ApprovedDatabaseName @('ATAPUtilities') `
                -DatabaseApplication 'ATAPUtilities' } |
                Should -Throw '*audit FAILED*MissingDbOwnerMembership*'
        }
    }

    Context 'Invoke-DatabasePackageStageApply policy' {
        It 'fails closed when no connection secret is configured' {
            { Invoke-DatabasePackageStageApply -ContextDirectory $script:TempDir `
                -DatabasePackageId 'ATAPUtilities.Database' -DatabaseApplication 'ATAPUtilities' `
                -PackageVersion '1.0.0' -Tier 'Development' -NupkgPath $script:FakeNupkg `
                -ConnectionStringSecretName '' -TracePath $script:TracePath } |
                Should -Throw '*connection-string secret name is not configured*'
        }

        It 'fails closed when -SkipApply is set even with a secret configured' {
            { Invoke-DatabasePackageStageApply -ContextDirectory $script:TempDir `
                -DatabasePackageId 'ATAPUtilities.Database' -DatabaseApplication 'ATAPUtilities' `
                -PackageVersion '1.0.0' -Tier 'Development' -NupkgPath $script:FakeNupkg `
                -ConnectionStringSecretName 'dbConnectionString-x' -SkipApply -TracePath $script:TracePath } |
                Should -Throw '*-SkipApply cannot be used in a passing BuildMaster stage*'
        }

        It 'applies and writes the .applied marker when a secret is configured' {
            Mock Invoke-DatabasePackageTierApply {
                [PSCustomObject]@{ Applied = $true; Environment = 'Development'; SnapshotPath = $null }
            }
            Invoke-DatabasePackageStageApply -ContextDirectory $script:TempDir `
                -DatabasePackageId 'ATAPUtilities.Database' -DatabaseApplication 'ATAPUtilities' `
                -PackageVersion '1.0.0' -Tier 'Development' -NupkgPath $script:FakeNupkg `
                -ConnectionStringSecretName 'dbConnectionString-x' -TracePath $script:TracePath
            $marker = Join-Path $script:TempDir 'ATAPUtilities.Database.Development.applied.tmp'
            Test-Path -LiteralPath $marker -PathType Leaf | Should -BeTrue
            Should -Invoke Invoke-DatabasePackageTierApply -Times 1 -Exactly
        }

        It 'is idempotent: a second apply with an existing marker does not re-invoke the apply worker' {
            Mock Invoke-DatabasePackageTierApply {
                [PSCustomObject]@{ Applied = $true; Environment = 'Development'; SnapshotPath = $null }
            }
            # Marker from the previous test already exists for Development.
            Invoke-DatabasePackageStageApply -ContextDirectory $script:TempDir `
                -DatabasePackageId 'ATAPUtilities.Database' -DatabaseApplication 'ATAPUtilities' `
                -PackageVersion '1.0.0' -Tier 'Development' -NupkgPath $script:FakeNupkg `
                -ConnectionStringSecretName 'dbConnectionString-x' -TracePath $script:TracePath
            Should -Invoke Invoke-DatabasePackageTierApply -Times 0 -Exactly
        }
    }

    Context 'Invoke-DatabasePackageTierRehearsal enforcement' {
        It 'throws (blocks Experimental apply or later promotion) when rehearsal reports Success=$false' {
            # Mock the resolved wrapper binding; a global stub is shadowed by BeforeAll's source definition.
            Mock Invoke-DatabasePackageRehearsal {
                [PSCustomObject]@{ Success = $false; ValidateOutput = 'boom' }
            }
            Mock Expand-DatabaseChangePackage { throw 'Unexpected package expansion in rehearsal-result unit test' }
            { Invoke-DatabasePackageTierRehearsal -NupkgPath $script:FakeNupkg `
                -Application 'ATAPUtilities' -Tier 'Development' -BuildId '123' `
                -ConnectionStringSecretName 'dbConnectionString-x' } | Should -Throw '*rehearsal FAILED*'
            Should -Invoke Invoke-DatabasePackageRehearsal -Times 1 -Exactly -Scope It
            Should -Invoke Expand-DatabaseChangePackage -Times 0 -Exactly -Scope It
        }

        It 'returns the result (allows promotion) when the rehearsal reports Success=$true' {
            Mock Invoke-DatabasePackageRehearsal {
                [PSCustomObject]@{ Success = $true; ElapsedSeconds = 1 }
            }
            Mock Expand-DatabaseChangePackage { throw 'Unexpected package expansion in rehearsal-result unit test' }
            $r = Invoke-DatabasePackageTierRehearsal -NupkgPath $script:FakeNupkg `
                -Application 'ATAPUtilities' -Tier 'Development' -BuildId '123' `
                -ConnectionStringSecretName 'dbConnectionString-x'
            @($r).Count | Should -Be 1
            $r.Success | Should -BeTrue
            Should -Invoke Invoke-DatabasePackageRehearsal -Times 1 -Exactly -Scope It
            Should -Invoke Expand-DatabaseChangePackage -Times 0 -Exactly -Scope It
        }
    }
}

# Helper-only tests: compile named AST function definitions, never the stage entry script.
BeforeAll {
    $tokens580 = $null; $errors580 = $null
    $ast580 = [Management.Automation.Language.Parser]::ParseFile($script:RunnerPath, [ref]$tokens580, [ref]$errors580)
    if ($errors580.Count) { throw 'Stage source parse failed' }
    foreach ($name580 in @('Get-DatabasePackageExpectedCatalogParameters', 'Get-DatabasePackageFixtureRehearsalParameters', 'Invoke-DatabasePackageTierRehearsal',
        'Invoke-DatabasePackageTierApply', 'Invoke-DatabasePackageStageApply',
        'Get-DatabaseTierEnvironment', 'Get-DatabasePackageApplyMarkerPath', 'Add-DatabasePackagePublishTrace')) {
        $nodes580 = @($ast580.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name580 }, $true))
        if ($nodes580.Count -ne 1) { throw 'Expected exactly one helper definition' }
        . ([scriptblock]::Create($nodes580[0].Extent.Text))
    }
    $db580 = Join-Path $script:PlansDir '../../ATAP.Utilities.DatabaseManagement.Powershell/public'
    foreach ($file580 in @('Invoke-DatabasePackageRehearsal.ps1', 'Invoke-Flyway.ps1',
        'Expand-DatabaseChangePackage.ps1', 'Get-DatabasePackageManifest.ps1')) {
        $astDependency580 = [Management.Automation.Language.Parser]::ParseFile((Join-Path $db580 $file580), [ref]$tokens580, [ref]$errors580)
        if ($errors580.Count -or @($astDependency580.EndBlock.Statements | Where-Object { $_ -isnot [Management.Automation.Language.FunctionDefinitionAst] }).Count) {
            throw 'Unexpected executable dependency source'
        }
        foreach ($definition580 in $astDependency580.EndBlock.Statements) { . ([scriptblock]::Create($definition580.Extent.Text)) }
    }
    if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
        function Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$rest) }
    }
}

Describe 'Selected immutable database catalog maps (580)' -Tag 'Unit' {
    BeforeEach {
        $script:seen580 = $null
        Mock Write-PSFMessage {}
        Mock Test-Path { $true }
        Mock Expand-DatabaseChangePackage { 'D:/ATAPArtifacts/mock580-expanded' }
        Mock Get-DatabasePackageManifest { [pscustomobject]@{ dbChangeUnit = 'ATAPUtilities.Database'; appVersion = 'fixture' } }
        Mock Remove-Item {}
        Mock Set-Content { throw 'Unexpected marker write' }
        Mock Add-DatabasePackagePublishTrace {}
        Mock Invoke-DatabasePackageRehearsal {
            $script:seen580 = @{} + $PesterBoundParameters
            [pscustomobject]@{ Success = $true }
        }
        Mock Invoke-Flyway {
            $script:seen580 = @{} + $PesterBoundParameters
            [pscustomobject]@{ Success = $true }
        }
    }

    It 'selects the exact tuple on first capture and matching resume' -ForEach @(
        @{ Captured = $null }
        @{ Captured = [pscustomobject]@{ DatabaseApplication = 'ATAPUtilities'; DatabasePackageId = 'ATAPUtilities.Database'; DatabaseStream = '' } }
    ) {
        $map = Get-DatabasePackageExpectedCatalogParameters -DatabaseApplication ATAPUtilities -DatabasePackageId ATAPUtilities.Database -CapturedContext $Captured
        $map.Count | Should -Be 1
        $map.ExpectedDatabaseName | Should -BeExactly 'ATAPUtilities'
    }

    It 'omits bindings for unrelated tuple <Label>' -ForEach @(
        @{ Label = 'application'; App = 'Other'; Id = 'Other.Database'; Stream = '' }
        @{ Label = 'stream'; App = 'ATAPUtilities'; Id = 'ATAPUtilities.Other.Database'; Stream = 'Other' }
        @{ Label = 'case'; App = 'ataputilities'; Id = 'ATAPUtilities.Database'; Stream = '' }
        @{ Label = 'other package'; App = 'ATAPUtilities'; Id = 'Other.Database'; Stream = '' }
    ) {
        (Get-DatabasePackageExpectedCatalogParameters -DatabaseApplication $App -DatabasePackageId $Id -DatabaseStream $Stream).Count | Should -Be 0
    }

    It 'refuses incomplete or changed selected captured identity' -ForEach @(
        @{ Captured = [pscustomobject]@{ DatabaseApplication = 'ATAPUtilities'; DatabasePackageId = 'ATAPUtilities.Database' } }
        @{ Captured = [pscustomobject]@{ DatabaseApplication = 'Other'; DatabasePackageId = 'ATAPUtilities.Database'; DatabaseStream = '' } }
    ) {
        { Get-DatabasePackageExpectedCatalogParameters -DatabaseApplication ATAPUtilities -DatabasePackageId ATAPUtilities.Database -CapturedContext $Captured } | Should -Throw '*Captured database identity*'
    }

    It 'cannot turn a selected capture into an unrelated tuple' {
        $capture = [pscustomobject]@{ DatabaseApplication = 'ATAPUtilities'; DatabasePackageId = 'ATAPUtilities.Database'; DatabaseStream = '' }
        { Get-DatabasePackageExpectedCatalogParameters -DatabaseApplication Other -DatabasePackageId Other.Database -CapturedContext $capture } | Should -Throw '*identity changed*'
    }

    It 'binds rehearsal target and exact ordered history' {
        Invoke-DatabasePackageTierRehearsal -NupkgPath 'D:/ATAPArtifacts/mock580.nupkg' -Application ATAPUtilities -Tier Experimental -BuildId 580 -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -SourcePath $script:fixtureSource631 -ExpectedPackageName ATAPUtilities.Database -ExpectedPackageVersion fixture -Confirm:$false | Out-Null
        $script:seen580.ExpectedSourceDatabaseName | Should -BeExactly 'ATAPUtilities'
        ($script:seen580.FlywayAdditionalArgs -join '|') | Should -BeExactly '-defaultSchema=dbo|-table=flyway_schema_history'
    }

    It 'keeps generic rehearsal keys omitted' {
        Invoke-DatabasePackageTierRehearsal -NupkgPath 'D:/ATAPArtifacts/mock580.nupkg' -Application Other -Tier Experimental -BuildId 580 -ConnectionStringSecretName Test.Secret -Confirm:$false | Out-Null
        $script:seen580.ContainsKey('ExpectedSourceDatabaseName') | Should -BeFalse
        $script:seen580.ContainsKey('FlywayAdditionalArgs') | Should -BeFalse
    }

    It 'binds apply target history and empty shared location' {
        Invoke-DatabasePackageTierApply -NupkgPath 'D:/ATAPArtifacts/mock580.nupkg' -Application ATAPUtilities -DatabasePackageId ATAPUtilities.Database -PackageVersion fixture -Tier Experimental -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -Confirm:$false | Out-Null
        $script:seen580.ExpectedDatabaseName | Should -BeExactly 'ATAPUtilities'
        ($script:seen580.FlywayAdditionalArgs -join '|') | Should -BeExactly '-defaultSchema=dbo|-table=flyway_schema_history'
        $script:seen580.ContainsKey('FlywaySharedSqlMigrationsPath') | Should -BeTrue
        $script:seen580.FlywaySharedSqlMigrationsPath | Should -BeExactly ''
    }

    It 'keeps generic apply keys omitted' {
        Invoke-DatabasePackageTierApply -NupkgPath 'D:/ATAPArtifacts/mock580.nupkg' -Application Other -DatabasePackageId Other.Database -PackageVersion fixture -Tier Experimental -ConnectionStringSecretName Test.Secret -Confirm:$false | Out-Null
        foreach ($key in @('ExpectedDatabaseName', 'FlywayAdditionalArgs', 'FlywaySharedSqlMigrationsPath')) { $script:seen580.ContainsKey($key) | Should -BeFalse }
    }

    It 'refuses wrong expected application before rehearsal or apply effects' {
        { Invoke-DatabasePackageTierRehearsal -NupkgPath 'D:/ATAPArtifacts/mock580.nupkg' -Application Other -Tier Experimental -BuildId 580 -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -Confirm:$false } | Should -Throw '*Expected rehearsal catalog*'
        { Invoke-DatabasePackageTierApply -NupkgPath 'D:/ATAPArtifacts/mock580.nupkg' -Application Other -DatabasePackageId Other.Database -PackageVersion fixture -Tier Experimental -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -Confirm:$false } | Should -Throw '*Expected apply catalog*'
        Should -Invoke Invoke-DatabasePackageRehearsal -Times 0 -Exactly -Scope It
        Should -Invoke Expand-DatabaseChangePackage -Times 0 -Exactly -Scope It
        Should -Invoke Invoke-Flyway -Times 0 -Exactly -Scope It
    }

    It 'does not invoke rehearsal or native helper under WhatIf' {
        Invoke-DatabasePackageTierRehearsal -NupkgPath 'D:/ATAPArtifacts/mock580.nupkg' -Application ATAPUtilities -Tier Experimental -BuildId 580 -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -SourcePath $script:fixtureSource631 -ExpectedPackageName ATAPUtilities.Database -ExpectedPackageVersion fixture -WhatIf
        Invoke-DatabasePackageTierApply -NupkgPath 'D:/ATAPArtifacts/mock580.nupkg' -Application ATAPUtilities -DatabasePackageId ATAPUtilities.Database -PackageVersion fixture -Tier Experimental -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -WhatIf
        Should -Invoke Invoke-DatabasePackageRehearsal -Times 0 -Exactly -Scope It
        Should -Invoke Invoke-Flyway -Times 0 -Exactly -Scope It
    }

    It 'refuses mismatched stage expectation even when marker already exists' {
        { Invoke-DatabasePackageStageApply -ContextDirectory 'D:/ATAPArtifacts/mock580' -DatabasePackageId Other.Database -DatabaseApplication Other -PackageVersion fixture -Tier Experimental -NupkgPath 'D:/ATAPArtifacts/mock580.nupkg' -ConnectionStringSecretName Test.Secret -TracePath 'D:/ATAPArtifacts/mock580/trace.log' -ExpectedDatabaseName ATAPUtilities -Confirm:$false } | Should -Throw '*Expected stage catalog*'
        Should -Invoke Invoke-Flyway -Times 0 -Exactly -Scope It
        Should -Invoke Set-Content -Times 0 -Exactly -Scope It
    }
}

# A zip cannot hold an empty folder, so a package with no seed files expands without db\seeds,
# and Invoke-Flyway refuses a missing FlywayDataPath. The apply helper stands in an empty folder
# only when the manifest lists no seed files (Sprint 0017, 0.1.29 Experimental resume, 23092).
Describe 'Tier apply missing db\seeds' -Tag 'Unit' {
    BeforeEach {
        $script:seedsApply = Join-Path $TestDrive ("apply-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $script:seedsApply 'db\migrations') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $script:seedsApply 'flyway.toml') -Value '[flyway]'
        $script:seedsNupkg = Join-Path $TestDrive 'Fixture.Database.0.1.0.nupkg'
        Set-Content -LiteralPath $script:seedsNupkg -Value 'expansion is mocked'
        $script:seedsSeen = $null
        Mock Write-PSFMessage {}
        Mock Remove-Item {}
        Mock Expand-DatabaseChangePackage { $script:seedsApply }
        Mock Invoke-Flyway {
            $script:seedsSeen = @{ DataPath = $FlywayDataPath; Existed = (Test-Path -LiteralPath $FlywayDataPath -PathType Container) }
            [pscustomobject]@{ Success = $true }
        }
    }

    It 'creates an empty db\seeds and applies when the manifest lists no seeds' {
        Mock Get-DatabasePackageManifest { [pscustomobject]@{ files = @([pscustomobject]@{ path = 'db/migrations/V00010__X.sql'; kind = 'migration' }) } }
        $r = Invoke-DatabasePackageTierApply -NupkgPath $script:seedsNupkg -Application ATAPUtilities -DatabasePackageId ATAPUtilities.Database -PackageVersion fixture -Tier Experimental -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -Confirm:$false
        $r.Applied | Should -BeTrue
        $script:seedsSeen.Existed | Should -BeTrue
        $script:seedsSeen.DataPath | Should -BeExactly (Join-Path $script:seedsApply 'db\seeds')
        @(Get-ChildItem -LiteralPath (Join-Path $script:seedsApply 'db\seeds') -Force).Count | Should -Be 0
    }

    It 'refuses before Flyway when the manifest lists seed files (<Label>)' -ForEach @(
        @{ Label = 'kind seed'; Entry = [pscustomobject]@{ path = 'db/seeds/D.csv'; kind = 'seed' } }
        @{ Label = 'seeds path only'; Entry = [pscustomobject]@{ path = 'db/seeds/D.csv'; kind = 'other' } }
    ) {
        $script:seedsEntry = $Entry
        Mock Get-DatabasePackageManifest { [pscustomobject]@{ files = @($script:seedsEntry) } }
        { Invoke-DatabasePackageTierApply -NupkgPath $script:seedsNupkg -Application ATAPUtilities -DatabasePackageId ATAPUtilities.Database -PackageVersion fixture -Tier Experimental -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -Confirm:$false } |
            Should -Throw '*manifest lists 1 seed file*'
        Should -Invoke Invoke-Flyway -Times 0 -Exactly -Scope It
        Test-Path -LiteralPath (Join-Path $script:seedsApply 'db\seeds') | Should -BeFalse
    }

    It 'keeps an existing db\seeds as the data path' {
        New-Item -ItemType Directory -Path (Join-Path $script:seedsApply 'db\seeds') | Out-Null
        Set-Content -LiteralPath (Join-Path $script:seedsApply 'db\seeds\D.csv') -Value 'a,b'
        Mock Get-DatabasePackageManifest { [pscustomobject]@{ files = @([pscustomobject]@{ path = 'db/seeds/D.csv'; kind = 'seed' }) } }
        (Invoke-DatabasePackageTierApply -NupkgPath $script:seedsNupkg -Application ATAPUtilities -DatabasePackageId ATAPUtilities.Database -PackageVersion fixture -Tier Experimental -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -Confirm:$false).Applied | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:seedsApply 'db\seeds\D.csv') | Should -BeTrue
    }
}

Describe 'Tier apply restores backup access' -Tag 'Unit' {
    BeforeAll {
        function New-DatabasePreMigrationSnapshot { param($DBConnectionStringSecretName, $Application, $DatabaseName, $RepositoryRoot) }
        function Set-DatabaseBackupPrincipal { [CmdletBinding(SupportsShouldProcess)] param($DBConnectionStringSecretName, $DatabaseName) }
        $script:applyBackupAccess = {
            param([string]$Tier, [string]$Application, [switch]$WhatIf)
            Invoke-DatabasePackageTierApply -NupkgPath $script:accessNupkg -Application $Application -DatabasePackageId "$Application.Database" `
                -PackageVersion fixture -Tier $Tier -ConnectionStringSecretName Test.Secret -Confirm:$false -WhatIf:$WhatIf
        }
    }

    BeforeEach {
        $SourcePath = $TestDrive
        $script:accessApply = Join-Path $TestDrive ("access-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $script:accessApply 'db\seeds') -Force | Out-Null
        $script:accessNupkg = Join-Path $TestDrive 'Access.Database.0.1.0.nupkg'
        Set-Content -LiteralPath $script:accessNupkg -Value 'expansion is mocked'
        $script:accessOrder = [Collections.Generic.List[string]]::new()
        Mock Write-PSFMessage {}
        Mock Remove-Item {}
        Mock Expand-DatabaseChangePackage { $script:accessApply }
        Mock Get-DatabasePackageManifest { [pscustomobject]@{ files = @() } }
        Mock New-DatabasePreMigrationSnapshot { $script:accessOrder.Add('Snapshot'); [pscustomobject]@{ SnapshotPath = 'x.bak' } }
        Mock Set-DatabaseBackupPrincipal { $script:accessOrder.Add('BackupAccess'); [pscustomobject]@{ Status = 'Granted' } }
        Mock Invoke-Flyway { $script:accessOrder.Add('Flyway'); [pscustomobject]@{ Success = $true } }
    }

    It 'restores it for Production after the snapshot and before Flyway' {
        (& $script:applyBackupAccess -Tier Production -Application ATAPUtilities).Applied | Should -BeTrue
        $script:accessOrder -join '|' | Should -BeExactly 'Snapshot|BackupAccess|Flyway'
        Should -Invoke Set-DatabaseBackupPrincipal -Times 1 -Exactly -ParameterFilter {
            $DBConnectionStringSecretName -ceq 'Test.Secret' -and $DatabaseName -ceq 'ATAPUtilities'
        }
    }

    It 'stops before Flyway when it cannot be restored' {
        Mock Set-DatabaseBackupPrincipal { throw 'grant refused' }
        { & $script:applyBackupAccess -Tier Production -Application ATAPUtilities } | Should -Throw '*grant refused*'
        Should -Invoke Invoke-Flyway -Times 0 -Exactly
    }

    It 'is not called for <Tier> <Application>' -ForEach @(
        @{ Tier = 'Experimental'; Application = 'ATAPUtilities' }
        @{ Tier = 'Integration'; Application = 'ATAPUtilities' }
        @{ Tier = 'QA'; Application = 'ATAPUtilities' }
        @{ Tier = 'Production'; Application = 'Other' }
    ) {
        (& $script:applyBackupAccess -Tier $Tier -Application $Application).Applied | Should -BeTrue
        Should -Invoke Set-DatabaseBackupPrincipal -Times 0 -Exactly
    }

    It 'changes nothing under WhatIf' {
        & $script:applyBackupAccess -Tier Production -Application ATAPUtilities -WhatIf | Out-Null
        $script:accessOrder | Should -HaveCount 0
    }

    It 'loads the function and the role helper from the source tree' {
        foreach ($name in 'Set-DatabaseBackupPrincipal', 'Set-SqlDatabaseRoleMembership') {
            $script:RunnerText | Should -Match "'$name'\s*=\s*'$name\.ps1'"
        }
    }
}

Describe 'Stage apply internal binding bridge (580)' -Tag 'Unit' {
    BeforeEach {
        $script:bridge580 = $null
        Mock Write-PSFMessage {}
        Mock Test-Path { $LiteralPath -like '*.nupkg' }
        Mock Add-DatabasePackagePublishTrace {}
        Mock Set-Content { throw 'Unexpected marker write' }
        Mock Invoke-DatabasePackageTierApply {
            $script:bridge580 = @{} + $PesterBoundParameters
            [pscustomobject]@{ Applied = $false }
        }
    }
    It 'forwards bound expectation only for selected bridge <Selected>' -ForEach @(
        @{ Selected = $true }; @{ Selected = $false }
    ) {
        $params580 = @{
            ContextDirectory = 'D:/ATAPArtifacts/mock580'
            DatabasePackageId = 'ATAPUtilities.Database'; DatabaseApplication = 'ATAPUtilities'
            PackageVersion = 'fixture'; Tier = 'Experimental'
            NupkgPath = 'D:/ATAPArtifacts/mock580.nupkg'; ConnectionStringSecretName = 'Test.Secret'
            TracePath = 'D:/ATAPArtifacts/mock580/trace.log'
        }
        if ($Selected) { $params580.ExpectedDatabaseName = 'ATAPUtilities' }
        Invoke-DatabasePackageStageApply @params580 -Confirm:$false
        $script:bridge580.ContainsKey('ExpectedDatabaseName') | Should -Be $Selected
        if ($Selected) { $script:bridge580.ExpectedDatabaseName | Should -BeExactly 'ATAPUtilities' }
        Should -Invoke Invoke-DatabasePackageTierApply -Times 1 -Exactly -Scope It
        Should -Invoke Set-Content -Times 0 -Exactly -Scope It
    }
}

Describe 'Resume identity refusal before generic fallback (591)' -Tag 'Unit' {
    It 'refuses malformed captured stream for current tuple <Label>' -ForEach @(
        @{ Label = 'missing/space'; Captured = [pscustomobject]@{ DatabaseApplication = 'ATAPUtilities'; DatabasePackageId = 'ATAPUtilities.Database' }; App = 'ATAPUtilities'; Id = 'ATAPUtilities.Database'; Stream = ' ' }
        @{ Label = 'null/space'; Captured = [pscustomobject]@{ DatabaseApplication = 'ATAPUtilities'; DatabasePackageId = 'ATAPUtilities.Database'; DatabaseStream = $null }; App = 'ATAPUtilities'; Id = 'ATAPUtilities.Database'; Stream = ' ' }
        @{ Label = 'missing/changed'; Captured = [pscustomobject]@{ DatabaseApplication = 'ATAPUtilities'; DatabasePackageId = 'ATAPUtilities.Database' }; App = 'Other'; Id = 'Other.Database'; Stream = '' }
        @{ Label = 'null/changed'; Captured = [pscustomobject]@{ DatabaseApplication = 'ATAPUtilities'; DatabasePackageId = 'ATAPUtilities.Database'; DatabaseStream = $null }; App = 'Other'; Id = 'Other.Database'; Stream = '' }
        @{ Label = 'unrelated/null'; Captured = [pscustomobject]@{ DatabaseApplication = 'Other'; DatabasePackageId = 'Other.Database'; DatabaseStream = $null }; App = 'Other'; Id = 'Other.Database'; Stream = '' }
        @{ Label = 'unrelated/nonstring'; Captured = [pscustomobject]@{ DatabaseApplication = 'Other'; DatabasePackageId = 'Other.Database'; DatabaseStream = 0 }; App = 'Other'; Id = 'Other.Database'; Stream = '' }
    ) {
        { Get-DatabasePackageExpectedCatalogParameters -DatabaseApplication $App -DatabasePackageId $Id -DatabaseStream $Stream -CapturedContext $Captured } |
            Should -Throw '*Captured database identity is incomplete*'
    }

    It 'refuses whitespace-only selected stream before fallback <Label>' -ForEach @(
        @{ Label = 'first/space'; Stream = ' '; Captured = $null }
        @{ Label = 'resume/tab'; Stream = [string][char]9; Captured = [pscustomobject]@{ DatabaseApplication = 'ATAPUtilities'; DatabasePackageId = 'ATAPUtilities.Database'; DatabaseStream = '' } }
    ) {
        { Get-DatabasePackageExpectedCatalogParameters -DatabaseApplication ATAPUtilities -DatabasePackageId ATAPUtilities.Database -DatabaseStream $Stream -CapturedContext $Captured } |
            Should -Throw '*whitespace-only stream*'
    }

    It 'refuses another missing captured field even for unrelated current tuple' -ForEach @(
        @{ Captured = [pscustomobject]@{ DatabasePackageId = 'Other.Database'; DatabaseStream = '' } }
        @{ Captured = [pscustomobject]@{ DatabaseApplication = 'Other'; DatabaseStream = '' } }
    ) {
        { Get-DatabasePackageExpectedCatalogParameters -DatabaseApplication Other -DatabasePackageId Other.Database -CapturedContext $Captured } |
            Should -Throw '*Captured database identity is incomplete*'
    }

    It 'keeps a valid unrelated captured tuple omitted' {
        $capture591 = [pscustomobject]@{ DatabaseApplication = 'Other'; DatabasePackageId = 'Other.Database'; DatabaseStream = '' }
        (Get-DatabasePackageExpectedCatalogParameters -DatabaseApplication Other -DatabasePackageId Other.Database -CapturedContext $capture591).Count | Should -Be 0
    }

    It 'keeps true first-run null capture supported for unrelated tuple' {
        (Get-DatabasePackageExpectedCatalogParameters -DatabaseApplication Other -DatabasePackageId Other.Database -CapturedContext $null).Count | Should -Be 0
    }

    It 'places identity refusal before context writes audit package and marker commands' {
        $tokens591 = $null; $errors591 = $null
        $ast591 = [Management.Automation.Language.Parser]::ParseFile($script:RunnerPath, [ref]$tokens591, [ref]$errors591)
        $errors591.Count | Should -Be 0
        $main591 = @($ast591.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq 'Invoke-DatabasePackageBuildMasterStage' }, $true))
        $main591.Count | Should -Be 1
        $selection591 = @($main591[0].FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ceq 'Get-DatabasePackageExpectedCatalogParameters' }, $true))
        $selection591.Count | Should -Be 1
        $later591 = @($main591[0].FindAll({ param($n)
            $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -in @(
                'Write-BuildMasterRunContextJson', 'Assert-DatabasePackageDeploymentPrincipal',
                'New-DatabaseChangePackage', 'Set-DatabasePackageStageCompleted', 'Invoke-DatabasePackageStageApply')
        }, $true))
        $later591.Count | Should -BeGreaterThan 0
        foreach ($command591 in $later591) { $command591.Extent.StartOffset | Should -BeGreaterThan $selection591[0].Extent.StartOffset }
    }
}

Describe 'Captured selected whitespace alias (591)' -Tag 'Unit' {
    It 'refuses captured whitespace even with current tuple <App>' -ForEach @(
        @{ App = 'Other'; Id = 'Other.Database' }
        @{ App = 'ATAPUtilities'; Id = 'ATAPUtilities.Database' }
    ) {
        $capture591 = [pscustomobject]@{ DatabaseApplication = 'ATAPUtilities'; DatabasePackageId = 'ATAPUtilities.Database'; DatabaseStream = ' ' }
        { Get-DatabasePackageExpectedCatalogParameters -DatabaseApplication $App -DatabasePackageId $Id -CapturedContext $capture591 } |
            Should -Throw '*Captured database identity*whitespace-only stream*'
    }
}

Describe 'Selected stage fixture forwarding (631)' -Tag 'Unit' {
    BeforeEach {
        $script:seen631 = $null
        Mock Write-PSFMessage {}
        Mock Test-Path { $true }
        Mock Invoke-DatabasePackageRehearsal {
            $script:seen631 = @{} + $PesterBoundParameters
            [pscustomobject]@{ Success = $true }
        }
        Mock Invoke-Flyway { throw 'Unexpected native path' }
        Mock Expand-DatabaseChangePackage { throw 'Unexpected package expansion' }
        Mock Set-Content { throw 'Unexpected state write' }
    }

    It 'forwards exact source fixture pair and identity for <Label>' -ForEach @(
        @{ Label = 'Experimental fresh'; Tier631 = 'Experimental'; Build631 = 'fresh631' }
        @{ Label = 'Experimental resume'; Tier631 = 'Experimental'; Build631 = 'resume631' }
        @{ Label = 'promotion'; Tier631 = 'Development'; Build631 = 'promote631' }
    ) {
        Invoke-DatabasePackageTierRehearsal -NupkgPath 'D:/ATAPArtifacts/mock631.nupkg' -Application ATAPUtilities -Tier $Tier631 -BuildId $Build631 -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -SourcePath $script:fixtureSource631 -ExpectedPackageName ATAPUtilities.Database -ExpectedPackageVersion '1.2.3-immutable631' -Confirm:$false | Out-Null
        $script:seen631.FixtureContractPath | Should -BeExactly (Join-Path $script:fixtureSource631 'Database/Verify/RehearsalBoundaries.json')
        $script:seen631.ContainsKey('LoginFixturePath') | Should -BeFalse
        $script:seen631.ContainsKey('DecryptFixturePath') | Should -BeFalse
        $script:seen631.ExpectedPackageName | Should -BeExactly 'ATAPUtilities.Database'
        $script:seen631.ExpectedPackageVersion | Should -BeExactly '1.2.3-immutable631'
        $script:seen631.ExpectedSourceDatabaseName | Should -BeExactly 'ATAPUtilities'
        $script:seen631.BuildId | Should -BeExactly ($Build631 + '-' + $Tier631)
        ($script:seen631.FlywayAdditionalArgs -join '|') | Should -BeExactly '-defaultSchema=dbo|-table=flyway_schema_history'
        $script:seen631.ContainsKey('SourcePath') | Should -BeFalse
        Should -Invoke Invoke-DatabasePackageRehearsal -Times 1 -Exactly -Scope It
        Should -Invoke Invoke-Flyway -Times 0 -Exactly -Scope It
    }

    It 'binds exactly the V6 contract fixture sources from the explicit source root' {
        $stagePath631 = Join-Path $PSScriptRoot '../Invoke-DatabasePackageBuildMasterStage.ps1'
        $ast631 = [Management.Automation.Language.Parser]::ParseFile($stagePath631, [ref]$null, [ref]$null)
        $tierFunction631 = @($ast631.FindAll({ param($n)
                    $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq 'Invoke-DatabasePackageTierRehearsal' }, $true))
        $tierFunction631.Count | Should -Be 1
        $files631 = @($tierFunction631[0].FindAll({ param($n)
                    $n -is [Management.Automation.Language.HashtableAst] -and
                    @($n.KeyValuePairs | Where-Object { $_.Item1.Extent.Text -ceq 'File' }).Count -eq 1 }, $true) |
                ForEach-Object { ($_.KeyValuePairs | Where-Object { $_.Item1.Extent.Text -ceq 'File' }).Item2.Extent.Text.Trim("'") })
        ($files631 -join '|') | Should -BeExactly 'DatabaseSqlConnection.Helpers.ps1|DatabaseSqlCommand.Helpers.ps1|Get-FlywayMigrationChecksum.ps1|Read-RehearsalBoundaryContract.ps1'
        foreach ($file631 in $files631) {
            # Test-Path is mocked in this block; check the file system directly.
            [IO.File]::Exists([IO.Path]::GetFullPath((Join-Path $PSScriptRoot "../../../ATAP.Utilities.DatabaseManagement.Powershell/private/$file631"))) | Should -BeTrue
        }
        $tierFunction631[0].Extent.Text | Should -Not -Match 'Invoke-AceCommanderLoginFixtureSequence'
    }

    It 'keeps all fixture keys omitted for generic rehearsal' {
        Invoke-DatabasePackageTierRehearsal -NupkgPath 'D:/ATAPArtifacts/mock631.nupkg' -Application Other -Tier Experimental -BuildId 631 -ConnectionStringSecretName Test.Secret -Confirm:$false | Out-Null
        foreach ($key631 in @('ExpectedSourceDatabaseName', 'LoginFixturePath', 'DecryptFixturePath', 'FixtureContractPath', 'ExpectedPackageName', 'ExpectedPackageVersion', 'FlywayAdditionalArgs')) {
            $script:seen631.ContainsKey($key631) | Should -BeFalse
        }
    }

    It 'refuses raw package version <Label> before effects' -ForEach @(
        @{ Label = 'missing'; RawVersion = $null }
        @{ Label = 'numeric'; RawVersion = 631 }
        @{ Label = 'false'; RawVersion = $false }
        @{ Label = 'array'; RawVersion = @('fixture') }
        @{ Label = 'empty'; RawVersion = '' }
        @{ Label = 'padded'; RawVersion = 'fixture ' }
    ) {
        { Invoke-DatabasePackageTierRehearsal -NupkgPath 'D:/ATAPArtifacts/mock631.nupkg' -Application ATAPUtilities -Tier Experimental -BuildId 631 -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -SourcePath $script:fixtureSource631 -ExpectedPackageName ATAPUtilities.Database -ExpectedPackageVersion $RawVersion -Confirm:$false } | Should -Throw '*actual nonempty trim-exact package version*'
        Should -Invoke Invoke-DatabasePackageRehearsal -Times 0 -Exactly -Scope It
        Should -Invoke Test-Path -Times 0 -Exactly -Scope It
        Should -Invoke Invoke-Flyway -Times 0 -Exactly -Scope It
        Should -Invoke Set-Content -Times 0 -Exactly -Scope It
    }

    It 'refuses invalid source root <Label>' -ForEach @(
        @{ Label = 'missing'; Root631 = '' }
        @{ Label = 'relative'; Root631 = 'relative631' }
        @{ Label = 'padded'; Root631 = ' D:/ATAPArtifacts/mock631' }
    ) {
        { Invoke-DatabasePackageTierRehearsal -NupkgPath 'D:/ATAPArtifacts/mock631.nupkg' -Application ATAPUtilities -Tier Experimental -BuildId 631 -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -SourcePath $Root631 -ExpectedPackageName ATAPUtilities.Database -ExpectedPackageVersion fixture -Confirm:$false } | Should -Throw '*absolute trim-exact SourcePath*'
        Should -Invoke Invoke-DatabasePackageRehearsal -Times 0 -Exactly -Scope It
        Should -Invoke Test-Path -Times 0 -Exactly -Scope It
    }

    It 'refuses fixture-only metadata without catalog selection <Key631>' -ForEach @(
        @{ Key631 = 'SourcePath'; Value631 = 'D:/ATAPArtifacts/mock631' }
        @{ Key631 = 'ExpectedPackageName'; Value631 = 'ATAPUtilities.Database' }
        @{ Key631 = 'ExpectedPackageVersion'; Value631 = 'fixture' }
    ) {
        $extra631 = @{}; $extra631[$Key631] = $Value631
        { Invoke-DatabasePackageTierRehearsal -NupkgPath 'D:/ATAPArtifacts/mock631.nupkg' -Application Other -Tier Experimental -BuildId 631 -ConnectionStringSecretName Test.Secret @extra631 -Confirm:$false } | Should -Throw '*requires explicit ExpectedDatabaseName*'
        Should -Invoke Invoke-DatabasePackageRehearsal -Times 0 -Exactly -Scope It
        Should -Invoke Test-Path -Times 0 -Exactly -Scope It
    }

    It 'refuses selected missing or changed package identity <Identity631>' -ForEach @(
        @{ Identity631 = $null }; @{ Identity631 = 'Other.Database' }; @{ Identity631 = 'ataputilities.Database' }
    ) {
        { Invoke-DatabasePackageTierRehearsal -NupkgPath 'D:/ATAPArtifacts/mock631.nupkg' -Application ATAPUtilities -Tier Experimental -BuildId 631 -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -SourcePath $script:fixtureSource631 -ExpectedPackageName $Identity631 -ExpectedPackageVersion fixture -Confirm:$false } | Should -Throw '*exact existing package identity*'
        Should -Invoke Invoke-DatabasePackageRehearsal -Times 0 -Exactly -Scope It
    }

    It 'does not bind private source or call wrapper under selected WhatIf' {
        Invoke-DatabasePackageTierRehearsal -NupkgPath 'D:/ATAPArtifacts/mock631.nupkg' -Application ATAPUtilities -Tier Experimental -BuildId 631 -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -SourcePath $script:fixtureSource631 -ExpectedPackageName ATAPUtilities.Database -ExpectedPackageVersion fixture -WhatIf
        Should -Invoke Invoke-DatabasePackageRehearsal -Times 0 -Exactly -Scope It
        Should -Invoke Test-Path -Times 1 -Exactly -Scope It
    }

    It 'requires explicit same-root private definition binding before wrapper' {
        Mock Test-Path { $LiteralPath -like '*.nupkg' }
        { Invoke-DatabasePackageTierRehearsal -NupkgPath 'D:/ATAPArtifacts/mock631.nupkg' -Application ATAPUtilities -Tier Experimental -BuildId 631 -ConnectionStringSecretName Test.Secret -ExpectedDatabaseName ATAPUtilities -SourcePath $script:fixtureSource631 -ExpectedPackageName ATAPUtilities.Database -ExpectedPackageVersion fixture -Confirm:$false } | Should -Throw '*source helper is missing*'
        Should -Invoke Invoke-DatabasePackageRehearsal -Times 0 -Exactly -Scope It
    }

    It 'wires fixture splat only to all3 main rehearsal calls while preserving7 catalog splats' {
        $tokens631 = $null; $errors631 = $null
        $ast631 = [Management.Automation.Language.Parser]::ParseFile($script:RunnerPath, [ref]$tokens631, [ref]$errors631)
        $errors631.Count | Should -Be 0
        $calls631 = @($ast631.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -in @('Invoke-DatabasePackageTierRehearsal', 'Invoke-DatabasePackageStageApply', 'Invoke-DatabasePackageTierApply') }, $true))
        $calls631.Count | Should -Be 7
        foreach ($call631 in $calls631) {
            @($call631.CommandElements | Where-Object { $_ -is [Management.Automation.Language.VariableExpressionAst] -and $_.Splatted -and $_.VariablePath.UserPath -ceq 'expectedCatalogParameters' }).Count | Should -Be 1
            $fixtureCount631 = @($call631.CommandElements | Where-Object { $_ -is [Management.Automation.Language.VariableExpressionAst] -and $_.Splatted -and $_.VariablePath.UserPath -ceq 'fixtureRehearsalParameters' }).Count
            if ($call631.GetCommandName() -ceq 'Invoke-DatabasePackageTierRehearsal') { $fixtureCount631 | Should -Be 1 }
            else { $fixtureCount631 | Should -Be 0 }
        }
    }

    It 'validates raw context version before its cast and audit or package actions' {
        $tokens631 = $null; $errors631 = $null
        $ast631 = [Management.Automation.Language.Parser]::ParseFile($script:RunnerPath, [ref]$tokens631, [ref]$errors631)
        $main631 = @($ast631.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq 'Invoke-DatabasePackageBuildMasterStage' }, $true))[0]
        $guards631 = @($main631.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -ceq 'Get-DatabasePackageFixtureRehearsalParameters' }, $true))
        $guards631.Count | Should -Be 2
        $guards631[0].Extent.Text | Should -Match '-ExpectedPackageVersion\s+\$context\.ResolvedPackageVersion'
        $guards631[1].Extent.Text | Should -Match '-ExpectedPackageVersion\s+\$existingContext\.ResolvedVersion'
        $cast631 = @($main631.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Extent.Text -ceq '$resolvedVersion = [string]$context.ResolvedPackageVersion' }, $true))[0]
        $guards631[0].Extent.StartOffset | Should -BeLessThan $cast631.Extent.StartOffset
        $effects631 = @($main631.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -in @('Assert-DatabasePackageDeploymentPrincipal', 'Write-BuildMasterRunContextJson', 'New-DatabaseChangePackage', 'Invoke-DatabasePackageTierRehearsal', 'Invoke-DatabasePackageStageApply') }, $true))
        foreach ($effect631 in $effects631) { $effect631.Extent.StartOffset | Should -BeGreaterThan $guards631[1].Extent.StartOffset }
    }
}

Describe 'Database Unit test gate before the Experimental build (plan 7.5, G-T blocking in the 5-Stage plan)' -Tag 'DatabaseUnitTestGate' {
    BeforeAll {
        $tokens = $null; $errors = $null
        $runnerAst = [Management.Automation.Language.Parser]::ParseFile($script:RunnerPath, [ref]$tokens, [ref]$errors)
        if ($errors.Count) { throw 'Runner parse failed' }
        foreach ($name in @('Invoke-DatabaseUnitTestGate', 'Add-DatabasePackagePublishTrace')) {
            $definition = @($runnerAst.FindAll({
                param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name
            }, $false))
            if ($definition.Count -ne 1) { throw "Expected one top-level $name" }
            . ([scriptblock]::Create($definition[0].Extent.Text))
        }
        $script:runnerMainUnitGate = @($runnerAst.FindAll({
            param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq 'Invoke-DatabasePackageBuildMasterStage'
        }, $false))[0]
        function New-SyntheticDatabaseSuite([string]$Body) {
            $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $unit = Join-Path $root 'tests/ATAP.Utilities.Database.Tests/Unit'
            $null = New-Item -ItemType Directory -Path $unit -Force
            if ($null -ne $Body) { [IO.File]::WriteAllText((Join-Path $unit 'Synthetic.Tests.ps1'), $Body) }
            $root
        }
    }
    BeforeEach { Mock Write-PSFMessage {} }

    It 'passes a green suite and records the summary (<Mode>)' -ForEach @(@{ Mode = 'Warn'; Block = $false }, @{ Mode = 'Block'; Block = $true }) {
        $root = New-SyntheticDatabaseSuite "Describe 'ok' { It 'passes' { 1 | Should -Be 1 } }"
        $summaryPath = Join-Path $TestDrive "green-$Mode.json"
        $trace = Join-Path $TestDrive "green-$Mode.log"
        $result = Invoke-DatabaseUnitTestGate -SourcePath $root -SummaryPath $summaryPath -TracePath $trace -BlockOnDatabaseUnitTestFailure:$Block
        $result.Passed | Should -BeTrue
        $result.Mode | Should -BeExactly $Mode
        (Get-Content -LiteralPath $summaryPath -Raw | ConvertFrom-Json).Result | Should -BeExactly 'Passed'
        Get-Content -LiteralPath $trace -Raw | Should -Match 'suite passed'
    }

    It 'excludes RequiresSql tests from the child run' {
        $root = New-SyntheticDatabaseSuite "Describe 'live' -Tag 'RequiresSql' { It 'needs SQL' { throw 'should not run' } }; Describe 'ok' { It 'passes' { 1 | Should -Be 1 } }"
        (Invoke-DatabaseUnitTestGate -SourcePath $root -SummaryPath (Join-Path $TestDrive 'tagged.json')).Passed | Should -BeTrue
    }

    It 'warns and continues by default on <Label>' -ForEach @(
        @{ Label = 'a failing test'; Body = "Describe 'bad' { It 'fails' { 1 | Should -Be 2 } }"; Expect = '*Failed=1*' }
        @{ Label = 'a container that fails to load'; Body = "BeforeAll { throw 'load failure' }; Describe 'x' { It 'y' { 1 | Should -Be 1 } }"; Expect = '*did not pass*' }
        @{ Label = 'a missing suite folder'; Body = $null; Expect = '*not found*' }
    ) {
        $root = if ($null -eq $Body) { Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) } else { New-SyntheticDatabaseSuite $Body }
        $trace = Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.log')
        $result = Invoke-DatabaseUnitTestGate -SourcePath $root -SummaryPath (Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.json')) -TracePath $trace
        $result.Passed | Should -BeFalse
        $result.Blocked | Should -BeFalse
        $result.Mode | Should -BeExactly 'Warn'
        $result.Reason | Should -BeLike $Expect
        Get-Content -LiteralPath $trace -Raw | Should -Match 'WARNING Database Unit test gate \(warn-only, G-T open\)'
    }

    It 'blocks the stage on <Label> only with -BlockOnDatabaseUnitTestFailure' -ForEach @(
        @{ Label = 'a failing test'; Body = "Describe 'bad' { It 'fails' { 1 | Should -Be 2 } }" }
        @{ Label = 'a missing suite folder'; Body = $null }
    ) {
        $root = if ($null -eq $Body) { Join-Path $TestDrive ([guid]::NewGuid().ToString('N')) } else { New-SyntheticDatabaseSuite $Body }
        { Invoke-DatabaseUnitTestGate -SourcePath $root -SummaryPath (Join-Path $TestDrive ([guid]::NewGuid().ToString('N') + '.json')) -BlockOnDatabaseUnitTestFailure } |
            Should -Throw '*Database Unit test gate blocked the stage*'
    }

    It 'stops a run that exceeds the timeout' {
        $root = New-SyntheticDatabaseSuite "Describe 'slow' { It 'sleeps' { Start-Sleep -Seconds 120 } }"
        $result = Invoke-DatabaseUnitTestGate -SourcePath $root -SummaryPath (Join-Path $TestDrive 'slow.json') -TimeoutSeconds 30
        $result.Passed | Should -BeFalse
        $result.Reason | Should -BeLike '*exceeded 30s*'
    }

    It 'runs the gate in Experimental before New-DatabaseChangePackage, and the 5-Stage plan makes it blocking (G-T)' {
        $calls = @($script:runnerMainUnitGate.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and
                    $n.GetCommandName() -in @('Invoke-DatabaseUnitTestGate', 'New-DatabaseChangePackage') }, $true))
        $gate = @($calls | Where-Object { $_.GetCommandName() -ceq 'Invoke-DatabaseUnitTestGate' })
        $build = @($calls | Where-Object { $_.GetCommandName() -ceq 'New-DatabaseChangePackage' })
        $gate.Count | Should -Be 1
        $build.Count | Should -Be 1
        $gate[0].Extent.StartOffset | Should -BeLessThan $build[0].Extent.StartOffset
        $gate[0].Extent.Text | Should -Match '-BlockOnDatabaseUnitTestFailure:\$BlockOnDatabaseUnitTestFailure'
        $script:RunnerText | Should -Match '-BlockOnDatabaseUnitTestFailure:\$BlockOnDatabaseUnitTestFailure `'
        # Gate G-T is closed: the 5-Stage plan passes the bare switch (no value) inside its single Exec Arguments block.
        [regex]::Matches($script:PlanText, '-BlockOnDatabaseUnitTestFailure').Count | Should -Be 1
        $script:PlanText | Should -Match '(?s)Arguments:\s*>>.*\s-BlockOnDatabaseUnitTestFailure>>'
        $script:PlanText | Should -Not -Match '-BlockOnDatabaseUnitTestFailure[:\s]+["\$]'
    }
}