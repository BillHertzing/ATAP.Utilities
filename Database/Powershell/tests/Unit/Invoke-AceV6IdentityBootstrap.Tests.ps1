#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '6.2.0' }

BeforeAll {
  $script:identityPath = Join-Path $PSScriptRoot '../../AceV6BootstrapIdentity.json'
  $script:identityText = Get-Content -LiteralPath $script:identityPath -Raw
  . (Join-Path $PSScriptRoot '../../Invoke-AceV6IdentityBootstrap.ps1')

  function Invoke-DbaQuery {
    [CmdletBinding()]
    param($SqlInstance, $Database, $SqlParameter, $Query, $As, [switch] $EnableException)
    throw 'Unmocked database invocation.'
  }

  $script:ids = @{
    UserId                 = [guid] 'ae7c6997-0dc3-45a2-b269-d19d9b519be6'
    AccountPhiloteId       = [guid] 'c806f934-817b-44b8-a5b5-5afc170607ab'
    PersonId               = [guid] '5c13da20-955f-4d2d-b7d1-cd5e8600e3de'
    OrganizationId         = [guid] 'dcb6f98f-b069-4900-bacd-279ff0f081fd'
    MembershipId           = [guid] 'a47a0810-faea-4f8e-ae9a-5730757348d4'
    HostId                 = [guid] '2c262ab3-11d7-4b3e-86bd-feb4d843ad32'
    HostOrganizationLinkId = [guid] '79e8b919-1f4e-457f-ad9d-b87158760171'
  }

  function Assert-BootstrapQuery {
    param([string] $Instance, [string] $Procedure, [hashtable] $Parameters)

    Should -Invoke Invoke-DbaQuery -Exactly -Times 1
    $call = $script:calls[0]
    $call.SqlInstance | Should -BeExactly $Instance
    $call.Database | Should -BeExactly 'ATAPUtilities'
    $call.As | Should -BeExactly 'PSObject'
    $call.EnableException | Should -BeTrue
    $bindings = [regex]::Matches($call.Query, '@(\w+)\s*=\s*@(\w+)')
    $names = @($bindings | ForEach-Object { $_.Groups[1].Value })
    $expectedQuery = 'EXEC {0} {1};' -f $Procedure, (($names | ForEach-Object { "@$_ = @$_" }) -join ', ')
    ($call.Query -replace '\s+', ' ').Trim() | Should -BeExactly $expectedQuery
    ($names | Sort-Object) -join ' ' | Should -BeExactly (($Parameters.Keys | Sort-Object) -join ' ')
    ($call.Parameters.Keys | Sort-Object) -join ' ' | Should -BeExactly (($Parameters.Keys | Sort-Object) -join ' ')
    foreach ($name in $Parameters.Keys) {
      $call.Parameters[$name] | Should -BeOfType $Parameters[$name].GetType()
      $call.Parameters[$name] | Should -BeExactly $Parameters[$name]
    }
  }
}

Describe 'Recorded V00041 bootstrap identity' -Tag 'Unit' {
  BeforeEach {
    $script:calls = [System.Collections.Generic.List[object]]::new()
    $script:disposition = 'Created'
    Mock Invoke-DbaQuery {
      $script:calls.Add(@{
        SqlInstance = $SqlInstance; Database = $Database; Parameters = $SqlParameter
        Query = $Query; As = $As; EnableException = [bool] $EnableException
      })
      [pscustomobject] @{ Disposition = $script:disposition }
    }
  }

  It 'resolves identical typed IDs for all five targets without SQL' {
    $instances = [ordered]@{ Experimental = 'UTAT022\EXPWHERTZING'; Development = 'UTAT022\DEVWHERTZING'
      Integration = 'UTAT022\INTEGRATION'; QA = 'UTAT022\QA'; Production = 'UTAT022\PRODUCTION' }
    foreach ($tier in $instances.Keys) {
      $record = Get-AceV6BootstrapIdentity -Tier $tier
      $record.SqlInstance | Should -BeExactly $instances[$tier]
      $record.Database | Should -BeExactly 'ATAPUtilities'
      foreach ($name in $script:ids.Keys) {
        $record.$name | Should -BeOfType ([guid])
        $record.$name | Should -BeExactly $script:ids[$name]
      }
      $record.PSObject.Properties.Name | Should -Not -Contain 'AceCommanderServiceId'
    }
    Should -Invoke Invoke-DbaQuery -Exactly -Times 0
  }

  It 'calls only Ace.BootstrapFirstUser with the reviewed parameters for <Tier>' -ForEach @(
    @{ Tier = 'Experimental'; Instance = 'UTAT022\EXPWHERTZING' }
    @{ Tier = 'Development';  Instance = 'UTAT022\DEVWHERTZING' }
    @{ Tier = 'Integration';  Instance = 'UTAT022\INTEGRATION' }
    @{ Tier = 'QA';           Instance = 'UTAT022\QA' }
    @{ Tier = 'Production';   Instance = 'UTAT022\PRODUCTION' }
  ) {
    $result = Invoke-AceV6BootstrapFirstUser -Tier $Tier -Confirm:$false

    $result.Disposition | Should -BeExactly 'Created'
    Assert-BootstrapQuery $Instance 'Ace.BootstrapFirstUser' @{
      UserId = $script:ids.UserId; AccountPhiloteId = $script:ids.AccountPhiloteId; PersonId = $script:ids.PersonId
      PersonDisplayName = 'Bill Hertzing'; OrganizationId = $script:ids.OrganizationId
      OrganizationEntityTypeCode = 'Household'; OrganizationDisplayName = 'Hertzing Household'
      MembershipId = $script:ids.MembershipId; TimeZoneId = 'America/Denver'; SourceReference = 'V00041 runbook, step 1'
    }
  }

  It 'calls only Ace.RegisterHost with the reviewed parameters for <Tier>' -ForEach @(
    @{ Tier = 'Experimental'; Instance = 'UTAT022\EXPWHERTZING' }
    @{ Tier = 'Development';  Instance = 'UTAT022\DEVWHERTZING' }
    @{ Tier = 'Integration';  Instance = 'UTAT022\INTEGRATION' }
    @{ Tier = 'QA';           Instance = 'UTAT022\QA' }
    @{ Tier = 'Production';   Instance = 'UTAT022\PRODUCTION' }
  ) {
    $result = Invoke-AceV6RegisterHost -Tier $Tier -Confirm:$false

    $result.Disposition | Should -BeExactly 'Created'
    Assert-BootstrapQuery $Instance 'Ace.RegisterHost' @{
      HostId = $script:ids.HostId; HostDisplayName = 'UTAT022'; OrganizationId = $script:ids.OrganizationId
      HostOrganizationLinkId = $script:ids.HostOrganizationLinkId
      SourceReference = 'V00041 runbook, step 2'; CreatedByUserId = $script:ids.UserId
    }
  }

  It 'surfaces ExactReplay from each procedure' {
    $script:disposition = 'ExactReplay'
    (Invoke-AceV6BootstrapFirstUser -Tier Experimental -Confirm:$false).Disposition | Should -BeExactly 'ExactReplay'
    (Invoke-AceV6RegisterHost -Tier Experimental -Confirm:$false).Disposition | Should -BeExactly 'ExactReplay'

    Should -Invoke Invoke-DbaQuery -Exactly -Times 2
  }

  It 'propagates a SQL conflict without retrying or choosing other IDs' {
    Mock Invoke-DbaQuery { throw '63613: conflicting existing identity' }

    { Invoke-AceV6BootstrapFirstUser -Tier Experimental -Confirm:$false } | Should -Throw '*63613*'
    { Invoke-AceV6RegisterHost -Tier Experimental -Confirm:$false } | Should -Throw '*63613*'
    Should -Invoke Invoke-DbaQuery -Exactly -Times 2
  }

  It 'previews both steps for <Tier> without invoking SQL' -ForEach @(
    @{ Tier = 'Experimental' }
    @{ Tier = 'Development' }
    @{ Tier = 'Integration' }
    @{ Tier = 'QA' }
    @{ Tier = 'Production' }
  ) {
    Invoke-AceV6BootstrapFirstUser -Tier $Tier -WhatIf
    Invoke-AceV6RegisterHost -Tier $Tier -WhatIf

    Should -Invoke Invoke-DbaQuery -Exactly -Times 0
  }

  It 'refuses unmapped tier <Tier> before SQL' -ForEach @(
    @{ Tier = 'production' }
    @{ Tier = 'Unknown' }
  ) {
    { Get-AceV6BootstrapIdentity -Tier $Tier } | Should -Throw
    { Invoke-AceV6BootstrapFirstUser -Tier $Tier -Confirm:$false } | Should -Throw
    { Invoke-AceV6RegisterHost -Tier $Tier -Confirm:$false } | Should -Throw
    Should -Invoke Invoke-DbaQuery -Exactly -Times 0
  }

  It 'refuses a missing identity file before SQL' {
    $missing = Join-Path $TestDrive 'missing.json'
    { Invoke-AceV6BootstrapFirstUser -Tier Experimental -IdentityPath $missing -Confirm:$false } | Should -Throw
    { Invoke-AceV6RegisterHost -Tier Experimental -IdentityPath $missing -Confirm:$false } | Should -Throw
    Should -Invoke Invoke-DbaQuery -Exactly -Times 0
  }

  It 'refuses <Label> before SQL even for a preview' -ForEach @(
    @{ Label = 'malformed JSON'; Pattern = '\}\s*$'; Replacement = '' }
    @{ Label = 'a wrong schema version'; Pattern = '"schemaVersion": 1'; Replacement = '"schemaVersion": 2' }
    @{ Label = 'a string schema version'; Pattern = '"schemaVersion": 1'; Replacement = '"schemaVersion": "1"' }
    @{ Label = 'a missing GUID field'; Pattern = '"PersonId": "[^"]+",'; Replacement = '' }
    @{ Label = 'an empty GUID'; Pattern = '5c13da20-955f-4d2d-b7d1-cd5e8600e3de'; Replacement = '00000000-0000-0000-0000-000000000000' }
    @{ Label = 'an invalid GUID'; Pattern = '5c13da20-955f-4d2d-b7d1-cd5e8600e3de'; Replacement = 'invalid' }
    @{ Label = 'a duplicate GUID'; Pattern = '5c13da20-955f-4d2d-b7d1-cd5e8600e3de'; Replacement = 'ae7c6997-0dc3-45a2-b269-d19d9b519be6' }
    @{ Label = 'an extra identity field'; Pattern = '"identity": \{'; Replacement = '"identity": { "AceCommanderServiceId": "forbidden",' }
    @{ Label = 'a duplicate JSON key'; Pattern = '"schemaVersion": 1,'; Replacement = '"schemaVersion": 1, "schemaVersion": 1,' }
    @{ Label = 'a misbound Development instance'; Pattern = 'DEVWHERTZING'; Replacement = 'EXPWHERTZING' }
    @{ Label = 'a wrong database'; Pattern = 'ATAPUtilities'; Replacement = 'master' }
    @{ Label = 'Production bound to QA'; Pattern = 'UTAT022\\\\PRODUCTION'; Replacement = 'UTAT022\\QA' }
    @{ Label = 'an unapproved target in the record'; Pattern = '"Development":'; Replacement = '"Staging":' }
  ) {
    $invalid = Join-Path $TestDrive 'invalid.json'
    $contents = $script:identityText -creplace $Pattern, $Replacement
    $contents | Should -Not -BeExactly $script:identityText
    Set-Content -LiteralPath $invalid -Value $contents -Encoding utf8NoBOM

    { Invoke-AceV6BootstrapFirstUser -Tier Experimental -IdentityPath $invalid -Confirm:$false } | Should -Throw
    { Invoke-AceV6RegisterHost -Tier Experimental -IdentityPath $invalid -WhatIf } | Should -Throw
    Should -Invoke Invoke-DbaQuery -Exactly -Times 0
  }
}
