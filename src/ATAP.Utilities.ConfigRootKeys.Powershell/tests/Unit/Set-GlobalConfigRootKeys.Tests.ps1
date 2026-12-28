#Requires -Version 7.0
# Pester 6.2+ tests for Set-GlobalConfigRootKeys orchestration and in-module sibling resolution.

BeforeAll {
  $script:moduleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  $script:publicDir = Join-Path $script:moduleRoot 'public'

  # Initialized unconditionally. AfterAll reads this variable, and under Set-StrictMode a
  # variable that was never assigned throws on read rather than returning $false - so when
  # Write-PSFMessage is ALREADY available (the normal case here, because ATAP tests must run
  # with profiles loaded and the profile imports PSFramework) the stub branch below never
  # ran, the variable never existed, and the whole test container aborted in teardown. Every
  # assertion had already passed at that point, which is what made it easy to miss: the
  # summary read "Passed: 44, Failed: 0" and only the separate "Container failed: 1" line
  # disclosed it.
  $script:createdWritePSFMessageStub = $false

  if (-not (Get-Command Write-PSFMessage -ErrorAction SilentlyContinue)) {
    function global:Write-PSFMessage { param([Parameter(ValueFromRemainingArguments = $true)]$Rest) }
    $script:createdWritePSFMessageStub = $true
  }

  # Preserve any globals the surrounding session may already hold.
  $savedVariable = Get-Variable -Name configRootKeys -Scope Global -ErrorAction SilentlyContinue
  $script:savedConfigRootKeysPresent = $null -ne $savedVariable
  $script:savedConfigRootKeys = if ($script:savedConfigRootKeysPresent) { $savedVariable.Value } else { $null }

  # Dot-source ONLY the orchestrator. The section functions must be resolved by the
  # orchestrator's in-module sibling-resolution block, not pre-loaded here.
  . (Join-Path $script:publicDir 'Set-GlobalConfigRootKeys.ps1')
}

AfterAll {
  if ($script:savedConfigRootKeysPresent) {
    $global:configRootKeys = $script:savedConfigRootKeys
  } else {
    Remove-Variable -Name configRootKeys -Scope Global -ErrorAction SilentlyContinue
  }
  if ($script:createdWritePSFMessageStub) {
    Remove-Item -LiteralPath 'Function:\Write-PSFMessage' -ErrorAction SilentlyContinue
  }
}

Describe 'Set-GlobalConfigRootKeys population' -Tag 'Unit' {
  BeforeEach {
    $global:configRootKeys = $null
  }

  It 'creates and fully populates $global:configRootKeys with keys from every section' {
    Set-GlobalConfigRootKeys -Confirm:$false

    $global:configRootKeys | Should -BeOfType ([hashtable])
    $global:configRootKeys.Count | Should -BeGreaterThan 100
    $global:configRootKeys['OrchestrationMaxRequestBytesConfigRootKey'] | Should -BeExactly 'OrchestrationMaxRequestBytes'

    # one representative key from each section function
    $global:configRootKeys.ContainsKey('SYSTEMDRIVEConfigRootKey') | Should -BeTrue                       # Set-CoreConfigRootKeys
    $global:configRootKeys.ContainsKey('ServicePlacementMapConfigRootKey') | Should -BeTrue               # Set-CoreConfigRootKeys (role -> host placement map)
    $global:configRootKeys.ContainsKey('AceOutpostServicePortConfigRootKey') | Should -BeTrue              # Set-CoreConfigRootKeys
    $global:configRootKeys['AceOutpostServicePortConfigRootKey'] | Should -BeExactly 'AceOutpostServicePort'
    $global:configRootKeys['ArtifactsPathConfigRootKey'] | Should -BeExactly 'ArtifactsPath'
    $global:configRootKeys['CorpusAIConversationPathConfigRootKey'] | Should -BeExactly 'CorpusAIConversationPath'
    $global:configRootKeys['CorpusGatherRecordsPathConfigRootKey'] | Should -BeExactly 'CorpusGatherRecordsPath'
    $global:configRootKeys['CorpusGatherRecordsStagingPathConfigRootKey'] | Should -BeExactly 'CorpusGatherRecordsStagingPath'
    $global:configRootKeys['ConversationCorpusReconciliationIntervalConfigRootKey'] | Should -BeExactly 'ConversationCorpusReconciliationInterval'
    $global:configRootKeys['ConversationCorpusScrubIntervalConfigRootKey'] | Should -BeExactly 'ConversationCorpusScrubInterval'
    $global:configRootKeys['CorpusCaptureIdentityConfigRootKey'] | Should -BeExactly 'CorpusCaptureIdentity'
    $global:configRootKeys['CorpusExpiryIdentityConfigRootKey'] | Should -BeExactly 'CorpusExpiryIdentity'
    $global:configRootKeys.ContainsKey('DatabaseHostConfigRootKey') | Should -BeTrue                      # Add-DatabasesConfigRootKeys
    $global:configRootKeys.ContainsKey('DatabaseATAPUtilitiesNameConfigRootKey') | Should -BeTrue         # Set-DatabasesATAPUtilitiesConfigRootKeys
    $global:configRootKeys.ContainsKey('DatabaseAceCommanderNameConfigRootKey') | Should -BeTrue          # Set-DatabasesAceCommanderConfigRootKeys
    $global:configRootKeys.ContainsKey('SqlInstanceTopologyConfigRootKey') | Should -BeTrue               # Set-SqlInstanceTopologyConfigRootKeys
    $global:configRootKeys.ContainsKey('SqlInstanceTopologyTcpPortConfigRootKey') | Should -BeTrue        # Set-SqlInstanceTopologyConfigRootKeys
    $global:configRootKeys.ContainsKey('SystemParityMonitorConfigRootKey') | Should -BeTrue               # Set-SystemParityMonitorConfigRootKeys
    $global:configRootKeys['SystemParityMonitorConfigRootKey'] | Should -BeExactly 'SystemParityMonitor'
    $global:configRootKeys['SystemParityMonitorSchemaVersionConfigRootKey'] | Should -BeExactly 'SchemaVersion'
    $global:configRootKeys['SystemParityMonitorPackageManagerProfilesConfigRootKey'] | Should -BeExactly 'PackageManagerProfiles'
    $global:configRootKeys['SystemParityMonitorSharedDotNetToolPolicyConfigRootKey'] | Should -BeExactly 'SharedDotNetToolPolicy'
    $global:configRootKeys['SystemParityMonitorExpectedSurfaceMinimumCountsConfigRootKey'] | Should -BeExactly 'ExpectedSurfaceMinimumCounts'
    $global:configRootKeys['PackageOwnershipConfigRootKey'] | Should -BeExactly 'PackageOwnership'                       # Set-PackageOwnershipConfigRootKeys
    $global:configRootKeys['PackageOwnershipSchemaVersionConfigRootKey'] | Should -BeExactly 'SchemaVersion'
    $global:configRootKeys['PackageOwnershipManagerOwnershipConfigRootKey'] | Should -BeExactly 'ManagerOwnership'
    $global:configRootKeys.ContainsKey('PackageOwnershipDotNetBaselineConfigRootKey') | Should -BeFalse                  # deferred (WinGet Plan r21 R19.4)
    $global:configRootKeys.ContainsKey('BuildMasterBaseUrlConfigRootKey') | Should -BeTrue                # Set-BuildMasterConfigRootKeys
    $global:configRootKeys.ContainsKey('BuildMasterApplicationByModuleConfigRootKey') | Should -BeTrue    # Set-BuildMasterConfigRootKeys (module->application map)
    $global:configRootKeys.ContainsKey('RulesManagementDatabaseHostConfigRootKey') | Should -BeTrue       # Set-RulesManagementConfigRootKeys
    $global:configRootKeys['KeywordDictionaryConfigRootKey'] | Should -BeExactly 'KeywordDictionary'       # Set-ContentSummaryConfigRootKeys
    $global:configRootKeys.ContainsKey('ProGetFeedNuGetExperimentalFeedNameConfigRootKey') | Should -BeTrue # Add-PackageRepositoriesConfigRootKeys
    $global:configRootKeys['ProGetAdminApiKeySecretNameConfigRootKey'] | Should -BeExactly 'ProGetAdminApiKeySecretName'
    $global:configRootKeys['ProGetBuildMasterApiKeySecretNameConfigRootKey'] | Should -BeExactly 'ProGetBuildMasterApiKeySecretName'
  }

  It 'does not populate $global:configRootKeys under -WhatIf' {
    $global:configRootKeys = $null
    Set-GlobalConfigRootKeys -WhatIf
    $global:configRootKeys | Should -BeNullOrEmpty
  }

  It 'repopulates the same exact SystemParityMonitor contract on repeated global initialization' {
    Set-GlobalConfigRootKeys -Confirm:$false
    $firstCount = $global:configRootKeys.Count
    $firstContract = @(
      $global:configRootKeys['SystemParityMonitorConfigRootKey']
      $global:configRootKeys['SystemParityMonitorSchemaVersionConfigRootKey']
      $global:configRootKeys['SystemParityMonitorPackageManagerProfilesConfigRootKey']
      $global:configRootKeys['SystemParityMonitorSharedDotNetToolPolicyConfigRootKey']
      $global:configRootKeys['SystemParityMonitorExpectedSurfaceMinimumCountsConfigRootKey']
    )

    { Set-GlobalConfigRootKeys -Confirm:$false } | Should -Not -Throw

    $global:configRootKeys.Count | Should -Be $firstCount
    @(
      $global:configRootKeys['SystemParityMonitorConfigRootKey']
      $global:configRootKeys['SystemParityMonitorSchemaVersionConfigRootKey']
      $global:configRootKeys['SystemParityMonitorPackageManagerProfilesConfigRootKey']
      $global:configRootKeys['SystemParityMonitorSharedDotNetToolPolicyConfigRootKey']
      $global:configRootKeys['SystemParityMonitorExpectedSurfaceMinimumCountsConfigRootKey']
    ) | Should -Be $firstContract
  }

  It 'keeps the SystemParityMonitor section explicitly ordered after SQL topology and before BuildMaster' {
    $source = Get-Content -LiteralPath (Join-Path $script:publicDir 'Set-GlobalConfigRootKeys.ps1') -Raw
    $sqlIndex = $source.IndexOf("'Set-SqlInstanceTopologyConfigRootKeys'", [StringComparison]::Ordinal)
    $parityIndex = $source.IndexOf("'Set-SystemParityMonitorConfigRootKeys'", [StringComparison]::Ordinal)
    $buildMasterIndex = $source.IndexOf("'Set-BuildMasterConfigRootKeys'", [StringComparison]::Ordinal)

    $sqlIndex | Should -BeGreaterThan -1
    $parityIndex | Should -BeGreaterThan $sqlIndex
    $buildMasterIndex | Should -BeGreaterThan $parityIndex
  }

  It 'registers the exact PKI section contract' {
    Set-GlobalConfigRootKeys -Confirm:$false

    $expected = [ordered]@{
      PkiConfigRootKey                            = 'Pki'
      PkiSchemaVersionConfigRootKey               = 'SchemaVersion'
      PkiCrlDeliveryHostConfigRootKey             = 'CrlDeliveryHost'
      PkiCrlDeliveryAddressConfigRootKey          = 'CrlDeliveryAddress'
      PkiCrlAliasConfigRootKey                    = 'CrlAlias'
      PkiCrlServerPortConfigRootKey               = 'CrlServerPort'
      PkiCrlPublishPathConfigRootKey              = 'CrlPublishPath'
      PkiIssuingHostConfigRootKey                 = 'IssuingHost'
      PkiCaBasePathConfigRootKey                  = 'CaBasePath'
      PkiIssuingCrlValidityDaysConfigRootKey      = 'IssuingCrlValidityDays'
      PkiRootCrlValidityDaysConfigRootKey         = 'RootCrlValidityDays'
      PkiInterceptionCrlValidityDaysConfigRootKey = 'InterceptionCrlValidityDays'
      PkiCrlCadenceConfigRootKey                  = 'CrlCadence'
      PkiCrlResignIntervalDaysConfigRootKey       = 'CrlResignIntervalDays'
      PkiCrlWarningDaysConfigRootKey              = 'CrlWarningDays'
      PkiCrlCriticalDaysConfigRootKey             = 'CrlCriticalDays'
      PkiCrlFlushHostsConfigRootKey               = 'CrlFlushHosts'
      PkiOrganizationsConfigRootKey               = 'Organizations'
      PkiStoreCasConfigRootKey                    = 'StoreCas'
    }
    foreach ($name in $expected.Keys) {
      $global:configRootKeys[$name] | Should -BeExactly $expected[$name] -Because $name
    }
    @($global:configRootKeys.Keys | Where-Object { $_ -like 'Pki*ConfigRootKey' }).Count | Should -Be $expected.Count
  }

  It 'registers the PKI section last, after PackageRepositories' {
    $source = Get-Content -LiteralPath (Join-Path $script:publicDir 'Set-GlobalConfigRootKeys.ps1') -Raw
    $repositoriesIndex = $source.IndexOf("'Add-PackageRepositoriesConfigRootKeys'", [StringComparison]::Ordinal)
    $pkiIndex = $source.IndexOf("'Set-PkiConfigRootKeys'", [StringComparison]::Ordinal)

    $repositoriesIndex | Should -BeGreaterThan -1
    $pkiIndex | Should -BeGreaterThan $repositoriesIndex
  }

  It 'keeps the PackageOwnership section after SystemParityMonitor and before BuildMaster' {
    $source = Get-Content -LiteralPath (Join-Path $script:publicDir 'Set-GlobalConfigRootKeys.ps1') -Raw
    $parityIndex = $source.IndexOf("'Set-SystemParityMonitorConfigRootKeys'", [StringComparison]::Ordinal)
    $ownershipIndex = $source.IndexOf("'Set-PackageOwnershipConfigRootKeys'", [StringComparison]::Ordinal)
    $buildMasterIndex = $source.IndexOf("'Set-BuildMasterConfigRootKeys'", [StringComparison]::Ordinal)

    $ownershipIndex | Should -BeGreaterThan $parityIndex
    $buildMasterIndex | Should -BeGreaterThan $ownershipIndex
  }

  It 'repopulates the same exact PackageOwnership contract on repeated global initialization' {
    Set-GlobalConfigRootKeys -Confirm:$false
    $first = @(
      $global:configRootKeys['PackageOwnershipConfigRootKey']
      $global:configRootKeys['PackageOwnershipSchemaVersionConfigRootKey']
      $global:configRootKeys['PackageOwnershipManagerOwnershipConfigRootKey']
    )

    { Set-GlobalConfigRootKeys -Confirm:$false } | Should -Not -Throw

    @(
      $global:configRootKeys['PackageOwnershipConfigRootKey']
      $global:configRootKeys['PackageOwnershipSchemaVersionConfigRootKey']
      $global:configRootKeys['PackageOwnershipManagerOwnershipConfigRootKey']
    ) | Should -Be $first
  }
}

Describe 'Set-GlobalConfigRootKeys in-module sibling resolution' -Tag 'Unit' {
  AfterEach {
    Remove-Item -LiteralPath 'Function:\Set-RulesManagementConfigRootKeys' -ErrorAction SilentlyContinue
    Remove-Variable -Name 'RM_STUB_RAN' -Scope Global -ErrorAction SilentlyContinue
  }

  It 'invokes the co-located section source, not a pre-existing (installed-style) global function of the same name' {
    $global:configRootKeys = $null

    # Simulate an INSTALLED production module having autoloaded a stale version of a
    # section function into the session before the orchestrator runs. The stub adds
    # NO real keys and records that it ran.
    function global:Set-RulesManagementConfigRootKeys { $global:RM_STUB_RAN = $true }

    Set-GlobalConfigRootKeys -Confirm:$false

    # The co-located sprint-worktree source must win: real RulesManagement keys present
    # and the stub must NOT have executed.
    $global:configRootKeys.ContainsKey('RulesManagementDatabaseHostConfigRootKey') | Should -BeTrue
    $global:configRootKeys.ContainsKey('OtterScriptRulesGrammarPathConfigRootKey') | Should -BeTrue
    (Test-Path Variable:\Global:RM_STUB_RAN) | Should -BeFalse
  }

  It 'throws an actionable error when a section function has neither a co-located source nor a loaded definition' {
    $global:configRootKeys = $null
    $fixtureRoot = Join-Path (Split-Path -Parent (Split-Path -Parent $script:moduleRoot)) '_generated/Sprint0017/Task17.19.a/RegistrationTests951'
    $emptyDir = Join-Path $fixtureRoot ('crk-empty-' + [guid]::NewGuid().ToString('N'))
    $stagedFunctions = @(
      'Set-CoreConfigRootKeys'
      'Set-OrchestrationConfigRootKeys'
      'Add-DatabasesConfigRootKeys'
      'Set-SqlInstanceTopologyConfigRootKeys'
      'Set-SystemParityMonitorConfigRootKeys'
      'Set-PackageOwnershipConfigRootKeys'
      'Set-BuildMasterConfigRootKeys'
      'Set-RulesManagementConfigRootKeys'
      'Set-ContentSummaryConfigRootKeys'
      'Add-PackageRepositoriesConfigRootKeys'
    )
    Mock Get-Command {
      param($Name, $CommandType, $ErrorAction)
      if ($Name -in $stagedFunctions) {
        return $null
      }
      Microsoft.PowerShell.Core\Get-Command -Name $Name -CommandType $CommandType -ErrorAction $ErrorAction
    }
    try {
      $null = New-Item -ItemType Directory -Path $emptyDir -Force
      { Set-GlobalConfigRootKeys -Path $emptyDir -Confirm:$false } |
        Should -Throw -ExpectedMessage '*is not defined and its source file was not found*'
    } finally {
      if (Test-Path -LiteralPath $emptyDir) {
        $resolvedFixture = [IO.Path]::GetFullPath((Resolve-Path -LiteralPath $emptyDir -ErrorAction Stop).ProviderPath)
        $allowedPrefix = [IO.Path]::GetFullPath($fixtureRoot).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
        if (-not $resolvedFixture.StartsWith($allowedPrefix, [StringComparison]::OrdinalIgnoreCase)) {
          throw 'Unsafe empty-fixture cleanup path'
        }
        Remove-Item -LiteralPath $resolvedFixture -Recurse -Force
      }
    }
  }
}

Describe 'ConfigRootKeys section functions precondition guard' -Tag 'Unit' {
  BeforeAll {
    . (Join-Path $script:publicDir 'Set-BuildMasterConfigRootKeys.ps1')
    . (Join-Path $script:publicDir 'Add-DatabasesConfigRootKeys.ps1')
    . (Join-Path $script:publicDir 'Set-SqlInstanceTopologyConfigRootKeys.ps1')
    . (Join-Path $script:publicDir 'Set-SystemParityMonitorConfigRootKeys.ps1')
    . (Join-Path $script:publicDir 'Set-PackageOwnershipConfigRootKeys.ps1')
    . (Join-Path $script:publicDir 'Set-ContentSummaryConfigRootKeys.ps1')
    . (Join-Path $script:publicDir 'Set-PkiConfigRootKeys.ps1')
  }

  It 'Set-BuildMasterConfigRootKeys throws when $global:configRootKeys is null' {
    $global:configRootKeys = $null
    { Set-BuildMasterConfigRootKeys -Confirm:$false } | Should -Throw -ExpectedMessage '*not initialized*'
  }

  It 'Add-DatabasesConfigRootKeys throws when $global:configRootKeys is null' {
    $global:configRootKeys = $null
    { Add-DatabasesConfigRootKeys -Confirm:$false } | Should -Throw -ExpectedMessage '*not initialized*'
  }

  It 'Set-SqlInstanceTopologyConfigRootKeys throws when $global:configRootKeys is null' {
    $global:configRootKeys = $null
    { Set-SqlInstanceTopologyConfigRootKeys -Confirm:$false } | Should -Throw -ExpectedMessage '*not initialized*'
  }

  It 'Set-SystemParityMonitorConfigRootKeys throws when $global:configRootKeys is null' {
    $global:configRootKeys = $null
    { Set-SystemParityMonitorConfigRootKeys -Confirm:$false } | Should -Throw -ExpectedMessage '*not initialized*'
  }

  It 'Set-PackageOwnershipConfigRootKeys throws when $global:configRootKeys is null' {
    $global:configRootKeys = $null
    { Set-PackageOwnershipConfigRootKeys -Confirm:$false } | Should -Throw -ExpectedMessage '*not initialized*'
  }

  It 'Set-ContentSummaryConfigRootKeys throws when $global:configRootKeys is null' {
    $global:configRootKeys = $null
    { Set-ContentSummaryConfigRootKeys -Confirm:$false } | Should -Throw -ExpectedMessage '*not initialized*'
  }

  It 'Set-ContentSummaryConfigRootKeys adds nothing under -WhatIf' {
    $global:configRootKeys = @{}
    Set-ContentSummaryConfigRootKeys -WhatIf
    $global:configRootKeys.Count | Should -Be 0
  }

  It 'Set-PackageOwnershipConfigRootKeys adds nothing under -WhatIf' {
    $global:configRootKeys = @{}
    Set-PackageOwnershipConfigRootKeys -WhatIf
    $global:configRootKeys.Count | Should -Be 0
  }

  It 'Set-PkiConfigRootKeys adds nothing under -WhatIf' {
    $global:configRootKeys = @{}
    Set-PkiConfigRootKeys -WhatIf
    $global:configRootKeys.Count | Should -Be 0
  }

  It 'Set-PkiConfigRootKeys refuses to run before the hashtable exists' {
    $global:configRootKeys = $null
    { Set-PkiConfigRootKeys -Confirm:$false } | Should -Throw '*not initialized*'
  }
}

Describe 'Orchestration section source integration' -Tag 'Unit' {
  It 'orders Orchestration immediately after Core while preserving the other sections' {
    $source = Get-Content -LiteralPath (Join-Path $script:publicDir 'Set-GlobalConfigRootKeys.ps1') -Raw
    $block = [regex]::Match($source, '(?s)\$configRootKeySectionFunctions\s*=\s*@\((.*?)\)').Groups[1].Value
    $sections = @([regex]::Matches($block, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
    $sections | Should -Be @(
      'Set-CoreConfigRootKeys'
      'Set-OrchestrationConfigRootKeys'
      'Add-DatabasesConfigRootKeys'
      'Set-SqlInstanceTopologyConfigRootKeys'
      'Set-SystemParityMonitorConfigRootKeys'
      'Set-PackageOwnershipConfigRootKeys'
      'Set-BuildMasterConfigRootKeys'
      'Set-RulesManagementConfigRootKeys'
      'Set-ContentSummaryConfigRootKeys'
      'Add-PackageRepositoriesConfigRootKeys'
      'Set-PkiConfigRootKeys'
    )
  }

  It 'reinitializes all twenty exact orchestration names on repeated global initialization' {
    Set-GlobalConfigRootKeys -Confirm:$false
    $first = @{}
    foreach ($entry in $global:configRootKeys.GetEnumerator()) {
      if ($entry.Key -clike 'Orchestration*ConfigRootKey') { $first.Add($entry.Key, $entry.Value) }
    }

    Set-GlobalConfigRootKeys -Confirm:$false

    $first.Count | Should -Be 20
    foreach ($entry in $first.GetEnumerator()) {
      $global:configRootKeys[$entry.Key] | Should -BeExactly $entry.Value
    }
  }
}
