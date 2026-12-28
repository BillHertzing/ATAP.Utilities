# AI assisted using Powershell.instructions.md as guidelines
# Pester 6.2+ regression tests for SEC-T1 / BLOCKER-8:
# Verify no ProGet API key appears in OtterScript plan Arguments or build artifacts.

BeforeAll {
    $script:PlansDir   = Join-Path $PSScriptRoot '..'
    $script:OtterFiles = Get-ChildItem -LiteralPath $script:PlansDir -Filter '*.otter' -File
}

Describe 'SEC-T1 — OtterScript plans must not expose secrets in Arguments' {

    It 'PowerShellModule-5Stage.otter contains no $Decrypt( call' {
        $file = $script:OtterFiles | Where-Object { $_.Name -eq 'PowerShellModule-5Stage.otter' }
        $file | Should -Not -BeNullOrEmpty
        $content = Get-Content -LiteralPath $file.FullName -Raw
        $content | Should -Not -Match '\$Decrypt\('
    }

    It 'CSharpPackage-5Stage.otter contains no $Decrypt( call' {
        $file = $script:OtterFiles | Where-Object { $_.Name -eq 'CSharpPackage-5Stage.otter' }
        $file | Should -Not -BeNullOrEmpty
        $content = Get-Content -LiteralPath $file.FullName -Raw
        $content | Should -Not -Match '\$Decrypt\('
    }

    It 'ReleaseBundle-6Stage.otter contains no $Decrypt( call' {
        $file = $script:OtterFiles | Where-Object { $_.Name -eq 'ReleaseBundle-6Stage.otter' }
        $file | Should -Not -BeNullOrEmpty
        $content = Get-Content -LiteralPath $file.FullName -Raw
        $content | Should -Not -Match '\$Decrypt\('
    }

    It 'No .otter plan passes -ProGetApiKey in an Arguments: block' {
        foreach ($file in $script:OtterFiles) {
            $content = Get-Content -LiteralPath $file.FullName -Raw
            # Arguments: lines must not contain a -ProGetApiKey value
            $content | Should -Not -Match 'Arguments:.*-ProGetApiKey\s+'
        }
    }

    It 'No .otter plan embeds an inline env:PROGET env-var assignment in Arguments' {
        foreach ($file in $script:OtterFiles) {
            $content = Get-Content -LiteralPath $file.FullName -Raw
            # Pattern: $$env:PROGET_* = '...' inside an Arguments block
            $content | Should -Not -Match '\$\$env:PROGET_[A-Z_]+\s*=\s*[''"]'
        }
    }

    It 'No .otter plan uses pwsh -Command anywhere (runner pattern required; V4-A07)' {
        foreach ($file in $script:OtterFiles) {
            $content = Get-Content -LiteralPath $file.FullName -Raw
            $content | Should -Not -Match '(?i)-NoProfile\s+-Command\b' `
                -Because "$($file.Name) must use 'pwsh -File' runner scripts, not inline 'pwsh -Command' blocks (V4-A07 / SEC-T1)."
        }
    }

    It 'No .otter plan inlines a ProGet promote/publish cmdlet call in Arguments (V4-A07)' {
        foreach ($file in $script:OtterFiles) {
            $content = Get-Content -LiteralPath $file.FullName -Raw
            foreach ($cmdlet in @('Promote-ProGetPackage', 'Publish-NuGetPackageToProGet', 'Publish-UniversalPackageToProGet')) {
                $content | Should -Not -Match "Arguments:[^\r\n]*$cmdlet" `
                    -Because "$($file.Name) must not invoke '$cmdlet' inline in an Arguments block (V4-A07 / SEC-T1)."
            }
        }
    }
}

Describe 'SEC-T1 — V4-A07 ReleaseBundle runner contracts' {

    BeforeAll {
        $script:PromoteScriptPath          = Join-Path $script:PlansDir 'Promote-ReleaseBundleBuildMasterPackage.ps1'
        $script:FlywayRehearsalScriptPath  = Join-Path $script:PlansDir 'Invoke-ReleaseBundleFlywayRehearsal.ps1'
        $script:DistributionScriptPath     = Join-Path $script:PlansDir 'Publish-ReleaseBundleDistribution.ps1'
    }

    It 'Promote-ReleaseBundleBuildMasterPackage.ps1 exists' {
        $script:PromoteScriptPath | Should -Exist
    }

    It 'Promote-ReleaseBundleBuildMasterPackage.ps1 does NOT declare -ProGetApiKey as a parameter' {
        $content = Get-Content -LiteralPath $script:PromoteScriptPath -Raw
        $content | Should -Not -Match '\$ProGetApiKey\b'
    }

    It 'Promote-ReleaseBundleBuildMasterPackage.ps1 carries only the canonical SecretName' {
        $content = Get-Content -LiteralPath $script:PromoteScriptPath -Raw
        $content | Should -Match 'ProGet\.BuildMaster\.API\.Key'
        $content | Should -Not -Match 'PROGET_(?:BUILDMASTER|ADMIN)_API_KEY'
    }

    It 'Promote-ReleaseBundleBuildMasterPackage.ps1 calls Promote-ProGetPackage' {
        $content = Get-Content -LiteralPath $script:PromoteScriptPath -Raw
        $content | Should -Match 'Promote-ProGetPackage'
    }

    It 'Invoke-ReleaseBundleFlywayRehearsal.ps1 exists' {
        $script:FlywayRehearsalScriptPath | Should -Exist
    }

    It 'Invoke-ReleaseBundleFlywayRehearsal.ps1 requires -IntegrationDatabaseDBConnectionStringSecretName and rejects empty values' {
        $content = Get-Content -LiteralPath $script:FlywayRehearsalScriptPath -Raw
        $content | Should -Match 'IntegrationDatabaseDBConnectionStringSecretName'
        $content | Should -Match '(?s)\[Parameter\s*\(\s*Mandatory\s*\)\][^\]]*\[ValidateNotNullOrEmpty\(\)\][^\]]*\[string\]\$IntegrationDatabaseDBConnectionStringSecretName'
    }

    It 'Invoke-ReleaseBundleFlywayRehearsal.ps1 does NOT accept a raw connection string parameter' {
        $content = Get-Content -LiteralPath $script:FlywayRehearsalScriptPath -Raw
        $content | Should -Not -Match '\[string\]\s*\$SqlConnectionString'
        $content | Should -Not -Match '\[string\]\s*\$ConnectionString'
    }

    It 'Publish-ReleaseBundleDistribution.ps1 exists' {
        $script:DistributionScriptPath | Should -Exist
    }

    It 'Publish-ReleaseBundleDistribution.ps1 does NOT declare -ProGetApiKey or raw secret params' {
        $content = Get-Content -LiteralPath $script:DistributionScriptPath -Raw
        $content | Should -Not -Match '\[string\]\s*\$ProGetApiKey'
        $content | Should -Not -Match '\[string\]\s*\$ChocolateyApiKey'
        $content | Should -Not -Match '\[string\]\s*\$WinGetApiKey'
    }

    It 'All three V4-A07 runner scripts parse without errors' {
        foreach ($path in @(
            $script:PromoteScriptPath,
            $script:FlywayRehearsalScriptPath,
            $script:DistributionScriptPath
        )) {
            $tokens = $null
            $parseErrors = $null
            [System.Management.Automation.Language.Parser]::ParseFile(
                $path, [ref]$tokens, [ref]$parseErrors) | Out-Null
            $parseErrors | Should -BeNullOrEmpty -Because "$path must parse cleanly."
        }
    }
}

Describe 'SEC-T1 — New-ReleaseBundleBuildMasterPackage.ps1 must not require ProGetApiKey' {

    BeforeAll {
        $script:ScriptPath = Join-Path $script:PlansDir 'New-ReleaseBundleBuildMasterPackage.ps1'
    }

    It 'Script file exists' {
        $script:ScriptPath | Should -Exist
    }

    It '-ProGetApiKey raw parameter is absent' {
        $content = Get-Content -LiteralPath $script:ScriptPath -Raw
        $content | Should -Not -Match '\$ProGetApiKey\b'
    }

    It 'Script carries only the canonical SecretName' {
        $content = Get-Content -LiteralPath $script:ScriptPath -Raw
        $content | Should -Match 'ProGet\.BuildMaster\.API\.Key'
        $content | Should -Not -Match 'PROGET_(?:BUILDMASTER|ADMIN)_API_KEY'
    }
}

Describe 'SEC-T1 — Build artifact folders must not contain a known secret prefix' {

    BeforeAll {
        # The conventional ProGet key variable, assigned a value.
        $script:SentinelPattern = 'PROGET_APIKEY_\w+\s*='

        # An API key name followed by a token of 32 or more characters. Covers "ApiKey: x",
        # quoted and escaped JSON ("ApiKey":"x"), headers, query strings and "-ProGetApiKey x".
        $script:ApiKeyPattern = '(?i)api[-_]?key[\\"'']*(?:\s*[:=]\s*|\s+)[\\"'']*[A-Za-z0-9_\-]{32,}'

        function Get-BuildMasterLogRoot {
            # Returns each existing folder that holds BuildMaster output: the repository's
            # _generated\buildmaster and <artifacts root>\BuildMaster. A _generated folder without
            # a buildmaster child (for example Plans\tests\_generated) must not end the search.
            param([string] $StartPath, [string] $ArtifactsRoot)

            $search = [IO.Path]::GetFullPath($StartPath)
            while ($search) {
                $candidate = Join-Path $search '_generated\buildmaster'
                if (Test-Path -LiteralPath $candidate -PathType Container) {
                    $candidate
                    break
                }
                $search = [IO.Path]::GetDirectoryName($search)
            }
            if ($ArtifactsRoot) {
                $candidate = Join-Path $ArtifactsRoot 'BuildMaster'
                if (Test-Path -LiteralPath $candidate -PathType Container) { $candidate }
            }
        }

        function Get-BuildMasterLogFile {
            param([string[]] $Root)

            $options = [IO.EnumerationOptions]::new()
            $options.RecurseSubdirectories = $true
            $options.IgnoreInaccessible = $false
            $options.AttributesToSkip = [IO.FileAttributes]::ReparsePoint
            foreach ($folder in $Root) {
                foreach ($file in [IO.Directory]::EnumerateFiles($folder, '*', $options)) {
                    if ([IO.Path]::GetExtension($file) -in '.log', '.tmp', '.json', '.txt') { $file }
                }
            }
        }

        function Find-SecretExposure {
            # Returns "file:line" for each match. Never returns or prints the matched text.
            param([string[]] $File, [string] $Pattern)

            foreach ($path in $File) {
                # Share for writing and deletion so a running build does not block the scan.
                $stream = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite, Delete')
                try { $content = [IO.StreamReader]::new($stream).ReadToEnd() }
                finally { $stream.Dispose() }
                foreach ($match in [regex]::Matches($content, $Pattern)) {
                    $line = $content.Substring(0, $match.Index).Split("`n").Count
                    "${path}:$line"
                }
            }
        }

        $artifactsRoot = $env:ARTIFACTS_PATH
        if (-not $artifactsRoot) { $artifactsRoot = [Environment]::GetEnvironmentVariable('ARTIFACTS_PATH', 'Machine') }
        $script:LogRoots = @(Get-BuildMasterLogRoot -StartPath $PSScriptRoot -ArtifactsRoot $artifactsRoot)
        $script:SearchedText = if ($script:LogRoots) { $script:LogRoots -join '; ' } else { '(none)' }
        $script:LogFiles = @(Get-BuildMasterLogFile -Root $script:LogRoots)
    }

    It 'BuildMaster output contains no files matching the sentinel pattern' {
        # Fail, because Pester reports a run with only inconclusive or skipped tests as Passed.
        $script:LogFiles.Count | Should -BeGreaterThan 0 -Because "NOTHING WAS SCANNED: no BuildMaster log files were found. Existing folders searched: $script:SearchedText"
        $hits = @(Find-SecretExposure -File $script:LogFiles -Pattern $script:SentinelPattern)
        $hits | Should -BeNullOrEmpty -Because 'no build artifact file should contain a ProGet API key assignment'
    }

    It 'BuildMaster output, including publish logs, does not contain a raw API key value' {
        @($script:LogFiles | Where-Object { $_ -like '*.publish.log' }).Count | Should -BeGreaterThan 0 -Because "NO PUBLISH LOG WAS SCANNED: none was found. Existing folders searched: $script:SearchedText"
        $hits = @(Find-SecretExposure -File $script:LogFiles -Pattern $script:ApiKeyPattern)
        $hits | Should -BeNullOrEmpty -Because 'no build artifact file should contain a raw API key value'
    }

    Context 'Scanner behavior with synthetic values' {

        BeforeAll { $script:FakeKey = 'fake0key' * 5 }

        It 'finds a key written as <Form>' -ForEach @(
            @{ Form = 'plain text'; Template = 'ApiKey: {0}' }
            @{ Form = 'a header'; Template = 'X-ApiKey: {0}' }
            @{ Form = 'quoted JSON'; Template = '{{"ApiKey":"{0}"}}' }
            @{ Form = 'spaced JSON'; Template = '{{ "api_key" : "{0}" }}' }
            @{ Form = 'escaped JSON'; Template = '{{\"ApiKey\":\"{0}\"}}' }
            @{ Form = 'a query string'; Template = 'https://fixture.invalid/?apikey={0}' }
            @{ Form = 'a command argument'; Template = '-ProGetApiKey {0} -Feed x' }
        ) {
            $file = Join-Path $TestDrive 'form.publish.log'
            Set-Content -LiteralPath $file -Value ($Template -f $script:FakeKey)
            Find-SecretExposure -File $file -Pattern $script:ApiKeyPattern | Should -BeExactly "${file}:1"
        }

        It 'reports file and line for each match without the value' {
            $file = Join-Path $TestDrive 'lines.json'
            Set-Content -LiteralPath $file -Value @('{', "`"ApiKey`": `"$script:FakeKey`",", '"other": 1,', "`"ApiKey`": `"$script:FakeKey`"", '}')
            $hits = @(Find-SecretExposure -File $file -Pattern $script:ApiKeyPattern)
            $hits | Should -Be @("${file}:2", "${file}:4")
            ($hits -join ' ') | Should -Not -Match $script:FakeKey
        }

        It 'does not report a SecretName, a short value or a masked value' {
            $file = Join-Path $TestDrive 'clean.log'
            Set-Content -LiteralPath $file -Value @('ApiKeySecretName: ProGet.BuildMaster.API.Key', 'ApiKey: none', '"ApiKey":"********"')
            Find-SecretExposure -File $file -Pattern $script:ApiKeyPattern | Should -BeNullOrEmpty
        }

        It 'searches past a _generated folder that has no buildmaster child and adds the artifacts root' {
            $repo = Join-Path $TestDrive 'repo'
            $tests = Join-Path $repo 'src\Plans\tests'
            $artifacts = Join-Path $TestDrive 'artifacts'
            $expected = (Join-Path $repo '_generated\buildmaster'), (Join-Path $artifacts 'BuildMaster')
            foreach ($folder in @((Join-Path $tests '_generated\_promoted-modules')) + $expected) {
                $null = New-Item -ItemType Directory -Path $folder -Force
            }
            Get-BuildMasterLogRoot -StartPath $tests -ArtifactsRoot $artifacts | Should -Be $expected
        }

        It 'returns no artifacts root when BuildMaster output is absent there' {
            $empty = Join-Path $TestDrive 'empty'
            $null = New-Item -ItemType Directory -Path $empty -Force
            @(Get-BuildMasterLogRoot -StartPath $empty -ArtifactsRoot $empty) | Should -Not -Contain (Join-Path $empty 'BuildMaster')
        }
    }
}
