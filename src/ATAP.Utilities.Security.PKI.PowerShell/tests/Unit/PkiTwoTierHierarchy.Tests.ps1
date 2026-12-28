#Requires -Version 7.0
# Pester 6.2+ tests for the two-tier PKI (design tests T-1 to T-4). Every CA, key and certificate
# is disposable, made under TestDrive with a synthetic passphrase. No certificate store, network
# or secret store is touched.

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

  function script:Get-TestExtensionText {
    param([Parameter(Mandatory)] [string] $Path, [Parameter(Mandatory)] [string] $Extensions)
    (Invoke-TestOpenSsl -ArgumentList @('x509', '-in', $Path, '-noout', '-ext', $Extensions)).Text
  }

  function script:New-TestLeafRequest {
    param([Parameter(Mandatory)] [string] $Directory, [Parameter(Mandatory)] [string] $Name, [string[]] $AddExtension = @())
    $key = Join-Path $Directory "$Name.key.pem"
    $csr = Join-Path $Directory "$Name.csr"
    $null = Invoke-TestOpenSsl -ArgumentList @('genpkey', '-quiet', '-algorithm', 'RSA', '-pkeyopt', 'rsa_keygen_bits:2048', '-out', $key)
    $arguments = @('req', '-new', '-batch', '-key', $key, '-subj', "/CN=$Name", '-out', $csr)
    foreach ($extension in $AddExtension) { $arguments += @('-addext', $extension) }
    $result = Invoke-TestOpenSsl -ArgumentList $arguments
    if ($result.ExitCode -ne 0) { throw "Test CSR failed: $($result.Text)" }
    [PSCustomObject]@{ KeyPath = $key; RequestPath = $csr }
  }

  # One disposable hierarchy shared by the tests: root (v3_root) -> issuing CA (v3_issuing_ca).
  $script:Work = Join-Path $TestDrive 'pki'
  $null = New-Item -ItemType Directory -Path $script:Work -Force
  $script:Pass = Join-Path $script:Work 'pass.txt'
  [System.IO.File]::WriteAllText($script:Pass, "synthetic-test-passphrase`n")
  $script:RootDir = Join-Path $script:Work 'root'
  $script:IssuingDir = Join-Path $script:Work 'issuing'
  $script:Urls = @{
    Root = Get-PkiDistributionUrl -OrganizationToken 'testorg' -CaFileStem 'root-r9' -Alias 'atap-pki' -Port 80
    Issuing = Get-PkiDistributionUrl -OrganizationToken 'testorg' -CaFileStem 'issuing-r9-1' -Alias 'atap-pki' -Port 80
  }

  if ($script:OpenSsl) {
    $script:RootConfig = New-PkiCaConfiguration -Role Root -OrganizationToken 'testorg' -CaFileStem 'root-r9' `
      -CaDirectory $script:RootDir -CaCertificatePath (Join-Path $script:RootDir 'root-r9.crt') `
      -CaPrivateKeyPath (Join-Path $script:RootDir 'root-r9.key.pem') -CrlValidityDays 365 -Alias 'atap-pki' -Port 80 `
      -InterceptionExcludedDnsName 'utat022', '.lan' -Confirm:$false
    $script:IssuingConfig = New-PkiCaConfiguration -Role Issuing -OrganizationToken 'testorg' -CaFileStem 'issuing-r9-1' `
      -CaDirectory $script:IssuingDir -CaCertificatePath (Join-Path $script:IssuingDir 'issuing-r9-1.crt') `
      -CaPrivateKeyPath (Join-Path $script:IssuingDir 'issuing-r9-1.key.pem') -CrlValidityDays 30 -Alias 'atap-pki' -Port 80 -Confirm:$false

    $null = New-EncryptedPrivateKey -EncryptedPrivateKeyPath (Join-Path $script:RootDir 'root-r9.key.pem') -EncryptionKeyPassPhrasePath $script:Pass -Confirm:$false
    $script:RootCertificatePath = (New-CACertificate -DistinguishedNameHash (New-DistinguishedNameHash -CN 'Test Root CA R9' -O 'Test Org' -C 'US') `
        -EncryptedPrivateKeyPath (Join-Path $script:RootDir 'root-r9.key.pem') -EncryptionKeyPassPhrasePath $script:Pass `
        -ValidityPeriod 15 -ValidityPeriodUnits years -CertificatePath (Join-Path $script:RootDir 'root-r9.crt') `
        -CertificateRequestConfigPath $script:RootConfig.ConfigurationPath -ExtensionProfile v3_root -Confirm:$false).FullName

    $script:IssuingRequest = New-PkiIssuingCARequest -DistinguishedNameHash (New-DistinguishedNameHash -CN 'Test Issuing CA R9-1' -O 'Test Org' -C 'US') `
      -EncryptedPrivateKeyPath (Join-Path $script:IssuingDir 'issuing-r9-1.key.pem') -CertificateRequestPath (Join-Path $script:IssuingDir 'issuing-r9-1.csr') `
      -EncryptionKeyPassPhrasePath $script:Pass -Confirm:$false
    $script:Issuing = New-PkiSubordinateCACertificate -CertificateRequestPath $script:IssuingRequest.CertificateRequestPath `
      -RootConfigurationPath $script:RootConfig.ConfigurationPath -CaProfile IssuingCA -ValidityPeriod 5 -ValidityPeriodUnits years `
      -CertificatePath (Join-Path $script:IssuingDir 'issuing-r9-1.crt') -EncryptionKeyPassPhrasePath $script:Pass -Confirm:$false

    $script:IssueLeaf = {
      param([string] $Name, [string] $CertificateProfile, [int] $Days = 730, [string[]] $AddExtension = @('subjectAltName=DNS:leaf.example.test'))
      $request = New-TestLeafRequest -Directory $script:IssuingDir -Name $Name -AddExtension $AddExtension
      New-SignedCertificate -CertificateRequestPath $request.RequestPath -CACertificatePath $script:Issuing.CertificatePath `
        -CAEncryptedPrivateKeyPath (Join-Path $script:IssuingDir 'issuing-r9-1.key.pem') -CAEncryptionKeyPassPhrasePath $script:Pass `
        -CASigningCertificatesCertificatesIssuedDBPath (Join-Path $script:IssuingDir 'index.txt') `
        -CertificateRequestConfigPath $script:IssuingConfig.ConfigurationPath -CertificateProfile $CertificateProfile `
        -ValidityPeriod $Days -ValidityPeriodUnits days -CertificatePath (Join-Path $script:IssuingDir "$Name.crt") -Confirm:$false
    }
  }
}

AfterAll {
  Remove-Module 'ATAP.Utilities.Security.PKI.PowerShell' -Force -ErrorAction SilentlyContinue
}

Describe 'Get-PkiDistributionUrl' -Tag 'Unit' {
  It 'builds plain-HTTP CDP and AIA URLs and omits port 80' {
    $urls = Get-PkiDistributionUrl -OrganizationToken 'foundation' -CaFileStem 'issuing-r2-1' -Alias 'ATAP-PKI' -Port 80
    $urls.CrlUrl | Should -BeExactly 'http://atap-pki/pki/foundation/issuing-r2-1.crl'
    $urls.CertificateUrl | Should -BeExactly 'http://atap-pki/pki/foundation/issuing-r2-1.crt'
    $urls.CrlRelativePath | Should -BeExactly 'pki/foundation/issuing-r2-1.crl'
  }

  It 'includes a non-default port in the URL' {
    (Get-PkiDistributionUrl -OrganizationToken 'hhertz' -CaFileStem 'root-r1' -Alias 'atap-pki' -Port 8080).CrlUrl |
      Should -BeExactly 'http://atap-pki:8080/pki/hhertz/root-r1.crl'
  }

  It 'rejects path traversal and upper-case tokens' {
    { Get-PkiDistributionUrl -OrganizationToken '..' -CaFileStem 'root-r1' -Alias 'atap-pki' -Port 80 } | Should -Throw
    { Get-PkiDistributionUrl -OrganizationToken 'hhertz' -CaFileStem 'root/../x' -Alias 'atap-pki' -Port 80 } | Should -Throw
    { Get-PkiDistributionUrl -OrganizationToken 'HHERTZ' -CaFileStem 'root-r1' -Alias 'atap-pki' -Port 80 } | Should -Throw
  }

  It 'fails closed when neither a parameter nor a setting supplies the alias or port' {
    Mock -ModuleName $script:ModuleName Resolve-PkiSetting { $null }
    { Get-PkiDistributionUrl -OrganizationToken 'hhertz' -CaFileStem 'root-r1' -Port 80 } | Should -Throw '*Pki.CrlAlias*'
    { Get-PkiDistributionUrl -OrganizationToken 'hhertz' -CaFileStem 'root-r1' -Alias 'atap-pki' } | Should -Throw '*Pki.CrlServerPort*'
  }

  It 'reads the alias and port from the Pki settings section' {
    Mock -ModuleName $script:ModuleName Resolve-PkiSetting { 'atap-pki' } -ParameterFilter { $Member -eq 'CrlAlias' }
    Mock -ModuleName $script:ModuleName Resolve-PkiSetting { 80 } -ParameterFilter { $Member -eq 'CrlServerPort' }
    (Get-PkiDistributionUrl -OrganizationToken 'consulting' -CaFileStem 'root-r2').CrlUrl | Should -BeExactly 'http://atap-pki/pki/consulting/root-r2.crl'
    Should -Invoke -ModuleName $script:ModuleName Resolve-PkiSetting -Times 2 -Exactly
  }
}

Describe 'New-PkiCaConfiguration (T-1)' -Tag 'Unit' -Skip:$script:openSslMissing {
  It 'writes CDP and AIA lines equal to Get-PkiDistributionUrl, byte for byte, for <Role>' -ForEach @(
    @{ Role = 'Root' }
    @{ Role = 'Issuing' }
  ) {
    $config = if ($Role -eq 'Root') { $script:RootConfig } else { $script:IssuingConfig }
    $urls = if ($Role -eq 'Root') { $script:Urls.Root } else { $script:Urls.Issuing }
    $text = [System.IO.File]::ReadAllText($config.ConfigurationPath)
    $cdp = @([regex]::Matches($text, '(?m)^crlDistributionPoints = URI:(\S+)$') | ForEach-Object { $_.Groups[1].Value })
    $aia = @([regex]::Matches($text, '(?m)^authorityInfoAccess = caIssuers;URI:(\S+)$') | ForEach-Object { $_.Groups[1].Value })
    $cdp.Count | Should -BeGreaterThan 0
    $cdp | ForEach-Object { $_ | Should -BeExactly $urls.CrlUrl }
    $aia | ForEach-Object { $_ | Should -BeExactly $urls.CertificateUrl }
    $text | Should -Not -Match '\{[A-Za-z]+\}'
    $text | Should -Not -Match '(?m)^#(BEGIN|END)-ROLE'
  }

  It 'keeps only the subordinate-CA profiles in a root configuration' {
    $text = [System.IO.File]::ReadAllText($script:RootConfig.ConfigurationPath)
    $text | Should -Match '(?m)^\[ v3_root \]$'
    $text | Should -Match '(?m)^\[ v3_issuing_ca \]$'
    $text | Should -Match '(?m)^\[ v3_interception_ca \]$'
    $text | Should -Match '(?m)^\[ v3_device_ca \]$'
    $text | Should -Not -Match '(?m)^\[ server_cert \]$'
    $text | Should -Not -Match '(?m)^\[ code_signing_cert \]$'
  }

  It 'keeps only the end-entity profiles in an issuing configuration' {
    $text = [System.IO.File]::ReadAllText($script:IssuingConfig.ConfigurationPath)
    foreach ($section in 'server_cert', 'client_cert', 'code_signing_cert', 'data_encryption_cert', 'email_cert', 'crl_ext') {
      $text | Should -Match "(?m)^\[ $section \]$"
    }
    $text | Should -Not -Match '(?m)^\[ v3_root \]$'
    $text | Should -Not -Match '(?m)^\[ v3_issuing_ca \]$'
  }

  It 'renders IPv4 and IPv6 excluded ranges as address/mask pairs' {
    $text = [System.IO.File]::ReadAllText($script:RootConfig.ConfigurationPath)
    $text | Should -Match '(?m)^excluded;DNS\.0 = utat022$'
    $text | Should -Match '(?m)^excluded;DNS\.1 = \.lan$'
    $text | Should -Match '(?m)^excluded;IP\.\d+ = 192\.168\.0\.0/255\.255\.0\.0$'
    $text | Should -Match '(?m)^excluded;IP\.\d+ = 172\.16\.0\.0/255\.240\.0\.0$'
    $text | Should -Match '(?m)^excluded;IP\.\d+ = fc00::/fe00::$'
  }

  It 'initializes the CA directory state' {
    foreach ($item in 'index.txt', 'serial', 'crlnumber', 'newcerts', 'secrets') {
      Test-Path -LiteralPath (Join-Path $script:IssuingDir $item) | Should -BeTrue -Because $item
    }
  }

  It 'refuses a path OpenSSL configuration cannot hold safely' {
    { New-PkiCaConfiguration -Role Issuing -OrganizationToken 'testorg' -CaFileStem 'x-1' -CaDirectory (Join-Path $TestDrive 'bad#dir') `
        -CaCertificatePath 'c.crt' -CaPrivateKeyPath 'k.pem' -CrlValidityDays 30 -Alias 'atap-pki' -Port 80 -Confirm:$false } | Should -Throw '*cannot hold safely*'
  }

  It 'refuses to replace an existing configuration without -Force' {
    { New-PkiCaConfiguration -Role Issuing -OrganizationToken 'testorg' -CaFileStem 'issuing-r9-1' -CaDirectory $script:IssuingDir `
        -CaCertificatePath (Join-Path $script:IssuingDir 'issuing-r9-1.crt') -CaPrivateKeyPath (Join-Path $script:IssuingDir 'issuing-r9-1.key.pem') `
        -CrlValidityDays 30 -Alias 'atap-pki' -Port 80 -Confirm:$false } | Should -Throw '*already exists*'
  }

  It 'writes nothing under -WhatIf' {
    $directory = Join-Path $TestDrive 'whatif-ca'
    New-PkiCaConfiguration -Role Issuing -OrganizationToken 'testorg' -CaFileStem 'w-1' -CaDirectory $directory `
      -CaCertificatePath (Join-Path $directory 'w.crt') -CaPrivateKeyPath (Join-Path $directory 'w.key') -CrlValidityDays 30 -Alias 'atap-pki' -Port 80 -WhatIf
    Test-Path -LiteralPath $directory | Should -BeFalse
  }
}

Describe 'Two-tier hierarchy (T-3)' -Tag 'Unit' -Skip:$script:openSslMissing {
  It 'creates a root with pathlen 1 and no CDP' {
    $text = Get-TestExtensionText -Path $script:RootCertificatePath -Extensions 'basicConstraints,crlDistributionPoints'
    $text | Should -Match 'CA:TRUE, pathlen:1'
    $text | Should -Not -Match 'URI:'
  }

  It 'creates an issuing CA with pathlen 0, the EKU bound and the root CDP and AIA' {
    $text = Get-TestExtensionText -Path $script:Issuing.CertificatePath -Extensions 'basicConstraints,extendedKeyUsage,crlDistributionPoints,authorityInfoAccess'
    $text | Should -Match 'CA:TRUE, pathlen:0'
    $text | Should -Match 'Code Signing'
    $text | Should -Match ([regex]::Escape("URI:$($script:Urls.Root.CrlUrl)"))
    $text | Should -Match ([regex]::Escape("URI:$($script:Urls.Root.CertificateUrl)"))
    $script:Issuing.Issuer | Should -Be 'C=US, O=Test Org, CN=Test Root CA R9'
  }

  It 'validates a leaf with OpenSSL -crl_check_all and with .NET CustomRootTrust' {
    $null = & $script:IssueLeaf 't3-leaf' 'ServerAuthentication'
    $leaf = Join-Path $script:IssuingDir 't3-leaf.crt'
    $rootCrl = Join-Path $script:Work 'root.crl'
    $issuingCrl = Join-Path $script:Work 'issuing.crl'
    (Invoke-TestOpenSsl -ArgumentList @('ca', '-gencrl', '-config', $script:RootConfig.ConfigurationPath, '-passin', "file:$script:Pass", '-out', $rootCrl)).ExitCode | Should -Be 0
    (Invoke-TestOpenSsl -ArgumentList @('ca', '-gencrl', '-config', $script:IssuingConfig.ConfigurationPath, '-passin', "file:$script:Pass", '-out', $issuingCrl)).ExitCode | Should -Be 0
    $bundle = Join-Path $script:Work 'crls.pem'
    [System.IO.File]::WriteAllText($bundle, [System.IO.File]::ReadAllText($rootCrl) + [System.IO.File]::ReadAllText($issuingCrl))

    $verify = Invoke-TestOpenSsl -ArgumentList @('verify', '-crl_check_all', '-CRLfile', $bundle, '-CAfile', $script:RootCertificatePath, '-untrusted', $script:Issuing.CertificatePath, $leaf)
    $verify.ExitCode | Should -Be 0 -Because $verify.Text

    $chain = [System.Security.Cryptography.X509Certificates.X509Chain]::new()
    try {
      $chain.ChainPolicy.TrustMode = [System.Security.Cryptography.X509Certificates.X509ChainTrustMode]::CustomRootTrust
      $chain.ChainPolicy.RevocationMode = [System.Security.Cryptography.X509Certificates.X509RevocationMode]::NoCheck
      $null = $chain.ChainPolicy.CustomTrustStore.Add([System.Security.Cryptography.X509Certificates.X509Certificate2]::new($script:RootCertificatePath))
      $null = $chain.ChainPolicy.ExtraStore.Add([System.Security.Cryptography.X509Certificates.X509Certificate2]::new($script:Issuing.CertificatePath))
      $chain.Build([System.Security.Cryptography.X509Certificates.X509Certificate2]::new($leaf)) | Should -BeTrue -Because (($chain.ChainStatus | ForEach-Object { $_.StatusInformation }) -join '; ')
      $chain.ChainElements.Count | Should -Be 3
    } finally {
      $chain.Dispose()
    }
  }

  It 'rejects a CA certificate minted by the issuing CA (pathlen 0 enforced)' {
    $request = New-TestLeafRequest -Directory $script:Work -Name 'rogue-ca'
    $extFile = Join-Path $script:Work 'rogue.ext'
    [System.IO.File]::WriteAllText($extFile, "basicConstraints=critical,CA:true`nkeyUsage=critical,keyCertSign,cRLSign`n")
    $rogue = Join-Path $script:Work 'rogue-ca.crt'
    (Invoke-TestOpenSsl -ArgumentList @('x509', '-req', '-in', $request.RequestPath, '-CA', $script:Issuing.CertificatePath,
        '-CAkey', (Join-Path $script:IssuingDir 'issuing-r9-1.key.pem'), '-passin', "file:$script:Pass", '-CAcreateserial',
        '-days', '30', '-extfile', $extFile, '-out', $rogue)).ExitCode | Should -Be 0
    $grandchild = New-TestLeafRequest -Directory $script:Work -Name 'grandchild'
    $grandchildCert = Join-Path $script:Work 'grandchild.crt'
    (Invoke-TestOpenSsl -ArgumentList @('x509', '-req', '-in', $grandchild.RequestPath, '-CA', $rogue, '-CAkey', $request.KeyPath,
        '-CAcreateserial', '-days', '30', '-out', $grandchildCert)).ExitCode | Should -Be 0
    $untrusted = Join-Path $script:Work 'untrusted.pem'
    [System.IO.File]::WriteAllText($untrusted, [System.IO.File]::ReadAllText($script:Issuing.CertificatePath) + [System.IO.File]::ReadAllText($rogue))
    $verify = Invoke-TestOpenSsl -ArgumentList @('verify', '-CAfile', $script:RootCertificatePath, '-untrusted', $untrusted, $grandchildCert)
    $verify.ExitCode | Should -Not -Be 0
    $verify.Text | Should -Match 'path length'
  }

  It 'refuses to sign an end-entity certificate with a root configuration' {
    $request = New-TestLeafRequest -Directory $script:Work -Name 'root-leaf'
    { New-SignedCertificate -CertificateRequestPath $request.RequestPath -CACertificatePath $script:RootCertificatePath `
        -CAEncryptedPrivateKeyPath (Join-Path $script:RootDir 'root-r9.key.pem') -CAEncryptionKeyPassPhrasePath $script:Pass `
        -CASigningCertificatesCertificatesIssuedDBPath (Join-Path $script:RootDir 'index.txt') -CertificateRequestConfigPath $script:RootConfig.ConfigurationPath `
        -CertificateProfile ServerAuthentication -ValidityPeriod 30 -ValidityPeriodUnits days -CertificatePath (Join-Path $script:Work 'root-leaf.crt') -Confirm:$false } |
      Should -Throw '*root configuration cannot sign end-entity*'
  }

  It 'refuses a CA database that differs from the one the configuration names' {
    $request = New-TestLeafRequest -Directory $script:Work -Name 'wrong-db'
    { New-SignedCertificate -CertificateRequestPath $request.RequestPath -CACertificatePath $script:Issuing.CertificatePath `
        -CAEncryptedPrivateKeyPath (Join-Path $script:IssuingDir 'issuing-r9-1.key.pem') -CAEncryptionKeyPassPhrasePath $script:Pass `
        -CASigningCertificatesCertificatesIssuedDBPath (Join-Path $script:Work 'index.txt') -CertificateRequestConfigPath $script:IssuingConfig.ConfigurationPath `
        -CertificateProfile ServerAuthentication -ValidityPeriod 30 -ValidityPeriodUnits days -CertificatePath (Join-Path $script:Work 'wrong-db.crt') -Confirm:$false } |
      Should -Throw '*differs from the database*'
  }

  It 'signs an interception CA with excluded name constraints, serverAuth only, capped at one year' {
    $request = New-TestLeafRequest -Directory $script:Work -Name 'interception'
    { New-PkiSubordinateCACertificate -CertificateRequestPath $request.RequestPath -RootConfigurationPath $script:RootConfig.ConfigurationPath `
        -CaProfile InterceptionCA -ValidityPeriod 2 -ValidityPeriodUnits years -CertificatePath (Join-Path $script:Work 'interception.crt') `
        -EncryptionKeyPassPhrasePath $script:Pass -Confirm:$false } | Should -Throw '*365-day*'
    $result = New-PkiSubordinateCACertificate -CertificateRequestPath $request.RequestPath -RootConfigurationPath $script:RootConfig.ConfigurationPath `
      -CaProfile InterceptionCA -ValidityPeriod 365 -ValidityPeriodUnits days -CertificatePath (Join-Path $script:Work 'interception.crt') `
      -EncryptionKeyPassPhrasePath $script:Pass -Confirm:$false
    $text = Get-TestExtensionText -Path $result.CertificatePath -Extensions 'nameConstraints,extendedKeyUsage,basicConstraints'
    $text | Should -Match 'Excluded:'
    $text | Should -Match 'DNS:utat022'
    $text | Should -Match 'IP:192\.168\.0\.0/255\.255\.0\.0'
    $text | Should -Not -Match 'Permitted:'
    $text | Should -Match 'TLS Web Server Authentication'
    $text | Should -Not -Match 'Code Signing'
    $text | Should -Match 'pathlen:0'
  }

  It 'signs a device issuing CA with clientAuth only, pathlen 0, capped at two years' {
    $request = New-TestLeafRequest -Directory $script:Work -Name 'device-ca'
    { New-PkiSubordinateCACertificate -CertificateRequestPath $request.RequestPath -RootConfigurationPath $script:RootConfig.ConfigurationPath `
        -CaProfile DeviceIssuingCA -ValidityPeriod 3 -ValidityPeriodUnits years -CertificatePath (Join-Path $script:Work 'device-ca.crt') `
        -EncryptionKeyPassPhrasePath $script:Pass -Confirm:$false } | Should -Throw '*730-day*'
    $result = New-PkiSubordinateCACertificate -CertificateRequestPath $request.RequestPath -RootConfigurationPath $script:RootConfig.ConfigurationPath `
      -CaProfile DeviceIssuingCA -ValidityPeriod 2 -ValidityPeriodUnits years -CertificatePath (Join-Path $script:Work 'device-ca.crt') `
      -EncryptionKeyPassPhrasePath $script:Pass -Confirm:$false
    $result.Profile | Should -Be 'DeviceIssuingCA'
    $text = Get-TestExtensionText -Path $result.CertificatePath -Extensions 'extendedKeyUsage,basicConstraints,keyUsage,crlDistributionPoints,authorityInfoAccess'
    $text | Should -Match 'TLS Web Client Authentication'
    $text | Should -Not -Match 'TLS Web Server Authentication'
    $text | Should -Not -Match 'Code Signing'
    $text | Should -Match 'pathlen:0'
    $text | Should -Match 'Certificate Sign, CRL Sign'
    $text | Should -Match 'URI:http'
    $script:DeviceCa = @{ CertificatePath = $result.CertificatePath; KeyPath = $request.KeyPath }
  }

  It 'lets the device issuing CA chain a clientAuth leaf but not a serverAuth leaf' {
    $untrusted = $script:DeviceCa.CertificatePath
    $leaves = foreach ($case in @(@{ Name = 'device-client'; Eku = 'clientAuth' }, @{ Name = 'device-server'; Eku = 'serverAuth' })) {
      $leafRequest = New-TestLeafRequest -Directory $script:Work -Name $case.Name
      $extFile = Join-Path $script:Work "$($case.Name).ext"
      [System.IO.File]::WriteAllText($extFile, "basicConstraints=critical,CA:false`nkeyUsage=critical,digitalSignature`nextendedKeyUsage=$($case.Eku)`n")
      $leafPath = Join-Path $script:Work "$($case.Name).crt"
      (Invoke-TestOpenSsl -ArgumentList @('x509', '-req', '-in', $leafRequest.RequestPath, '-CA', $script:DeviceCa.CertificatePath, '-CAkey', $script:DeviceCa.KeyPath,
          '-CAcreateserial', '-days', '30', '-extfile', $extFile, '-out', $leafPath)).ExitCode | Should -Be 0
      $leafPath
    }
    $client = Invoke-TestOpenSsl -ArgumentList @('verify', '-purpose', 'sslclient', '-CAfile', $script:RootCertificatePath, '-untrusted', $untrusted, $leaves[0])
    $client.ExitCode | Should -Be 0
    $server = Invoke-TestOpenSsl -ArgumentList @('verify', '-purpose', 'sslserver', '-CAfile', $script:RootCertificatePath, '-untrusted', $untrusted, $leaves[1])
    $server.ExitCode | Should -Not -Be 0
  }
  It 'refuses an issuing CA longer than five years' {
    { New-PkiSubordinateCACertificate -CertificateRequestPath $script:IssuingRequest.CertificateRequestPath -RootConfigurationPath $script:RootConfig.ConfigurationPath `
        -CaProfile IssuingCA -ValidityPeriod 6 -ValidityPeriodUnits years -CertificatePath (Join-Path $script:Work 'too-long.crt') `
        -EncryptionKeyPassPhrasePath $script:Pass -Confirm:$false } | Should -Throw '*1825-day*'
  }
}

Describe 'End-entity profiles (T-2, T-4)' -Tag 'Unit' -Skip:$script:openSslMissing {
  It '<CertificateProfile> carries the issuing CDP and AIA and the exact EKU and key usage' -ForEach @(
    @{ CertificateProfile = 'ServerAuthentication'; Eku = 'TLS Web Server Authentication'; KeyUsage = 'Digital Signature, Key Encipherment' }
    @{ CertificateProfile = 'ClientAuthentication'; Eku = 'TLS Web Client Authentication'; KeyUsage = 'Digital Signature' }
    @{ CertificateProfile = 'CodeSigning'; Eku = 'Code Signing'; KeyUsage = 'Digital Signature' }
    @{ CertificateProfile = 'DataEncryption'; Eku = '1.3.6.1.4.1.311.80.1'; KeyUsage = 'Key Encipherment, Data Encipherment' }
    @{ CertificateProfile = 'EmailProtection'; Eku = 'E-mail Protection'; KeyUsage = 'Digital Signature, Key Encipherment' }
  ) {
    $name = "t4-$($CertificateProfile.ToLowerInvariant())"
    $null = & $script:IssueLeaf $name $CertificateProfile
    $text = Get-TestExtensionText -Path (Join-Path $script:IssuingDir "$name.crt") -Extensions 'basicConstraints,keyUsage,extendedKeyUsage,crlDistributionPoints,authorityInfoAccess'
    $text | Should -Match 'CA:FALSE'
    $text | Should -Match ([regex]::Escape($KeyUsage))
    $text | Should -Match ([regex]::Escape($Eku))
    $text | Should -Match ([regex]::Escape("URI:$($script:Urls.Issuing.CrlUrl)"))
    $text | Should -Match ([regex]::Escape("URI:$($script:Urls.Issuing.CertificateUrl)"))
  }

  It 'issues a 730-day server leaf and refuses 731 days (D-10)' {
    $leaf = & $script:IssueLeaf 't4-server-730' 'ServerAuthentication' 730
    $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($leaf.FullName)
    [math]::Round(($certificate.NotAfter - $certificate.NotBefore).TotalDays) | Should -Be 730
    { & $script:IssueLeaf 't4-server-731' 'ServerAuthentication' 731 } | Should -Throw '*730-day policy maximum*'
  }

  It 'issues the CA CDP, not the CDP or CA flag a CSR asks for (T-2, CDP injection)' {
    $null = & $script:IssueLeaf 't2-injection' 'ServerAuthentication' 30 @(
      'subjectAltName=DNS:inject.example.test'
      'crlDistributionPoints=URI:http://evil.example.test/evil.crl'
      'basicConstraints=critical,CA:true'
      'extendedKeyUsage=codeSigning'
    )
    $text = Get-TestExtensionText -Path (Join-Path $script:IssuingDir 't2-injection.crt') -Extensions 'subjectAltName,crlDistributionPoints,basicConstraints,extendedKeyUsage'
    $text | Should -Not -Match 'evil\.example\.test'
    $text | Should -Match ([regex]::Escape("URI:$($script:Urls.Issuing.CrlUrl)"))
    $text | Should -Match 'CA:FALSE'
    $text | Should -Not -Match 'Code Signing'
    $text | Should -Match 'DNS:inject\.example\.test'
  }

  It 'keeps a copy of every issued certificate in newcerts' {
    @(Get-ChildItem -LiteralPath (Join-Path $script:IssuingDir 'newcerts') -Filter '*.pem').Count | Should -BeGreaterThan 0
  }
}

Describe 'New-CACertificate with the flat-root AUdefault.cnf' -Tag 'Unit' -Skip:$script:openSslMissing {
  It 'creates a v3_ca root with no ATAP_PKI_CA_* environment variables set and restores the environment' {
    $directory = Join-Path $TestDrive 'flat'
    $null = New-Item -ItemType Directory -Path $directory -Force
    $key = Join-Path $directory 'flat.key.pem'
    $null = New-EncryptedPrivateKey -EncryptedPrivateKeyPath $key -EncryptionKeyPassPhrasePath $script:Pass -Confirm:$false
    $saved = [Environment]::GetEnvironmentVariable('ATAP_PKI_CA_DATABASE', 'Process')
    [Environment]::SetEnvironmentVariable('ATAP_PKI_CA_DATABASE', $null, 'Process')
    try {
      $certificate = New-CACertificate -DistinguishedNameHash (New-DistinguishedNameHash -CN 'Flat Test Root' -O 'Test Org' -C 'US') `
        -EncryptedPrivateKeyPath $key -EncryptionKeyPassPhrasePath $script:Pass -ValidityPeriod 1 -ValidityPeriodUnits years `
        -CertificatePath (Join-Path $directory 'flat.crt') -CertificateRequestConfigPath (Join-Path $script:ModuleRoot 'CertificateRequestConfigurations\AUdefault.cnf') -Confirm:$false
      (Get-TestExtensionText -Path $certificate.FullName -Extensions 'basicConstraints') | Should -Match 'pathlen:0'
      [Environment]::GetEnvironmentVariable('ATAP_PKI_CA_DATABASE', 'Process') | Should -BeNullOrEmpty
    } finally {
      [Environment]::SetEnvironmentVariable('ATAP_PKI_CA_DATABASE', $saved, 'Process')
    }
  }

  It 'refuses an extension profile the configuration does not define' {
    { New-CACertificate -DistinguishedNameHash (New-DistinguishedNameHash -CN 'x') -EncryptedPrivateKeyPath $script:Pass -EncryptionKeyPassPhrasePath $script:Pass `
        -ValidityPeriod 1 -ValidityPeriodUnits years -CertificatePath (Join-Path $TestDrive 'x.crt') `
        -CertificateRequestConfigPath (Join-Path $script:ModuleRoot 'CertificateRequestConfigurations\AUdefault.cnf') -ExtensionProfile v3_root -Confirm:$false } |
      Should -Throw '*no `[ v3_root `] section*'
  }
}

Describe 'Transient passphrase files' -Tag 'Unit' {
  It 'resolves a SecretName into a restricted file and removes it after use' {
    InModuleScope $script:ModuleName {
      Mock Get-SecretATAP { 'synthetic-secret-value' }
      $directory = Join-Path $TestDrive 'secrets'
      $null = New-Item -ItemType Directory -Path $directory -Force
      $path = New-PkiTransientPassphraseFile -SecretName 'PKI.Test.Passphrase' -Directory $directory
      [System.IO.File]::ReadAllText($path) | Should -Be "synthetic-secret-value`n"
      Remove-PkiTransientPassphraseFile -Path $path
      Test-Path -LiteralPath $path | Should -BeFalse
      Should -Invoke Get-SecretATAP -Times 1 -Exactly -ParameterFilter { $SecretName -eq 'PKI.Test.Passphrase' }
    }
  }

  It 'refuses an empty secret and leaves no file behind' {
    InModuleScope $script:ModuleName {
      Mock Get-SecretATAP { '' }
      $directory = Join-Path $TestDrive 'secrets-empty'
      $null = New-Item -ItemType Directory -Path $directory -Force
      { New-PkiTransientPassphraseFile -SecretName 'PKI.Test.Empty' -Directory $directory } | Should -Throw '*empty value*'
      @(Get-ChildItem -LiteralPath $directory).Count | Should -Be 0
    }
  }
}

Describe 'Resolve-PkiSetting with the real Get-PVal' -Tag 'Unit' -Skip:($null -eq (Get-Command -Name 'Get-PVal' -ErrorAction SilentlyContinue)) {
  BeforeAll {
    $script:SavedSettings = $global:settings
    # Plain hashtables throughout: Get-PVal does not walk ordered dictionaries.
    $global:settings = @{ Pki = @{
        CrlAlias = 'atap-pki'; CrlServerPort = 80; CrlWarningDays = @{ Issuing = 21 }; CrlFlushHosts = @('host-a', 'host-b')
        Organizations = @(@{ Token = 'foundation'; RootGeneration = 'R2'; IssuingCaName = 'ATAP Foundation Issuing CA R2-1' })
      } }
  }
  AfterAll { $global:settings = $script:SavedSettings }

  It 'reads scalars, nested hashtables and arrays from the Pki section, and $null for a missing member' {
    InModuleScope $script:ModuleName {
      Resolve-PkiSetting -Member 'CrlAlias' | Should -Be 'atap-pki'
      Resolve-PkiSetting -Member 'CrlServerPort' | Should -Be 80
      (Resolve-PkiSetting -Member 'CrlWarningDays')['Issuing'] | Should -Be 21
      @(Resolve-PkiSetting -Member 'CrlFlushHosts') | Should -Be @('host-a', 'host-b')
      Resolve-PkiSetting -Member 'CrlPublishPath' | Should -BeNullOrEmpty
      (Get-PkiOrganizationSetting).IssuingCaFileStem | Should -Be 'issuing-r2-1'
    }
    (Get-PkiDistributionUrl -OrganizationToken 'foundation' -CaFileStem 'issuing-r2-1').CrlUrl | Should -Be 'http://atap-pki/pki/foundation/issuing-r2-1.crl'
  }
}