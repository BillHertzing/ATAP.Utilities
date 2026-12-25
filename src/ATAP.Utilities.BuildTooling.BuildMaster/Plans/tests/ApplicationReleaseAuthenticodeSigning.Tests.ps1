# Discovery-scope detection: -Skip: is evaluated before BeforeAll runs, so the Ace sprint
# worktree (a sibling of this repository's worktree) must be located here. Cross-repository
# assertions run only when it is present; they are skipped, never faked, otherwise.
$script:GitHubRoot = Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..\..\..')
$script:AceRoot = @(Get-ChildItem -LiteralPath $script:GitHubRoot -Directory -ErrorAction SilentlyContinue |
  Where-Object { $_.Name -match '^Ace-wt-\d+-[Ss]print-\d{4}-' } |
  Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName)
$script:AceAvailable = $script:AceRoot.Count -eq 1 -and (Test-Path -LiteralPath (Join-Path $script:AceRoot[0] 'Build\Invoke-DeterministicApplicationPublish.ps1'))

BeforeAll {
  $script:PlansPath = Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')
  $script:HelperPath = Join-Path $script:PlansPath 'ApplicationReleaseAuthenticodeSigning.ps1'
  . $script:HelperPath
  # S-1 leaf: read from the one signer file so a future reissue needs no test edit.
  $script:S1 = [string](Get-Content -LiteralPath (Join-Path $script:PlansPath 'FoundationCodeSigningSigner.json') -Raw | ConvertFrom-Json).sha1Thumbprint
  $script:GitHubRoot = Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..\..\..')
  $script:AceRoot = @(Get-ChildItem -LiteralPath $script:GitHubRoot -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '^Ace-wt-\d+-[Ss]print-\d{4}-' } |
    Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName)
}

Describe 'ApplicationReleaseAuthenticodeSigning boundary (Task 15.196.q, q.1)' {
  Context 'database admission' -Tag 'Admission1729' {
    It 'selects the exact published Commander 020 digest and required stable lifecycle' {
      $admission = Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.20'
      $admission.Id | Should -BeExactly 'ATAPUtilities.Database'
      $admission.PinnedVersion | Should -BeExactly '0.1.20'
      $admission.CompatibleVersionRange | Should -BeExactly '[0.1.20]'
      $admission.Feed | Should -BeExactly 'database-stable'
      $admission.LifecycleCeiling | Should -BeExactly 'database-stable'
      $admission.NupkgSha256 | Should -BeExactly '33850F533FA266705EC017778BD45A35E9067CC57860E798139992C3C674CFF7'
      (Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.19-Sprint.1').Feed | Should -BeExactly 'database-experimental'
      (Get-ApplicationReleaseDatabaseAdmission -ProductId AceOutpost -DatabasePackagePinnedVersion '0.1.17').PinnedVersion | Should -BeExactly '0.1.17'
    }
    It 'refuses the explicit selector variant <Label> instead of falling back' -ForEach @(
      @{ Label='null'; Product='AceCommander'; Selector=$null },
      @{ Label='empty'; Product='AceCommander'; Selector='' },
      @{ Label='whitespace'; Product='AceCommander'; Selector=' ' },
      @{ Label='leading whitespace'; Product='AceCommander'; Selector=' 0.1.20' },
      @{ Label='trailing whitespace'; Product='AceCommander'; Selector='0.1.20 ' },
      @{ Label='NUL suffix'; Product='AceCommander'; Selector=('0.1.20' + [char]0) },
      @{ Label='soft hyphen suffix'; Product='AceCommander'; Selector=('0.1.20' + [char]0x00AD) },
      @{ Label='unknown'; Product='AceCommander'; Selector='99.99.99' },
      @{ Label='version case'; Product='AceCommander'; Selector='0.1.19-sprint.1' },
      @{ Label='product case'; Product='acecommander'; Selector='0.1.20' },
      @{ Label='cross product'; Product='AceOutpost'; Selector='0.1.20' }
    ) {
      { Get-ApplicationReleaseDatabaseAdmission -ProductId $Product -DatabasePackagePinnedVersion $Selector } | Should -Throw '*no admitted release database pin*'
    }
    It 'selects the exact Experimental Commander 0.1.36 database tuple read back from the feed (B1, AceCommander 0.1.18)' {
      $admission = Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.36'
      $admission.ProductId | Should -BeExactly 'AceCommander'
      $admission.Id | Should -BeExactly 'ATAPUtilities.Database'
      $admission.PinnedVersion | Should -BeExactly '0.1.36'
      $admission.CompatibleVersionRange | Should -BeExactly '[0.1.36]'
      $admission.LifecycleCeiling | Should -BeExactly 'database-experimental'
      $admission.Feed | Should -BeExactly 'database-experimental'
      $admission.NupkgSha256 | Should -BeExactly 'CA2AAE9F2391C3D30A12F251FD0022FA3CC14B06D742111269B3E9E68775BF6B'
      # The 0.1.28 tuple for Commander 0.1.16/0.1.17 is unchanged.
      (Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.28').NupkgSha256 | Should -BeExactly 'BBD286110090E3AF3F5475C8B60644ABB8F1A438EE12C00BE5480968910B8292'
    }
    It 'refuses database 0.1.36 for another product' {
      { Get-ApplicationReleaseDatabaseAdmission -ProductId AceOutpost -DatabasePackagePinnedVersion '0.1.36' } | Should -Throw '*no admitted release database pin*'
    }
    It 'takes the successor archive from database-stable while retaining its Production lifecycle scope' {
      $selected = Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.37' -ReleaseVersion '0.1.20'
      $selected.Id | Should -BeExactly 'ATAPUtilities.Database'
      $selected.CompatibleVersionRange | Should -BeExactly '[0.1.37]'
      $selected.LifecycleCeiling | Should -BeExactly 'database-production'
      $selected.Feed | Should -BeExactly 'database-stable'
      $selected.NupkgSha256 | Should -BeExactly '844355FA8A75FC515FBDF040365DD79A0F3D16F8E2BDD766B135717F049B0C36'
      $historical = Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.37' -ReleaseVersion '0.1.19'
      $historical.Feed | Should -BeExactly 'database-experimental'
      $historical.LifecycleCeiling | Should -BeExactly 'database-experimental'
      $historical.NupkgSha256 | Should -BeExactly $selected.NupkgSha256
    }
    It 'selects the immutable 0.1.37 Experimental database package for Commander' {
      $admission = Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.37'
      $admission.ProductId | Should -BeExactly 'AceCommander'
      $admission.Id | Should -BeExactly 'ATAPUtilities.Database'
      $admission.PinnedVersion | Should -BeExactly '0.1.37'
      $admission.CompatibleVersionRange | Should -BeExactly '[0.1.37]'
      $admission.LifecycleCeiling | Should -BeExactly 'database-experimental'
      $admission.Feed | Should -BeExactly 'database-experimental'
      $admission.NupkgSha256 | Should -BeExactly '844355FA8A75FC515FBDF040365DD79A0F3D16F8E2BDD766B135717F049B0C36'
    }
    It 'selects the immutable 0.1.43 database package for Commander 0.1.23 from its Experimental origin feed' {
      $admission = Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.43' -ReleaseVersion '0.1.23'
      $admission.ProductId | Should -BeExactly 'AceCommander'
      $admission.Id | Should -BeExactly 'ATAPUtilities.Database'
      $admission.PinnedVersion | Should -BeExactly '0.1.43'
      $admission.CompatibleVersionRange | Should -BeExactly '[0.1.43]'
      $admission.LifecycleCeiling | Should -BeExactly 'database-production'
      $admission.Feed | Should -BeExactly 'database-experimental'
      $admission.NupkgSha256 | Should -BeExactly 'E51B80DA3F003BBC5DF1865EA7F0994C9410616BD165B379DDE3E74107CAC0C2'
    }
    It 'selects the immutable 0.1.44 database package for Commander 0.1.29 from its Experimental origin feed' {
      $admission = Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.44' -ReleaseVersion '0.1.29'
      $admission.Id | Should -BeExactly 'ATAPUtilities.Database'
      $admission.PinnedVersion | Should -BeExactly '0.1.44'
      $admission.CompatibleVersionRange | Should -BeExactly '[0.1.44]'
      $admission.LifecycleCeiling | Should -BeExactly 'database-production'
      $admission.Feed | Should -BeExactly 'database-experimental'
      $admission.NupkgSha256 | Should -BeExactly 'DEEE8CC9A9441F5BC1E44677D73B48DFE8F5BB354545821E4DB8C1CA062B6C24'
    }
    It 'selects the immutable V00053 database 0.1.45 package for exact AceCommander 0.1.36' {
      $admission = Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.45' -ReleaseVersion '0.1.36'
      $admission.Id | Should -BeExactly 'ATAPUtilities.Database'
      $admission.PinnedVersion | Should -BeExactly '0.1.45'
      $admission.CompatibleVersionRange | Should -BeExactly '[0.1.45]'
      $admission.LifecycleCeiling | Should -BeExactly 'database-production'
      $admission.Feed | Should -BeExactly 'database-experimental'
      $admission.NupkgSha256 | Should -BeExactly '79FEB3E2E45C9838E4789D9D08DAD8BB259266E5307EF3362A9D37852826AF04'
    }
    It 'refuses database 0.1.45 for Commander version <_>' -ForEach @('', '0.1.35', '0.1.36-pre', '0.1.36+metadata', '0.1.37') {
      { Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.45' -ReleaseVersion $_ } |
        Should -Throw '*requires exact AceCommander 0.1.36*'
    }
    It 'selects the immutable V00054 database 0.1.46 package for exact AceCommander 0.1.37' {
      $admission = Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.46' -ReleaseVersion '0.1.37'
      $admission.Id | Should -BeExactly 'ATAPUtilities.Database'
      $admission.PinnedVersion | Should -BeExactly '0.1.46'
      $admission.CompatibleVersionRange | Should -BeExactly '[0.1.46]'
      $admission.LifecycleCeiling | Should -BeExactly 'database-production'
      $admission.Feed | Should -BeExactly 'database-experimental'
      $admission.NupkgSha256 | Should -BeExactly '47CA26E2956F45D346B56D2A674ACF91A96FA9D9E282A66BCA790CE6676ACE6B'
    }
    It 'refuses database 0.1.46 for Commander version <_>' -ForEach @('', '0.1.36', '0.1.37-pre', '0.1.37+metadata', '0.1.38') {
      { Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.46' -ReleaseVersion $_ } |
        Should -Throw '*requires exact AceCommander 0.1.37*'
    }
    It 'selects the immutable V00055 database 0.1.47 package for exact AceCommander 0.1.38' {
      $admission = Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.47' -ReleaseVersion '0.1.38'
      $admission.Id | Should -BeExactly 'ATAPUtilities.Database'
      $admission.PinnedVersion | Should -BeExactly '0.1.47'
      $admission.CompatibleVersionRange | Should -BeExactly '[0.1.47]'
      $admission.LifecycleCeiling | Should -BeExactly 'database-production'
      $admission.Feed | Should -BeExactly 'database-experimental'
      $admission.NupkgSha256 | Should -BeExactly 'B0D7A2E86854074AFBF4D0E9651159CA7FF8DB3E41A816A8255092695CDAECB9'
    }
    It 'refuses database 0.1.47 for Commander version <_>' -ForEach @('', '0.1.37', '0.1.38-pre', '0.1.38+metadata', '0.1.39') {
      { Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.47' -ReleaseVersion $_ } |
        Should -Throw '*requires exact AceCommander 0.1.38*'
    }
    It 'selects the immutable V00057 database 0.1.49 package for exact AceCommander 0.1.39' {
      $admission = Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.49' -ReleaseVersion '0.1.39'
      $admission.Id | Should -BeExactly 'ATAPUtilities.Database'
      $admission.PinnedVersion | Should -BeExactly '0.1.49'
      $admission.CompatibleVersionRange | Should -BeExactly '[0.1.49]'
      $admission.LifecycleCeiling | Should -BeExactly 'database-production'
      $admission.Feed | Should -BeExactly 'database-experimental'
      $admission.NupkgSha256 | Should -BeExactly '73E52ACBA1C6A09DAB763D9B1408A98FEAB019F71D1CF55D4A54FED839CAE8DB'
    }
    It 'refuses database 0.1.49 for Commander version <_>' -ForEach @('', '0.1.38', '0.1.39-pre', '0.1.39+metadata', '0.1.40') {
      { Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.49' -ReleaseVersion $_ } |
        Should -Throw '*requires exact AceCommander 0.1.39*'
    }
    It 'selects the immutable V00060 database 0.1.50 package for exact AceCommander 0.1.40' {
      $admission = Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.50' -ReleaseVersion '0.1.40'
      $admission.PinnedVersion | Should -BeExactly '0.1.50'
      $admission.CompatibleVersionRange | Should -BeExactly '[0.1.50]'
      $admission.LifecycleCeiling | Should -BeExactly 'database-production'
      $admission.Feed | Should -BeExactly 'database-experimental'
      $admission.NupkgSha256 | Should -BeExactly '1F36E1D7156EC171C9C2F6691E0BB2212E15F071B345DE9134C424A6CC971BAA'
    }
    It 'refuses database 0.1.50 for Commander version <_>' -ForEach @('', '0.1.39', '0.1.40-pre', '0.1.40+metadata', '0.1.41') {
      { Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.50' -ReleaseVersion $_ } |
        Should -Throw '*requires exact AceCommander 0.1.40*'
    }
    It 'refuses the 0.1.45 database for AceOutpost' {
      { Get-ApplicationReleaseDatabaseAdmission -ProductId AceOutpost -DatabasePackagePinnedVersion '0.1.45' -ReleaseVersion '0.1.36' } |
        Should -Throw '*no admitted release database pin*'
    }
    It 'refuses database 0.1.44 for AceOutpost' {
      { Get-ApplicationReleaseDatabaseAdmission -ProductId AceOutpost -DatabasePackagePinnedVersion '0.1.44' } | Should -Throw '*no admitted release database pin*'
    }
    It 'refuses database 0.1.43 for AceOutpost' {
      { Get-ApplicationReleaseDatabaseAdmission -ProductId AceOutpost -DatabasePackagePinnedVersion '0.1.43' } | Should -Throw '*no admitted release database pin*'
    }
    It 'refuses database 0.1.37 for AceOutpost' {
      { Get-ApplicationReleaseDatabaseAdmission -ProductId AceOutpost -DatabasePackagePinnedVersion '0.1.37' } | Should -Throw '*no admitted release database pin*'
    }
    It 'refuses Commander 0.1.21 while the immutable stable package hash is pending' {
      $refusal = { Get-ApplicationReleaseDatabaseAdmission -ProductId AceCommander -DatabasePackagePinnedVersion '0.1.21' } | Should-Throw
      $refusal.Exception.Message | Should -BeExactly 'LF-only database 0.1.21 admission awaits the verified immutable database-stable package hash.'
    }
    It 'returns only the selected AceCommander experimental database tuple' {
      $admission = Get-ApplicationReleaseDatabaseAdmission -ProductId 'AceCommander'
      $admission.ProductId | Should -BeExactly 'AceCommander'
      $admission.Id | Should -BeExactly 'ATAPUtilities.Database'
      $admission.PinnedVersion | Should -BeExactly '0.1.19-Sprint.1'
      $admission.CompatibleVersionRange | Should -BeExactly '[0.1.19-Sprint.1]'
      $admission.LifecycleCeiling | Should -BeExactly 'database-experimental'
      $admission.Feed | Should -BeExactly 'database-experimental'
      $admission.NupkgSha256 | Should -BeExactly 'BA6ACB51DA41103D52A99C676096E9F1A35BBD1C9A4016F99633D96CE7828A2D'
      # The lookup returns a fixed tuple; downstream stages enforce candidate mismatch.
      $admission.PinnedVersion | Should -Not -BeExactly '0.1.6'
      $admission.PinnedVersion | Should -Not -BeExactly '0.1.18-Sprint.1'
      $admission.LifecycleCeiling | Should -Not -BeExactly 'database-stable'
    }

    It 'preserves AceOutpost admission and refuses unknown or differently cased products' {
      $admission = Get-ApplicationReleaseDatabaseAdmission -ProductId 'AceOutpost'
      $admission.Id | Should -BeExactly 'ATAPUtilities.Database'
      $admission.PinnedVersion | Should -BeExactly '0.1.17'
      $admission.CompatibleVersionRange | Should -BeExactly '[0.1.17,0.1.18)'
      $admission.LifecycleCeiling | Should -BeExactly 'database-stable'
      $admission.Feed | Should -BeExactly 'database-stable'
      $null -eq $admission.NupkgSha256 | Should -BeTrue
      { Get-ApplicationReleaseDatabaseAdmission -ProductId 'AceMobile' } | Should -Throw '*no admitted release database pin*'
      { Get-ApplicationReleaseDatabaseAdmission -ProductId 'acecommander' } | Should -Throw '*no admitted release database pin*'
    }
  }

  It 'admits exactly two products and twelve signed files, nothing else' {
    $contract = Get-ApplicationReleaseAuthenticodeReleaseContract
    ($contract.Products.ProductId -join ',') | Should -Be 'AceOutpost,AceCommander'
    $contract.SignedFiles.Count | Should -Be 12
    @($contract.SignedFiles | Sort-Object -Unique).Count | Should -Be 12
  }

  It 'fails closed for a product outside the allowlist, including case variants' {
    { Get-ApplicationReleaseAuthenticodeContract -ProductId 'AceMobile' } | Should -Throw -ExpectedMessage '*not admitted*'
    { Get-ApplicationReleaseAuthenticodeContract -ProductId 'aceoutpost' } | Should -Throw -ExpectedMessage '*not admitted*'
  }

  It 'describes AceOutpost as a Windows service signed at its app host and owned assemblies' {
    $c = Get-ApplicationReleaseAuthenticodeContract -ProductId 'AceOutpost'
    $c.ArtifactKind | Should -Be 'WindowsApplicationOrService'
    $c.BundleEntryPointKind | Should -Be 'RepositoryScript'
    $c.BundleEntryPoint | Should -Be 'AceOutpost.Windows/Deployment/New-AceOutpostReleaseBundle.ps1'
    $c.InstallerRelativePath | Should -Be 'AceOutpost.Windows/Deployment/Install-AceOutpostRelease.ps1'
    ($c.SignedFileNames -join ';') | Should -Be 'AceOutpostService.exe;AceOutpostService.dll;AceOutpost.Database.dll;AceOutpost.Instrumentation.dll;AceCommon.dll;AceETW.dll'
  }

  It 'protects the exact versioned ownership set for <Version>' -ForEach @(
    @{ Version = '0.1.18+old'; Count = 6; HasSqlite = $false; HasRegistration = $false }
    @{ Version = '0.1.19+candidate'; Count = 7; HasSqlite = $true; HasRegistration = $false }
    @{ Version = '0.1.20'; Count = 7; HasSqlite = $true; HasRegistration = $false }
    @{ Version = '0.1.27'; Count = 7; HasSqlite = $true; HasRegistration = $false }
    @{ Version = '0.1.27+dbfb27a'; Count = 7; HasSqlite = $true; HasRegistration = $false }
    @{ Version = '0.1.28'; Count = 10; HasSqlite = $true; HasRegistration = $true }
    @{ Version = '0.1.28+candidate'; Count = 10; HasSqlite = $true; HasRegistration = $true }
    @{ Version = '0.1.31'; Count = 10; HasSqlite = $true; HasRegistration = $true }
    @{ Version = '0.1.31+be444f2'; Count = 10; HasSqlite = $true; HasRegistration = $true }
    @{ Version = '0.1.32'; Count = 12; HasSqlite = $true; HasRegistration = $true }
    @{ Version = '0.1.32+990016a'; Count = 12; HasSqlite = $true; HasRegistration = $true }
    @{ Version = '0.1.36'; Count = 12; HasSqlite = $true; HasRegistration = $true }
    @{ Version = '0.1.36+5812ea1'; Count = 12; HasSqlite = $true; HasRegistration = $true }
    @{ Version = '0.1.37'; Count = 15; HasSqlite = $true; HasRegistration = $true }
    @{ Version = '0.1.37+candidate'; Count = 15; HasSqlite = $true; HasRegistration = $true }
    @{ Version = '0.2.0'; Count = 15; HasSqlite = $true; HasRegistration = $true }
  ) {
    $contract = Get-ApplicationReleaseAuthenticodeReleaseContract -AceOutpostReleaseVersion $Version
    $outpost = $contract.Products | Where-Object ProductId -CEQ 'AceOutpost'
    $outpost.SignedFileNames.Count | Should -Be $Count
    ($outpost.SignedFileNames -ccontains 'AceOutpost.Database.Sqlite.dll') | Should -Be $HasSqlite
    foreach ($name in @('AceOutpost.Enrolment.Client.dll', 'AceOutpost.Core.Registration.dll', 'AceOutpost.Core.Licensing.dll')) {
      ($outpost.SignedFileNames -ccontains $name) | Should -Be $HasRegistration
    }
    foreach ($name in @('AceOutpost.Windows.LocalConsole.Client.dll', 'AceOutpost.Windows.LocalConsole.Contracts.dll')) {
      ($outpost.SignedFileNames -ccontains $name) | Should -Be ($Count -ge 12)
    }
    foreach ($name in @('tray/AceOutpostTray.exe', 'tray/AceOutpostTray.dll', 'tray/AceOutpost.Windows.LocalConsole.Contracts.dll')) {
      ($outpost.SignedFileNames -ccontains $name) | Should -Be ($Count -eq 15)
    }
    $outpost.SignedFileNames | Should -Not -Contain 'sqlite3mc.dll'
    $contract.SignedFiles.Count | Should -Be (6 + $Count)
  }

  It 'retires the Production SQL evidence for AceOutpost <Version>: <Retired>' -ForEach @(
    @{ Version = '0.1.18'; Retired = $false }
    @{ Version = '0.1.29'; Retired = $false }
    @{ Version = '0.1.30+abcdef1234'; Retired = $false }
    @{ Version = '0.1.31'; Retired = $true }
    @{ Version = '0.1.31+be444f2'; Retired = $true }
    @{ Version = '0.1.100'; Retired = $true }
    @{ Version = '0.2.0'; Retired = $true }
    @{ Version = '1.0.0'; Retired = $true }
  ) {
    Test-ApplicationReleaseAceOutpostSqlEvidenceRetirement -ReleaseVersion $Version | Should -Be $Retired
  }

  It 'starts the tray at 0.1.37 for <Version>: <Tray>' -ForEach @(
    @{ Version = '0.1.36'; Tray = $false }
    @{ Version = '0.1.36+5812ea1'; Tray = $false }
    @{ Version = '0.1.37'; Tray = $true }
    @{ Version = '0.1.100'; Tray = $true }
    @{ Version = '0.2.0'; Tray = $true }
    @{ Version = '1.0.0'; Tray = $true }
  ) {
    Test-ApplicationReleaseAceOutpostTrayCutover -ReleaseVersion $Version | Should -Be $Tray
  }

  It 'refuses a malformed version for the tray cutover' {
    { Test-ApplicationReleaseAceOutpostTrayCutover -ReleaseVersion '0.1.37-beta' } | Should -Throw
  }

  It 'refuses an unsafe signed name <Name>' -ForEach @(
    @{ Name = '../AceOutpostTray.exe' }
    @{ Name = 'tray/../AceOutpostTray.exe' }
    @{ Name = 'tray\AceOutpostTray.exe' }
    @{ Name = '/tray/AceOutpostTray.exe' }
    @{ Name = 'C:/tray/AceOutpostTray.exe' }
    @{ Name = 'tray//AceOutpostTray.exe' }
    @{ Name = 'a/b/AceOutpostTray.exe' }
    @{ Name = '.tray/AceOutpostTray.exe' }
    @{ Name = 'tray/AceOutpostTray..exe' }
    @{ Name = 'tray/AceOutpostTray.pdb' }
  ) {
    Mock Get-ApplicationReleaseAuthenticodeContractRows { @("AceOutpost|r|p|b|i|WindowsApplicationOrService|AceOutpostService.exe;$Name") }
    { Get-ApplicationReleaseAuthenticodeContract -ProductId 'AceOutpost' -ReleaseVersion '0.1.37' } | Should -Throw -ExpectedMessage '*invalid signed file name*'
  }

  It 'refuses a signed name listed twice, also in another case' {
    Mock Get-ApplicationReleaseAuthenticodeContractRows { @('AceOutpost|r|p|b|i|WindowsApplicationOrService|AceOutpostService.exe;tray/AceOutpostTray.exe;TRAY/aceoutposttray.exe') }
    { Get-ApplicationReleaseAuthenticodeContract -ProductId 'AceOutpost' -ReleaseVersion '0.1.37' } | Should -Throw -ExpectedMessage '*names a signed file twice*'
  }

  It 'refuses a malformed version for the SQL evidence retirement test' {
    { Test-ApplicationReleaseAceOutpostSqlEvidenceRetirement -ReleaseVersion '0.1.31-beta' } | Should -Throw
  }

  It 'describes AceCommander as a hosted web application bundled by the BuildTooling function' {
    $c = Get-ApplicationReleaseAuthenticodeContract -ProductId 'AceCommander'
    $c.ArtifactKind | Should -Be 'HostedWebApplication'
    $c.BundleEntryPointKind | Should -Be 'BuildToolingFunction'
    $c.BundleFunctionName | Should -Be 'New-CommanderReleaseBundle'
    $c.SignedFileNames | Should -Contain 'AceCommander.dll'
    $c.SignedFileNames | Should -Contain 'AceCommon.dll'
    $c.SignedFileNames | Should -Not -Contain 'AceCommander.Server.dll'
  }

  It 'from 0.1.37 signs the three tray files under tray/ and nothing else outside the root' {
    $outpost = (Get-ApplicationReleaseAuthenticodeReleaseContract -AceOutpostReleaseVersion '0.1.37').Products | Where-Object ProductId -CEQ 'AceOutpost'
    @($outpost.SignedFileNames | Where-Object { $_.Contains('/') }) | Should -Be @('tray/AceOutpostTray.exe', 'tray/AceOutpostTray.dll', 'tray/AceOutpost.Windows.LocalConsole.Contracts.dll')
  }

  It 'signs only ATAP-owned leaf names ending in .dll or .exe' {
    foreach ($product in (Get-ApplicationReleaseAuthenticodeReleaseContract).Products) {
      foreach ($name in $product.SignedFileNames) {
        $name | Should -Match '^(Ace[A-Za-z.]*|AceOutpostService)\.(dll|exe)$'
        $name | Should -Not -Match '[\\/]'
      }
    }
  }

  Context 'signer admissions' {
    BeforeAll {
      # Admission logic only; the live chain is covered by its own read-only Context below.
      Mock Test-ApplicationReleaseSignerChain { $true }
      $script:C1 = [string](Get-Content -LiteralPath (Join-Path $script:PlansPath 'ConsultingCodeSigningSigner.json') -Raw | ConvertFrom-Json).sha1Thumbprint
    }

    It 'maps AceCommander to Consulting and every other product, AceOutpost included, to Foundation' {
      # Bill, 2026-12-13 (reviewer 03r, option A): "sign AceOutpost Core with the Foundation key".
      Get-ApplicationReleaseProductOwner -ProductId 'AceOutpost' | Should -BeExactly 'Foundation'
      Get-ApplicationReleaseProductOwner -ProductId 'AceCommander' | Should -BeExactly 'Consulting'
      Get-ApplicationReleaseProductOwner -ProductId 'ATAP.Utilities.PowerShell' | Should -BeExactly 'Foundation'
      Get-ApplicationReleaseProductOwner -ProductId 'aceoutpost' | Should -BeExactly 'Foundation'
      Get-ApplicationReleaseProductOwner -ProductId 'acecommander' | Should -BeExactly 'Foundation'
      @(Get-ApplicationReleaseSignerOwners) | Should -Be @('Consulting', 'Foundation')
      @(Get-ApplicationReleaseSignerOwners -ProductId 'AceOutpost') | Should -Be @('Foundation')
      @(Get-ApplicationReleaseSignerOwners -ProductId 'AceCommander') | Should -Be @('Consulting')
    }

    It 'reads one leaf per owner from its signer file, never from this helper' {
      $script:S1 | Should -Match '\A[0-9A-F]{40}\z'
      $script:C1 | Should -BeExactly 'C7E6877A2E0FDA79D3FDA98E516E77BC914615A6' -Because 'S-1C is the Consulting leaf Bill chose on 2026-12-03'
      $helper = Get-Content -LiteralPath $script:HelperPath -Raw
      $helper | Should -Not -Match ([regex]::Escape($script:S1)) -Because 'the Foundation leaf must live only in FoundationCodeSigningSigner.json'
      $helper | Should -Not -Match ([regex]::Escape($script:C1)) -Because 'the Consulting leaf must live only in ConsultingCodeSigningSigner.json'
      $consulting = Get-ApplicationReleaseOwnerSigner -Owner Consulting
      $consulting.RootSha256 | Should -BeExactly 'A1D8B354B65E7541A9E1593B341AAAC6AB59E467CB4BDA3F48B918B8909A5BF5'
      $consulting.IssuingCaSha256 | Should -BeExactly 'C61A65C7C686B7FE267BC03046A98C4D0068C6D072CA30B929ACF7FF21E269CB'
    }

    It 'has one Current leaf per host and owner: utat022 Foundation S-1, utat022 Consulting S-1C, utat01 D4C1…' {
      $rows = @(Get-ApplicationReleaseSignerAdmissions)
      $rows.Count | Should -Be 4
      @($rows | Where-Object { $_.HostName -ceq 'utat022' -and $_.Owner -ceq 'Foundation' -and $_.Status -ceq 'Current' }).Thumbprint | Should -BeExactly $script:S1
      @($rows | Where-Object { $_.HostName -ceq 'utat022' -and $_.Owner -ceq 'Consulting' -and $_.Status -ceq 'Current' }).Thumbprint | Should -BeExactly $script:C1
      @($rows | Group-Object Thumbprint | Where-Object Count -gt 1).Count | Should -Be 0
      @($rows | Where-Object { $_.Status -cnotin @('Current', 'Historical') }).Count | Should -Be 0
      Get-ApplicationReleaseAdmittedSignerThumbprint -HostName 'utat022' -ProductId 'AceOutpost' | Should -BeExactly $script:S1
      Get-ApplicationReleaseAdmittedSignerThumbprint -HostName 'utat022' -ProductId 'AceCommander' | Should -BeExactly $script:C1
      Get-ApplicationReleaseAdmittedSignerThumbprint -HostName 'UTAT01' | Should -BeExactly 'D4C19B2224C80F19D4BAF5609BCD6255A83D3BC7'
    }

    It 'admits the Consulting leaf for AceCommander on utat022 and refuses the Foundation leaf' {
      Test-ApplicationReleaseSignerAdmitted -HostName 'UTAT022' -Thumbprint $script:C1.ToLowerInvariant() -ProductId 'AceCommander' | Should -BeExactly $script:C1
      { Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint $script:S1 -ProductId 'AceCommander' } | Should -Throw -ExpectedMessage "*current admitted leaf is '$($script:C1)'*"
    }

    It 'admits the Foundation leaf for AceOutpost on utat022 and refuses the Consulting leaf' {
      Test-ApplicationReleaseSignerAdmitted -HostName 'UTAT022' -Thumbprint $script:S1.ToLowerInvariant() -ProductId 'AceOutpost' | Should -BeExactly $script:S1
      { Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint $script:C1 -ProductId 'AceOutpost' } | Should -Throw -ExpectedMessage "*current admitted leaf is '$($script:S1)'*"
    }

    It 'refuses any utat022 signer when no product is named: two owners have no single Current leaf' {
      { Get-ApplicationReleaseAdmittedSignerThumbprint -HostName 'utat022' } | Should -Throw -ExpectedMessage '*no single admitted application-release signer*'
      { Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint $script:C1 } | Should -Throw -ExpectedMessage '*no single admitted application-release signer*'
      { Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint $script:S1 } | Should -Throw -ExpectedMessage '*no single admitted application-release signer*'
    }

    It 'refuses a product outside the release contract before any signer lookup' {
      { Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint $script:C1 -ProductId 'AceMobile' } | Should -Throw -ExpectedMessage '*not admitted*'
      { Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint $script:C1 -ProductId 'aceoutpost' } | Should -Throw -ExpectedMessage '*not admitted*'
    }

    It 'keeps the legacy utat022 leaf 3B5E… admitted as Historical only' {
      $legacy = @(Get-ApplicationReleaseSignerAdmissions | Where-Object Thumbprint -ceq '3B5E16C0498E1F5A92F95B9AA17FD6A40E9C406E')
      $legacy.Count | Should -Be 1
      $legacy[0].HostName | Should -BeExactly 'utat022'
      $legacy[0].Status | Should -BeExactly 'Historical'
      Test-ApplicationReleaseSignerAdmitted -HostName 'UTAT022' -Thumbprint '3b5e16c0498e1f5a92f95b9aa17fd6a40e9c406e' -ProductId 'AceOutpost' | Should -BeExactly '3B5E16C0498E1F5A92F95B9AA17FD6A40E9C406E'
    }

    It 'admits the Current and Historical utat022 leaves under -WhatIf' {
      $WhatIfPreference = $true
      Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint $script:C1 -ProductId 'AceCommander' | Should -BeExactly $script:C1
      Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint $script:S1 -ProductId 'AceOutpost' | Should -BeExactly $script:S1
      Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint '3B5E16C0498E1F5A92F95B9AA17FD6A40E9C406E' -ProductId 'AceOutpost' | Should -BeExactly '3B5E16C0498E1F5A92F95B9AA17FD6A40E9C406E'
      { Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint ('A' * 40) -ProductId 'AceOutpost' } | Should -Throw -ExpectedMessage '*not admitted for application releases on*'
    }

    It 'checks the chain only for a pinned leaf on this computer' {
      $onThisHost = ([Environment]::MachineName).ToLowerInvariant() -ceq 'utat022'
      $null = Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint $script:C1 -ProductId 'AceCommander'
      Should -Invoke Test-ApplicationReleaseSignerChain -Times ([int]$onThisHost) -Exactly -Scope It -ParameterFilter {
        $Thumbprint -ceq $script:C1 -and $RootSha256 -ceq 'A1D8B354B65E7541A9E1593B341AAAC6AB59E467CB4BDA3F48B918B8909A5BF5'
      }
      $null = Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint $script:S1 -ProductId 'AceOutpost'
      Should -Invoke Test-ApplicationReleaseSignerChain -Times ([int]$onThisHost) -Exactly -Scope It -ParameterFilter {
        $Thumbprint -ceq $script:S1 -and $RootSha256 -ceq 'F6069AFD83DA38B353BC2C94F9B26AAE6C685065D6136E5A18E613585650E7E6'
      }
      $null = Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint '3B5E16C0498E1F5A92F95B9AA17FD6A40E9C406E' -ProductId 'AceOutpost'
      $null = Test-ApplicationReleaseSignerAdmitted -HostName 'utat01' -Thumbprint 'D4C19B2224C80F19D4BAF5609BCD6255A83D3BC7'
      Should -Invoke Test-ApplicationReleaseSignerChain -Times (2 * [int]$onThisHost) -Exactly -Scope It
    }

    It 'stops when the chain check fails' {
      Mock Test-ApplicationReleaseSignerChain { throw 'chain differs from its pins' }
      if (([Environment]::MachineName).ToLowerInvariant() -ceq 'utat022') {
        { Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint $script:C1 -ProductId 'AceCommander' } | Should -Throw -ExpectedMessage '*chain differs*'
        { Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint $script:S1 -ProductId 'AceOutpost' } | Should -Throw -ExpectedMessage '*chain differs*'
      } else {
        Set-ItResult -Skipped -Because 'the chain check runs only on the release host utat022'
      }
    }

    It 'refuses the utat022 leaves on utat01 and the utat01 leaf on utat022' {
      { Test-ApplicationReleaseSignerAdmitted -HostName 'utat01' -Thumbprint $script:C1 } | Should -Throw -ExpectedMessage '*not admitted for application releases on*'
      { Test-ApplicationReleaseSignerAdmitted -HostName 'utat01' -Thumbprint $script:S1 } | Should -Throw -ExpectedMessage '*not admitted for application releases on*'
      { Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint 'D4C19B2224C80F19D4BAF5609BCD6255A83D3BC7' -ProductId 'AceCommander' } | Should -Throw -ExpectedMessage "*current admitted leaf is '$($script:C1)'*"
      { Test-ApplicationReleaseSignerAdmitted -HostName 'utat022' -Thumbprint 'D4C19B2224C80F19D4BAF5609BCD6255A83D3BC7' -ProductId 'AceOutpost' } | Should -Throw -ExpectedMessage "*current admitted leaf is '$($script:S1)'*"
    }

    It 'fails closed for an unknown host' {
      { Get-ApplicationReleaseAdmittedSignerThumbprint -HostName 'ncat-ltb1' } | Should -Throw -ExpectedMessage '*no single admitted application-release signer*'
    }

    It 'refuses the other host''s leaf and any foreign thumbprint, and returns the normalized admitted one' {
      { Test-ApplicationReleaseSignerAdmitted -HostName 'utat01' -Thumbprint '3B5E16C0498E1F5A92F95B9AA17FD6A40E9C406E' } | Should -Throw -ExpectedMessage '*not admitted for application releases on*'
      { Test-ApplicationReleaseSignerAdmitted -HostName 'utat01' -Thumbprint ('A' * 40) } | Should -Throw
      Test-ApplicationReleaseSignerAdmitted -HostName 'utat01' -Thumbprint 'd4c19b2224c80f19d4baf5609bcd6255a83d3bc7' | Should -Be 'D4C19B2224C80F19D4BAF5609BCD6255A83D3BC7'
    }

    It 'rejects a malformed thumbprint before any lookup' {
      { Test-ApplicationReleaseSignerAdmitted -HostName 'utat01' -Thumbprint 'D4C1' } | Should -Throw
    }

    It 'pins the timestamp authority every shipped release used' {
      (Get-ApplicationReleaseTimestampServerUri).AbsoluteUri | Should -Be 'http://timestamp.digicert.com/'
    }
  }

  Context 'owner signer files' {
    It 'fails closed when the <Owner> signer file has a malformed <Field>' -ForEach @(
      @{ Owner = 'Consulting'; Field = 'sha1Thumbprint' }, @{ Owner = 'Consulting'; Field = 'rootSha256Fingerprint' },
      @{ Owner = 'Consulting'; Field = 'issuingCaSha256Fingerprint' }, @{ Owner = 'Foundation'; Field = 'rootSha256Fingerprint' }
    ) {
      $copy = Join-Path $TestDrive 'Plans'
      $null = New-Item -ItemType Directory -Path $copy -Force
      Copy-Item -LiteralPath $script:HelperPath -Destination $copy
      foreach ($o in @('Foundation', 'Consulting')) { Copy-Item -LiteralPath (Join-Path $script:PlansPath "${o}CodeSigningSigner.json") -Destination $copy }
      $file = Join-Path $copy "${Owner}CodeSigningSigner.json"
      $json = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
      $json.$Field = ([string]$json.$Field).ToLowerInvariant()
      $json | ConvertTo-Json | Set-Content -LiteralPath $file
      $probe = "Set-StrictMode -Version Latest; . '$(Join-Path $copy 'ApplicationReleaseAuthenticodeSigning.ps1')'; Get-ApplicationReleaseOwnerSigner -Owner $Owner"
      { & ([scriptblock]::Create($probe)) } | Should -Throw -ExpectedMessage "*malformed $Field*"
    }

    It 'fails closed when the Consulting signer file is missing' {
      $copy = Join-Path $TestDrive 'NoConsulting'
      $null = New-Item -ItemType Directory -Path $copy -Force
      Copy-Item -LiteralPath $script:HelperPath -Destination $copy
      Copy-Item -LiteralPath (Join-Path $script:PlansPath 'FoundationCodeSigningSigner.json') -Destination $copy
      $probe = "Set-StrictMode -Version Latest; . '$(Join-Path $copy 'ApplicationReleaseAuthenticodeSigning.ps1')'; Get-ApplicationReleaseSignerAdmissions"
      { & ([scriptblock]::Create($probe)) } | Should -Throw -ExpectedMessage '*Consulting code-signing signer file*missing*'
    }
  }

  Context 'live signer chain (read-only, release host only)' -Tag 'LiveCertificateStore' {
    It 'chains the Consulting leaf to Consulting Issuing CA R2-1 and Consulting Root CA R2' {
      if (([Environment]::MachineName).ToLowerInvariant() -cne 'utat022') { Set-ItResult -Skipped -Because 'the leaf lives in LocalMachine\My on utat022 only'; return }
      $c = Get-ApplicationReleaseOwnerSigner -Owner Consulting
      Test-ApplicationReleaseSignerChain -Thumbprint $c.Thumbprint -IssuingCaSha256 $c.IssuingCaSha256 -RootSha256 $c.RootSha256 | Should -BeTrue
    }

    It 'refuses the Consulting leaf against the Foundation root' {
      if (([Environment]::MachineName).ToLowerInvariant() -cne 'utat022') { Set-ItResult -Skipped -Because 'the leaf lives in LocalMachine\My on utat022 only'; return }
      $c = Get-ApplicationReleaseOwnerSigner -Owner Consulting
      $f = Get-ApplicationReleaseOwnerSigner -Owner Foundation
      { Test-ApplicationReleaseSignerChain -Thumbprint $c.Thumbprint -IssuingCaSha256 $f.IssuingCaSha256 -RootSha256 $f.RootSha256 } | Should -Throw -ExpectedMessage '*not the pinned*'
    }

    It 'refuses a leaf that is not in the store' {
      { Test-ApplicationReleaseSignerChain -Thumbprint ('A' * 40) -IssuingCaSha256 ('B' * 64) -RootSha256 ('C' * 64) } | Should -Throw -ExpectedMessage '*not present exactly once*'
    }
  }

  Context 'publish-root resolution' {
    BeforeEach {
      $script:publishRoot = Join-Path ([IO.Path]::GetTempPath()) "appsign_$([guid]::NewGuid().ToString('N'))"
      New-Item -ItemType Directory -Path $script:publishRoot -Force | Out-Null
    }
    AfterEach { Remove-Item -LiteralPath $script:publishRoot -Recurse -Force -ErrorAction SilentlyContinue }

    It 'returns every allowlisted file when all are present and ignores extra third-party files' {
      foreach ($n in 'AceOutpostService.exe', 'AceOutpostService.dll', 'AceOutpost.Database.dll', 'AceOutpost.Instrumentation.dll', 'AceCommon.dll', 'AceETW.dll', 'Newtonsoft.Json.dll') {
        Set-Content -LiteralPath (Join-Path $script:publishRoot $n) -Value 'x'
      }
      $files = Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:publishRoot
      $files.Count | Should -Be 6
      $files.Name | Should -Not -Contain 'Newtonsoft.Json.dll'
    }

    It 'fails closed when any allowlisted file is missing from the publish root' {
      foreach ($n in 'AceOutpostService.exe', 'AceOutpostService.dll') { Set-Content -LiteralPath (Join-Path $script:publishRoot $n) -Value 'x' }
      { Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:publishRoot } | Should -Throw -ExpectedMessage '*missing allowlisted signable files*AceCommon.dll*'
    }

    It 'requires the Core registration and licensing assemblies from 0.1.28 and not before' {
      $seven = 'AceOutpostService.exe', 'AceOutpostService.dll', 'AceOutpost.Database.dll', 'AceOutpost.Database.Sqlite.dll', 'AceOutpost.Instrumentation.dll', 'AceCommon.dll', 'AceETW.dll'
      $registration = 'AceOutpost.Enrolment.Client.dll', 'AceOutpost.Core.Registration.dll', 'AceOutpost.Core.Licensing.dll'
      foreach ($n in $seven) { Set-Content -LiteralPath (Join-Path $script:publishRoot $n) -Value 'x' }
      @(Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:publishRoot -ReleaseVersion '0.1.27').Count | Should -Be 7
      { Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:publishRoot -ReleaseVersion '0.1.28' } |
        Should -Throw -ExpectedMessage '*missing allowlisted signable files*AceOutpost.Enrolment.Client.dll*'
      foreach ($n in $registration) { Set-Content -LiteralPath (Join-Path $script:publishRoot $n) -Value 'x' }
      $files = @(Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:publishRoot -ReleaseVersion '0.1.28')
      $files.Count | Should -Be 10
      foreach ($n in $registration) { $files.Name | Should -Contain $n }
      # A tree that carries them cannot be signed as a 0.1.27 release (the c4548dc-or-later guard).
      { Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:publishRoot -ReleaseVersion '0.1.27' } |
        Should -Throw -ExpectedMessage '*unexpected Ace Outpost owned files*AceOutpost.Core.Licensing.dll*'
    }

    It 'requires the local console assemblies from 0.1.32 and not before' {
      $ten = 'AceOutpostService.exe', 'AceOutpostService.dll', 'AceOutpost.Database.dll', 'AceOutpost.Database.Sqlite.dll', 'AceOutpost.Instrumentation.dll', 'AceCommon.dll', 'AceETW.dll', 'AceOutpost.Enrolment.Client.dll', 'AceOutpost.Core.Registration.dll', 'AceOutpost.Core.Licensing.dll'
      $localConsole = 'AceOutpost.Windows.LocalConsole.Client.dll', 'AceOutpost.Windows.LocalConsole.Contracts.dll'
      foreach ($n in $ten) { Set-Content -LiteralPath (Join-Path $script:publishRoot $n) -Value 'x' }
      @(Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:publishRoot -ReleaseVersion '0.1.31').Count | Should -Be 10
      { Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:publishRoot -ReleaseVersion '0.1.32' } |
        Should -Throw -ExpectedMessage '*missing allowlisted signable files*AceOutpost.Windows.LocalConsole.Client.dll*'
      foreach ($n in $localConsole) { Set-Content -LiteralPath (Join-Path $script:publishRoot $n) -Value 'x' }
      $files = @(Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:publishRoot -ReleaseVersion '0.1.32')
      $files.Count | Should -Be 12
      foreach ($n in $localConsole) { $files.Name | Should -Contain $n }
      # A tree that carries them cannot be signed as a 0.1.31 release.
      { Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:publishRoot -ReleaseVersion '0.1.31' } |
        Should -Throw -ExpectedMessage '*unexpected Ace Outpost owned files*AceOutpost.Windows.LocalConsole.Client.dll*'
    }

    It 'requires the three tray files under tray/ from 0.1.37 and not before' {
      $twelve = 'AceOutpostService.exe', 'AceOutpostService.dll', 'AceOutpost.Database.dll', 'AceOutpost.Database.Sqlite.dll', 'AceOutpost.Instrumentation.dll', 'AceCommon.dll', 'AceETW.dll', 'AceOutpost.Enrolment.Client.dll', 'AceOutpost.Core.Registration.dll', 'AceOutpost.Core.Licensing.dll', 'AceOutpost.Windows.LocalConsole.Client.dll', 'AceOutpost.Windows.LocalConsole.Contracts.dll'
      $tray = 'AceOutpostTray.exe', 'AceOutpostTray.dll', 'AceOutpost.Windows.LocalConsole.Contracts.dll'
      foreach ($n in $twelve) { Set-Content -LiteralPath (Join-Path $script:publishRoot $n) -Value 'x' }
      @(Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:publishRoot -ReleaseVersion '0.1.36').Count | Should -Be 12
      { Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:publishRoot -ReleaseVersion '0.1.37' } |
        Should -Throw -ExpectedMessage '*missing allowlisted signable files*tray/AceOutpostTray.exe*'
      $trayRoot = New-Item -ItemType Directory -Path (Join-Path $script:publishRoot 'tray') -Force
      foreach ($n in $tray) { Set-Content -LiteralPath (Join-Path $trayRoot $n) -Value 'x' }
      Set-Content -LiteralPath (Join-Path $trayRoot 'AceOutpostTray.deps.json') -Value '{}'
      $files = @(Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:publishRoot -ReleaseVersion '0.1.37')
      $files.Count | Should -Be 15
      @($files.Path | Sort-Object -Unique).Count | Should -Be 15
      @($files | Where-Object Name -CEQ 'tray/AceOutpost.Windows.LocalConsole.Contracts.dll').Path | Should -Be (Join-Path $trayRoot 'AceOutpost.Windows.LocalConsole.Contracts.dll')
      @($files | Where-Object Name -CEQ 'AceOutpost.Windows.LocalConsole.Contracts.dll').Path | Should -Be (Join-Path $script:publishRoot 'AceOutpost.Windows.LocalConsole.Contracts.dll')
      # A tree that carries a tray cannot be signed as a 0.1.36 release.
      { Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:publishRoot -ReleaseVersion '0.1.36' } |
        Should -Throw -ExpectedMessage '*unexpected Ace Outpost tray files*tray/AceOutpostTray.exe*'
    }

    It 'refuses any stray binary under tray/, at any depth' -ForEach @(
      @{ Relative = 'tray/Extra.dll' }
      @{ Relative = 'tray/sub/AceOutpostTray.exe' }
      @{ Relative = 'tray/Newtonsoft.Json.dll' }
    ) {
      $twelve = 'AceOutpostService.exe', 'AceOutpostService.dll', 'AceOutpost.Database.dll', 'AceOutpost.Database.Sqlite.dll', 'AceOutpost.Instrumentation.dll', 'AceCommon.dll', 'AceETW.dll', 'AceOutpost.Enrolment.Client.dll', 'AceOutpost.Core.Registration.dll', 'AceOutpost.Core.Licensing.dll', 'AceOutpost.Windows.LocalConsole.Client.dll', 'AceOutpost.Windows.LocalConsole.Contracts.dll'
      foreach ($n in $twelve) { Set-Content -LiteralPath (Join-Path $script:publishRoot $n) -Value 'x' }
      $trayRoot = New-Item -ItemType Directory -Path (Join-Path $script:publishRoot 'tray') -Force
      foreach ($n in 'AceOutpostTray.exe', 'AceOutpostTray.dll', 'AceOutpost.Windows.LocalConsole.Contracts.dll') { Set-Content -LiteralPath (Join-Path $trayRoot $n) -Value 'x' }
      $stray = Join-Path $script:publishRoot $Relative
      New-Item -ItemType Directory -Path (Split-Path -Parent $stray) -Force | Out-Null
      Set-Content -LiteralPath $stray -Value 'x'
      { Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:publishRoot -ReleaseVersion '0.1.37' } |
        Should -Throw -ExpectedMessage "*unexpected Ace Outpost tray files*$Relative*"
    }

    It 'fails closed when the publish root does not exist' {
      { Get-ApplicationReleaseSignedFileContract -ProductId 'AceCommander' -PublishRoot (Join-Path $script:publishRoot 'absent') } | Should -Throw -ExpectedMessage '*does not exist*'
    }
  }

  Context 'TC-2 sign-once copy of the tray contracts (reviewer 05r addendum 3)' {
    BeforeAll {
      $script:SignedPe = Join-Path $PSHOME 'pwsh.exe'
      $script:SignedPeLeaf = (Get-AuthenticodeSignature -LiteralPath $script:SignedPe).SignerCertificate.Thumbprint
      $script:Twelve = 'AceOutpostService.exe', 'AceOutpostService.dll', 'AceOutpost.Database.dll', 'AceOutpost.Database.Sqlite.dll', 'AceOutpost.Instrumentation.dll', 'AceCommon.dll', 'AceETW.dll', 'AceOutpost.Enrolment.Client.dll', 'AceOutpost.Core.Registration.dll', 'AceOutpost.Core.Licensing.dll', 'AceOutpost.Windows.LocalConsole.Client.dll', 'AceOutpost.Windows.LocalConsole.Contracts.dll'
      $script:RunnerPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'Invoke-ApplicationBuildMasterStage.ps1'
    }
    BeforeEach {
      $script:copyRoot = Join-Path ([IO.Path]::GetTempPath()) "appsign_tc2_$([guid]::NewGuid().ToString('N'))"
      New-Item -ItemType Directory -Path (Join-Path $script:copyRoot 'tray') -Force | Out-Null
      foreach ($n in $script:Twelve) { Set-Content -LiteralPath (Join-Path $script:copyRoot $n) -Value "x-$n" }
      foreach ($n in 'AceOutpostTray.exe', 'AceOutpostTray.dll') { Set-Content -LiteralPath (Join-Path $script:copyRoot "tray\$n") -Value "x-$n" }
      Copy-Item -LiteralPath (Join-Path $script:copyRoot 'AceOutpost.Windows.LocalConsole.Contracts.dll') -Destination (Join-Path $script:copyRoot 'tray\AceOutpost.Windows.LocalConsole.Contracts.dll')
    }
    AfterEach { Remove-Item -LiteralPath $script:copyRoot -Recurse -Force -ErrorAction SilentlyContinue }

    It 'names exactly one sign-once copy from 0.1.37: the tray contracts receive the root contracts' {
      $copies = @((Get-ApplicationReleaseAuthenticodeContract -ProductId 'AceOutpost' -ReleaseVersion '0.1.37').SignOnceCopies)
      $copies.Count | Should -Be 1
      $copies[0].Target | Should -BeExactly 'tray/AceOutpost.Windows.LocalConsole.Contracts.dll'
      $copies[0].Source | Should -BeExactly 'AceOutpost.Windows.LocalConsole.Contracts.dll'
    }

    It 'names no sign-once copy for <ProductId> <Version>' -ForEach @(
      @{ ProductId = 'AceOutpost'; Version = '0.1.36' }
      @{ ProductId = 'AceCommander'; Version = '0.1.37' }
    ) {
      @((Get-ApplicationReleaseAuthenticodeContract -ProductId $ProductId -ReleaseVersion $Version).SignOnceCopies).Count | Should -Be 0
    }

    It 'keeps 15 signed paths at 0.1.37, of which 14 are signing operations and 1 is a copy' {
      $files = @(Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:copyRoot -ReleaseVersion '0.1.37')
      $files.Count | Should -Be 15
      @($files | Where-Object { -not $_.CopyOf }).Count | Should -Be 14
      $copy = @($files | Where-Object { $_.CopyOf })
      $copy.Count | Should -Be 1
      $copy[0].Name | Should -BeExactly 'tray/AceOutpost.Windows.LocalConsole.Contracts.dll'
      $copy[0].CopyOf | Should -BeExactly 'AceOutpost.Windows.LocalConsole.Contracts.dll'
    }

    It 'accepts identical unsigned copies before signing' {
      $files = @(Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:copyRoot -ReleaseVersion '0.1.37')
      $checked = @(Assert-ApplicationReleaseSignOnceInput -File $files)
      $checked.Count | Should -Be 1
      $checked[0].UnsignedSha256 | Should -BeExactly (Get-FileHash -LiteralPath (Join-Path $script:copyRoot 'AceOutpost.Windows.LocalConsole.Contracts.dll')).Hash
    }

    It 'refuses unsigned copies that differ in <Variant> before any signing' -ForEach @(
      @{ Variant = 'content'; Value = 'x-other' }
      @{ Variant = 'length'; Value = 'x-AceOutpost.Windows.LocalConsole.Contracts.dll-longer' }
    ) {
      Set-Content -LiteralPath (Join-Path $script:copyRoot 'tray\AceOutpost.Windows.LocalConsole.Contracts.dll') -Value $Value
      $files = @(Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:copyRoot -ReleaseVersion '0.1.37')
      { Assert-ApplicationReleaseSignOnceInput -File $files } | Should -Throw -ExpectedMessage '*differs from*before signing*'
    }

    It 'returns nothing for a release with no sign-once copy' {
      Remove-Item -LiteralPath (Join-Path $script:copyRoot 'tray') -Recurse -Force
      $files = @(Get-ApplicationReleaseSignedFileContract -ProductId 'AceOutpost' -PublishRoot $script:copyRoot -ReleaseVersion '0.1.36')
      @(Assert-ApplicationReleaseSignOnceInput -File $files).Count | Should -Be 0
    }

    It 'refuses a copy whose source is not a signing operation in the set' {
      $files = @([pscustomobject]@{ Name = 'tray/AceOutpost.Windows.LocalConsole.Contracts.dll'; Path = (Join-Path $script:copyRoot 'tray\AceOutpost.Windows.LocalConsole.Contracts.dll'); CopyOf = 'AceOutpost.Windows.LocalConsole.Contracts.dll' })
      { Assert-ApplicationReleaseSignOnceInput -File $files } | Should -Throw -ExpectedMessage '*has no signed source*'
    }

    It 'copies a signed file over its target and verifies both as Valid and byte-identical' {
      $target = Join-Path $script:copyRoot 'tray\AceOutpost.Windows.LocalConsole.Contracts.dll'
      $result = Copy-ApplicationReleaseSignedFile -SourcePath $script:SignedPe -TargetPath $target -ExpectedSignerThumbprint $script:SignedPeLeaf
      (Get-FileHash -LiteralPath $target).Hash | Should -BeExactly (Get-FileHash -LiteralPath $script:SignedPe).Hash
      (Get-Item -LiteralPath $target).Length | Should -Be (Get-Item -LiteralPath $script:SignedPe).Length
      (Get-AuthenticodeSignature -LiteralPath $target).Status | Should -Be 'Valid'
      $result.Path | Should -Be ([IO.Path]::GetFullPath($target))
      $result.CopiedFrom | Should -Be ([IO.Path]::GetFullPath($script:SignedPe))
      $result.SignerThumbprint | Should -BeExactly $script:SignedPeLeaf
    }

    It 'refuses to copy when the source is not signed by the admitted leaf, leaving the target unchanged' {
      $target = Join-Path $script:copyRoot 'tray\AceOutpost.Windows.LocalConsole.Contracts.dll'
      $before = (Get-FileHash -LiteralPath $target).Hash
      { Copy-ApplicationReleaseSignedFile -SourcePath $script:SignedPe -TargetPath $target -ExpectedSignerThumbprint ('A' * 40) } | Should -Throw -ExpectedMessage '*Post-sign check failed*'
      (Get-FileHash -LiteralPath $target).Hash | Should -BeExactly $before
    }

    It 'refuses to copy when the source is unsigned' {
      $source = Join-Path $script:copyRoot 'AceOutpost.Windows.LocalConsole.Contracts.dll'
      $target = Join-Path $script:copyRoot 'tray\AceOutpost.Windows.LocalConsole.Contracts.dll'
      { Copy-ApplicationReleaseSignedFile -SourcePath $source -TargetPath $target -ExpectedSignerThumbprint $script:SignedPeLeaf } | Should -Throw -ExpectedMessage '*Post-sign check failed*'
    }

    It 'refuses a missing target and a target that is the source itself' {
      { Copy-ApplicationReleaseSignedFile -SourcePath $script:SignedPe -TargetPath (Join-Path $script:copyRoot 'tray\absent.dll') -ExpectedSignerThumbprint $script:SignedPeLeaf } | Should -Throw -ExpectedMessage '*target does not exist*'
      { Copy-ApplicationReleaseSignedFile -SourcePath $script:SignedPe -TargetPath $script:SignedPe -ExpectedSignerThumbprint $script:SignedPeLeaf } | Should -Throw -ExpectedMessage '*same file*'
    }

    It 'the runner checks the inputs before signing, signs only the non-copies, then copies and counts all paths' {
      $text = Get-Content -LiteralPath $script:RunnerPath -Raw
      $check = $text.IndexOf('Assert-ApplicationReleaseSignOnceInput -File $toSign')
      $sign = $text.IndexOf('Invoke-ApplicationReleaseSignTool -SignTool $signTool -Thumbprint $signer -FilePath @($signOperations.Path)')
      $copy = $text.IndexOf('Copy-ApplicationReleaseSignedFile -SourcePath')
      $check | Should -BeGreaterThan 0
      $sign | Should -BeGreaterThan $check
      $copy | Should -BeGreaterThan $sign
      $text | Should -Match ([regex]::Escape('$signOperations = @($toSign | Where-Object { -not $_.CopyOf })'))
      $text | Should -Match ([regex]::Escape('$signedFiles = @($signing.Files) + @($copied)'))
      $text | Should -Not -Match ([regex]::Escape('-FilePath @($toSign.Path)'))
    }
  }

  Context 'cross-repository consistency (skipped when the Ace sprint worktree is absent)' {
    It 'every entry point, record and installer path exists in the Ace worktree' -Skip:(-not $script:AceAvailable) {
      foreach ($product in (Get-ApplicationReleaseAuthenticodeReleaseContract).Products) {
        Join-Path $script:AceRoot[0] $product.ProductRecordPath | Should -Exist
        Join-Path $script:AceRoot[0] $product.PublishEntryPoint | Should -Exist
        Join-Path $script:AceRoot[0] $product.InstallerRelativePath | Should -Exist
        if ($product.BundleEntryPointKind -eq 'RepositoryScript') { Join-Path $script:AceRoot[0] $product.BundleEntryPoint | Should -Exist }
      }
    }

    It 'the product record''s declared assemblies are a subset of the signed set' -Skip:(-not $script:AceAvailable) {
      # The Ace record lists the release policy of the tree it is in: the registration assemblies join it with the
      # 0.1.28 cutover, the local console assemblies with the 0.1.32 one and the tray with the 0.1.37 one, so compare it with the contract for the
      # release line it describes.
      $outpostRecord = Get-Content -LiteralPath (Join-Path $script:AceRoot[0] 'AceOutpost.Windows/ApplicationRecords/AceOutpost.application.json') -Raw | ConvertFrom-Json -Depth 20
      $recordVersion = if (@($outpostRecord.releaseBundle.signedFilesRequired) -ccontains 'tray/AceOutpostTray.exe') { '0.1.37' }
        elseif (@($outpostRecord.releaseBundle.signedFilesRequired) -ccontains 'AceOutpost.Windows.LocalConsole.Client.dll') { '0.1.32' }
        elseif (@($outpostRecord.releaseBundle.signedFilesRequired) -ccontains 'AceOutpost.Core.Registration.dll') { '0.1.28' } else { '0.1.19' }
      foreach ($product in (Get-ApplicationReleaseAuthenticodeReleaseContract -AceOutpostReleaseVersion $recordVersion).Products) {
        $record = Get-Content -LiteralPath (Join-Path $script:AceRoot[0] $product.ProductRecordPath) -Raw | ConvertFrom-Json -Depth 20
        $record.productId | Should -Be $product.ProductId
        $record.artifactKind | Should -Be $product.ArtifactKind
        $declared = @($record.applicationRoot.assemblyFile) + @($record.components | ForEach-Object assemblyFile)
        foreach ($d in $declared) { $product.SignedFileNames | Should -Contain $d }
        if ($product.ProductId -ceq 'AceOutpost') {
          ($record.releaseBundle.signedFilesRequired -join ';') | Should -BeExactly ($product.SignedFileNames -join ';')
        }
        if ($record.publish.useAppHost) { $product.SignedFileNames | Should -Contain ([IO.Path]::GetFileNameWithoutExtension($record.applicationRoot.assemblyFile) + '.exe') }
      }
    }

    It 'the BuildTooling bundle function exists for function-kind bundle entry points' {
      $publicRoot = Join-Path $script:PlansPath '..\..\ATAP.Utilities.BuildTooling.PowerShell\public'
      foreach ($product in (Get-ApplicationReleaseAuthenticodeReleaseContract).Products | Where-Object BundleEntryPointKind -eq 'BuildToolingFunction') {
        Join-Path $publicRoot "$($product.BundleFunctionName).ps1" | Should -Exist
      }
    }
  }

  It 'contains no secret material and no Decrypt call' {
    $text = Get-Content -LiteralPath $script:HelperPath -Raw
    $text | Should -Not -Match '\$Decrypt\(|BEGIN (RSA |)PRIVATE KEY|Password\s*='
    $text | Should -Not -Match 'Get-SecretATAP'
  }
}

# Core 0.1.32: RFC 3161 timestamps only. Core 0.1.31 was signed through Set-AuthenticodeSignature
# -TimestampServer, which writes a legacy PKCS #9 countersignature the Developer Installer refuses (Q17).
# Host-only evidence: the released 0.1.31 owned file and the approved SignTool copy, where present.
$script:Core0131Legacy = 'D:\ATAPArtifacts\dotnet\Ace\sprint0017-ace\bm21687-23256\signed\AceOutpost\AceOutpost.Database.Sqlite.dll'
$script:Core0131Present = Test-Path -LiteralPath $script:Core0131Legacy -PathType Leaf
$script:ApprovedSignTool = 'D:\ATAPArtifacts\AgentWork\Sprint0017\BoltOnFoundationRelease-20261128\SignTool\signtool.exe'
$script:ApprovedSignToolPresent = Test-Path -LiteralPath $script:ApprovedSignTool -PathType Leaf

Describe 'Application release signing uses RFC 3161 and refuses a legacy countersignature' {
  BeforeAll {
    # pwsh.exe carries an embedded Microsoft signature with one RFC 3161 token on every Windows host.
    $script:RfcFile = Join-Path $PSHOME 'pwsh.exe'
    function New-MutatedCms {
      param([scriptblock]$Change)
      $cms = Get-ApplicationReleasePeSignedCms -Path $script:RfcFile
      & $Change $cms.SignerInfos[0]
      $copy = [System.Security.Cryptography.Pkcs.SignedCms]::new()
      $copy.Decode($cms.Encode())
      $copy
    }
    $script:TokenOid = '1.3.6.1.4.1.311.3.3.1'
    # Discovery-scope values are not visible at run time; set them again here.
    $script:Core0131Legacy = 'D:\ATAPArtifacts\dotnet\Ace\sprint0017-ace\bm21687-23256\signed\AceOutpost\AceOutpost.Database.Sqlite.dll'
    $script:ApprovedSignTool = 'D:\ATAPArtifacts\AgentWork\Sprint0017\BoltOnFoundationRelease-20261128\SignTool\signtool.exe'
  }

  It 'builds the SignTool RFC 3161 command line: /fd SHA256 /tr pinned-TSA /td SHA256, machine store, no /t' {
    $arguments = Get-ApplicationReleaseSignToolArguments -Thumbprint ('A' * 40) -Path 'X:\publish\AceOutpostService.dll'
    ($arguments -join ' ') | Should -BeExactly ('sign /sm /s My /sha1 {0} /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 /v X:\publish\AceOutpostService.dll' -f ('A' * 40))
    $arguments | Should -Not -Contain '/t'
  }

  It 'accepts one signer with exactly one RFC 3161 token that verifies' {
    $form = Test-ApplicationReleaseTimestampForm -SignedCms (Get-ApplicationReleasePeSignedCms -Path $script:RfcFile) -Name 'pwsh.exe'
    $form.GenTimeUtc | Should -BeOfType [datetime]
    $form.TimestampSignerThumbprint | Should -Match '\A[0-9A-F]{40}\z'
  }

  It 'refuses a legacy PKCS #9 countersignature attribute' {
    $cms = New-MutatedCms { param($si) $si.AddUnsignedAttribute([System.Security.Cryptography.AsnEncodedData]::new('1.2.840.113549.1.9.6', [byte[]](0x05, 0x00))) }
    { Test-ApplicationReleaseTimestampForm -SignedCms $cms -Name 'x.dll' } | Should -Throw -ExpectedMessage '*legacy PKCS #9 countersignature*'
  }

  It 'refuses a signature with no RFC 3161 token' {
    $cms = New-MutatedCms { param($si) foreach ($a in @($si.UnsignedAttributes)) { $si.RemoveUnsignedAttribute($a.Values[0]) } }
    { Test-ApplicationReleaseTimestampForm -SignedCms $cms -Name 'x.dll' } | Should -Throw -ExpectedMessage '*0 RFC 3161 timestamp tokens*'
  }

  It 'refuses two RFC 3161 tokens' {
    $cms = New-MutatedCms { param($si)
      $raw = @($si.UnsignedAttributes | Where-Object { $_.Oid.Value -ceq $script:TokenOid })[0].Values[0].RawData
      $si.AddUnsignedAttribute([System.Security.Cryptography.AsnEncodedData]::new($script:TokenOid, $raw)) }
    { Test-ApplicationReleaseTimestampForm -SignedCms $cms -Name 'x.dll' } | Should -Throw -ExpectedMessage '*2 RFC 3161 timestamp tokens*'
  }

  It 'refuses any other unsigned attribute, such as a nested signature' {
    $cms = New-MutatedCms { param($si) $si.AddUnsignedAttribute([System.Security.Cryptography.AsnEncodedData]::new('1.3.6.1.4.1.311.2.4.1', [byte[]](0x05, 0x00))) }
    { Test-ApplicationReleaseTimestampForm -SignedCms $cms -Name 'x.dll' } | Should -Throw -ExpectedMessage '*unexpected unsigned attribute 1.3.6.1.4.1.311.2.4.1*'
  }

  It 'refuses a file that is not a PE image' {
    $text = Join-Path $TestDrive 'not-pe.dll'; Set-Content -LiteralPath $text -Value ('x' * 400)
    { Get-ApplicationReleasePeSignedCms -Path $text } | Should -Throw -ExpectedMessage '*not a PE image*'
  }

  It 'post-sign check refuses a file signed by a leaf other than the admitted one' {
    { Assert-ApplicationReleaseSignedFile -Path $script:RfcFile -ExpectedSignerThumbprint ('A' * 40) } | Should -Throw -ExpectedMessage '*Post-sign check failed*'
  }

  It 'refuses the released Core 0.1.31 owned file, which carries the legacy countersignature' -Skip:(-not $script:Core0131Present) {
    { Test-ApplicationReleaseTimestampForm -SignedCms (Get-ApplicationReleasePeSignedCms -Path $script:Core0131Legacy) -Name 'AceOutpost.Database.Sqlite.dll' } |
      Should -Throw -ExpectedMessage '*legacy PKCS #9 countersignature*'
  }

  It 'refuses a SignToolPath that is not signtool.exe, or an unapproved signtool.exe' {
    { Resolve-ApplicationReleaseSignTool -SignToolPath $script:RfcFile } | Should -Throw -ExpectedMessage '*not an existing signtool.exe*'
    $fake = Join-Path $TestDrive 'signtool.exe'; Copy-Item -LiteralPath $script:RfcFile -Destination $fake
    { Resolve-ApplicationReleaseSignTool -SignToolPath $fake } | Should -Throw -ExpectedMessage '*not an approved version*'
  }

  It 'accepts the approved SignTool copy on this host' -Skip:(-not $script:ApprovedSignToolPresent) {
    $tool = Resolve-ApplicationReleaseSignTool -SignToolPath $script:ApprovedSignTool
    $tool.Version | Should -BeExactly '10.0.26100.9457'
    $tool.Sha256 | Should -BeExactly (Get-ApplicationReleaseSignToolPins)['10.0.26100.9457']
  }

  It 'keeps the SignTool pins equal to the BoltOn release table' {
    . (Join-Path $script:PlansPath 'BoltOnReleaseAuthenticodeSigning.ps1')
    $bolt = Get-BoltOnReleaseSignToolPins; $app = Get-ApplicationReleaseSignToolPins
    @($app.Keys | Sort-Object) | Should -Be @($bolt.Keys | Sort-Object)
    foreach ($k in $app.Keys) { $app[$k] | Should -BeExactly $bolt[$k] }
  }
}
