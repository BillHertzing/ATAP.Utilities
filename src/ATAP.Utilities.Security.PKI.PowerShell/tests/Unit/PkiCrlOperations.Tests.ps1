#Requires -Version 7.0
# Pester 6.2+ tests for the repeatable PKI-with-CRL operations (0.1.11): Test-PkiIssuingCaReadiness,
# Invoke-PkiIssuingCrlRenewal, Test-PkiCrlServer, Test-PkiCrlServerBootStart and
# Invoke-PkiRootRestoreRehearsal. Every CA is a disposable synthetic hierarchy under TestDrive with a
# synthetic passphrase; Get-SecretATAP is mocked, so no live CA key, secret, task, event log or
# publication folder is touched. The CRL server test listens on a free loopback port.

BeforeDiscovery {
  $script:openSslMissing = $null -eq (Get-Command -Name 'openssl' -CommandType Application -ErrorAction SilentlyContinue)
  $script:sevenZipMissing = $null -eq (Get-Command -Name '7z' -CommandType Application -ErrorAction SilentlyContinue)
}

BeforeAll {
  $script:ModuleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  $script:ModuleName = 'ATAP.Utilities.Security.PKI.PowerShell'
  $script:ManifestPath = Join-Path $script:ModuleRoot "$script:ModuleName.psd1"
  Import-Module $script:ManifestPath -Force -ErrorAction Stop -DisableNameChecking
  $script:Passphrase = 'synthetic-test-passphrase'

  # Root and issuing CA for one organization, laid out as the functions expect:
  #   <CaBase>\<token>\issuing-r9-1\{ca.cnf, issuing-r9-1.crt, private\issuing-r9-1.key.pem}
  #   <Staging>\<token>\{root-r9.crt, issuing-r9-1.crt}
  #   <RootTree>\<token>\root-r9\{root-r9.crt, private\root-r9.key.pem, crl\root-r9.crl, issued\issuing-r9-1.crt}
  function script:New-TestHierarchy {
    param([Parameter(Mandatory)] [string] $Base, [Parameter(Mandatory)] [string] $Token)
    $pass = Join-Path $Base "$Token-pass.txt"
    $null = New-Item -ItemType Directory -Path $Base -Force
    [System.IO.File]::WriteAllText($pass, "$($script:Passphrase)`n")
    $rootDir = Join-Path $Base "roottree\$Token\root-r9"
    $issuingDir = Join-Path $Base "ca\$Token\issuing-r9-1"
    $rootKey = Join-Path $rootDir 'private\root-r9.key.pem'
    $issuingKey = Join-Path $issuingDir 'private\issuing-r9-1.key.pem'
    $null = New-Item -ItemType Directory -Path (Split-Path $rootKey), (Split-Path $issuingKey) -Force
    $rootConfig = New-PkiCaConfiguration -Role Root -OrganizationToken $Token -CaFileStem 'root-r9' -CaDirectory $rootDir `
      -CaCertificatePath (Join-Path $rootDir 'root-r9.crt') -CaPrivateKeyPath $rootKey -CrlValidityDays 365 -Alias 'atap-pki' -Port 80 -Confirm:$false
    $issuingConfig = New-PkiCaConfiguration -Role Issuing -OrganizationToken $Token -CaFileStem 'issuing-r9-1' -CaDirectory $issuingDir `
      -CaCertificatePath (Join-Path $issuingDir 'issuing-r9-1.crt') -CaPrivateKeyPath $issuingKey -CrlValidityDays 30 -Alias 'atap-pki' -Port 80 -Confirm:$false
    $null = New-EncryptedPrivateKey -EncryptedPrivateKeyPath $rootKey -EncryptionKeyPassPhrasePath $pass -Confirm:$false
    $null = New-CACertificate -DistinguishedNameHash (New-DistinguishedNameHash -CN "Root R9 $Token" -O 'Test Org' -C 'US') -EncryptedPrivateKeyPath $rootKey `
      -EncryptionKeyPassPhrasePath $pass -ValidityPeriod 15 -ValidityPeriodUnits years -CertificatePath (Join-Path $rootDir 'root-r9.crt') `
      -CertificateRequestConfigPath $rootConfig.ConfigurationPath -ExtensionProfile v3_root -Confirm:$false
    $request = New-PkiIssuingCARequest -DistinguishedNameHash (New-DistinguishedNameHash -CN "Issuing R9-1 $Token" -O 'Test Org' -C 'US') `
      -EncryptedPrivateKeyPath $issuingKey -CertificateRequestPath (Join-Path $issuingDir 'issuing-r9-1.csr') -EncryptionKeyPassPhrasePath $pass -Confirm:$false
    $null = New-PkiSubordinateCACertificate -CertificateRequestPath $request.CertificateRequestPath -RootConfigurationPath $rootConfig.ConfigurationPath -CaProfile IssuingCA `
      -ValidityPeriod 5 -ValidityPeriodUnits years -CertificatePath (Join-Path $issuingDir 'issuing-r9-1.crt') -EncryptionKeyPassPhrasePath $pass -Confirm:$false
    $null = New-PkiCertificateRevocationList -ConfigurationPath $rootConfig.ConfigurationPath -EncryptionKeyPassPhrasePath $pass -Confirm:$false
    $null = New-Item -ItemType Directory -Path (Join-Path $rootDir 'issued') -Force
    Copy-Item -LiteralPath (Join-Path $issuingDir 'issuing-r9-1.crt') -Destination (Join-Path $rootDir 'issued\issuing-r9-1.crt')
    Remove-Item -LiteralPath (Join-Path $issuingDir 'issuing-r9-1.csr') -Force -ErrorAction SilentlyContinue
    $staging = Join-Path $Base 'staging'
    $null = New-Item -ItemType Directory -Path (Join-Path $staging $Token) -Force
    Copy-Item -LiteralPath (Join-Path $rootDir 'root-r9.crt') -Destination (Join-Path $staging "$Token\root-r9.crt")
    Copy-Item -LiteralPath (Join-Path $issuingDir 'issuing-r9-1.crt') -Destination (Join-Path $staging "$Token\issuing-r9-1.crt")
    [PSCustomObject]@{
      Base = $Base; Pass = $pass; CaBase = Join-Path $Base 'ca'; Staging = $staging; RootTree = Join-Path $Base 'roottree'
      IssuingDir = $issuingDir; IssuingConfig = $issuingConfig.ConfigurationPath; RootDir = $rootDir; RootCertificate = Join-Path $rootDir 'root-r9.crt'
      Organization = @{ Token = $Token; RootGeneration = 'R9'; IssuingCaName = 'Test Issuing CA R9-1'; IssuingPassphraseSecretName = "PKI.Test.$Token" }
    }
  }

  # Store-key CA seam (0.1.13): a throwaway in-memory RSA CA stands in for a CNG key in
  # LocalMachine\My. The mock of New-PkiStoreCaCertificateRevocationList maps the thumbprint to the
  # test CA and runs the real function with -IssuerCertificate, so signing, checks and state are real.
  function script:New-TestStoreCa {
    param([string] $Name = 'Test Device CA')
    $rsa = [System.Security.Cryptography.RSA]::Create(3072)
    $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new("CN=$Name, O=ATAP Test", $rsa, 'SHA384', [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($true, $true, 0, $true))
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509KeyUsageExtension]::new(
        [System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]::KeyCertSign -bor [System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]::CrlSign, $true))
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509SubjectKeyIdentifierExtension]::new($request.PublicKey, $false))
    $request.CreateSelfSigned([datetimeoffset]::UtcNow.AddDays(-1), [datetimeoffset]::UtcNow.AddYears(2))
  }
  $script:RealStoreCrl = (Get-Command -Module $script:ModuleName -Name 'New-PkiStoreCaCertificateRevocationList').ScriptBlock
  $script:StoreCaByThumbprint = @{}
  function script:Register-StoreCaMock {
    Mock -ModuleName $script:ModuleName New-PkiStoreCaCertificateRevocationList {
      $issuer = $script:StoreCaByThumbprint[$CaThumbprint]
      if ($null -eq $issuer) { throw "Certificate $CaThumbprint is not in LocalMachine\My." }
      & $script:RealStoreCrl -IssuerCertificate $issuer -CaFileStem $CaFileStem -StatePath $StatePath -CrlValidityDays $CrlValidityDays -Confirm:$false
    }
  }

  function script:New-TestManifest {
    param([Parameter(Mandatory)] [string] $Tree, [Parameter(Mandatory)] [string] $Token, [Parameter(Mandatory)] [string] $Path)
    $files = @(Get-ChildItem -LiteralPath $Tree -Recurse -File -Force | ForEach-Object {
        [ordered]@{ Path = $_.FullName.Substring($Tree.Length).TrimStart('\'); Sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
      })
    $thumb = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new((Join-Path $Tree "$Token\root-r9\root-r9.crt")).Thumbprint
    [ordered]@{ AllChecksPassed = $true; Files = $files; Certificates = @([ordered]@{ Name = "$Token-root-r9"; Thumbprint = $thumb }) } |
      ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $Path -Encoding utf8
    $Path
  }
}

AfterAll {
  Remove-Module 'ATAP.Utilities.Security.PKI.PowerShell' -Force -ErrorAction SilentlyContinue
}

Describe 'Module exports (0.1.11)' -Tag 'Unit' {
  It 'exports <Name> from the manifest' -ForEach @(
    @{ Name = 'Test-PkiIssuingCaReadiness' }, @{ Name = 'Invoke-PkiIssuingCrlRenewal' }, @{ Name = 'Test-PkiCrlServer' },
    @{ Name = 'Test-PkiCrlServerBootStart' }, @{ Name = 'Invoke-PkiRootRestoreRehearsal' }
  ) {
    (Get-Command -Module $script:ModuleName -Name $Name -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty
  }

  It 'keeps version.json and the manifest ModuleVersion equal' {
    $json = (Get-Content -LiteralPath (Join-Path $script:ModuleRoot 'version.json') -Raw | ConvertFrom-Json).version
    (Import-PowerShellDataFile -LiteralPath $script:ManifestPath).ModuleVersion | Should -Be $json
  }

  It 'ships no top-level executable code in the new function files' {
    foreach ($name in 'Test-PkiIssuingCaReadiness', 'Invoke-PkiIssuingCrlRenewal', 'Test-PkiCrlServer', 'Test-PkiCrlServerBootStart', 'Invoke-PkiRootRestoreRehearsal') {
      $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:ModuleRoot "public\$name.ps1"), [ref]$null, [ref]$null)
      @($ast.EndBlock.Statements | Where-Object { $_ -isnot [System.Management.Automation.Language.FunctionDefinitionAst] }).Count | Should -Be 0
    }
  }
}

Describe 'Test-PkiIssuingCaReadiness' -Tag 'Unit' -Skip:$script:openSslMissing {
  BeforeAll {
    $script:H = New-TestHierarchy -Base (Join-Path $TestDrive 'ready') -Token 'testorg'
    $script:Other = New-TestHierarchy -Base (Join-Path $TestDrive 'ready-other') -Token 'testorg'
    $script:Work = Join-Path $TestDrive 'ready-work'
    $null = New-Item -ItemType Directory -Path $script:Work -Force
  }

  BeforeEach {
    Mock -ModuleName $script:ModuleName Get-SecretATAP { $script:Passphrase }
  }

  It 'reports a complete CA as ready, with no CRL yet, and leaves no working folder' {
    $r = Test-PkiIssuingCaReadiness -Organization $script:H.Organization -CaBasePath $script:H.CaBase -PublicStagingPath $script:H.Staging -WorkingDirectory $script:Work
    $r.IsReady | Should -BeTrue
    $r.Failures | Should -BeNullOrEmpty
    $r.Checks.ChainsToRoot | Should -BeTrue
    $r.Checks.KeyMatchesCertificate | Should -BeTrue
    $r.Checks.PublicCopyMatches | Should -BeTrue
    $r.CurrentCrl.Failures | Should -Contain 'No CRL yet.'
    @(Get-ChildItem -LiteralPath $script:Work -Force).Count | Should -Be 0
    @(Get-ChildItem -LiteralPath $script:H.IssuingDir -Recurse -Filter 'passphrase-*' -Force).Count | Should -Be 0
  }

  It 'fails KeyDecrypts with the wrong passphrase and never returns the secret' {
    Mock -ModuleName $script:ModuleName Get-SecretATAP { 'not-the-passphrase' }
    $r = Test-PkiIssuingCaReadiness -Organization $script:H.Organization -CaBasePath $script:H.CaBase -PublicStagingPath $script:H.Staging -WorkingDirectory $script:Work
    $r.IsReady | Should -BeFalse
    $r.Failures | Should -Contain 'KeyDecrypts'
    ($r | ConvertTo-Json -Depth 6) | Should -Not -Match 'not-the-passphrase'
  }

  It 'fails ChainsToRoot and PublicCopyMatches against another hierarchy''s staging folder' {
    $r = Test-PkiIssuingCaReadiness -Organization $script:H.Organization -CaBasePath $script:H.CaBase -PublicStagingPath $script:Other.Staging -WorkingDirectory $script:Work
    $r.IsReady | Should -BeFalse
    $r.Failures | Should -Contain 'ChainsToRoot'
    $r.Failures | Should -Contain 'PublicCopyMatches'
  }

  It 'reports missing files without throwing' {
    $r = Test-PkiIssuingCaReadiness -Organization @{ Token = 'nosuch'; RootGeneration = 'R9'; IssuingCaName = 'X R9-1'; IssuingPassphraseSecretName = 'PKI.Test.nosuch' } `
      -CaBasePath $script:H.CaBase -PublicStagingPath $script:H.Staging -WorkingDirectory $script:Work
    $r.IsReady | Should -BeFalse
    $r.Failures | Should -Contain 'CertificatePresent'
  }

  It 'writes a JSON evidence file when -EvidencePath is given' {
    $evidence = Join-Path $TestDrive 'ready-evidence'
    $null = Test-PkiIssuingCaReadiness -Organization $script:H.Organization -CaBasePath $script:H.CaBase -PublicStagingPath $script:H.Staging -WorkingDirectory $script:Work -EvidencePath $evidence
    $file = Get-ChildItem -LiteralPath $evidence -Filter 'PkiIssuingCaReadiness-*.json'
    $file | Should -HaveCount 1
    (Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json).Passed | Should -BeTrue
  }
}

Describe 'Invoke-PkiIssuingCrlRenewal' -Tag 'Unit' -Skip:$script:openSslMissing {
  BeforeAll {
    $script:R = New-TestHierarchy -Base (Join-Path $TestDrive 'renew') -Token 'testorg'
    $script:RWork = Join-Path $TestDrive 'renew-work'
    $script:REvidence = Join-Path $TestDrive 'renew-evidence'
    $script:RPublish = Join-Path $TestDrive 'renew-publish'
    $null = New-Item -ItemType Directory -Path $script:RWork, $script:RPublish -Force
    $script:Common = @{ Organization = $script:R.Organization; CaBasePath = $script:R.CaBase; PublicStagingPath = $script:R.Staging; WorkingDirectory = $script:RWork; EvidencePath = $script:REvidence }
    $script:Crl = Join-Path $script:R.IssuingDir 'crl\issuing-r9-1.crl'
  }

  BeforeEach {
    Mock -ModuleName $script:ModuleName Get-SecretATAP { $script:Passphrase }
    Mock -ModuleName $script:ModuleName Resolve-PkiSetting { $null }
  }

  It 'signs nothing and writes no evidence under -WhatIf' {
    $r = Invoke-PkiIssuingCrlRenewal @script:Common -WhatIf
    $r.Status | Should -Be 'WouldSign'
    Test-Path -LiteralPath $script:Crl | Should -BeFalse
    Test-Path -LiteralPath $script:REvidence | Should -BeFalse
    # The readiness check still ran in full and removed its working folder and passphrase file.
    $r.ReadinessFailures | Should -BeNullOrEmpty
    @(Get-ChildItem -LiteralPath $script:RWork -Force).Count | Should -Be 0
  }

  It 'signs, verifies and stages a CRL when there is none yet' {
    $r = Invoke-PkiIssuingCrlRenewal @script:Common -CopyToStaging -Confirm:$false
    $r.Status | Should -Be 'Renewed'
    $r.Failures | Should -BeNullOrEmpty
    $r.Checks.OpenSslVerifies | Should -BeTrue
    $r.Checks.ValidityAsRequested | Should -BeTrue
    $r.RevokedCount | Should -Be 0
    $script:FirstNumber = $r.CrlNumberHex
    (Get-FileHash -LiteralPath (Join-Path $script:R.Staging 'testorg\issuing-r9-1.crl')).Hash | Should -Be $r.CrlSha256
  }

  It 're-signs with a higher CRL number, honors -CrlValidityDays, and publishes CRL and certificate' {
    $r = Invoke-PkiIssuingCrlRenewal @script:Common -CopyToStaging -Publish -PublishPath $script:RPublish -CrlValidityDays 7 -Confirm:$false
    $r.Status | Should -Be 'Renewed'
    $r.PreviousCrlNumberHex | Should -Be $script:FirstNumber
    $r.Checks.NumberIncremented | Should -BeTrue
    ([datetime]$r.NextUpdate - [datetime]$r.ThisUpdate).TotalDays | Should -BeGreaterThan 6
    ([datetime]$r.NextUpdate - [datetime]$r.ThisUpdate).TotalDays | Should -BeLessThan 8
    Test-Path -LiteralPath (Join-Path $script:RPublish 'pki\testorg\issuing-r9-1.crl') | Should -BeTrue
    Test-Path -LiteralPath (Join-Path $script:RPublish 'pki\testorg\issuing-r9-1.crt') | Should -BeTrue
    $r.Checks.Published | Should -BeTrue
  }

  It 'writes one evidence file per live run, each passing' {
    $files = @(Get-ChildItem -LiteralPath $script:REvidence -Filter 'PkiIssuingCrlRenewal-*.json')
    $files.Count | Should -BeGreaterOrEqual 1
    foreach ($f in $files) { (Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json).Passed | Should -BeTrue }
  }

  It 'does not sign a CA that is not ready, and keeps the current CRL' {
    Mock -ModuleName $script:ModuleName Get-SecretATAP { 'not-the-passphrase' }
    $before = (Get-FileHash -LiteralPath $script:Crl).Hash
    $r = Invoke-PkiIssuingCrlRenewal @script:Common -Confirm:$false
    $r.Status | Should -Be 'Failed'
    $r.ReadinessFailures | Should -Contain 'KeyDecrypts'
    (Get-FileHash -LiteralPath $script:Crl).Hash | Should -Be $before
  }

  It 'refuses publication options without -Publish' {
    { Invoke-PkiIssuingCrlRenewal @script:Common -PublishPath $script:RPublish -WhatIf } | Should -Throw '*need -Publish*'
  }

  It 'renews the issuing CA and a store-key CA in one run with -StoreCa, the store CA falling back to -CrlValidityDays' {
    Register-StoreCaMock
    $storeCa = New-TestStoreCa -Name 'Combined Device CA'
    try {
      $script:StoreCaByThumbprint[$storeCa.Thumbprint] = $storeCa
      $entry = @{ OrganizationToken = 'testorg'; CaFileStem = 'device-combined-r9-1'; Thumbprint = $storeCa.Thumbprint }
      $r = @(Invoke-PkiIssuingCrlRenewal @script:Common -StoreCa $entry -CrlValidityDays 7 -Confirm:$false)
      $r.Count | Should -Be 2
      ($r | Where-Object Kind -EQ 'Issuing').Status | Should -Be 'Renewed'
      $store = $r | Where-Object Kind -EQ 'StoreCa'
      $store.Status | Should -Be 'Renewed'
      $store.CrlPath | Should -Be (Join-Path $script:R.CaBase 'testorg\device-combined-r9-1\crl\device-combined-r9-1.crl')
      ([datetime]$store.NextUpdate - [datetime]$store.ThisUpdate).TotalDays | Should -BeGreaterThan 6
      ([datetime]$store.NextUpdate - [datetime]$store.ThisUpdate).TotalDays | Should -BeLessThan 8
      Should -Invoke -ModuleName $script:ModuleName New-PkiStoreCaCertificateRevocationList -Times 1 -Exactly -ParameterFilter { $CrlValidityDays -eq 7 }
    } finally { $storeCa.Dispose() }
  }
}

Describe 'Temporary-file cleanup ignores -WhatIf and -Confirm (0.1.14)' -Tag 'Unit' {
  It 'gives every Remove-Item in the shipped functions -WhatIf:$false and -Confirm:$false, except the CRL cache purge itself' {
    $offenders = foreach ($file in Get-ChildItem -LiteralPath (Join-Path $script:ModuleRoot 'public'), (Join-Path $script:ModuleRoot 'private') -Filter '*.ps1') {
      $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
      $calls = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Remove-Item' }, $true)
      foreach ($call in $calls) {
        $text = $call.Extent.Text
        # Clear-PkiCrlCache deletes the cached CRL files on purpose; that deletion must honor -WhatIf.
        if ($file.Name -eq 'Clear-PkiCrlCache.ps1' -and $text -match '\$file\.FullName') { continue }
        if ($text -notmatch '-WhatIf:\$false' -or $text -notmatch '-Confirm:\$false') { "$($file.Name):$($call.Extent.StartLineNumber) $text" }
      }
    }
    $offenders | Should -BeNullOrEmpty
  }

  Context 'behavior' -Skip:$script:openSslMissing {
    BeforeAll {
      $script:SavedTmp = $env:TMP; $script:SavedTemp = $env:TEMP
      $script:CaTemp = Join-Path $TestDrive 'cleanup-temp'
      $script:CleanupCa = New-TestStoreCa -Name 'Cleanup Device CA'
      $script:StoreCaByThumbprint[$script:CleanupCa.Thumbprint] = $script:CleanupCa
      $script:CBase = Join-Path $TestDrive 'cleanup'
      $script:CStaging = Join-Path $script:CBase 'staging'
      $null = New-Item -ItemType Directory -Path $script:CStaging -Force
      $script:CState = Join-Path $script:CBase 'ca\consulting\device-cleanup-r9-1'
      $script:CCrl = & $script:RealStoreCrl -IssuerCertificate $script:CleanupCa -CaFileStem 'device-cleanup-r9-1' -StatePath $script:CState -Confirm:$false
    }

    AfterAll {
      $env:TMP = $script:SavedTmp; $env:TEMP = $script:SavedTemp
      if ($script:CleanupCa) { $script:CleanupCa.Dispose() }
    }

    BeforeEach {
      # An empty, private temp folder: anything left in it after the call is a leak.
      if (Test-Path -LiteralPath $script:CaTemp) { Remove-Item -LiteralPath $script:CaTemp -Recurse -Force }
      $null = New-Item -ItemType Directory -Path $script:CaTemp -Force
      $env:TMP = $script:CaTemp; $env:TEMP = $script:CaTemp
      Mock -ModuleName $script:ModuleName Resolve-PkiSetting { $null }
      Register-StoreCaMock
    }

    AfterEach {
      $env:TMP = $script:SavedTmp; $env:TEMP = $script:SavedTemp
    }

    It 'Test-PkiCertificateRevocationList leaves no temporary CA file when a module caller runs under -WhatIf' {
      [System.IO.Path]::GetTempPath().TrimEnd('\') | Should -Be $script:CaTemp
      # Preference variables do not cross into a module from the test script, so set -WhatIf inside the
      # module's scope, as a module function invoked with -WhatIf does.
      $result = & (Get-Module $script:ModuleName) {
        param($Crl, $Ca) $WhatIfPreference = $true; Test-PkiCertificateRevocationList -CrlPath $Crl -CaCertificatePath $Ca
      } $script:CCrl.CrlPath $script:CCrl.CaCertificatePath
      $result.IsValid | Should -BeTrue
      @(Get-ChildItem -LiteralPath $script:CaTemp -Force).Name | Should -BeNullOrEmpty
    }

    It 'Invoke-PkiIssuingCrlRenewal -StoreCaOnly -WhatIf reads the current CRL and leaves no temporary file' {
      $entry = @{ OrganizationToken = 'consulting'; CaFileStem = 'device-cleanup-r9-1'; Thumbprint = $script:CleanupCa.Thumbprint }
      $r = Invoke-PkiIssuingCrlRenewal -CaBasePath (Join-Path $script:CBase 'ca') -PublicStagingPath $script:CStaging -EvidencePath (Join-Path $script:CBase 'evidence') `
        -StoreCaOnly -StoreCa $entry -WhatIf
      $r.Status | Should -Be 'WouldSign'
      $r.PreviousCrlNumberHex | Should -Be '1000'
      @(Get-ChildItem -LiteralPath $script:CaTemp -Force).Name | Should -BeNullOrEmpty
    }
  }
}

Describe 'Invoke-PkiIssuingCrlRenewal store-key CAs (0.1.13)' -Tag 'Unit' -Skip:$script:openSslMissing {
  BeforeAll {
    $script:S = Join-Path $TestDrive 'store'
    $script:SCaBase = Join-Path $script:S 'ca'
    $script:SStaging = Join-Path $script:S 'staging'
    $script:SPublish = Join-Path $script:S 'publish'
    $script:SEvidence = Join-Path $script:S 'evidence'
    $null = New-Item -ItemType Directory -Path $script:SCaBase, (Join-Path $script:SStaging 'consulting'), $script:SPublish -Force
    $script:DeviceCa = New-TestStoreCa -Name 'Device Issuing CA R9-Production'
    $script:StoreCaByThumbprint[$script:DeviceCa.Thumbprint] = $script:DeviceCa
    $script:Entry = [PSCustomObject]@{ OrganizationToken = 'consulting'; CaFileStem = 'device-production-r9-1'; Thumbprint = $script:DeviceCa.Thumbprint }
    $script:SCommon = @{ CaBasePath = $script:SCaBase; PublicStagingPath = $script:SStaging; EvidencePath = $script:SEvidence; StoreCaOnly = $true; StoreCa = $script:Entry }
    $script:SState = Join-Path $script:SCaBase 'consulting\device-production-r9-1'
    $script:SCrl = Join-Path $script:SState 'crl\device-production-r9-1.crl'
  }

  AfterAll {
    if ($script:DeviceCa) { $script:DeviceCa.Dispose() }
  }

  BeforeEach {
    Mock -ModuleName $script:ModuleName Resolve-PkiSetting { $null }
    Mock -ModuleName $script:ModuleName Test-PkiIssuingCaReadiness { throw 'The issuing CAs must not be touched with -StoreCaOnly.' }
    Register-StoreCaMock
  }

  It 'signs nothing and writes no evidence under -WhatIf' {
    $r = Invoke-PkiIssuingCrlRenewal @script:SCommon -WhatIf
    $r.Kind | Should -Be 'StoreCa'
    $r.Status | Should -Be 'WouldSign'
    $r.Thumbprint | Should -Be $script:DeviceCa.Thumbprint
    $r.ReadinessFailures | Should -Contain 'No CRL yet.'
    Test-Path -LiteralPath $script:SState | Should -BeFalse
    Test-Path -LiteralPath $script:SEvidence | Should -BeFalse
    Should -Invoke -ModuleName $script:ModuleName New-PkiStoreCaCertificateRevocationList -Times 0 -Exactly
    Should -Invoke -ModuleName $script:ModuleName Test-PkiIssuingCaReadiness -Times 0 -Exactly
  }

  It 'signs with the store key, verifies, stages and publishes, honoring -StoreCaCrlValidityDays' {
    $r = Invoke-PkiIssuingCrlRenewal @script:SCommon -StoreCaCrlValidityDays 7 -CopyToStaging -Publish -PublishPath $script:SPublish -Confirm:$false
    $r.Status | Should -Be 'Renewed'
    $r.Failures | Should -BeNullOrEmpty
    $r.CrlNumberHex | Should -Be '1000'
    $r.Checks.ModuleCheckValid | Should -BeTrue
    $r.Checks.Der | Should -BeTrue
    $r.Checks.OpenSslVerifies | Should -BeTrue
    $r.Checks.ValidityAsRequested | Should -BeTrue
    $r.Checks.StagedCopyMatches | Should -BeTrue
    $r.Checks.Published | Should -BeTrue
    $r.RevokedCount | Should -Be 0
    ([datetime]$r.NextUpdate - [datetime]$r.ThisUpdate).TotalDays | Should -BeLessThan 8
    (Get-FileHash -LiteralPath (Join-Path $script:SStaging 'consulting\device-production-r9-1.crl')).Hash | Should -Be $r.CrlSha256
    (Get-FileHash -LiteralPath (Join-Path $script:SPublish 'pki\consulting\device-production-r9-1.crl')).Hash | Should -Be $r.CrlSha256
    Test-Path -LiteralPath (Join-Path $script:SPublish 'pki\consulting\device-production-r9-1.crt') | Should -BeTrue
    Should -Invoke -ModuleName $script:ModuleName New-PkiStoreCaCertificateRevocationList -Times 1 -Exactly -ParameterFilter {
      $CaThumbprint -eq $script:DeviceCa.Thumbprint -and $StatePath -eq $script:SState -and $CrlValidityDays -eq 7
    }
  }

  It 're-signs with a higher CRL number and records the previous one' {
    $r = Invoke-PkiIssuingCrlRenewal @script:SCommon -CopyToStaging -Confirm:$false
    $r.Status | Should -Be 'Renewed'
    $r.PreviousCrlNumberHex | Should -Be '1000'
    $r.CrlNumberHex | Should -Be '1001'
    $r.Checks.NumberIncremented | Should -BeTrue
    (Get-Content -LiteralPath (Join-Path $script:SState 'crlnumber') -Raw).Trim() | Should -Be '4097'
  }

  It 'defaults the store CA validity to 30 days when no validity and no setting is given' {
    $r = Invoke-PkiIssuingCrlRenewal @script:SCommon -Confirm:$false
    $r.Status | Should -Be 'Renewed'
    ([datetime]$r.NextUpdate - [datetime]$r.ThisUpdate).TotalDays | Should -BeGreaterThan 29
    ([datetime]$r.NextUpdate - [datetime]$r.ThisUpdate).TotalDays | Should -BeLessThan 31
  }

  It 'writes evidence marking the store-key run, each live run passing' {
    $files = @(Get-ChildItem -LiteralPath $script:SEvidence -Filter 'PkiIssuingCrlRenewal-*.json')
    $files.Count | Should -BeGreaterOrEqual 1
    foreach ($f in $files) {
      $json = Get-Content -LiteralPath $f.FullName -Raw | ConvertFrom-Json
      $json.Passed | Should -BeTrue
      $json.StoreCaOnly | Should -BeTrue
      $json.Results[0].Kind | Should -Be 'StoreCa'
    }
  }

  It 'refuses to replace a staged CRL with a higher CRL number (rollback protection)' {
    $higherState = Join-Path $script:S 'higher-state'
    Copy-Item -LiteralPath $script:SState -Destination $higherState -Recurse
    Set-Content -LiteralPath (Join-Path $higherState 'crlnumber') -Value '9000' -NoNewline
    $higher = & $script:RealStoreCrl -IssuerCertificate $script:DeviceCa -CaFileStem 'device-production-r9-1' -StatePath $higherState -Confirm:$false
    $higher.IsValid | Should -BeTrue
    Copy-Item -LiteralPath $higher.CrlPath -Destination (Join-Path $script:SStaging 'consulting\device-production-r9-1.crl') -Force
    $r = Invoke-PkiIssuingCrlRenewal @script:SCommon -CopyToStaging -Confirm:$false
    $r.Status | Should -Be 'Failed'
    ($r.Failures -join ' ') | Should -Match 'Refusing to replace'
    (Get-FileHash -LiteralPath (Join-Path $script:SStaging 'consulting\device-production-r9-1.crl')).Hash | Should -Be (Get-FileHash -LiteralPath $higher.CrlPath).Hash
  }

  It 'keeps renewing the other store CAs when one fails' {
    $missing = [PSCustomObject]@{ OrganizationToken = 'consulting'; CaFileStem = 'device-missing-r9-1'; Thumbprint = ('AB' * 20) }
    $r = @(Invoke-PkiIssuingCrlRenewal -CaBasePath $script:SCaBase -PublicStagingPath $script:SStaging -EvidencePath (Join-Path $script:S 'evidence-mixed') `
        -StoreCaOnly -StoreCa $missing, $script:Entry -Confirm:$false)
    $r.Count | Should -Be 2
    ($r | Where-Object CaFileStem -EQ 'device-missing-r9-1').Status | Should -Be 'Failed'
    (($r | Where-Object CaFileStem -EQ 'device-missing-r9-1').Failures -join ' ') | Should -Match 'not in LocalMachine'
    ($r | Where-Object CaFileStem -EQ 'device-production-r9-1').Status | Should -Be 'Renewed'
    $json = Get-ChildItem -LiteralPath (Join-Path $script:S 'evidence-mixed') -Filter 'PkiIssuingCrlRenewal-*.json' | Get-Content -Raw | ConvertFrom-Json
    $json.Passed | Should -BeFalse
  }

  It 'reads the store CAs from Pki.StoreCas when -StoreCa is not given' {
    Mock -ModuleName $script:ModuleName Resolve-PkiSetting -ParameterFilter { $Member -eq 'StoreCas' } { @(@{ OrganizationToken = 'consulting'; CaFileStem = 'device-production-r9-1'; Thumbprint = $script:DeviceCa.Thumbprint }) }
    $r = Invoke-PkiIssuingCrlRenewal -CaBasePath $script:SCaBase -PublicStagingPath $script:SStaging -EvidencePath $script:SEvidence -StoreCaOnly -WhatIf
    $r.Status | Should -Be 'WouldSign'
    $r.CaFileStem | Should -Be 'device-production-r9-1'
  }

  It 'refuses <Case>' -ForEach @(
    @{ Case = 'an empty Pki.StoreCas'; Splat = @{ StoreCaOnly = $true }; Message = '*Pki.StoreCas is empty*' }
    @{ Case = 'a malformed thumbprint'; Splat = @{ StoreCaOnly = $true; StoreCa = @{ OrganizationToken = 'consulting'; CaFileStem = 'device-x-r9-1'; Thumbprint = 'ABC' } }; Message = '*40-hex Thumbprint*' }
    @{ Case = 'an uppercase file stem'; Splat = @{ StoreCaOnly = $true; StoreCa = @{ OrganizationToken = 'consulting'; CaFileStem = 'Device-X'; Thumbprint = ('AB' * 20) } }; Message = '*lowercase tokens*' }
    @{ Case = '-StoreCaCrlValidityDays without a store-key option'; Splat = @{ StoreCaCrlValidityDays = 7; Organization = @{ Token = 'x' } }; Message = '*needs -IncludeStoreCa*' }
    @{ Case = '-StoreCaOnly with -Organization'; Splat = @{ StoreCaOnly = $true; Organization = @{ Token = 'x' } }; Message = '*do not also pass -Organization*' }
  ) {
    { Invoke-PkiIssuingCrlRenewal -CaBasePath $script:SCaBase -PublicStagingPath $script:SStaging -EvidencePath $script:SEvidence @Splat -WhatIf } | Should -Throw $Message
  }
}

Describe 'Test-PkiCrlServer' -Tag 'Unit' {
  BeforeAll {
    $script:SPublish = Join-Path $TestDrive 'server-publish'
    foreach ($org in 'alpha', 'beta') {
      $folder = Join-Path $script:SPublish "pki\$org"
      $null = New-Item -ItemType Directory -Path $folder -Force
      [System.IO.File]::WriteAllBytes((Join-Path $folder 'issuing-r9-1.crl'), [byte[]](1..50))
      [System.IO.File]::WriteAllBytes((Join-Path $folder 'issuing-r9-1.crt'), [byte[]](60..120))
    }
    # A fake server that behaves like Start-PkiCrlServer, keyed by method and path.
    $script:FakeServer = {
      param($Method, $Path)
      $match = [regex]::Match($Path, '^/pki/([a-z0-9-]+)/([a-z0-9-]+)\.(crl|crt)$')
      if ($Method -eq 'POST') { return [PSCustomObject]@{ Status = 405; Headers = @{}; Body = [byte[]]@() } }
      if ($Path -match '\.\.' -or -not $match.Success) { return [PSCustomObject]@{ Status = 404; Headers = @{}; Body = [byte[]]@() } }
      $file = Join-Path $script:SPublish "pki\$($match.Groups[1].Value)\$($match.Groups[2].Value).$($match.Groups[3].Value)"
      if (-not (Test-Path -LiteralPath $file)) { return [PSCustomObject]@{ Status = 404; Headers = @{}; Body = [byte[]]@() } }
      $type = if ($match.Groups[3].Value -eq 'crl') { 'application/pkix-crl' } else { 'application/pkix-cert' }
      $body = if ($Method -eq 'HEAD') { [byte[]]@() } else { [System.IO.File]::ReadAllBytes($file) }
      [PSCustomObject]@{ Status = 200; Headers = @{ 'content-type' = $type }; Body = $body }
    }
  }

  It 'passes when every file is served byte for byte and the negatives are refused' {
    Mock -ModuleName $script:ModuleName Invoke-PkiRawHttpRequest { & $script:FakeServer $Method $Path }
    $r = Test-PkiCrlServer -HostName 'crl.test' -Port 8080 -PublishPath $script:SPublish
    $r.Passed | Should -BeTrue
    $r.Files | Should -HaveCount 4
    $r.Negative | Should -HaveCount 7
    ($r.Negative | Where-Object Case -EQ 'DotDot').Path | Should -Be '/pki/alpha/../beta/issuing-r9-1.crl'
  }

  It 'fails a file whose served bytes differ' {
    Mock -ModuleName $script:ModuleName Invoke-PkiRawHttpRequest {
      $reply = & $script:FakeServer $Method $Path
      if ($Path -eq '/pki/beta/issuing-r9-1.crt') { $reply.Body = [byte[]](1, 2, 3) }
      $reply
    }
    $r = Test-PkiCrlServer -HostName 'crl.test' -Port 8080 -PublishPath $script:SPublish -SkipNegativeTests
    $r.Passed | Should -BeFalse
    $r.Failures | Should -HaveCount 1
    $r.Failures[0] | Should -BeLike 'GET /pki/beta/issuing-r9-1.crt*'
    $r.Negative | Should -HaveCount 0
  }

  It 'fails a wrong content type and a negative case the server accepts' {
    Mock -ModuleName $script:ModuleName Invoke-PkiRawHttpRequest {
      if ($Method -eq 'POST') { return [PSCustomObject]@{ Status = 200; Headers = @{}; Body = [byte[]]@() } }
      $reply = & $script:FakeServer $Method $Path
      if ($Path -like '*.crl') { $reply.Headers['content-type'] = 'application/octet-stream' }
      $reply
    }
    $r = Test-PkiCrlServer -HostName 'crl.test' -Port 8080 -PublishPath $script:SPublish -Target @{ OrganizationToken = 'alpha'; CaFileStem = 'issuing-r9-1' }
    $r.Files | Should -HaveCount 2
    $r.Failures | Should -Contain 'POST returned 200, expected 405'
    @($r.Failures | Where-Object { $_ -like 'GET /pki/alpha/issuing-r9-1.crl*' }).Count | Should -Be 1
  }

  It 'records a connection error as a failure instead of throwing' {
    Mock -ModuleName $script:ModuleName Invoke-PkiRawHttpRequest { throw 'No connection' }
    $r = Test-PkiCrlServer -HostName 'crl.test' -Port 8080 -PublishPath $script:SPublish
    $r.Passed | Should -BeFalse
    $r.Failures.Count | Should -Be 11
  }

  It 'throws when there is nothing to check' {
    $empty = Join-Path $TestDrive 'server-empty'
    $null = New-Item -ItemType Directory -Path $empty -Force
    { Test-PkiCrlServer -HostName 'crl.test' -Port 8080 -PublishPath $empty } | Should -Throw '*Nothing to check*'
  }

  It 'writes a JSON evidence file when -EvidencePath is given' {
    Mock -ModuleName $script:ModuleName Invoke-PkiRawHttpRequest { & $script:FakeServer $Method $Path }
    $evidence = Join-Path $TestDrive 'server-evidence'
    $null = Test-PkiCrlServer -HostName 'crl.test' -Port 8080 -PublishPath $script:SPublish -EvidencePath $evidence
    Get-ChildItem -LiteralPath $evidence -Filter 'PkiCrlServer-*.json' | Should -HaveCount 1
  }
}

Describe 'Invoke-PkiRawHttpRequest' -Tag 'Unit' {
  It 'parses status, headers and a chunked body from a raw socket reply' {
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    try {
      $port = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
      $server = Start-ThreadJob -ArgumentList $listener -ScriptBlock {
        param($Listener)
        $client = $Listener.AcceptTcpClient()
        try {
          $stream = $client.GetStream()
          $reader = [System.IO.StreamReader]::new($stream, [System.Text.Encoding]::ASCII, $false, 1024, $true)
          while (($line = $reader.ReadLine()) -ne '') { }
          $reply = [System.Text.Encoding]::ASCII.GetBytes("HTTP/1.1 404 Not Found`r`nContent-Type: text/plain`r`nTransfer-Encoding: chunked`r`n`r`n5`r`nhello`r`n6`r`n world`r`n0`r`n`r`n")
          $stream.Write($reply, 0, $reply.Length)
          $stream.Flush()
        } finally { $client.Dispose() }
      }
      $r = InModuleScope $script:ModuleName -Parameters @{ Port = $port } {
        param($Port)
        Invoke-PkiRawHttpRequest -HostName '127.0.0.1' -Port $Port -Method GET -Path '/pki/x/y.crl' -TimeoutMilliseconds 5000
      }
      $null = Wait-Job -Job $server -Timeout 10
      $r.Status | Should -Be 404
      $r.Headers['content-type'] | Should -Be 'text/plain'
      [System.Text.Encoding]::ASCII.GetString($r.Body) | Should -Be 'hello world'
    } finally {
      $listener.Stop()
      if ($server) { Remove-Job -Job $server -Force -ErrorAction SilentlyContinue }
    }
  }
}

Describe 'Test-PkiCrlServerBootStart' -Tag 'Unit' {
  BeforeAll {
    $script:Boot = [datetime]'2026-12-10T06:00:00'
    function script:New-LogonEvent {
      param([string] $User, [string] $Domain, [int] $Type, [datetime] $Time)
      $properties = @(0..8 | ForEach-Object { [PSCustomObject]@{ Value = $null } })
      $properties[5].Value = $User; $properties[6].Value = $Domain; $properties[8].Value = $Type
      [PSCustomObject]@{ TimeCreated = $Time; Properties = $properties }
    }
  }

  BeforeEach {
    Mock -ModuleName $script:ModuleName Get-CimInstance { [PSCustomObject]@{ LastBootUpTime = $script:Boot } }
    Mock -ModuleName $script:ModuleName Get-ScheduledTask { [PSCustomObject]@{ State = 'Running'; Principal = [PSCustomObject]@{ UserId = 'UTAT022\SvcPkiCrlServer' } } }
    Mock -ModuleName $script:ModuleName Get-ScheduledTaskInfo { [PSCustomObject]@{ LastTaskResult = 267009 } }
    Mock -ModuleName $script:ModuleName Get-WinEvent -ParameterFilter { $FilterHashtable.LogName -eq 'Application' } { [PSCustomObject]@{ TimeCreated = $script:Boot.AddSeconds(40) } }
  }

  It 'passes when the task account logged on at boot before the first user logon' {
    Mock -ModuleName $script:ModuleName Get-WinEvent -ParameterFilter { $FilterHashtable.LogName -eq 'Security' } {
      New-LogonEvent -User 'UMFD-0' -Domain 'Font Driver Host' -Type 2 -Time $script:Boot.AddSeconds(5)
      New-LogonEvent -User 'SvcPkiCrlServer' -Domain 'UTAT022' -Type 4 -Time $script:Boot.AddSeconds(30)
      New-LogonEvent -User 'whertzing' -Domain 'UTAT022' -Type 2 -Time $script:Boot.AddMinutes(3)
    }
    $r = Test-PkiCrlServerBootStart
    $r.Passed | Should -BeTrue
    $r.StartedBeforeLogon | Should -BeTrue
    $r.FirstUser | Should -Be 'UTAT022\whertzing'
  }

  It 'fails when a user logged on before the task account' {
    Mock -ModuleName $script:ModuleName Get-WinEvent -ParameterFilter { $FilterHashtable.LogName -eq 'Security' } {
      New-LogonEvent -User 'whertzing' -Domain 'UTAT022' -Type 2 -Time $script:Boot.AddSeconds(10)
      New-LogonEvent -User 'SvcPkiCrlServer' -Domain 'UTAT022' -Type 4 -Time $script:Boot.AddSeconds(30)
    }
    $r = Test-PkiCrlServerBootStart
    $r.Passed | Should -BeFalse
    $r.Failures | Should -Contain "The task account's boot logon is not before the first user logon."
  }

  It 'fails when there is no listening event, no task logon and the task is not running' {
    Mock -ModuleName $script:ModuleName Get-ScheduledTask { [PSCustomObject]@{ State = 'Ready'; Principal = [PSCustomObject]@{ UserId = 'SvcPkiCrlServer' } } }
    Mock -ModuleName $script:ModuleName Get-WinEvent -ParameterFilter { $FilterHashtable.LogName -in 'Application', 'Security' } { }
    $r = Test-PkiCrlServerBootStart
    $r.Passed | Should -BeFalse
    $r.Failures | Should -HaveCount 3
  }
}

Describe 'Invoke-PkiRootRestoreRehearsal' -Tag 'Unit' -Skip:$script:openSslMissing {
  BeforeAll {
    $script:T = New-TestHierarchy -Base (Join-Path $TestDrive 'restore') -Token 'testorg'
    $script:Source = Join-Path $TestDrive 'restore-copy\ATAP-PKI'
    $null = New-Item -ItemType Directory -Path (Split-Path $script:Source) -Force
    Copy-Item -LiteralPath $script:T.RootTree -Destination $script:Source -Recurse
    $script:Manifest = New-TestManifest -Tree $script:Source -Token 'testorg' -Path (Join-Path $TestDrive 'restore-manifest.json')
    $script:Roots = @(@{ Org = 'testorg'; Stem = 'root-r9'; PassPhraseSecretName = 'PKI.Test.Root' })
    $script:RsWork = Join-Path $TestDrive 'restore-work'
    $script:RsEvidence = Join-Path $TestDrive 'restore-evidence'
    $null = New-Item -ItemType Directory -Path $script:RsWork -Force
    $script:RsCommon = @{ ManifestPath = $script:Manifest; Root = $script:Roots; WorkingDirectory = $script:RsWork; EvidencePath = $script:RsEvidence; Confirm = $false }
  }

  BeforeEach {
    Mock -ModuleName $script:ModuleName Get-SecretATAP { $script:Passphrase }
  }

  It 'proves every root from a folder copy, destroys the working area and writes evidence' {
    $r = Invoke-PkiRootRestoreRehearsal -SourcePath $script:Source @script:RsCommon
    $r.Failures | Should -BeNullOrEmpty
    $r.AllChecksPassed | Should -BeTrue
    $r.Roots[0].ThumbprintMatches | Should -BeTrue
    $r.Roots[0].KeyMatchesCertificate | Should -BeTrue
    $r.Roots[0].CrlVerifies | Should -BeTrue
    $r.Roots[0].IssuedVerified | Should -Be 1
    $r.Roots[0].ThrowawaySigned | Should -BeTrue
    $r.WorkingAreaDestroyed | Should -BeTrue
    @(Get-ChildItem -LiteralPath $script:RsWork -Force).Count | Should -Be 0
    Get-ChildItem -LiteralPath $script:RsEvidence -Filter 'PkiRootRestoreRehearsal-Folder-*.json' | Should -Not -BeNullOrEmpty
  }

  It 'never changes the source copy' {
    $before = @(Get-ChildItem -LiteralPath $script:Source -Recurse -File | ForEach-Object { (Get-FileHash -LiteralPath $_.FullName).Hash })
    $null = Invoke-PkiRootRestoreRehearsal -SourcePath $script:Source @script:RsCommon
    @(Get-ChildItem -LiteralPath $script:Source -Recurse -File | ForEach-Object { (Get-FileHash -LiteralPath $_.FullName).Hash }) | Should -Be $before
  }

  It 'reports a changed, a missing and an unexpected file' {
    $bad = Join-Path $TestDrive 'restore-bad\ATAP-PKI'
    $null = New-Item -ItemType Directory -Path (Split-Path $bad) -Force
    Copy-Item -LiteralPath $script:Source -Destination $bad -Recurse
    Add-Content -LiteralPath (Join-Path $bad 'testorg\root-r9\index.txt') -Value 'tampered'
    Remove-Item -LiteralPath (Join-Path $bad 'testorg\root-r9\serial') -Force
    Set-Content -LiteralPath (Join-Path $bad 'extra.txt') -Value 'x'
    $r = Invoke-PkiRootRestoreRehearsal -SourcePath $bad @script:RsCommon
    $r.AllChecksPassed | Should -BeFalse
    $r.Failures | Should -Contain 'Hash differs: testorg\root-r9\index.txt'
    $r.Failures | Should -Contain 'Missing file: testorg\root-r9\serial'
    $r.Failures | Should -Contain 'Unexpected file: extra.txt'
  }

  It 'fails the key check with the wrong passphrase and still destroys the working area' {
    Mock -ModuleName $script:ModuleName Get-SecretATAP { 'not-the-passphrase' }
    $r = Invoke-PkiRootRestoreRehearsal -SourcePath $script:Source @script:RsCommon
    $r.AllChecksPassed | Should -BeFalse
    $r.Roots[0].KeyMatchesCertificate | Should -BeFalse
    $r.WorkingAreaDestroyed | Should -BeTrue
    ($r | ConvertTo-Json -Depth 5) | Should -Not -Match 'not-the-passphrase'
  }

  It 'fails when the manifest thumbprint differs' {
    $m = Get-Content -LiteralPath $script:Manifest -Raw | ConvertFrom-Json
    $m.Certificates[0].Thumbprint = '0' * 40
    $wrong = Join-Path $TestDrive 'restore-manifest-wrong.json'
    $m | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $wrong
    $parameters = $script:RsCommon.Clone(); $parameters.ManifestPath = $wrong
    $r = Invoke-PkiRootRestoreRehearsal -SourcePath $script:Source @parameters
    $r.Failures | Should -Contain 'testorg-root-r9: thumbprint differs from the manifest'
  }

  It 'refuses a root the manifest does not list' {
    $parameters = $script:RsCommon.Clone(); $parameters.Root = @(@{ Org = 'other'; Stem = 'root-r9'; PassPhraseSecretName = 'x' })
    { Invoke-PkiRootRestoreRehearsal -SourcePath $script:Source @parameters } | Should -Throw '*no certificate*'
  }

  It 'does nothing under -WhatIf' {
    $evidence = Join-Path $TestDrive 'restore-whatif-evidence'
    $parameters = $script:RsCommon.Clone(); $parameters.EvidencePath = $evidence; $parameters.Remove('Confirm')
    $r = Invoke-PkiRootRestoreRehearsal -SourcePath $script:Source @parameters -WhatIf
    $r | Should -BeNullOrEmpty
    Test-Path -LiteralPath $evidence | Should -BeFalse
    @(Get-ChildItem -LiteralPath $script:RsWork -Force).Count | Should -Be 0
  }

  It 'restores from a wrapped 7-Zip archive' -Skip:$script:sevenZipMissing {
    $archive = Join-Path $TestDrive 'restore-wrapped.7z'
    $wrap = 'synthetic-wrap-passphrase'
    Push-Location (Split-Path $script:Source)
    try { $null = & (Get-Command 7z -CommandType Application | Select-Object -First 1).Source a "-p$wrap" -mhe=on $archive 'ATAP-PKI' 2>&1 } finally { Pop-Location }
    $r = Invoke-PkiRootRestoreRehearsal -ArchivePath $archive -WrapPassphrase (ConvertTo-SecureString $wrap -AsPlainText -Force) @script:RsCommon
    $r.Failures | Should -BeNullOrEmpty
    $r.AllChecksPassed | Should -BeTrue
    $r.ArchiveSha256 | Should -Be (Get-FileHash -LiteralPath $archive).Hash
  }
}
