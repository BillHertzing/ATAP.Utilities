#Requires -Version 7.0
# Pester 6.2+ tests for revocation, CRL generation, CRL checks, publication and the CRL cache flush
# (design tests T-5, T-6, T-7 and the -WhatIf part of T-17). Every CA is disposable, made under
# TestDrive with a synthetic passphrase. No certificate store, registry, network or secret store is
# touched: remoting and the flush script block are mocked.

BeforeDiscovery {
  $script:openSslMissing = $null -eq (Get-Command -Name 'openssl' -CommandType Application -ErrorAction SilentlyContinue)
}

BeforeAll {
  $script:ModuleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  $script:ModuleName = 'ATAP.Utilities.Security.PKI.PowerShell'
  Import-Module (Join-Path $script:ModuleRoot "$script:ModuleName.psd1") -Force -ErrorAction Stop -DisableNameChecking
  $script:OpenSsl = (Get-Command -Name 'openssl' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source

  function script:Invoke-TestOpenSsl {
    param([Parameter(Mandatory)] [string[]] $ArgumentList)
    $output = @(& $script:OpenSsl @ArgumentList 2>&1 | ForEach-Object { [string]$_ })
    [PSCustomObject]@{ ExitCode = $LASTEXITCODE; Output = $output; Text = ($output -join "`n") }
  }

  # Builds a disposable root -> issuing hierarchy in $Directory and returns its paths.
  function script:New-TestHierarchy {
    param([Parameter(Mandatory)] [string] $Directory, [Parameter(Mandatory)] [string] $Token)
    $pass = Join-Path $Directory 'pass.txt'
    $null = New-Item -ItemType Directory -Path $Directory -Force
    [System.IO.File]::WriteAllText($pass, "synthetic-test-passphrase`n")
    $rootDir = Join-Path $Directory 'root'
    $issuingDir = Join-Path $Directory 'issuing'
    $rootConfig = New-PkiCaConfiguration -Role Root -OrganizationToken $Token -CaFileStem 'root-r9' -CaDirectory $rootDir `
      -CaCertificatePath (Join-Path $rootDir 'root-r9.crt') -CaPrivateKeyPath (Join-Path $rootDir 'root-r9.key.pem') `
      -CrlValidityDays 365 -Alias 'atap-pki' -Port 80 -Confirm:$false
    $issuingConfig = New-PkiCaConfiguration -Role Issuing -OrganizationToken $Token -CaFileStem 'issuing-r9-1' -CaDirectory $issuingDir `
      -CaCertificatePath (Join-Path $issuingDir 'issuing-r9-1.crt') -CaPrivateKeyPath (Join-Path $issuingDir 'issuing-r9-1.key.pem') `
      -CrlValidityDays 30 -Alias 'atap-pki' -Port 80 -Confirm:$false
    $null = New-EncryptedPrivateKey -EncryptedPrivateKeyPath (Join-Path $rootDir 'root-r9.key.pem') -EncryptionKeyPassPhrasePath $pass -Confirm:$false
    $rootCertificate = (New-CACertificate -DistinguishedNameHash (New-DistinguishedNameHash -CN "Test Root CA R9 $Token" -O 'Test Org' -C 'US') `
        -EncryptedPrivateKeyPath (Join-Path $rootDir 'root-r9.key.pem') -EncryptionKeyPassPhrasePath $pass -ValidityPeriod 15 -ValidityPeriodUnits years `
        -CertificatePath (Join-Path $rootDir 'root-r9.crt') -CertificateRequestConfigPath $rootConfig.ConfigurationPath -ExtensionProfile v3_root -Confirm:$false).FullName
    $request = New-PkiIssuingCARequest -DistinguishedNameHash (New-DistinguishedNameHash -CN "Test Issuing CA R9-1 $Token" -O 'Test Org' -C 'US') `
      -EncryptedPrivateKeyPath (Join-Path $issuingDir 'issuing-r9-1.key.pem') -CertificateRequestPath (Join-Path $issuingDir 'issuing-r9-1.csr') `
      -EncryptionKeyPassPhrasePath $pass -Confirm:$false
    $issuing = New-PkiSubordinateCACertificate -CertificateRequestPath $request.CertificateRequestPath -RootConfigurationPath $rootConfig.ConfigurationPath `
      -CaProfile IssuingCA -ValidityPeriod 5 -ValidityPeriodUnits years -CertificatePath (Join-Path $issuingDir 'issuing-r9-1.crt') `
      -EncryptionKeyPassPhrasePath $pass -Confirm:$false
    [PSCustomObject]@{
      Pass = $pass
      RootConfig = $rootConfig.ConfigurationPath
      IssuingConfig = $issuingConfig.ConfigurationPath
      IssuingDir = $issuingDir
      RootCertificate = $rootCertificate
      IssuingCertificate = $issuing.CertificatePath
      IssuingKey = Join-Path $issuingDir 'issuing-r9-1.key.pem'
    }
  }

  function script:New-TestLeaf {
    param([Parameter(Mandatory)] $Hierarchy, [Parameter(Mandatory)] [string] $Name)
    $key = Join-Path $Hierarchy.IssuingDir "$Name.key.pem"
    $csr = Join-Path $Hierarchy.IssuingDir "$Name.csr"
    $null = Invoke-TestOpenSsl -ArgumentList @('genpkey', '-quiet', '-algorithm', 'RSA', '-pkeyopt', 'rsa_keygen_bits:2048', '-out', $key)
    $null = Invoke-TestOpenSsl -ArgumentList @('req', '-new', '-batch', '-key', $key, '-subj', "/CN=$Name", '-addext', "subjectAltName=DNS:$Name", '-out', $csr)
    (New-SignedCertificate -CertificateRequestPath $csr -CACertificatePath $Hierarchy.IssuingCertificate -CAEncryptedPrivateKeyPath $Hierarchy.IssuingKey `
        -CAEncryptionKeyPassPhrasePath $Hierarchy.Pass -CASigningCertificatesCertificatesIssuedDBPath (Join-Path $Hierarchy.IssuingDir 'index.txt') `
        -CertificateRequestConfigPath $Hierarchy.IssuingConfig -CertificateProfile ServerAuthentication -ValidityPeriod 30 -ValidityPeriodUnits days `
        -CertificatePath (Join-Path $Hierarchy.IssuingDir "$Name.crt") -Confirm:$false).FullName
  }

  if ($script:OpenSsl) {
    $script:H = New-TestHierarchy -Directory (Join-Path $TestDrive 'a') -Token 'testorg'
    $script:Other = New-TestHierarchy -Directory (Join-Path $TestDrive 'b') -Token 'otherorg'
  }
}

AfterAll {
  Remove-Module 'ATAP.Utilities.Security.PKI.PowerShell' -Force -ErrorAction SilentlyContinue
}

Describe 'CRL generation and checks (T-6)' -Tag 'Unit' -Skip:$script:openSslMissing {
  It 'signs a DER v2 CRL with the AKI, the configured nextUpdate and an incrementing number' {
    $first = New-PkiCertificateRevocationList -ConfigurationPath $script:H.IssuingConfig -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false
    $first.IsValid | Should -BeTrue -Because ($first.Failures -join ' ')
    $first.Encoding | Should -Be 'DER'
    $first.AuthorityKeyIdentifierMatches | Should -BeTrue
    $first.RemainingDays | Should -BeGreaterThan 29.9
    $first.RemainingDays | Should -BeLessOrEqual 30
    $first.CrlPath | Should -BeLike '*\crl\issuing-r9-1.crl'

    $copy = Join-Path $TestDrive 'first.crl'
    Copy-Item -LiteralPath $first.CrlPath -Destination $copy
    $second = New-PkiCertificateRevocationList -ConfigurationPath $script:H.IssuingConfig -CrlValidityDays 7 -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false
    [System.Numerics.BigInteger]::Parse($second.CrlNumber) | Should -BeGreaterThan ([System.Numerics.BigInteger]::Parse($first.CrlNumber))
    $second.RemainingDays | Should -BeLessOrEqual 7
    (Test-PkiCertificateRevocationList -CrlPath $second.CrlPath -CaCertificatePath $script:H.IssuingCertificate -PreviousCrlPath $copy).NumberIncremented | Should -BeTrue
  }

  It 'rejects a CRL signed by another CA' {
    $crl = New-PkiCertificateRevocationList -ConfigurationPath $script:Other.IssuingConfig -EncryptionKeyPassPhrasePath $script:Other.Pass -Confirm:$false
    $result = Test-PkiCertificateRevocationList -CrlPath $crl.CrlPath -CaCertificatePath $script:H.IssuingCertificate
    $result.IsValid | Should -BeFalse
    $result.SignatureValid | Should -BeFalse
    $result.AuthorityKeyIdentifierMatches | Should -BeFalse
  }

  It 'rejects an expired CRL' {
    $pem = Join-Path $TestDrive 'expired.pem'
    (Invoke-TestOpenSsl -ArgumentList @('ca', '-gencrl', '-config', $script:H.IssuingConfig, '-passin', "file:$($script:H.Pass)", '-crlsec', '1', '-out', $pem)).ExitCode | Should -Be 0
    Start-Sleep -Seconds 2
    $result = Test-PkiCertificateRevocationList -CrlPath $pem -CaCertificatePath $script:H.IssuingCertificate
    $result.IsExpired | Should -BeTrue
    $result.IsValid | Should -BeFalse
  }

  It 'rejects a CRL whose number does not increase' {
    $crl = New-PkiCertificateRevocationList -ConfigurationPath $script:H.IssuingConfig -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false
    $result = Test-PkiCertificateRevocationList -CrlPath $crl.CrlPath -CaCertificatePath $script:H.IssuingCertificate -PreviousCrlPath $crl.CrlPath
    $result.NumberIncremented | Should -BeFalse
    $result.IsValid | Should -BeFalse
  }

  It 'rejects a CRL without an AKI (a CRL made without crl_ext)' {
    $configText = [System.IO.File]::ReadAllText($script:H.IssuingConfig) -replace '(?m)^crl_extensions = crl_ext\n', ''
    $noExtConfig = Join-Path $TestDrive 'no-crl-ext.cnf'
    [System.IO.File]::WriteAllText($noExtConfig, $configText)
    $pem = Join-Path $TestDrive 'no-aki.pem'
    (Invoke-TestOpenSsl -ArgumentList @('ca', '-gencrl', '-config', $noExtConfig, '-passin', "file:$($script:H.Pass)", '-out', $pem)).ExitCode | Should -Be 0
    $result = Test-PkiCertificateRevocationList -CrlPath $pem -CaCertificatePath $script:H.IssuingCertificate
    $result.IsValid | Should -BeFalse
    ($result.Failures -join ' ') | Should -Match 'no Authority Key Identifier'
  }

  It 'reports a file that is not a CRL as unparsed' {
    $bad = Join-Path $TestDrive 'not-a-crl.crl'
    [System.IO.File]::WriteAllBytes($bad, [byte[]](1..64))
    $result = Test-PkiCertificateRevocationList -CrlPath $bad -CaCertificatePath $script:H.IssuingCertificate
    $result.Parsed | Should -BeFalse
    $result.IsValid | Should -BeFalse
  }

  It 'refuses a CRL command against a configuration it did not render' {
    $plain = Join-Path $TestDrive 'plain.cnf'
    [System.IO.File]::WriteAllText($plain, "[ ca ]`ndefault_ca = CA_default`n")
    { New-PkiCertificateRevocationList -ConfigurationPath $plain -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false } | Should -Throw '*not rendered by New-PkiCaConfiguration*'
  }

  It 'requires exactly one passphrase source' {
    { New-PkiCertificateRevocationList -ConfigurationPath $script:H.IssuingConfig -Confirm:$false } | Should -Throw '*exactly one*'
  }
}

Describe 'Revoke-PkiCertificate (T-5)' -Tag 'Unit' -Skip:$script:openSslMissing {
  It 'revokes with a reason, shows R in index.txt and the serial in the next CRL' {
    $leaf = New-TestLeaf -Hierarchy $script:H -Name 't5-superseded'
    $result = Revoke-PkiCertificate -ConfigurationPath $script:H.IssuingConfig -CertificatePath $leaf -Reason superseded -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false
    $result.Status | Should -Be 'Revoked'
    $row = Get-Content -LiteralPath (Join-Path $script:H.IssuingDir 'index.txt') | Where-Object { $_ -match "`t$($result.SerialNumber)`t" }
    $row | Should -Match '^R\t'
    $row | Should -Match ',superseded\t'
    $crl = New-PkiCertificateRevocationList -ConfigurationPath $script:H.IssuingConfig -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false
    $crl.RevokedSerialNumbers | Should -Contain $result.SerialNumber
  }

  It 'is idempotent: a second revocation reports AlreadyRevoked and changes nothing' {
    $leaf = New-TestLeaf -Hierarchy $script:H -Name 't5-twice'
    $null = Revoke-PkiCertificate -ConfigurationPath $script:H.IssuingConfig -CertificatePath $leaf -Reason cessationOfOperation -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false
    $before = Get-FileHash -LiteralPath (Join-Path $script:H.IssuingDir 'index.txt')
    (Revoke-PkiCertificate -ConfigurationPath $script:H.IssuingConfig -CertificatePath $leaf -Reason cessationOfOperation -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false).Status |
      Should -Be 'AlreadyRevoked'
    (Get-FileHash -LiteralPath (Join-Path $script:H.IssuingDir 'index.txt')).Hash | Should -Be $before.Hash
  }

  It 'records the compromise time as the invalidity date for keyCompromise' {
    $leaf = New-TestLeaf -Hierarchy $script:H -Name 't5-compromise'
    $when = [datetime]::new(2026, 11, 1, 12, 0, 0, [DateTimeKind]::Utc)
    $result = Revoke-PkiCertificate -ConfigurationPath $script:H.IssuingConfig -CertificatePath $leaf -Reason keyCompromise -CompromiseTime $when -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false
    $row = Get-Content -LiteralPath (Join-Path $script:H.IssuingDir 'index.txt') | Where-Object { $_ -match "`t$($result.SerialNumber)`t" }
    # OpenSSL records a keyCompromise with an invalidity date as 'keyTime' in index.txt.
    $row | Should -Match 'keyTime,20261101120000Z'
    $pem = Join-Path $TestDrive 'compromise.pem'
    $null = Invoke-TestOpenSsl -ArgumentList @('ca', '-gencrl', '-config', $script:H.IssuingConfig, '-passin', "file:$($script:H.Pass)", '-out', $pem)
    $text = (Invoke-TestOpenSsl -ArgumentList @('crl', '-in', $pem, '-noout', '-text')).Text
    $text | Should -Match 'Key Compromise'
    $text | Should -Match 'Invalidity Date'
  }

  It 'resolves an exact thumbprint through newcerts' {
    $leaf = New-TestLeaf -Hierarchy $script:H -Name 't5-thumbprint'
    $thumbprint = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($leaf).Thumbprint
    (Revoke-PkiCertificate -ConfigurationPath $script:H.IssuingConfig -Thumbprint $thumbprint -Reason affiliationChanged -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false).Status |
      Should -Be 'Revoked'
  }

  It 'refuses a bare serial number and an unknown thumbprint' {
    $leaf = New-TestLeaf -Hierarchy $script:H -Name 't5-serial'
    $serial = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($leaf).SerialNumber
    { Revoke-PkiCertificate -ConfigurationPath $script:H.IssuingConfig -Thumbprint $serial -Reason superseded -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false } | Should -Throw
    { Revoke-PkiCertificate -ConfigurationPath $script:H.IssuingConfig -Thumbprint ('0' * 40) -Reason superseded -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false } | Should -Throw '*matches 0 certificates*'
    (Get-Command Revoke-PkiCertificate).Parameters.Keys | Should -Not -Contain 'SerialNumber'
  }

  It 'refuses a certificate issued by another CA' {
    $foreign = New-TestLeaf -Hierarchy $script:Other -Name 't5-foreign'
    { Revoke-PkiCertificate -ConfigurationPath $script:H.IssuingConfig -CertificatePath $foreign -Reason superseded -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false } |
      Should -Throw '*not by this CA*'
  }

  It 'refuses -CompromiseTime with a reason other than a compromise, and -FlushHost without -Publish' {
    $leaf = New-TestLeaf -Hierarchy $script:H -Name 't5-args'
    { Revoke-PkiCertificate -ConfigurationPath $script:H.IssuingConfig -CertificatePath $leaf -Reason superseded -CompromiseTime ([datetime]::UtcNow) -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false } |
      Should -Throw '*applies only to*'
    { Revoke-PkiCertificate -ConfigurationPath $script:H.IssuingConfig -CertificatePath $leaf -Reason superseded -FlushHost 'utat01' -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false } |
      Should -Throw '*requires -Publish*'
  }

  It 'changes nothing under -WhatIf' {
    $leaf = New-TestLeaf -Hierarchy $script:H -Name 't5-whatif'
    $before = Get-FileHash -LiteralPath (Join-Path $script:H.IssuingDir 'index.txt')
    $null = Revoke-PkiCertificate -ConfigurationPath $script:H.IssuingConfig -CertificatePath $leaf -Reason superseded -EncryptionKeyPassPhrasePath $script:H.Pass -WhatIf
    (Get-FileHash -LiteralPath (Join-Path $script:H.IssuingDir 'index.txt')).Hash | Should -Be $before.Hash
  }

  It 'publishes the new CRL and flushes the named hosts with -Publish -FlushHost' {
    Mock -ModuleName $script:ModuleName Clear-PkiCrlCache { [PSCustomObject]@{ ComputerName = 'mocked'; Preview = $false } }
    $leaf = New-TestLeaf -Hierarchy $script:H -Name 't5-publish'
    $publish = Join-Path $TestDrive 'publish-revoke'
    $result = Revoke-PkiCertificate -ConfigurationPath $script:H.IssuingConfig -CertificatePath $leaf -Reason superseded -EncryptionKeyPassPhrasePath $script:H.Pass `
      -Publish -PublishPath $publish -FlushHost 'utat022', 'utat01' -Confirm:$false
    $result.Crl.RevokedSerialNumbers | Should -Contain $result.SerialNumber
    $result.Publication[0].Status | Should -Be 'Published'
    Test-Path -LiteralPath (Join-Path $publish 'pki\testorg\issuing-r9-1.crl') | Should -BeTrue
    Should -Invoke -ModuleName $script:ModuleName Clear-PkiCrlCache -Times 1 -Exactly -ParameterFilter { ($ComputerName -join ',') -eq 'utat022,utat01' }
  }
}

Describe 'Publish-PkiCertificateRevocationList (T-7)' -Tag 'Unit' -Skip:$script:openSslMissing {
  BeforeAll {
    $script:Crl = New-PkiCertificateRevocationList -ConfigurationPath $script:H.IssuingConfig -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false
  }

  It 'publishes the CRL and CA certificate with verified hashes, to the publication folder and the mirror' {
    $publish = Join-Path $TestDrive 'publish'
    $mirror = Join-Path $TestDrive 'mirror'
    $records = @(Publish-PkiCertificateRevocationList -CrlPath $script:Crl.CrlPath -CaCertificatePath $script:H.IssuingCertificate `
        -OrganizationToken 'testorg' -CaFileStem 'issuing-r9-1' -PublishPath $publish -MirrorPath $mirror -IncludeCaCertificate -Confirm:$false)
    $records.Count | Should -Be 4
    $records.Status | Sort-Object -Unique | Should -Be 'Published'
    $crlFile = Join-Path $publish 'pki\testorg\issuing-r9-1.crl'
    (Get-FileHash -LiteralPath $crlFile).Hash | Should -Be (Get-FileHash -LiteralPath $script:Crl.CrlPath).Hash
    (Get-FileHash -LiteralPath (Join-Path $mirror 'pki\testorg\issuing-r9-1.crl')).Hash | Should -Be (Get-FileHash -LiteralPath $script:Crl.CrlPath).Hash
    [System.Security.Cryptography.X509Certificates.X509Certificate2]::new((Join-Path $publish 'pki\testorg\issuing-r9-1.crt')).Thumbprint |
      Should -Be ([System.Security.Cryptography.X509Certificates.X509Certificate2]::new($script:H.IssuingCertificate).Thumbprint)
    @(Get-ChildItem -LiteralPath (Join-Path $publish 'pki\testorg') -Force -Filter '*.tmp').Count | Should -Be 0
  }

  It 'reports Unchanged when the same CRL is published again' {
    $publish = Join-Path $TestDrive 'publish-again'
    $null = Publish-PkiCertificateRevocationList -CrlPath $script:Crl.CrlPath -CaCertificatePath $script:H.IssuingCertificate -OrganizationToken 'testorg' -CaFileStem 'issuing-r9-1' -PublishPath $publish -Confirm:$false
    (Publish-PkiCertificateRevocationList -CrlPath $script:Crl.CrlPath -CaCertificatePath $script:H.IssuingCertificate -OrganizationToken 'testorg' -CaFileStem 'issuing-r9-1' -PublishPath $publish -Confirm:$false).Status |
      Should -Be 'Unchanged'
  }

  It 'refuses to replace a newer CRL with an older one' {
    $publish = Join-Path $TestDrive 'publish-rollback'
    $older = Join-Path $TestDrive 'older.crl'
    Copy-Item -LiteralPath $script:Crl.CrlPath -Destination $older
    $newer = New-PkiCertificateRevocationList -ConfigurationPath $script:H.IssuingConfig -EncryptionKeyPassPhrasePath $script:H.Pass -Confirm:$false
    $null = Publish-PkiCertificateRevocationList -CrlPath $newer.CrlPath -CaCertificatePath $script:H.IssuingCertificate -OrganizationToken 'testorg' -CaFileStem 'issuing-r9-1' -PublishPath $publish -Confirm:$false
    { Publish-PkiCertificateRevocationList -CrlPath $older -CaCertificatePath $script:H.IssuingCertificate -OrganizationToken 'testorg' -CaFileStem 'issuing-r9-1' -PublishPath $publish -Confirm:$false } |
      Should -Throw '*not lower than*'
  }

  It 'detects and reports a corrupted copy' {
    Mock -ModuleName $script:ModuleName Copy-PkiPublicationFile { 'DEADBEEF' }
    { Publish-PkiCertificateRevocationList -CrlPath $script:Crl.CrlPath -CaCertificatePath $script:H.IssuingCertificate -OrganizationToken 'testorg' -CaFileStem 'issuing-r9-1' `
        -PublishPath (Join-Path $TestDrive 'publish-corrupt') -Confirm:$false } | Should -Throw '*Hash mismatch*'
  }

  It 'refuses an invalid CRL before writing anything' {
    $publish = Join-Path $TestDrive 'publish-invalid'
    { Publish-PkiCertificateRevocationList -CrlPath $script:Crl.CrlPath -CaCertificatePath $script:Other.IssuingCertificate -OrganizationToken 'testorg' -CaFileStem 'issuing-r9-1' -PublishPath $publish -Confirm:$false } |
      Should -Throw '*Refusing to publish*'
    Test-Path -LiteralPath $publish | Should -BeFalse
  }

  It 'forwards an outbox CRL that verifies against the pinned CA and refuses one signed by another key' {
    $outbox = Join-Path $TestDrive 'crl-outbox'
    $null = New-Item -ItemType Directory -Path $outbox -Force
    Copy-Item -LiteralPath $script:Crl.CrlPath -Destination (Join-Path $outbox 'issuing-r9-1.crl')
    $publish = Join-Path $TestDrive 'publish-forward'
    (Publish-PkiCertificateRevocationList -ForwardFrom $outbox -CaCertificatePath $script:H.IssuingCertificate -OrganizationToken 'testorg' -CaFileStem 'issuing-r9-1' -PublishPath $publish -Confirm:$false).Status |
      Should -Be 'Published'

    $foreign = New-PkiCertificateRevocationList -ConfigurationPath $script:Other.IssuingConfig -EncryptionKeyPassPhrasePath $script:Other.Pass -Confirm:$false
    Copy-Item -LiteralPath $foreign.CrlPath -Destination (Join-Path $outbox 'issuing-r9-1.crl') -Force
    { Publish-PkiCertificateRevocationList -ForwardFrom $outbox -CaCertificatePath $script:H.IssuingCertificate -OrganizationToken 'testorg' -CaFileStem 'issuing-r9-1' -PublishPath $publish -Confirm:$false } |
      Should -Throw '*signature does not verify*'
  }

  It 'publishes to a remote host over the PowerShell 7 endpoint (remoting mocked)' {
    Mock -ModuleName $script:ModuleName Invoke-Command {
      [PSCustomObject]@{ Path = 'remote'; Sha256 = $ArgumentList[3]; HashMatches = $true }
    }
    $records = @(Publish-PkiCertificateRevocationList -CrlPath $script:Crl.CrlPath -CaCertificatePath $script:H.IssuingCertificate -OrganizationToken 'testorg' -CaFileStem 'issuing-r9-1' `
        -PublishPath 'C:\ProgramData\ATAP\PKI\Publish' -ComputerName 'remote-test-host' -Confirm:$false)
    $records[0].Status | Should -Be 'Published'
    $records[0].ComputerName | Should -Be 'remote-test-host'
    Should -Invoke -ModuleName $script:ModuleName Invoke-Command -Times 1 -Exactly -ParameterFilter { $ComputerName -eq 'remote-test-host' -and $ConfigurationName -eq 'ATAP.PS7.Profiled' }
  }

  It 'fails closed without a publication folder' {
    Mock -ModuleName $script:ModuleName Resolve-PkiSetting { $null }
    { Publish-PkiCertificateRevocationList -CrlPath $script:Crl.CrlPath -CaCertificatePath $script:H.IssuingCertificate -OrganizationToken 'testorg' -CaFileStem 'issuing-r9-1' -Confirm:$false } |
      Should -Throw '*Pki.CrlPublishPath*'
  }
}

Describe 'Clear-PkiCrlCache' -Tag 'Unit' {
  BeforeAll {
    $script:FakeProfiles = Join-Path $TestDrive 'profiles'
    foreach ($name in 'userA', 'LocalService') {
      $cache = Join-Path $script:FakeProfiles "$name\AppData\LocalLow\Microsoft\CryptnetUrlCache"
      foreach ($leaf in 'Content', 'MetaData') {
        $null = New-Item -ItemType Directory -Path (Join-Path $cache $leaf) -Force
        [System.IO.File]::WriteAllText((Join-Path $cache "$leaf\cached-entry"), 'synthetic')
      }
    }
  }

  It 'deletes nothing and sets nothing under -WhatIf, but counts what it would delete' {
    Mock -ModuleName $script:ModuleName Get-CimInstance {
      @([PSCustomObject]@{ LocalPath = (Join-Path $script:FakeProfiles 'userA') }, [PSCustomObject]@{ LocalPath = (Join-Path $script:FakeProfiles 'LocalService') })
    }
    $result = Clear-PkiCrlCache -ComputerName 'localhost' -WhatIf
    $result.Preview | Should -BeTrue
    $result.ProfilesScanned | Should -Be 2
    $result.CacheFilesDeleted | Should -Be 4
    $result.ChainCacheResyncSet | Should -BeFalse
    @(Get-ChildItem -LiteralPath $script:FakeProfiles -Recurse -File).Count | Should -Be 4
  }

  It 'sends a non-preview flush to each remote host over the PowerShell 7 endpoint' {
    Mock -ModuleName $script:ModuleName Invoke-Command { [PSCustomObject]@{ ComputerName = $ComputerName; Preview = $ArgumentList[0] } }
    $results = @(Clear-PkiCrlCache -ComputerName 'host-a', 'host-b' -Confirm:$false)
    $results.Count | Should -Be 2
    Should -Invoke -ModuleName $script:ModuleName Invoke-Command -Times 2 -Exactly -ParameterFilter { $ConfigurationName -eq 'ATAP.PS7.Profiled' -and $ArgumentList[0] -eq $false }
  }

  It 'reports a failed host without stopping the others' {
    Mock -ModuleName $script:ModuleName Invoke-Command { throw 'unreachable' } -ParameterFilter { $ComputerName -eq 'host-down' }
    Mock -ModuleName $script:ModuleName Invoke-Command { [PSCustomObject]@{ ComputerName = $ComputerName; Preview = $false } } -ParameterFilter { $ComputerName -eq 'host-up' }
    $results = @(Clear-PkiCrlCache -ComputerName 'host-down', 'host-up' -Confirm:$false)
    $results.Count | Should -Be 2
    $results[0].VerifySummary | Should -Match 'Failed: unreachable'
  }

  It 'reads its default hosts from Pki.CrlFlushHosts and fails closed without them' {
    Mock -ModuleName $script:ModuleName Invoke-Command { [PSCustomObject]@{ ComputerName = $ComputerName; Preview = $false } }
    Mock -ModuleName $script:ModuleName Resolve-PkiSetting { @('host-x', 'host-y') } -ParameterFilter { $Member -eq 'CrlFlushHosts' }
    @(Clear-PkiCrlCache -Confirm:$false).Count | Should -Be 2
    Mock -ModuleName $script:ModuleName Resolve-PkiSetting { $null } -ParameterFilter { $Member -eq 'CrlFlushHosts' }
    { Clear-PkiCrlCache -Confirm:$false } | Should -Throw '*Pki.CrlFlushHosts*'
  }

  It 'refuses a verification certificate that carries a private key' {
    $rsa = [System.Security.Cryptography.RSA]::Create(2048)
    $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new('CN=probe', $rsa, [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $withKey = $request.CreateSelfSigned([datetimeoffset]::UtcNow, [datetimeoffset]::UtcNow.AddDays(1))
    $pfx = Join-Path $TestDrive 'probe.pfx'
    [System.IO.File]::WriteAllBytes($pfx, $withKey.Export([System.Security.Cryptography.X509Certificates.X509ContentType]::Pfx))
    { Clear-PkiCrlCache -ComputerName 'host-a' -VerifyCertificatePath $pfx -WhatIf } | Should -Throw '*without a private key*'
  }
}
