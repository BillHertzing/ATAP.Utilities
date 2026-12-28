# AI assisted using Powershell.instructions.md as guidelines
# Pester 6.2+ static-contract tests for V4-C02: the CSharpPackage-5Stage
# OtterScript plan must be a thin runner plan, and the runner script must
# preserve the contracts the plan depends on.

BeforeAll {
    $script:PlansDir       = Join-Path $PSScriptRoot '..'
    $script:BuildMasterDir = Resolve-Path -LiteralPath (Join-Path $script:PlansDir '..')
    $script:RepoRoot       = Resolve-Path -LiteralPath (Join-Path $script:BuildMasterDir '..\..')
    $script:PlanPath       = Join-Path $script:PlansDir 'CSharpPackage-5Stage.otter'
    $script:RunnerPath     = Join-Path $script:PlansDir 'Invoke-CSharpPackageBuildMasterStage.ps1'
    $script:InitializerPath = Join-Path $script:PlansDir 'Initialize-CSharpPackageBuildContext.ps1'
    $script:MonitorPath    = Join-Path $script:BuildMasterDir 'Monitors/CSharpPackage-RepositoryMonitors.otter'
    $script:PlanText       = Get-Content -LiteralPath $script:PlanPath -Raw
    $script:RunnerText     = Get-Content -LiteralPath $script:RunnerPath -Raw
    $script:InitializerText = Get-Content -LiteralPath $script:InitializerPath -Raw
    $script:MonitorText    = Get-Content -LiteralPath $script:MonitorPath -Raw
}

Describe 'V4-C02 plan shape: CSharpPackage-5Stage.otter is a thin runner plan' {

    It 'plan and runner files both exist' {
        $script:PlanPath   | Should -Exist
        $script:RunnerPath | Should -Exist
    }

    It 'plan contains no Stage blocks (runner owns stage branching)' {
        $script:PlanText | Should -Not -Match '(?im)^\s*stage\s+\w+\s*\{'
    }

    It 'plan contains exactly one Exec block' {
        $execMatches = [regex]::Matches($script:PlanText, '(?im)^\s*Exec\s*\(')
        $execMatches.Count | Should -Be 1
    }

    It 'the single Exec invokes pwsh -File with profiles enabled' {
        $script:PlanText | Should -Match 'FileName:\s*pwsh'
        $script:PlanText | Should -Match 'Arguments:\s*>>-File\s+"\$InvokeCSharpPackageStageScript"'
        $script:PlanText | Should -Not -Match '(?i)-NoProfile'
    }

    It 'plan does not call dotnet build or dotnet pack inline (runner owns them)' {
        $script:PlanText | Should -Not -Match '(?i)FileName:\s*dotnet'
    }

    It 'plan contains no inline pwsh -Command blocks' {
        $script:PlanText | Should -Not -Match '(?i)-NoProfile\s+-Command\s'
    }

    It 'plan does not pass any ApiKey on the command line' {
        $script:PlanText | Should -Not -Match '(?i)-ProGetApiKey\b'
        $script:PlanText | Should -Not -Match '(?i)-ApiKey\s+["\$]'
    }

    It 'plan does not assign $env:PROGET_* inside an Arguments block' {
        $script:PlanText | Should -Not -Match '\$\$env:PROGET_[A-Z_]+\s*=\s*[''"]'
    }

    It 'plan passes the BuildMaster stage name explicitly via $PipelineStageName' {
        $script:PlanText | Should -Match '-Stage\s+"\$PipelineStageName"'
    }

    It 'plan passes the canonical smoke-target variables to the runner' {
        $script:PlanText | Should -Match '-ArtifactsPath\s+"\$ArtifactsPath"'
        $script:PlanText | Should -Match '-ApprovalAction\s+"\$ApprovalAction"'
        $script:PlanText | Should -Match '-ExpectedPreparedManifestSha256\s+"\$ExpectedPreparedManifestSha256"'
        $script:PlanText | Should -Match '-ApprovedBy\s+"\$ApprovedBy"'
        $script:PlanText | Should -Match '-AuthenticodeApprovalPath\s+"\$AuthenticodeApprovalPath"'
        $script:PlanText | Should -Match '-SignToolPath\s+"\$SignToolPath"'
        $script:PlanText | Should -Match '-BwsExecutablePath\s+"\$BwsExecutablePath"'
        $script:PlanText | Should -Match '-MetaPackageName\s+"\$MetaPackageName"'
        $script:PlanText | Should -Match '-PackageName\s+"\$PackageName"'
        $script:PlanText | Should -Match '-ProjectPath\s+"\$ProjectPath"'
        $script:PlanText | Should -Match '-SolutionPath\s+"\$SolutionPath"'
        $script:PlanText | Should -Match '-Configuration\s+"\$Configuration"'
        $script:PlanText | Should -Match '-ApplicationName\s+"\$ApplicationName"'
    }

    It 'plan references the runner script via $BuildMasterPlanScriptDir + Invoke-CSharpPackageBuildMasterStage.ps1' {
        $script:PlanText | Should -Match 'set\s+\$BuildMasterPlanScriptDir\s*=\s*\$PathCombine'
        $script:PlanText | Should -Match 'Invoke-CSharpPackageBuildMasterStage\.ps1'
    }
}

Describe 'V4-C02 monitor shape: CSharpPackage repository monitors are concrete for the pilot package' {

    It 'monitor file exists beside the BuildMaster plans' {
        $script:MonitorPath | Should -Exist
    }

    It 'declares exactly the two live StronglyTypedId monitors' {
        $matches = [regex]::Matches(
            $script:MonitorText,
            '(?im)^\s*GitHub::Repository-Monitor\s+CSharpPackage-StronglyTypedId-(Main|Sprint)-Monitor\b')

        $matches.Count | Should -Be 2
        $script:MonitorText | Should -Not -Match '(?im)^\s*GitHub::Repository-Monitor\s+CSharpPackages-'
    }

    It 'routes main and sprint branch pushes to CSharpPackage-5Stage' {
        $mainPattern = '(?ms)^GitHub::Repository-Monitor\s+CSharpPackage-StronglyTypedId-Main-Monitor\b.*?^\);'
        $sprintPattern = '(?ms)^GitHub::Repository-Monitor\s+CSharpPackage-StronglyTypedId-Sprint-Monitor\b.*?^\);'
        $mainBlock = [regex]::Match($script:MonitorText, $mainPattern).Value
        $sprintBlock = [regex]::Match($script:MonitorText, $sprintPattern).Value

        $mainBlock | Should -Match 'BranchFilter:\s*main'
        $mainBlock | Should -Match 'PollInterval:\s*600'
        $mainBlock | Should -Match 'PipelineName:\s*CSharpPackage-5Stage'

        $sprintBlock | Should -Match 'BranchFilter:\s*\*-Sprint-\*-work-items'
        $sprintBlock | Should -Match 'PollInterval:\s*120'
        $sprintBlock | Should -Match 'PipelineName:\s*CSharpPackage-5Stage'
    }

    It 'filters live monitors to the StronglyTypedId source tree' {
        $matches = [regex]::Matches(
            $script:MonitorText,
            '(?im)^\s*PathFilter:\s*src/ATAP\.Utilities\.StronglyTypedId/\*\*')

        $matches.Count | Should -Be 2
        $script:MonitorText | Should -Not -Match '(?im)^\s*PathFilter:\s*src/\*\*\s*,'
    }

    It 'supplies the C# package tuple the thin runner requires' {
        $monitorNames = @(
            'CSharpPackage-StronglyTypedId-Main-Monitor',
            'CSharpPackage-StronglyTypedId-Sprint-Monitor'
        )

        $expectedBuildVariables = @(
            'Branch: $Branch',
            'ApplicationName: ATAP.Utilities',
            'MetaPackageName: ATAP.Utilities.StronglyTypedId',
            'PackageName: ATAP.Utilities.StronglyTypedId',
            'ProjectPath: src/ATAP.Utilities.StronglyTypedId/ATAP.Utilities.StronglyTypedId.csproj',
            'SolutionPath: ATAP.Utilities.Production.slnf',
            'Configuration: Release'
        )

        foreach ($monitorName in $monitorNames) {
            $pattern = '(?ms)^GitHub::Repository-Monitor\s+' + [regex]::Escape($monitorName) + '\b.*?^\);'
            $block = [regex]::Match($script:MonitorText, $pattern).Value
            $block | Should -Not -BeNullOrEmpty

            foreach ($expectedBuildVariable in $expectedBuildVariables) {
                $block | Should -Match ([regex]::Escape($expectedBuildVariable))
            }
        }
    }

    It 'points to existing pilot package and solution-filter paths' {
        Join-Path $script:RepoRoot 'src/ATAP.Utilities.StronglyTypedId/ATAP.Utilities.StronglyTypedId.csproj' | Should -Exist
        Join-Path $script:RepoRoot 'ATAP.Utilities.Production.slnf' | Should -Exist
    }

    It 'does not pass ProGet secrets as monitor build variables' {
        $script:MonitorText | Should -Match 'BUILDMASTER_GH_WEBHOOK_SECRET'
        $script:MonitorText | Should -Not -Match '(?im)^\s*ProGetApiKey\s*:'
        $script:MonitorText | Should -Not -Match '(?im)^\s*ApiKey\s*:'
        $script:MonitorText | Should -Not -Match 'PROGET_ADMIN_API_KEY'
    }
}

Describe 'V4-C02 runner shape: Invoke-CSharpPackageBuildMasterStage.ps1 contract' {

    It 'runner declares the parameters the plan supplies' {
        foreach ($param in @(
            'BuildToolingModulePath',
            'SourcePath',
            'ArtifactsPath',
            'BuildMasterBuildId',
            'BuildNumber',
            'ExecutionId',
            'ApplicationName',
            'MetaPackageName',
            'PackageName',
            'ProjectPath',
            'SolutionPath',
            'Configuration',
            'Branch',
            'Stage',
            'AuthenticodeApprovalPath',
            'SignToolPath',
            'BwsExecutablePath',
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

    It 'runner invokes Publish-NuGetPackageToProGet (no inline dotnet nuget push)' {
        $script:RunnerText | Should -Match 'Publish-NuGetPackageToProGet'
        $script:RunnerText | Should -Not -Match 'dotnet\s+nuget\s+push'
    }

    It 'defaults to Prepare and places publication behind exact persisted authorization' {
        $script:RunnerText | Should -Match "ApprovalAction\s*=\s*'Prepare'"
        $script:RunnerText | Should -Match "(?s)'Publish'\s*\{.*Assert-CSharpPackagePublicationAuthorized.*Publish-NuGetPackageToProGet"
        $script:RunnerText | Should -Match '(?s)New-CSharpPackagePreparedManifest.*No feed was mutated.*return'
        $script:RunnerText | Should -Match "(?s)'Approve'\s*\{.*ExpectedPreparedManifestSha256.*ApprovedBy.*No feed was mutated.*return"
    }

    It 'uses no category filter at promoted-package tiers' {
        $script:RunnerText | Should -Match "'Development' \{ return '' \}"
        $script:RunnerText | Should -Match "'Integration' \{ return '' \}"
        $script:RunnerText | Should -Match "'QA'\s+\{ return '' \}"
        $script:RunnerText | Should -Match "'Production'\s+\{ return '' \}"
    }
    It 'runner invokes Promote-ProGetPackage for non-Experimental tiers' {
        $script:RunnerText | Should -Match 'Promote-ProGetPackage'
    }

    It 'runner invokes Invoke-PromotedPackageTests for non-Experimental tiers' {
        $script:RunnerText | Should -Match 'Invoke-PromotedPackageTests'
    }

    It 'runner selects a declared net10 smoke-consumer framework without a Windows baseline' {
        $script:RunnerText | Should -Match "'net10\.0-windows'"
        $script:RunnerText | Should -Match "'net10\.0'"
        $script:RunnerText | Should -Match '\$testParameters\[''ConsumerTargetFramework''\]\s*=\s*\$preferredConsumerFramework'
        $script:RunnerText | Should -Not -Match 'ConsumerTargetFramework.*windows7\.0'
    }

    It 'runner enables locked restore only for Integration, QA, and Production promoted-package tests' {
        $script:RunnerText | Should -Match 'if\s*\(\s*\$Tier\s+-in\s+@\(''Integration'', ''QA'', ''Production''\)\s*\)'
        $script:RunnerText | Should -Match '\$testParameters\[''LockedRestore''\]\s*=\s*\$true'
    }

    It 'runner forces ContinuousIntegrationBuild=true on both build and pack' {
        $ciMatches = [regex]::Matches($script:RunnerText, 'ContinuousIntegrationBuild=true')
        $ciMatches.Count | Should -BeGreaterOrEqual 2
    }

    It 'runner makes its only build locked and disables implicit package generation' {
        ([regex]::Matches($script:RunnerText, '''build'',\s*\$resolvedProjectPath')).Count | Should -Be 1
        $script:RunnerText | Should -Match "'-p:RestoreLockedMode=true'"
        $script:RunnerText | Should -Not -Match "'--locked-mode'"
        $script:RunnerText | Should -Match "'-p:GeneratePackageOnBuild=false'"
    }

    It 'runner marks its explicit Prepare build as an authorized publication invocation' {
        $publicationInvocationMatches = [regex]::Matches($script:RunnerText, 'ATAPExplicitPublicationInvocation=true')
        $publicationInvocationMatches.Count | Should -Be 2
    }

    It 'runner resolves stable Visual Studio Build Tools with the NuGet Build Tools component' {
        $script:RunnerText | Should -Match 'function\s+Resolve-DeterministicNuGetMSBuild'
        $script:RunnerText | Should -Match '-requires\s+Microsoft\.VisualStudio\.Component\.NuGet\.BuildTools'
        $script:RunnerText | Should -Match "-lt\s+\[version\]'18\.8\.0\.0'"
        $script:RunnerText | Should -Match "-lt\s+\[version\]'7\.8\.0\.0'"
        $script:RunnerText | Should -Match 'Microsoft\.NetCore\.Component\.SDK'
        $script:RunnerText | Should -Match 'NuGet\.Build\.Tasks\.Pack\.dll'
        $script:RunnerText | Should -Match '\$sdkPackTaskVersion\s+-lt\s+\[version\]''7\.8\.0\.0'''
    }

    It 'runner uses Visual Studio MSBuild Pack with deterministic properties and never invokes dotnet pack' {
        $script:RunnerText | Should -Match "'/t:Pack'"
        $script:RunnerText | Should -Match "'/p:Deterministic=true'"
        $script:RunnerText | Should -Match 'Get-SourceDateEpoch\s+-RepositoryPath\s+\$SourcePath'
        $script:RunnerText | Should -Match '"/p:DeterministicTimestamp=\$sourceDateEpoch"'
        $script:RunnerText | Should -Match '&\s+\$deterministicPackTool\.MSBuildPath\s+@packArgs'
        $script:RunnerText | Should -Not -Match '(?m)^\s*dotnet\s+@packArgs\s*$'
    }

    It 'runner derives the deterministic package timestamp from Git HEAD and fails closed if unavailable' {
        $script:RunnerText | Should -Match 'function\s+Get-SourceDateEpoch'
        $script:RunnerText | Should -Match 'git\s+-C\s+\$RepositoryPath\s+show\s+-s\s+--format=%ct\s+HEAD'
        $script:RunnerText | Should -Match 'deterministic pack is refused'
    }

    It 'runner packs twice and blocks publication unless every package hash matches' {
        $script:RunnerText | Should -Match 'foreach\s*\(\$packRun\s+in\s+1\.\.2\)'
        $script:RunnerText | Should -Match 'Get-FileHash[^\r\n]+SHA256'
        $script:RunnerText | Should -Match 'Deterministic two-pack SHA-256 gate failed\. No feed was mutated'
        $script:RunnerText | Should -Match 'Copy-Item\s+-LiteralPath\s+\$_\.Path\s+-Destination\s+\$PackageOutputPath'
        $script:RunnerText | Should -Match 'two-pack SHA-256 gate passed'
    }

    It 'runner fails closed with actionable setup guidance when deterministic pack prerequisites are absent or old' {
        $script:RunnerText | Should -Match 'Deterministic production NuGet pack currently requires'
        $script:RunnerText | Should -Match 'SolutionDocumentation/NewComputerSetup\.md'
        $script:RunnerText | Should -Match 'Stable deterministic pack requires Visual Studio Build Tools 2026 18\.8\+ and NuGet 7\.8\+'
    }

    It 'runner uses the canonical per-build run-context directory' {
        $script:RunnerText | Should -Match 'Initialize-BuildMasterRunContextDirectory'
        $script:RunnerText | Should -Match "Join-Path[^\r\n]*PSScriptRoot[^\r\n]*BuildMasterRunContext\.Common\.ps1"
        $script:RunnerText | Should -Match 'Initialize-BuildMasterRunContextDirectory\s+-SourcePath\s+\$resolvedArtifactsPath'
        $script:RunnerText | Should -Match '\$resultsPath\s*=\s*Join-Path\s+-Path\s+\$contextDirectory\s+-ChildPath\s+"test-results/\$Tier"'
        $script:RunnerText | Should -Not -Match '\$resultsPath\s*=\s*Join-Path\s+-Path\s+\$SourcePath'
        $script:RunnerText | Should -Not -Match '\$resultsPath\s*=\s*Join-Path\s+-Path\s+\$contextDirectory\s+-ChildPath\s+"\$\(\$Tier\)TestResults"'
    }

    It 'propagates one external ArtifactsContext through build, pack, tests, binlogs, and provenance' {
        $script:RunnerText | Should -Match 'Resolve-CSharpPackageArtifactsContext\s+-ArtifactsPath\s+\$ArtifactsPath\s+-ExecutionId\s+\$ExecutionId'
        $script:RunnerText | Should -Match 'Contains\(''\$ExecutionId'''
        $script:RunnerText | Should -Match 'Replace\(''\$ExecutionId'',\s*\$ExecutionId'
        $script:RunnerText | Should -Match '''--artifacts-path'',\s+\$resolvedArtifactsPath'
        $script:RunnerText | Should -Match '''-p:RestoreLockedMode=true'''
        $script:RunnerText | Should -Not -Match "'--locked-mode'"
        $script:RunnerText | Should -Match '"/p:ArtifactsPath=\$resolvedArtifactsPath"'
        $script:RunnerText | Should -Match 'ArtifactsContext\s*=\s*\$testArtifactsContext'
        $script:RunnerText | Should -Match 'smoke-test\.binlog'
        $script:RunnerText | Should -Match '/bl:\$\(\$artifactsContext\.BinlogPath\)'
        $script:RunnerText | Should -Match 'AdditionalData[^\r\n]+ArtifactsPath[^\r\n]+BinlogPath'
    }

    It 'initializer roots run context beneath the explicit external ArtifactsPath' {
        $script:InitializerText | Should -Match '\[string\]\$ArtifactsPath'
        $script:InitializerText | Should -Match 'Initialize-BuildMasterRunContextDirectory\s+-SourcePath\s+\$resolvedArtifactsPath'
        $script:InitializerText | Should -Match 'AdditionalData[^\r\n]+ArtifactsPath'
    }

    It 'runner writes per-package per-tier completion markers' {
        $script:RunnerText | Should -Match 'Set-CSharpPackageStageCompleted'
        $script:RunnerText | Should -Match 'Test-CSharpPackageStageCompleted'
        $script:RunnerText | Should -Match '\$MetaPackageName\.\$Tier\.completed\.tmp'
    }

    It 'runner enforces the version.json ceiling clamp' {
        $script:RunnerText | Should -Match 'Get-BuildMasterAllowDecisions'
        $script:RunnerText | Should -Match 'exceeds version ceiling'
    }

    It 'runner uses the canonical NuGet feed names' {
        $script:RunnerText | Should -Match "ExperimentalFeed\s*=\s*'nuget-experimental'"
        $script:RunnerText | Should -Match "DevelopmentFeed\s*=\s*'nuget-development'"
        $script:RunnerText | Should -Match "IntegrationFeed\s*=\s*'nuget-integration'"
        $script:RunnerText | Should -Match "QAFeed\s*=\s*'nuget-qa'"
        $script:RunnerText | Should -Match "ProductionFeed\s*=\s*'nuget-stable'"
    }

    It 'runner contains a Find-CSharpMetaPackageNupkg helper that picks by MetaPackageName prefix' {
        $script:RunnerText | Should -Match 'function\s+Find-CSharpMetaPackageNupkg'
        $script:RunnerText | Should -Match '\$prefix\s*=\s*"\$MetaPackageName\."'
    }

    It 'binds runner signing to the current contract and approval metadata without three-asset assumptions' {
        $script:RunnerText | Should -Match 'exact current 48-package signing contract'
        $script:RunnerText | Should -Not -Match 'exact current 47-package signing contract'
        $script:RunnerText | Should -Not -Match 'exact current 45-package signing contract'
        $script:RunnerText | Should -Not -Match 'F03 eight-package allowlist'
        $script:RunnerText | Should -Match 'taskId\s*=\s*\[string\]\$signingResult\.Approval\.taskId'
        $script:RunnerText | Should -Match 'exact contract-bound staged ATAP Foundation DLL assets'
        $script:RunnerText | Should -Not -Match 'Authenticode-signed exactly three staged'
    }
    It 'runner is invocable from PowerShell (parser succeeds with no errors)' {
        $tokens = $null
        $parseErrors = $null
        [System.Management.Automation.Language.Parser]::ParseFile(
            $script:RunnerPath, [ref]$tokens, [ref]$parseErrors) | Out-Null
        $parseErrors | Should -BeNullOrEmpty
    }
}

Describe 'Task 15.181.h S1 isolated ArtifactsPath contract' {
    BeforeAll {
        $tokens = $null
        $parseErrors = $null
        $runnerAst = [System.Management.Automation.Language.Parser]::ParseFile(
            $script:RunnerPath, [ref]$tokens, [ref]$parseErrors)
        $parseErrors | Should -BeNullOrEmpty
        $resolverAst = $runnerAst.Find(
            { param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Resolve-CSharpPackageArtifactsContext' },
            $true)
        $resolverAst | Should -Not -BeNullOrEmpty
        Invoke-Expression $resolverAst.Extent.Text
    }

    It 'derives the context and writes the exact owner marker without invoking a feed' {
        $path = Join-Path $TestDrive 'root/dotnet/ATAP.Utilities/wt137/exec-h-s1'
        $context = Resolve-CSharpPackageArtifactsContext -ArtifactsPath $path

        $context.Root | Should -BeExactly (Join-Path $TestDrive 'root')
        $context.WorktreeId | Should -BeExactly 'wt137'
        $context.ExecutionId | Should -BeExactly 'exec-h-s1'
        $context.ArtifactsPath | Should -BeExactly ([System.IO.Path]::GetFullPath($path))
        (Get-Content -LiteralPath (Join-Path $path '.atap-artifacts-owner') -Raw) |
            Should -BeExactly 'ATAP.Utilities|wt137|exec-h-s1'
    }

    It 'fails closed for an in-worktree path or an ownership mismatch' {
        { Resolve-CSharpPackageArtifactsContext -ArtifactsPath 'C:\Dropbox\repo\_generated' } |
            Should -Throw '*absolute external path outside Dropbox*'

        $path = Join-Path $TestDrive 'root/dotnet/ATAP.Utilities/wt137/exec-owned'
        New-Item -ItemType Directory -Path $path -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $path '.atap-artifacts-owner') -Value 'ATAP.Utilities|other|owner' -NoNewline
        { Resolve-CSharpPackageArtifactsContext -ArtifactsPath $path } |
            Should -Throw '*is owned by*'
    }
}

Describe 'Task 15.182.F03 process-local bws executable discovery' {
    BeforeAll {
        $tokens = $null
        $parseErrors = $null
        $runnerAst = [System.Management.Automation.Language.Parser]::ParseFile(
            $script:RunnerPath, [ref]$tokens, [ref]$parseErrors)
        $parseErrors | Should -BeNullOrEmpty
        $resolverAst = $runnerAst.Find(
            { param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Enable-BwsExecutableForCurrentProcess' },
            $true)
        $resolverAst | Should -Not -BeNullOrEmpty
        Invoke-Expression $resolverAst.Extent.Text
    }

    BeforeEach {
        $script:OriginalProcessPath = [Environment]::GetEnvironmentVariable('PATH', [EnvironmentVariableTarget]::Process)
        $script:OriginalUserPath = [Environment]::GetEnvironmentVariable('PATH', [EnvironmentVariableTarget]::User)
        $script:OriginalMachinePath = [Environment]::GetEnvironmentVariable('PATH', [EnvironmentVariableTarget]::Machine)
        [Environment]::SetEnvironmentVariable('PATH', '', [EnvironmentVariableTarget]::Process)
    }

    AfterEach {
        [Environment]::SetEnvironmentVariable('PATH', $script:OriginalProcessPath, [EnvironmentVariableTarget]::Process)
    }

    It 'uses an existing bws application without validating the fallback or changing PATH' {
        $bin = Join-Path $TestDrive 'existing'
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
        $bws = Join-Path $bin 'bws.exe'
        [System.IO.File]::WriteAllBytes($bws, [byte[]](0))
        [Environment]::SetEnvironmentVariable('PATH', $bin, [EnvironmentVariableTarget]::Process)
        $before = [Environment]::GetEnvironmentVariable('PATH', [EnvironmentVariableTarget]::Process)

        Enable-BwsExecutableForCurrentProcess -BwsExecutablePath 'relative\ignored.exe' |
            Should -BeExactly ([System.IO.Path]::GetFullPath($bws))
        [Environment]::GetEnvironmentVariable('PATH', [EnvironmentVariableTarget]::Process) |
            Should -BeExactly $before
    }

    It 'prepends only the valid explicit parent at process scope and resolves the exact bws.exe' {
        $bin = Join-Path $TestDrive 'fallback'
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
        $bws = Join-Path $bin 'bws.exe'
        [System.IO.File]::WriteAllBytes($bws, [byte[]](0))

        Enable-BwsExecutableForCurrentProcess -BwsExecutablePath $bws |
            Should -BeExactly ([System.IO.Path]::GetFullPath($bws))
        [Environment]::GetEnvironmentVariable('PATH', [EnvironmentVariableTarget]::Process) |
            Should -BeExactly ([System.IO.Path]::GetFullPath($bin))
        (Get-Command bws -CommandType Application).Source |
            Should -BeExactly ([System.IO.Path]::GetFullPath($bws))
        [Environment]::GetEnvironmentVariable('PATH', [EnvironmentVariableTarget]::User) |
            Should -BeExactly $script:OriginalUserPath
        [Environment]::GetEnvironmentVariable('PATH', [EnvironmentVariableTarget]::Machine) |
            Should -BeExactly $script:OriginalMachinePath
    }

    It 'fails closed for missing, relative, wrong-filename, unresolved-token, or absent paths' {
        $wrongName = Join-Path $TestDrive 'tool.exe'
        [System.IO.File]::WriteAllBytes($wrongName, [byte[]](0))
        $missingBws = Join-Path $TestDrive 'missing/bws.exe'

        { Enable-BwsExecutableForCurrentProcess } | Should -Throw '*not supplied*No secret was resolved*no feed was mutated*'
        { Enable-BwsExecutableForCurrentProcess -BwsExecutablePath 'relative\bws.exe' } | Should -Throw '*must be absolute*No secret was resolved*'
        { Enable-BwsExecutableForCurrentProcess -BwsExecutablePath $wrongName } | Should -Throw '*name exactly bws.exe*No secret was resolved*'
        { Enable-BwsExecutableForCurrentProcess -BwsExecutablePath '$BwsRoot\bws.exe' } | Should -Throw '*unresolved variable token*No secret was resolved*'
        { Enable-BwsExecutableForCurrentProcess -BwsExecutablePath $missingBws } | Should -Throw '*existing leaf*No secret was resolved*'
        [Environment]::GetEnvironmentVariable('PATH', [EnvironmentVariableTarget]::Process) | Should -BeExactly ''
    }

    It 'initializes discovery immediately before every BWS-dependent publish or promotion leaf' {
        ([regex]::Matches($script:RunnerText, '\$null\s*=\s*Enable-BwsExecutableForCurrentProcess\s+-BwsExecutablePath\s+\$BwsExecutablePath')).Count |
            Should -Be 3
        ([regex]::Matches(
            $script:RunnerText,
            '(?s)Assert-CSharpPackagePublicationAuthorized[^\r\n]*\r?\n\s*\$null\s*=\s*Enable-BwsExecutableForCurrentProcess[^\r\n]*\r?\n\s*foreach\s*\(\$package\s+in\s+\$authorization\.Packages\)')).Count |
            Should -Be 2
        $script:RunnerText | Should -Match '(?s)\$null\s*=\s*Enable-BwsExecutableForCurrentProcess[^\r\n]*\r?\n\s*try\s*\{\s*\r?\n\s*\$promotionResult\s*=\s*Promote-ProGetPackage'
    }

    It 'propagates only the non-secret path contract and embeds no token, API key, or workstation path' {
        $script:PlanText | Should -Match '-BwsExecutablePath\s+"\$BwsExecutablePath"'
        $script:RunnerText | Should -Match '\[string\]\$BwsExecutablePath\s*=\s*'''''
        $script:PlanText | Should -Not -Match 'BWS_ACCESS_TOKEN|AppData[\\/]Local[\\/]Programs[\\/]Bitwarden'
        $script:RunnerText | Should -Not -Match 'BWS_ACCESS_TOKEN|AppData[\\/]Local[\\/]Programs[\\/]Bitwarden'
        $script:RunnerText | Should -Not -Match 'Write-PSFMessage[^\r\n]*(?:ProGetApiKey|BWS_ACCESS_TOKEN)'
        $script:RunnerText | Should -Match 'SetEnvironmentVariable\(''PATH'',\s*\$updatedProcessPath,\s*\[EnvironmentVariableTarget\]::Process\)'
        $script:RunnerText | Should -Not -Match "SetEnvironmentVariable\('PATH'[^\r\n]*(?:User|Machine)"
    }
}

Describe 'V4-C02 runner SEC-T1: no secret in command-line arguments to dotnet/proget' {

    It 'runner never spawns dotnet with an --api-key argument' {
        $script:RunnerText | Should -Not -Match '--api-key'
    }

    It 'runner never echoes $script:resolvedProGetApiKey into a string' {
        # The API key may appear in env-var assignments but not in interpolated log/trace lines.
        $patterns = @(
            'Write-PSFMessage[^\r\n]*\$script:resolvedProGetApiKey',
            'Add-BuildMasterPublishTrace[^\r\n]*\$script:resolvedProGetApiKey',
            'Write-Output[^\r\n]*\$script:resolvedProGetApiKey'
        )
        foreach ($pattern in $patterns) {
            $script:RunnerText | Should -Not -Match $pattern
        }
    }
}
