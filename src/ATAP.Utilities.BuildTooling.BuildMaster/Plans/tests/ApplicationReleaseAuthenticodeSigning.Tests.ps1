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
    @{ Version = '0.1.18+old'; Count = 6; HasSqlite = $false }
    @{ Version = '0.1.19+candidate'; Count = 7; HasSqlite = $true }
    @{ Version = '0.1.20'; Count = 7; HasSqlite = $true }
  ) {
    $contract = Get-ApplicationReleaseAuthenticodeReleaseContract -AceOutpostReleaseVersion $Version
    $outpost = $contract.Products | Where-Object ProductId -CEQ 'AceOutpost'
    $outpost.SignedFileNames.Count | Should -Be $Count
    ($outpost.SignedFileNames -ccontains 'AceOutpost.Database.Sqlite.dll') | Should -Be $HasSqlite
    $outpost.SignedFileNames | Should -Not -Contain 'sqlite3mc.dll'
    $contract.SignedFiles.Count | Should -Be (6 + $Count)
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

  It 'signs only ATAP-owned leaf names ending in .dll or .exe' {
    foreach ($product in (Get-ApplicationReleaseAuthenticodeReleaseContract).Products) {
      foreach ($name in $product.SignedFileNames) {
        $name | Should -Match '^(Ace[A-Za-z.]*|AceOutpostService)\.(dll|exe)$'
        $name | Should -Not -Match '[\\/]'
      }
    }
  }

  Context 'signer admissions' {
    It 'admits exactly one leaf per host: utat022 3B5E… and utat01 D4C1…' {
      Get-ApplicationReleaseAdmittedSignerThumbprint -HostName 'utat022' | Should -Be '3B5E16C0498E1F5A92F95B9AA17FD6A40E9C406E'
      Get-ApplicationReleaseAdmittedSignerThumbprint -HostName 'UTAT01' | Should -Be 'D4C19B2224C80F19D4BAF5609BCD6255A83D3BC7'
      @(Get-ApplicationReleaseSignerAdmissions).Count | Should -Be 2
    }

    It 'fails closed for an unknown host' {
      { Get-ApplicationReleaseAdmittedSignerThumbprint -HostName 'ncat-ltb1' } | Should -Throw -ExpectedMessage '*no admitted application-release signer*'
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

    It 'fails closed when the publish root does not exist' {
      { Get-ApplicationReleaseSignedFileContract -ProductId 'AceCommander' -PublishRoot (Join-Path $script:publishRoot 'absent') } | Should -Throw -ExpectedMessage '*does not exist*'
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
      foreach ($product in (Get-ApplicationReleaseAuthenticodeReleaseContract -AceOutpostReleaseVersion '0.1.19').Products) {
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
