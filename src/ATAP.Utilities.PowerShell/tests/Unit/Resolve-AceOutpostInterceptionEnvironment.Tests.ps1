BeforeAll {
  . (Join-Path $PSScriptRoot '..\..\public\Resolve-AceOutpostInterceptionEnvironment.ps1')
  if (Get-Module -ListAvailable -Name PSFramework) { Import-Module PSFramework -ErrorAction SilentlyContinue }

  $script:selector = 'ATAP_ACEOUTPOST_ENVIRONMENT'
  $script:originalSelector = [Environment]::GetEnvironmentVariable($script:selector, 'Process')

  function New-TestRootPem([string]$Path, [switch]$NotCa) {
    $rsa = [System.Security.Cryptography.RSA]::Create(2048)
    try {
      $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
        'CN=Test Interception Root', $rsa, [System.Security.Cryptography.HashAlgorithmName]::SHA256,
        [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
      $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new(-not $NotCa, $false, 0, $true))
      $certificate = $request.CreateSelfSigned([DateTimeOffset]::UtcNow.AddMinutes(-5), [DateTimeOffset]::UtcNow.AddDays(1))
      try {
        Set-Content -LiteralPath $Path -Value $certificate.ExportCertificatePem() -NoNewline
        [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($certificate.RawData))
      } finally { $certificate.Dispose() }
    } finally { $rsa.Dispose() }
  }

  function New-TestMap([hashtable]$Environments) {
    $path = Join-Path $TestDrive ('map-' + [guid]::NewGuid().ToString('N') + '.json')
    @{ schemaVersion = 1; environments = $Environments } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $path
    $path
  }

  # A disposable root and certificates issued under it, for PEM bundle tests. Keys stay in memory.
  function New-TestCertificate {
    param([string]$Name, $Issuer, [switch]$NotCa, [int]$ValidFromHours = -1, [int]$ValidToHours = 12)
    $rsa = [System.Security.Cryptography.RSA]::Create(2048)
    $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new(
      "CN=$Name", $rsa, [System.Security.Cryptography.HashAlgorithmName]::SHA256,
      [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new(-not $NotCa, $false, 0, $true))
    $from = [DateTimeOffset]::UtcNow.AddHours($ValidFromHours)
    $to = [DateTimeOffset]::UtcNow.AddHours($ValidToHours)
    if ($null -eq $Issuer) { return $request.CreateSelfSigned([DateTimeOffset]::UtcNow.AddHours(-48), [DateTimeOffset]::UtcNow.AddHours(48)) }
    $issued = $request.Create($Issuer, $from, $to, [guid]::NewGuid().ToByteArray())
    [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::CopyWithPrivateKey($issued, $rsa)
  }

  function Get-TestSha256($Certificate) { [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($Certificate.RawData)) }

  function New-TestBundleMap([object[]]$Certificates, [string]$Pin, [string]$Extra) {
    $path = Join-Path $TestDrive ('bundle-' + [guid]::NewGuid().ToString('N') + '.pem')
    $text = (@($Certificates | ForEach-Object { $_.ExportCertificatePem() }) -join "`n") + "`n" + $Extra
    Set-Content -LiteralPath $path -Value $text -NoNewline
    New-TestMap @{ Production = @{ proxyPort = 50055; rootPemPath = $path; rootCertificateSha256 = $Pin } }
  }

  $script:bundleRoot = New-TestCertificate -Name 'Test Foundation Root'
  $script:otherRoot = New-TestCertificate -Name 'Test Other Root'
  $script:interception = New-TestCertificate -Name 'Test Interception CA' -Issuer $script:bundleRoot
  $script:bundlePin = Get-TestSha256 $script:bundleRoot

  $script:pem = Join-Path $TestDrive 'root.pem'
  $script:pin = New-TestRootPem -Path $script:pem
  $script:protectedSddl = 'O:BAG:BAD:PAI(A;;FA;;;SY)(A;;FA;;;BA)(A;;0x1200a9;;;BU)'
}

Describe 'Resolve-AceOutpostInterceptionEnvironment' -Tag 'Unit' {
  BeforeEach {
    [Environment]::SetEnvironmentVariable($script:selector, $null, 'Process')
    # Files in TestDrive are owned by the test user; model the protected ACL the real Public folder carries.
    Mock Get-Acl { $s = [System.Security.AccessControl.FileSecurity]::new(); $s.SetSecurityDescriptorSddlForm($script:protectedSddl); $s }
    $script:map = New-TestMap @{ Production = @{ proxyPort = 50055; rootPemPath = $script:pem; rootCertificateSha256 = $script:pin } }
  }

  AfterAll {
    [Environment]::SetEnvironmentVariable($script:selector, $script:originalSelector, 'Process')
  }

  It 'ResolveEnvironment_ExplicitProduction_ReturnsPortAndPem' {
    $result = Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $script:map
    $result.Environment | Should -BeExactly 'Production'
    $result.ProxyPort | Should -Be 50055
    $result.RootPemPath | Should -Be $script:pem
    $result.RootCertificateSha256 | Should -Be $script:pin
    $result.Source | Should -Be 'Parameter'
    $result.EnvironmentMapSha256 | Should -BeExactly (Get-FileHash -LiteralPath $script:map).Hash
    $result.RootPemSha256 | Should -BeExactly (Get-FileHash -LiteralPath $script:pem).Hash
  }

  It 'ResolveEnvironment_RejectsCrossTierCanonicalPort' -ForEach @(
    @{ Tier = 'Production'; WrongPort = 50059 }
    @{ Tier = 'Experimental'; WrongPort = 50057 }
    @{ Tier = 'Development'; WrongPort = 50056 }
    @{ Tier = 'Integration'; WrongPort = 50055 }
    @{ Tier = 'QA'; WrongPort = 50058 }
  ) {
    $map = New-TestMap @{ $Tier = @{ proxyPort = $WrongPort; rootPemPath = $script:pem; rootCertificateSha256 = $script:pin } }
    { Resolve-AceOutpostInterceptionEnvironment -Environment $Tier -MapPath $map } | Should -Throw '*proxy port must be*'
  }

  It 'ResolveEnvironment_SelectorInProcessAnyCasing_UsesSelector' {
    [Environment]::SetEnvironmentVariable($script:selector, ' production ', 'Process')
    $result = Resolve-AceOutpostInterceptionEnvironment -MapPath $script:map
    $result.Environment | Should -BeExactly 'Production'
    $result.Source | Should -Be 'Process'
  }

  It 'ResolveEnvironment_NoSelector_RefusesWithInstruction' {
    if ([Environment]::GetEnvironmentVariable($script:selector, 'User')) {
      Set-ItResult -Skipped -Because 'the User-scope selector is set on this host'
      return
    }
    { Resolve-AceOutpostInterceptionEnvironment -MapPath $script:map } | Should -Throw '*No AceOutpost environment is selected*ATAP_ACEOUTPOST_ENVIRONMENT*'
  }

  It 'ResolveEnvironment_UnknownSelectorValue_Throws' {
    [Environment]::SetEnvironmentVariable($script:selector, 'Staging', 'Process')
    { Resolve-AceOutpostInterceptionEnvironment -MapPath $script:map } | Should -Throw "*'Staging'*not an AceOutpost environment name*"
  }

  It 'ResolveEnvironment_PerDeveloperTierWithoutMapEntry_ThrowsNotConfigured' {
    [Environment]::SetEnvironmentVariable($script:selector, 'ExpWhertzing', 'Process')
    { Resolve-AceOutpostInterceptionEnvironment -MapPath $script:map } | Should -Throw "*no entry for 'ExpWhertzing'*no AceOutpost proxy configured*"
  }

  It 'ResolveEnvironment_PerDeveloperTierInMap_ReturnsMapSpelling' {
    $map = New-TestMap @{ ExpWhertzing = @{ proxyPort = 50060; rootPemPath = $script:pem; rootCertificateSha256 = $script:pin } }
    $result = Resolve-AceOutpostInterceptionEnvironment -Environment 'expwhertzing' -MapPath $map
    $result.Environment | Should -BeExactly 'ExpWhertzing'
    $result.ProxyPort | Should -Be 50060
  }

  It 'ResolveEnvironment_InvalidTierShape_RejectedByParameter' {
    { Resolve-AceOutpostInterceptionEnvironment -Environment 'Dev' -MapPath $script:map } | Should -Throw '*does not match*'
    { Resolve-AceOutpostInterceptionEnvironment -Environment 'Staging' -MapPath $script:map } | Should -Throw '*does not match*'
  }

  It 'ResolveEnvironment_EnvironmentMissingFromMap_Throws' {
    { Resolve-AceOutpostInterceptionEnvironment -Environment QA -MapPath $script:map } | Should -Throw "*no entry for 'QA'*"
  }

  It 'ResolveEnvironment_MissingMap_Throws' {
    { Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath (Join-Path $TestDrive 'absent.json') } | Should -Throw '*environment map was not found*'
  }

  It 'ResolveEnvironment_PortOutsideRange_Throws' {
    $map = New-TestMap @{ Production = @{ proxyPort = 8080; rootPemPath = $script:pem; rootCertificateSha256 = $script:pin } }
    { Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $map } | Should -Throw '*50000 to 50099*'
  }

  It 'ResolveEnvironment_UnknownEntryField_Throws' {
    $map = New-TestMap @{ Production = @{ proxyPort = 50055; rootPemPath = $script:pem; rootCertificateSha256 = $script:pin; extra = 1 } }
    { Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $map } | Should -Throw '*exactly proxyPort, rootPemPath and rootCertificateSha256*'
  }

  It 'ResolveEnvironment_PinMismatch_Throws' {
    $map = New-TestMap @{ Production = @{ proxyPort = 50055; rootPemPath = $script:pem; rootCertificateSha256 = ('A' * 64) } }
    { Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $map } | Should -Throw '*does not match the pinned SHA-256*'
  }

  It 'ResolveEnvironment_PemWithTwoCertificates_Throws' {
    $bundle = Join-Path $TestDrive 'bundle.pem'
    $second = Join-Path $TestDrive 'second.pem'
    $null = New-TestRootPem -Path $second
    Set-Content -LiteralPath $bundle -Value ((Get-Content $script:pem -Raw) + "`n" + (Get-Content $second -Raw))
    $map = New-TestMap @{ Production = @{ proxyPort = 50055; rootPemPath = $bundle; rootCertificateSha256 = $script:pin } }
    { Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $map } | Should -Throw '*only one self-signed certificate*'
  }

  It 'ResolveEnvironment_NotCertificateAuthority_Throws' {
    $leaf = Join-Path $TestDrive 'leaf.pem'
    $leafPin = New-TestRootPem -Path $leaf -NotCa
    $map = New-TestMap @{ Production = @{ proxyPort = 50055; rootPemPath = $leaf; rootCertificateSha256 = $leafPin } }
    { Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $map } | Should -Throw '*not a certificate authority*'
  }

  It 'ResolveEnvironment_BundleOfRootAndInterceptionCa_ReturnsRootIdentity' {
    $map = New-TestBundleMap -Certificates $script:bundleRoot, $script:interception -Pin $script:bundlePin
    $result = Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $map
    $result.RootCertificateSha256 | Should -Be $script:bundlePin
    $result.RootThumbprint | Should -Be $script:bundleRoot.Thumbprint
    @($result.IntermediateCertificateSha256) | Should -Be @(Get-TestSha256 $script:interception)
    # Consumers that read only the first certificate of the file must still get the root.
    $first = [System.Security.Cryptography.X509Certificates.X509Certificate2]::CreateFromPem((Get-Content -LiteralPath $result.RootPemPath -Raw))
    $first.Thumbprint | Should -Be $script:bundleRoot.Thumbprint
  }

  It 'ResolveEnvironment_SingleRoot_ReportsNoIntermediate' {
    $result = Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $script:map
    @($result.IntermediateCertificateSha256).Count | Should -Be 0
  }

  It 'ResolveEnvironment_BundleWithRootNotFirst_Throws' {
    $map = New-TestBundleMap -Certificates $script:interception, $script:bundleRoot -Pin $script:bundlePin
    { Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $map } | Should -Throw '*does not match the pinned SHA-256*'
  }

  It 'ResolveEnvironment_BundleWithForeignIntermediate_Throws' {
    $foreign = New-TestCertificate -Name 'Test Foreign CA' -Issuer $script:otherRoot
    $map = New-TestBundleMap -Certificates $script:bundleRoot, $foreign -Pin $script:bundlePin
    { Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $map } | Should -Throw '*does not chain to the pinned root*'
  }

  It 'ResolveEnvironment_BundleWithLeaf_Throws' {
    $leaf = New-TestCertificate -Name 'Test Leaf' -Issuer $script:bundleRoot -NotCa
    $map = New-TestBundleMap -Certificates $script:bundleRoot, $leaf -Pin $script:bundlePin
    { Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $map } | Should -Throw '*not a certificate authority*'
  }

  It 'ResolveEnvironment_BundleWithExpiredIntermediate_Throws' {
    $expired = New-TestCertificate -Name 'Test Expired CA' -Issuer $script:bundleRoot -ValidFromHours -24 -ValidToHours -1
    $map = New-TestBundleMap -Certificates $script:bundleRoot, $expired -Pin $script:bundlePin
    { Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $map } | Should -Throw '*does not chain to the pinned root*'
  }

  It 'ResolveEnvironment_BundleWithRepeatedCertificate_Throws' {
    $map = New-TestBundleMap -Certificates $script:bundleRoot, $script:interception, $script:interception -Pin $script:bundlePin
    { Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $map } | Should -Throw '*repeats a certificate*'
  }

  It 'ResolveEnvironment_BundleWithOtherPemBlock_Throws' {
    $map = New-TestBundleMap -Certificates $script:bundleRoot -Pin $script:bundlePin -Extra "-----BEGIN PRIVATE KEY-----`nAAAA`n-----END PRIVATE KEY-----"
    { Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $map } | Should -Throw '*only certificates*'
  }

  It 'ResolveEnvironment_UserWritableFile_Throws' {
    Mock Get-Acl { $s = [System.Security.AccessControl.FileSecurity]::new(); $s.SetSecurityDescriptorSddlForm('O:BAG:BAD:PAI(A;;FA;;;SY)(A;;FA;;;BA)(A;;0x1301bf;;;BU)'); $s }
    { Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $script:map } | Should -Throw '*can be changed by*S-1-5-32-545*'
  }

  It 'ResolveEnvironment_NonAdminOwner_Throws' {
    Mock Get-Acl { $s = [System.Security.AccessControl.FileSecurity]::new(); $s.SetSecurityDescriptorSddlForm('O:BUG:BAD:PAI(A;;FA;;;SY)(A;;FA;;;BA)'); $s }
    { Resolve-AceOutpostInterceptionEnvironment -Environment Production -MapPath $script:map } | Should -Throw '*is not owned by*'
  }
}
