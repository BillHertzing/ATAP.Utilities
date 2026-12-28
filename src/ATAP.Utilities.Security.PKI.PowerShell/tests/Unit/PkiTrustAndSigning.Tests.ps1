#Requires -Version 7.0
# Pester 6.2+ tests for trust installation and removal (design test T-10), the PKCS#12 chain
# (B-14) and the staged Windows code-signing issuance (B-13). Store operations, remoting and
# certreq are mocked at their seams; CAs and certificates are disposable OpenSSL files under
# TestDrive. One opt-in test changes the CurrentUser\CA store and runs only when
# ATAP_PKI_STORE_TESTS=1 is set.

BeforeDiscovery {
  $script:openSslMissing = $null -eq (Get-Command -Name 'openssl' -CommandType Application -ErrorAction SilentlyContinue)
  $script:storeTestsOff = [Environment]::GetEnvironmentVariable('ATAP_PKI_STORE_TESTS') -ne '1' -or -not $IsWindows
}

BeforeAll {
  $script:ModuleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  $script:ModuleName = 'ATAP.Utilities.Security.PKI.PowerShell'
  Import-Module (Join-Path $script:ModuleRoot "$script:ModuleName.psd1") -Force -ErrorAction Stop -DisableNameChecking
  $script:OpenSsl = (Get-Command -Name 'openssl' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source

  function script:Invoke-TestOpenSsl {
    param([Parameter(Mandatory)] [string[]] $ArgumentList)
    $output = @(& $script:OpenSsl @ArgumentList 2>&1 | ForEach-Object { [string]$_ })
    [PSCustomObject]@{ ExitCode = $LASTEXITCODE; Text = ($output -join "`n") }
  }

  if ($script:OpenSsl) {
    $work = Join-Path $TestDrive 'ca'
    $null = New-Item -ItemType Directory -Path $work -Force
    $script:Pass = Join-Path $work 'pass.txt'
    [System.IO.File]::WriteAllText($script:Pass, "synthetic-test-passphrase`n")
    $rootDir = Join-Path $work 'root'
    $script:IssuingDir = Join-Path $work 'issuing'
    $script:RootConfig = (New-PkiCaConfiguration -Role Root -OrganizationToken 'testorg' -CaFileStem 'root-r9' -CaDirectory $rootDir `
        -CaCertificatePath (Join-Path $rootDir 'root-r9.crt') -CaPrivateKeyPath (Join-Path $rootDir 'root-r9.key.pem') -CrlValidityDays 365 -Alias 'atap-pki' -Port 80 -Confirm:$false).ConfigurationPath
    $script:IssuingConfig = (New-PkiCaConfiguration -Role Issuing -OrganizationToken 'testorg' -CaFileStem 'issuing-r9-1' -CaDirectory $script:IssuingDir `
        -CaCertificatePath (Join-Path $script:IssuingDir 'issuing-r9-1.crt') -CaPrivateKeyPath (Join-Path $script:IssuingDir 'issuing-r9-1.key.pem') -CrlValidityDays 30 -Alias 'atap-pki' -Port 80 -Confirm:$false).ConfigurationPath
    $null = New-EncryptedPrivateKey -EncryptedPrivateKeyPath (Join-Path $rootDir 'root-r9.key.pem') -EncryptionKeyPassPhrasePath $script:Pass -Confirm:$false
    $script:RootCertificate = (New-CACertificate -DistinguishedNameHash (New-DistinguishedNameHash -CN 'Test Root CA R9' -O 'Test Org' -C 'US') `
        -EncryptedPrivateKeyPath (Join-Path $rootDir 'root-r9.key.pem') -EncryptionKeyPassPhrasePath $script:Pass -ValidityPeriod 15 -ValidityPeriodUnits years `
        -CertificatePath (Join-Path $rootDir 'root-r9.crt') -CertificateRequestConfigPath $script:RootConfig -ExtensionProfile v3_root -Confirm:$false).FullName
    $request = New-PkiIssuingCARequest -DistinguishedNameHash (New-DistinguishedNameHash -CN 'Test Issuing CA R9-1' -O 'Test Org' -C 'US') `
      -EncryptedPrivateKeyPath (Join-Path $script:IssuingDir 'issuing-r9-1.key.pem') -CertificateRequestPath (Join-Path $script:IssuingDir 'issuing-r9-1.csr') -EncryptionKeyPassPhrasePath $script:Pass -Confirm:$false
    $script:IssuingCertificate = (New-PkiSubordinateCACertificate -CertificateRequestPath $request.CertificateRequestPath -RootConfigurationPath $script:RootConfig `
        -CaProfile IssuingCA -ValidityPeriod 5 -ValidityPeriodUnits years -CertificatePath (Join-Path $script:IssuingDir 'issuing-r9-1.crt') -EncryptionKeyPassPhrasePath $script:Pass -Confirm:$false).CertificatePath

    # A TLS leaf with an encrypted PEM key, for the PKCS#12 tests.
    $script:LeafKey = Join-Path $work 'leaf.key.pem'
    $null = New-EncryptedPrivateKey -EncryptedPrivateKeyPath $script:LeafKey -EncryptionKeyPassPhrasePath $script:Pass -ECCurve prime256v1 -Confirm:$false
    $leafCsr = Join-Path $work 'leaf.csr'
    $null = Invoke-TestOpenSsl -ArgumentList @('req', '-new', '-batch', '-key', $script:LeafKey, '-passin', "file:$script:Pass", '-subj', '/CN=leaf.example.test', '-addext', 'subjectAltName=DNS:leaf.example.test', '-out', $leafCsr)
    $script:Leaf = (New-SignedCertificate -CertificateRequestPath $leafCsr -CACertificatePath $script:IssuingCertificate -CAEncryptedPrivateKeyPath (Join-Path $script:IssuingDir 'issuing-r9-1.key.pem') `
        -CAEncryptionKeyPassPhrasePath $script:Pass -CASigningCertificatesCertificatesIssuedDBPath (Join-Path $script:IssuingDir 'index.txt') -CertificateRequestConfigPath $script:IssuingConfig `
        -CertificateProfile ServerAuthentication -ValidityPeriod 30 -ValidityPeriodUnits days -CertificatePath (Join-Path $work 'leaf.crt') -Confirm:$false).FullName
  }
}

AfterAll {
  Remove-Module 'ATAP.Utilities.Security.PKI.PowerShell' -Force -ErrorAction SilentlyContinue
}

Describe 'Install-PkiTrustCertificate -CertificateRole IntermediateCA (T-10)' -Tag 'Unit' -Skip:$script:openSslMissing {
  It 'installs an issuing CA into LocalMachine CA (store call mocked)' {
    Mock -ModuleName $script:ModuleName Install-PkiCertificate { [PSCustomObject]@{ Thumbprint = 'T'; Changed = $true } }
    $result = Install-PkiTrustCertificate -Path $script:IssuingCertificate -CertificateRole IntermediateCA -ComputerName 'localhost' -Confirm:$false
    $result.Store | Should -Be 'LocalMachine/CA'
    $result.Changed | Should -BeTrue
    Should -Invoke -ModuleName $script:ModuleName Install-PkiCertificate -Times 1 -Exactly -ParameterFilter { $CertStoreLocation -eq 'Cert:\LocalMachine\CA' }
  }

  It 'reports a re-run that finds the certificate as unchanged' {
    Mock -ModuleName $script:ModuleName Install-PkiCertificate { [PSCustomObject]@{ Thumbprint = 'T'; Changed = $false } }
    (Install-PkiTrustCertificate -Path $script:IssuingCertificate -CertificateRole IntermediateCA -ComputerName 'localhost' -Confirm:$false).Changed | Should -BeFalse
  }

  It 'refuses a self-signed root and a non-CA certificate as an intermediate' {
    Mock -ModuleName $script:ModuleName Install-PkiCertificate { throw 'must not be called' }
    { Install-PkiTrustCertificate -Path $script:RootCertificate -CertificateRole IntermediateCA -ComputerName 'localhost' -Confirm:$false } | Should -Throw '*self-signed*'
    { Install-PkiTrustCertificate -Path $script:Leaf -CertificateRole IntermediateCA -ComputerName 'localhost' -Confirm:$false } | Should -Throw '*not a certificate authority*'
  }

  It 'sends only public bytes to a remote host over the PowerShell 7 endpoint' {
    Mock -ModuleName $script:ModuleName Invoke-Command { [PSCustomObject]@{ ComputerName = 'remote-host'; ThumbprintSha1 = 'T'; Changed = $true } }
    $result = Install-PkiTrustCertificate -Path $script:IssuingCertificate -CertificateRole IntermediateCA -ComputerName 'remote-host' -Confirm:$false
    $result.Store | Should -Be 'LocalMachine/CA'
    Should -Invoke -ModuleName $script:ModuleName Invoke-Command -Times 1 -Exactly -ParameterFilter { $ConfigurationName -eq 'ATAP.PS7.Profiled' -and $ArgumentList[2] -eq 'IntermediateCA' }
  }

  It 'changes nothing under -WhatIf' {
    Mock -ModuleName $script:ModuleName Install-PkiCertificate { throw 'must not be called' }
    (Install-PkiTrustCertificate -Path $script:IssuingCertificate -CertificateRole IntermediateCA -ComputerName 'localhost' -WhatIf).Preview | Should -BeTrue
  }
}

Describe 'Uninstall-PkiTrustCertificate (T-10)' -Tag 'Unit' {
  It 'requires both fingerprints' {
    (Get-Command Uninstall-PkiTrustCertificate).Parameters['Thumbprint'].Attributes.Mandatory | Should -Contain $true
    (Get-Command Uninstall-PkiTrustCertificate).Parameters['Sha256'].Attributes.Mandatory | Should -Contain $true
  }

  It 'runs the exact removal on each host and reports the result (remoting mocked)' {
    Mock -ModuleName $script:ModuleName Invoke-Command { [PSCustomObject]@{ ComputerName = 'h'; Store = 'LocalMachine/Root'; ThumbprintSha1 = $ArgumentList[0]; ThumbprintSha256 = $ArgumentList[1]; Found = $true; Changed = $true } }
    $results = @(Uninstall-PkiTrustCertificate -Thumbprint ('ab' * 20) -Sha256 ('cd' * 32) -StoreName Root -ComputerName 'localhost', 'remote-host' -Confirm:$false)
    $results.Count | Should -Be 2
    $results[0].ThumbprintSha1 | Should -Be ('AB' * 20)
    Should -Invoke -ModuleName $script:ModuleName Invoke-Command -Times 1 -Exactly -ParameterFilter { $null -eq $ComputerName }
    Should -Invoke -ModuleName $script:ModuleName Invoke-Command -Times 1 -Exactly -ParameterFilter { $ComputerName -eq 'remote-host' -and $ConfigurationName -eq 'ATAP.PS7.Profiled' -and $ArgumentList[2] -eq 'Root' }
  }

  It 'fails for a host that reports a SHA-256 mismatch' {
    Mock -ModuleName $script:ModuleName Invoke-Command { throw 'Thumbprint matches, but its SHA-256 differs; nothing removed.' }
    { Uninstall-PkiTrustCertificate -Thumbprint ('ab' * 20) -Sha256 ('cd' * 32) -StoreName CA -ComputerName 'localhost' -Confirm:$false } | Should -Throw '*SHA-256*'
  }

  It 'changes nothing under -WhatIf' {
    Mock -ModuleName $script:ModuleName Invoke-Command { throw 'must not be called' }
    (Uninstall-PkiTrustCertificate -Thumbprint ('ab' * 20) -Sha256 ('cd' * 32) -StoreName TrustedPublisher -ComputerName 'localhost' -WhatIf).Preview | Should -BeTrue
  }
}

Describe 'Trust store round trip in CurrentUser\CA (opt-in, ATAP_PKI_STORE_TESTS=1)' -Tag 'Unit', 'StoreOptIn' -Skip:($script:storeTestsOff -or $script:openSslMissing) {
  It 'adds once, refuses a SHA-256 mismatch, and removes the exact certificate' {
    $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($script:IssuingCertificate)
    $sha = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($certificate.RawData))
    InModuleScope $script:ModuleName -Parameters @{ Path = $script:IssuingCertificate } {
      (Install-PkiCertificate -Path $Path -CertStoreLocation 'Cert:\CurrentUser\CA' -Confirm:$false).Changed | Should -BeTrue
      (Install-PkiCertificate -Path $Path -CertStoreLocation 'Cert:\CurrentUser\CA' -Confirm:$false).Changed | Should -BeFalse
    }
    { Uninstall-PkiTrustCertificate -Thumbprint $certificate.Thumbprint -Sha256 ('00' * 32) -StoreName CA -StoreLocation CurrentUser -ComputerName 'localhost' -Confirm:$false } | Should -Throw '*nothing removed*'
    (Uninstall-PkiTrustCertificate -Thumbprint $certificate.Thumbprint -Sha256 $sha -StoreName CA -StoreLocation CurrentUser -ComputerName 'localhost' -Confirm:$false).Changed | Should -BeTrue
    (Uninstall-PkiTrustCertificate -Thumbprint $certificate.Thumbprint -Sha256 $sha -StoreName CA -StoreLocation CurrentUser -ComputerName 'localhost' -Confirm:$false).Changed | Should -BeFalse
  }
}

Describe 'New-PkiCertificatePfx chain (B-14)' -Tag 'Unit' -Skip:$script:openSslMissing {
  BeforeEach {
    Mock -ModuleName $script:ModuleName Get-SecretATAP { 'synthetic-pfx-password' }
  }

  It 'holds the leaf and the issuing CA, and no root' {
    $pfx = Join-Path $TestDrive 'chain.pfx'
    $null = New-PkiCertificatePfx -PrivateKeyPath $script:LeafKey -PrivateKeyPassphrasePath $script:Pass -CertificatePath $script:Leaf `
      -IssuingCACertificatePath $script:IssuingCertificate -PfxPath $pfx -FriendlyName 'leaf' -PasswordSecretName 'PKI.PFX.Password.Test.host' -Confirm:$false
    $collection = [System.Security.Cryptography.X509Certificates.X509Certificate2Collection]::new()
    $collection.Import($pfx, 'synthetic-pfx-password', [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::EphemeralKeySet)
    $collection.Count | Should -Be 2
    @($collection | ForEach-Object Thumbprint) | Should -Contain ([System.Security.Cryptography.X509Certificates.X509Certificate2]::new($script:IssuingCertificate).Thumbprint)
    @($collection | Where-Object { $_.Subject -eq $_.Issuer }).Count | Should -Be 0
    @(Get-ChildItem -LiteralPath $TestDrive -Filter '.chain-*.pem' -Force).Count | Should -Be 0
  }

  It 'refuses a root in the chain and a CA that did not issue the leaf' {
    { New-PkiCertificatePfx -PrivateKeyPath $script:LeafKey -PrivateKeyPassphrasePath $script:Pass -CertificatePath $script:Leaf -IssuingCACertificatePath $script:RootCertificate `
        -PfxPath (Join-Path $TestDrive 'root.pfx') -FriendlyName 'leaf' -PasswordSecretName 'x' -Confirm:$false } | Should -Throw '*self-signed*'
    { New-PkiCertificatePfx -PrivateKeyPath $script:LeafKey -PrivateKeyPassphrasePath $script:Pass -CertificatePath $script:IssuingCertificate -IssuingCACertificatePath $script:IssuingCertificate `
        -PfxPath (Join-Path $TestDrive 'wrong.pfx') -FriendlyName 'leaf' -PasswordSecretName 'x' -Confirm:$false } | Should -Throw '*not by*'
  }
}

Describe 'New-PkiWindowsCodeSigningCertificate stages (B-13)' -Tag 'Unit' -Skip:$script:openSslMissing {
  BeforeAll {
    $script:SigningRoot = Join-Path $TestDrive 'codesigning'
  }

  It 'Request writes a non-exportable RSA-3072 Signature-key INF and returns the CSR (certreq mocked)' {
    Mock -ModuleName $script:ModuleName Invoke-PkiCertReq {
      $script:CapturedInf = [System.IO.File]::ReadAllText($ArgumentList[2])
      $key = Join-Path $TestDrive 'mock-signing.key.pem'
      $null = & $script:OpenSsl genpkey -quiet -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out $key 2>&1
      $null = & $script:OpenSsl req -new -batch -key $key -subj '/CN=Test Org PowerShell Code Signing/O=Test Org/C=US' -out $ArgumentList[3] 2>&1
      [PSCustomObject]@{ ExitCode = 0; Output = @() }
    } -ParameterFilter { $ArgumentList[0] -eq '-new' }
    $result = New-PkiWindowsCodeSigningCertificate -Stage Request -OrganizationName 'Test Org' -CodeSigningRootPath $script:SigningRoot -Confirm:$false
    $script:RequestFile = $result.RequestPath
    Test-Path -LiteralPath $result.RequestPath | Should -BeTrue
    $result.RequestSha256 | Should -Match '^[0-9A-F]{64}$'
    $script:CapturedInf | Should -Match 'Exportable=FALSE'
    $script:CapturedInf | Should -Match 'KeyLength=3072'
    $script:CapturedInf | Should -Match 'KeySpec=2'
    $script:CapturedInf | Should -Match 'OID=1\.3\.6\.1\.5\.5\.7\.3\.3'
    $script:CapturedInf | Should -Match 'Subject="CN=Test Org PowerShell Code Signing,OU=Software Release Engineering,O=Test Org,C=US"'
  }

  It 'Sign issues a 730-day code-signing certificate with the issuing CA CDP, passphrase by SecretName' {
    Mock -ModuleName $script:ModuleName Get-SecretATAP { 'synthetic-test-passphrase' }
    $certificatePath = Join-Path $TestDrive 'signed-codesigning.crt'
    $result = New-PkiWindowsCodeSigningCertificate -Stage Sign -CAConfigurationPath $script:IssuingConfig -CAPassphraseSecretName 'PKI.IssuingCA.Passphrase.Test.R9-1' `
      -RequestPath $script:RequestFile -CertificatePath $certificatePath -Confirm:$false
    $result.HasCrlDistributionPoint | Should -BeTrue
    $result.Issuer | Should -Be 'C=US, O=Test Org, CN=Test Issuing CA R9-1'
    [math]::Round(($result.NotAfter - $result.NotBefore).TotalDays) | Should -Be 730
    (Invoke-TestOpenSsl -ArgumentList @('x509', '-in', $certificatePath, '-noout', '-ext', 'extendedKeyUsage,crlDistributionPoints')).Text | Should -Match 'Code Signing'
    @(Get-ChildItem -LiteralPath (Join-Path $script:IssuingDir 'secrets') -File).Count | Should -Be 0
    Should -Invoke -ModuleName $script:ModuleName Get-SecretATAP -Times 1 -Exactly -ParameterFilter { $SecretName -eq 'PKI.IssuingCA.Passphrase.Test.R9-1' }
  }

  It 'Sign refuses a root configuration' {
    { New-PkiWindowsCodeSigningCertificate -Stage Sign -CAConfigurationPath $script:RootConfig -CAPassphraseSecretName 'x' -RequestPath $script:RequestFile `
        -CertificatePath (Join-Path $TestDrive 'never.crt') -Confirm:$false } | Should -Throw '*Root configuration*'
  }

  It 'Accept refuses a certificate without the Code Signing EKU before calling certreq' {
    Mock -ModuleName $script:ModuleName Invoke-PkiCertReq { throw 'must not be called' }
    { New-PkiWindowsCodeSigningCertificate -Stage Accept -CodeSigningRootPath $script:SigningRoot -CertificatePath $script:Leaf -TrustedPublisherComputerName 'localhost' -Confirm:$false } |
      Should -Throw '*no Code Signing EKU*'
  }

  It 'names the missing parameters of a stage' {
    { New-PkiWindowsCodeSigningCertificate -Stage Sign -RequestPath $script:RequestFile -Confirm:$false } | Should -Throw '*-CAPassphraseSecretName*'
    { New-PkiWindowsCodeSigningCertificate -Stage Accept -CodeSigningRootPath $script:SigningRoot -Confirm:$false } | Should -Throw '*-TrustedPublisherComputerName*'
    { New-PkiWindowsCodeSigningCertificate -Stage Request -CodeSigningRootPath $script:SigningRoot -Confirm:$false } | Should -Throw '*-OrganizationName*'
  }

  It 'defaults to 730 days' {
    (Get-Command New-PkiWindowsCodeSigningCertificate).Parameters['ValidityDays'].Attributes |
      Where-Object { $_ -is [System.Management.Automation.ValidateRangeAttribute] } | ForEach-Object MaxRange | Should -Be 825
    $default = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:ModuleRoot 'public\New-PkiWindowsCodeSigningCertificate.ps1'), [ref]$null, [ref]$null).
      FindAll({ param($node) $node -is [System.Management.Automation.Language.ParameterAst] -and $node.Name.VariablePath.UserPath -eq 'ValidityDays' }, $true) | Select-Object -First 1
    $default.DefaultValue.Value | Should -Be 730
  }

  It 'passes its PowerShell 7 endpoint to the TrustedPublisher install (R-39)' {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:ModuleRoot 'public\New-PkiWindowsCodeSigningCertificate.ps1'), [ref]$null, [ref]$null)
    $parameter = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.ParameterAst] -and $node.Name.VariablePath.UserPath -eq 'SessionConfigurationName' }, $true) | Select-Object -First 1
    $parameter | Should -Not -BeNullOrEmpty
    $parameter.DefaultValue.Value | Should -Be 'ATAP.PS7.Profiled'
    $calls = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Install-PkiTrustCertificate' }, $true))
    $calls.Count | Should -BeGreaterThan 0
    foreach ($call in $calls) {
      $bound = @($call.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] } | ForEach-Object ParameterName)
      $bound | Should -Contain 'SessionConfigurationName' -Because $call.Extent.Text
      $index = [array]::IndexOf(@($call.CommandElements | ForEach-Object { if ($_ -is [System.Management.Automation.Language.CommandParameterAst]) { $_.ParameterName } else { $_.Extent.Text } }), 'SessionConfigurationName')
      $call.CommandElements[$index + 1].Extent.Text | Should -Be '$SessionConfigurationName'
    }
  }
}
