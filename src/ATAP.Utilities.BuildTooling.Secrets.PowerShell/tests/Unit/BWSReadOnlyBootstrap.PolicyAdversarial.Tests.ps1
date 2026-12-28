#Requires -Version 7.0

BeforeAll {
  . "$PSScriptRoot\..\..\private\Resolve-BWSReadOnlyBootstrapIdentity.ps1"
  $script:localHostName = $env:COMPUTERNAME
}

Describe 'BWS ReadOnly bootstrap policy adversarial contract' -Tag 'Unit', 'BWS', 'Policy' {
  It 'normalizes approved local account forms and fixes project and token purpose' -ForEach @(
    @{ InputName = 'SvcBuildMaster'; ExpectedSam = 'SvcBuildMaster' }
    @{ InputName = '.\svcproget'; ExpectedSam = 'SvcProGet' }
    @{ InputName = "$env:COMPUTERNAME\SVCSQLSERVER"; ExpectedSam = 'SvcSQLServer' }
  ) {
    $result = Resolve-BWSReadOnlyBootstrapIdentity -AccountName $InputName

    $result.AccountName | Should -Be "$script:localHostName\$ExpectedSam"
    $result.SamAccountName | Should -Be $ExpectedSam
    $result.ProjectName | Should -Be 'CI-Shared'
    $result.TokenPurpose | Should -Be 'ReadOnly'
  }

  It 'rejects identities outside the exact allowlist' -ForEach @(
    'SvcSeq'
    'SvcParityAudit'
    'ansibleAdmin'
    'whertzing'
    'SvcBuildMaster-Backup'
    'SvcPkiCrlServer'
    'SvcInfraShared'
    'SvcPki'
    'SvcPkiPublisher-Backup'
    'SvcPkiPublisher.utat022'
    'SvcPkiPublisher$'
    ' SvcPkiPublisher2'
  ) {
    { Resolve-BWSReadOnlyBootstrapIdentity -AccountName $_ } |
      Should -Throw '*not approved*'
  }

  It 'rejects foreign, domain-qualified, and malformed local-account names' -ForEach @(
    'UTAT999\SvcBuildMaster'
    'ATAP\SvcProGet'
    'UTAT999\nested\SvcSQLServer'
    'UTAT999\SvcPkiPublisher'
    'ATAP\SvcPkiPublisher'
    '.\nested\SvcPkiPublisher'
    'SvcPkiPublisher@ATAP'
  ) {
    { Resolve-BWSReadOnlyBootstrapIdentity -AccountName $_ } |
      Should -Throw
  }

  It 'rejects attempts to select CI-Common because project input is not an exposed policy seam' {
    {
      Resolve-BWSReadOnlyBootstrapIdentity `
        -AccountName 'SvcBuildMaster' `
        -ProjectName 'CI-Common'
    } | Should -Throw '*ProjectName*'
  }

  It 'rejects attempts to elevate the bootstrap token purpose to ReadWrite' {
    {
      Resolve-BWSReadOnlyBootstrapIdentity `
        -AccountName 'SvcBuildMaster' `
        -TokenPurpose 'ReadWrite'
    } | Should -Throw '*TokenPurpose*'
  }

  It 'rejects empty or whitespace-only account input before returning policy metadata' -ForEach @('', '   ') {
    { Resolve-BWSReadOnlyBootstrapIdentity -AccountName $_ } |
      Should -Throw
  }
}

Describe 'BWS ReadOnly bootstrap allowlist entry for SvcPkiPublisher (PKI L-3 d.1, V-8)' -Tag 'Unit', 'BWS', 'Policy' {
  It 'admits <InputName> as the local SvcPkiPublisher, CI-Shared, ReadOnly, legacy slot' -ForEach @(
    @{ InputName = 'SvcPkiPublisher' }
    @{ InputName = 'svcpkipublisher' }
    @{ InputName = '.\SvcPkiPublisher' }
    @{ InputName = "$env:COMPUTERNAME\SVCPKIPUBLISHER" }
    @{ InputName = '  SvcPkiPublisher  ' }
  ) {
    $result = Resolve-BWSReadOnlyBootstrapIdentity -AccountName $InputName

    $result.AccountName | Should -BeExactly "$script:localHostName\SvcPkiPublisher"
    $result.SamAccountName | Should -BeExactly 'SvcPkiPublisher'
    $result.ProjectName | Should -BeExactly 'CI-Shared'
    $result.TokenPurpose | Should -BeExactly 'ReadOnly'
    [string]::IsNullOrWhiteSpace($result.ApplicationId) | Should -BeTrue
  }

  It 'targets the ReadOnly common-CI token file that Get-BWSAccessToken reads for the account' {
    $identity = Resolve-BWSReadOnlyBootstrapIdentity -AccountName 'SvcPkiPublisher'

    Get-BWSReadOnlyBootstrapTokenFileName -Identity $identity |
      Should -BeExactly ('{0}_SvcPkiPublisher_BWS_CommonCIForBitwardenReadOnly_AccessToken.xml' -f $env:COMPUTERNAME)
  }

  It 'cannot be steered to another project or to ReadWrite' {
    { Resolve-BWSReadOnlyBootstrapIdentity -AccountName 'SvcPkiPublisher' -ProjectName 'AceOutpost' } |
      Should -Throw '*ProjectName*'
    { Resolve-BWSReadOnlyBootstrapIdentity -AccountName 'SvcPkiPublisher' -TokenPurpose 'ReadWrite' } |
      Should -Throw '*TokenPurpose*'
    { Resolve-BWSReadOnlyBootstrapIdentity -AccountName 'SvcPkiPublisher' -ApplicationId 'AceOutpost' } |
      Should -Throw '*ApplicationId*'
  }
}

Describe 'BWS ReadOnly bootstrap allowlist entries for the AceCommander group (A5, decision 5)' -Tag 'Unit', 'BWS', 'Policy' {
  It 'admits <InputName> as the local <ExpectedSam>, project Ace, ReadOnly, AceCommander slot' -ForEach @(
    @{ InputName = 'SvcAceCommander'; ExpectedSam = 'SvcAceCommander' }
    @{ InputName = 'svcacecommander'; ExpectedSam = 'SvcAceCommander' }
    @{ InputName = '.\SvcAceCommander'; ExpectedSam = 'SvcAceCommander' }
    @{ InputName = "$env:COMPUTERNAME\SVCACECOMMANDER"; ExpectedSam = 'SvcAceCommander' }
    @{ InputName = '  SvcAceCommander  '; ExpectedSam = 'SvcAceCommander' }
    @{ InputName = 'SvcAceCExperimental'; ExpectedSam = 'SvcAceCExperimental' }
    @{ InputName = 'svcacecexperimental'; ExpectedSam = 'SvcAceCExperimental' }
    @{ InputName = '.\SvcAceCExperimental'; ExpectedSam = 'SvcAceCExperimental' }
    @{ InputName = "$env:COMPUTERNAME\SVCACECEXPERIMENTAL"; ExpectedSam = 'SvcAceCExperimental' }
    @{ InputName = '  SvcAceCExperimental  '; ExpectedSam = 'SvcAceCExperimental' }
    @{ InputName = 'SvcAceCDevelopment'; ExpectedSam = 'SvcAceCDevelopment' }
    @{ InputName = '.\svcacecdevelopment'; ExpectedSam = 'SvcAceCDevelopment' }
    @{ InputName = 'SvcAceCIntegration'; ExpectedSam = 'SvcAceCIntegration' }
    @{ InputName = "$env:COMPUTERNAME\svcacecintegration"; ExpectedSam = 'SvcAceCIntegration' }
    @{ InputName = 'SvcAceCQA'; ExpectedSam = 'SvcAceCQA' }
    @{ InputName = 'svcacecqa'; ExpectedSam = 'SvcAceCQA' }
  ) {
    $result = Resolve-BWSReadOnlyBootstrapIdentity -AccountName $InputName

    $result.AccountName | Should -BeExactly "$script:localHostName\$ExpectedSam"
    $result.SamAccountName | Should -BeExactly $ExpectedSam
    $result.ProjectName | Should -BeExactly 'Ace'
    $result.ApplicationId | Should -BeExactly 'AceCommander'
    $result.TokenPurpose | Should -BeExactly 'ReadOnly'
  }

  It 'targets the AceCommander ReadOnly application token file for <Sam>' -ForEach @(
    @{ Sam = 'SvcAceCommander' }
    @{ Sam = 'SvcAceCExperimental' }
    @{ Sam = 'SvcAceCDevelopment' }
    @{ Sam = 'SvcAceCIntegration' }
    @{ Sam = 'SvcAceCQA' }
  ) {
    $identity = Resolve-BWSReadOnlyBootstrapIdentity -AccountName $Sam

    Get-BWSReadOnlyBootstrapTokenFileName -Identity $identity |
      Should -BeExactly ('{0}_{1}_BWS_AceCommander_ReadOnly_AccessToken.xml' -f
        $env:COMPUTERNAME.ToUpperInvariant(), $Sam.ToLowerInvariant())
  }

  It 'cannot steer <Sam> to another project, ReadWrite or another application' -ForEach @(
    @{ Sam = 'SvcAceCExperimental' }
    @{ Sam = 'SvcAceCQA' }
    @{ Sam = 'SvcAceCommander' }
  ) {
    { Resolve-BWSReadOnlyBootstrapIdentity -AccountName $Sam -ProjectName 'CI-Shared' } |
      Should -Throw '*ProjectName*'
    { Resolve-BWSReadOnlyBootstrapIdentity -AccountName $Sam -TokenPurpose 'ReadWrite' } |
      Should -Throw '*TokenPurpose*'
    { Resolve-BWSReadOnlyBootstrapIdentity -AccountName $Sam -ApplicationId 'AceOutpost' } |
      Should -Throw '*ApplicationId*'
  }

  It 'refuses the near variant <_>' -ForEach @(
    'SvcAceCommander2'
    'SvcAceCommander-Backup'
    'SvcAceCommander$'
    'SvcAceCommanderProduction'
    'SvcAceCommanderExperimental'
    'SvcAceCommanderExp'
    'SvcAceCommanderQA'
    'SvcAceCommanderIntegration'
    'SvcAceCommanderDevelopment'
    'SvcAceCExpWHertzing'
    'SvcAceCDevWHertzing'
    'SvcAceCommanderExpWHertzing'
    'SvcAceCommanderDevWHertzing'
    'SvcAceCExp'
    'SvcAceCDev'
    'SvcAceCProduction'
    'SvcAceC'
    'SvcAceCQA2'
    'SvcAceCQA-Backup'
    'SvcAceCExperimental$'
    'SvcAceCExperimental.utat022'
    'SvcAceCTesting'
  ) {
    { Resolve-BWSReadOnlyBootstrapIdentity -AccountName $_ } |
      Should -Throw '*not approved*'
  }

  It 'refuses foreign or malformed forms of the tier account <_>' -ForEach @(
    'UTAT999\SvcAceCExperimental'
    'ATAP\SvcAceCQA'
    '.\nested\SvcAceCDevelopment'
    'SvcAceCIntegration@ATAP'
    'UTAT999\SvcAceCommander'
    'ATAP\SvcAceCommander'
  ) {
    { Resolve-BWSReadOnlyBootstrapIdentity -AccountName $_ } |
      Should -Throw
  }
}

Describe 'BWS ReadOnly bootstrap allowlist is exactly the approved table' -Tag 'Unit', 'BWS', 'Policy' {
  BeforeAll {
    # Read the policy table from source so that any added, removed or widened entry fails here.
    $sourcePath = Join-Path $PSScriptRoot '..\..\private\Resolve-BWSReadOnlyBootstrapIdentity.ps1'
    $tokens = $null
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile(
      (Resolve-Path -LiteralPath $sourcePath).Path, [ref]$tokens, [ref]$parseErrors)
    $assignment = @($ast.FindAll({
          param($node)
          $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and
          $node.Left.Extent.Text -eq '$approvedAccounts'
        }, $true))
    $script:assignmentCount = $assignment.Count
    $hashtableAst = $assignment[0].Right.Expression
    $script:policyTable = [ordered]@{}
    foreach ($pair in $hashtableAst.KeyValuePairs) {
      $entryAst = $pair.Item2.Find({
          param($node)
          $node -is [System.Management.Automation.Language.HashtableAst]
        }, $true)
      $entry = @{}
      foreach ($field in $entryAst.KeyValuePairs) {
        $entry[$field.Item1.Value] = $field.Item2.Extent.Text
      }
      $script:policyTable[$pair.Item1.Value] = $entry
    }
  }

  It 'has one policy table assignment' {
    $script:assignmentCount | Should -Be 1
  }

  It 'contains exactly the ten approved accounts' {
    @($script:policyTable.Keys | Sort-Object) |
      Should -Be @(
        'svcacecdevelopment', 'svcacecexperimental', 'svcacecintegration', 'svcacecommander', 'svcacecqa',
        'svcaceoutpost', 'svcbuildmaster', 'svcpkipublisher', 'svcproget', 'svcsqlserver'
      )
  }

  It 'keeps <Key> at its approved project and slot' -ForEach @(
    @{ Key = 'svcbuildmaster'; Sam = "'SvcBuildMaster'"; Project = "'CI-Shared'"; ApplicationId = '$null' }
    @{ Key = 'svcproget'; Sam = "'SvcProGet'"; Project = "'CI-Shared'"; ApplicationId = '$null' }
    @{ Key = 'svcsqlserver'; Sam = "'SvcSQLServer'"; Project = "'CI-Shared'"; ApplicationId = '$null' }
    @{ Key = 'svcaceoutpost'; Sam = "'SvcAceOutpost'"; Project = "'AceOutpost'"; ApplicationId = "'AceOutpost'" }
    @{ Key = 'svcpkipublisher'; Sam = "'SvcPkiPublisher'"; Project = "'CI-Shared'"; ApplicationId = '$null' }
    @{ Key = 'svcacecommander'; Sam = "'SvcAceCommander'"; Project = "'Ace'"; ApplicationId = "'AceCommander'" }
    @{ Key = 'svcacecexperimental'; Sam = "'SvcAceCExperimental'"; Project = "'Ace'"; ApplicationId = "'AceCommander'" }
    @{ Key = 'svcacecdevelopment'; Sam = "'SvcAceCDevelopment'"; Project = "'Ace'"; ApplicationId = "'AceCommander'" }
    @{ Key = 'svcacecintegration'; Sam = "'SvcAceCIntegration'"; Project = "'Ace'"; ApplicationId = "'AceCommander'" }
    @{ Key = 'svcacecqa'; Sam = "'SvcAceCQA'"; Project = "'Ace'"; ApplicationId = "'AceCommander'" }
  ) {
    $entry = $script:policyTable[$Key]
    @($entry.Keys | Sort-Object) | Should -Be @('ApplicationId', 'ProjectName', 'SamAccountName')
    $entry.SamAccountName | Should -BeExactly $Sam
    $entry.ProjectName | Should -BeExactly $Project
    $entry.ApplicationId | Should -BeExactly $ApplicationId
  }
}
