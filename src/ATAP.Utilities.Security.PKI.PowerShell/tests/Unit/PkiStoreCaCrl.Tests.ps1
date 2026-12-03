#Requires -Version 7.0
# Pester 6.2+ tests for New-PkiStoreCaCertificateRevocationList (H30: CRLs for CAs whose keys are
# non-exportable keys in the certificate store) and for Test-PkiCertificateRevocationList with a DER
# CA certificate. Every CA is a throwaway in-memory RSA CA; no certificate store, live CA key,
# registry, network or secret store is touched. State folders live under TestDrive.

BeforeDiscovery {
  $script:openSslMissing = $null -eq (Get-Command -Name 'openssl' -CommandType Application -ErrorAction SilentlyContinue)
}

BeforeAll {
  $script:ModuleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  $script:ModuleName = 'ATAP.Utilities.Security.PKI.PowerShell'
  Import-Module (Join-Path $script:ModuleRoot "$script:ModuleName.psd1") -Force -ErrorAction Stop -DisableNameChecking

  function script:New-TestCa {
    param([string] $Name = 'Test Device CA', [switch] $NotCa, [switch] $NoCrlSign)
    $rsa = [System.Security.Cryptography.RSA]::Create(3072)
    $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new("CN=$Name, O=ATAP Test", $rsa, 'SHA384', [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new(-not $NotCa, $true, 0, $true))
    $usage = [System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]::KeyCertSign
    if (-not $NoCrlSign) { $usage = $usage -bor [System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]::CrlSign }
    if ($NotCa) { $usage = [System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]::DigitalSignature }
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509KeyUsageExtension]::new($usage, $true))
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509SubjectKeyIdentifierExtension]::new($request.PublicKey, $false))
    $request.CreateSelfSigned([datetimeoffset]::UtcNow.AddDays(-1), [datetimeoffset]::UtcNow.AddYears(2))
  }
}

AfterAll {
  Remove-Module 'ATAP.Utilities.Security.PKI.PowerShell' -Force -ErrorAction SilentlyContinue
}

Describe 'New-PkiStoreCaCertificateRevocationList' -Tag 'Unit' -Skip:$script:openSslMissing {
  BeforeEach {
    $script:state = Join-Path $TestDrive ('state-' + [guid]::NewGuid().ToString('N'))
    $script:ca = New-TestCa
  }
  AfterEach {
    if ($script:ca) { $script:ca.Dispose() }
  }

  It 'signs an empty first CRL numbered 0x1000 that verifies against the CA' {
    $result = New-PkiStoreCaCertificateRevocationList -IssuerCertificate $script:ca -CaFileStem 'device-test-r2-1' -StatePath $script:state -CrlValidityDays 30 -Confirm:$false
    $result.IsValid | Should -BeTrue
    $result.SignatureValid | Should -BeTrue
    $result.AuthorityKeyIdentifierMatches | Should -BeTrue
    $result.CrlNumber | Should -Be '4096'
    $result.CaFileStem | Should -Be 'device-test-r2-1'
    @($result.RevokedSerialNumbers).Count | Should -Be 0
    $result.RemainingDays | Should -BeGreaterThan 29
    $result.RemainingDays | Should -BeLessOrEqual 30
    (Get-Content -LiteralPath (Join-Path $script:state 'crlnumber') -Raw) | Should -Be '4096'
    Test-Path -LiteralPath (Join-Path $script:state 'crl\device-test-r2-1.crl') | Should -BeTrue
    # The state folder keeps the CA certificate as DER.
    [System.IO.File]::ReadAllBytes((Join-Path $script:state 'device-test-r2-1.crt'))[0] | Should -Be 0x30
  }

  It 'lists revoked serials, increments the CRL number and passes the previous-CRL check' {
    $null = New-PkiStoreCaCertificateRevocationList -IssuerCertificate $script:ca -CaFileStem 'device-test-r2-1' -StatePath $script:state -Confirm:$false
    @(
      [ordered]@{ SerialNumberHex = '1A2B3C4D5E6F708192A3B4C5D6E7F801'; RevokedUtc = '2026-12-03T10:00:00Z'; Reason = 'KeyCompromise' }
      [ordered]@{ SerialNumberHex = '0102030405060708090A0B0C0D0E0F10'; RevokedUtc = '2026-12-03T11:00:00Z'; Reason = 'Unspecified' }
    ) | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $script:state 'revoked.json')
    $result = New-PkiStoreCaCertificateRevocationList -IssuerCertificate $script:ca -CaFileStem 'device-test-r2-1' -StatePath $script:state -Confirm:$false
    $result.IsValid | Should -BeTrue
    $result.CrlNumber | Should -Be '4097'
    $result.RevokedSerialNumbers | Should -Contain '1A2B3C4D5E6F708192A3B4C5D6E7F801'
    $result.RevokedSerialNumbers | Should -Contain '0102030405060708090A0B0C0D0E0F10'
  }

  It 'never reuses a number lower than the CRL in place, even if crlnumber was reset' {
    $null = New-PkiStoreCaCertificateRevocationList -IssuerCertificate $script:ca -CaFileStem 'device-test-r2-1' -StatePath $script:state -Confirm:$false
    $null = New-PkiStoreCaCertificateRevocationList -IssuerCertificate $script:ca -CaFileStem 'device-test-r2-1' -StatePath $script:state -Confirm:$false
    Remove-Item -LiteralPath (Join-Path $script:state 'crlnumber')
    $result = New-PkiStoreCaCertificateRevocationList -IssuerCertificate $script:ca -CaFileStem 'device-test-r2-1' -StatePath $script:state -Confirm:$false
    $result.CrlNumber | Should -Be '4098'
  }

  It 'writes nothing under -WhatIf' {
    $null = New-PkiStoreCaCertificateRevocationList -IssuerCertificate $script:ca -CaFileStem 'device-test-r2-1' -StatePath $script:state -WhatIf
    Test-Path -LiteralPath $script:state | Should -BeFalse
  }

  It 'refuses a state folder that belongs to another CA' {
    $null = New-PkiStoreCaCertificateRevocationList -IssuerCertificate $script:ca -CaFileStem 'device-test-r2-1' -StatePath $script:state -Confirm:$false
    $other = New-TestCa -Name 'Other CA'
    try {
      { New-PkiStoreCaCertificateRevocationList -IssuerCertificate $other -CaFileStem 'device-test-r2-1' -StatePath $script:state -Confirm:$false } | Should -Throw '*refusing to mix CAs*'
    } finally { $other.Dispose() }
  }

  It 'keeps the previous CRL when revoked.json is invalid' {
    $first = New-PkiStoreCaCertificateRevocationList -IssuerCertificate $script:ca -CaFileStem 'device-test-r2-1' -StatePath $script:state -Confirm:$false
    '[{"SerialNumberHex":"XYZ","RevokedUtc":"2026-12-03T10:00:00Z"}]' | Set-Content -LiteralPath (Join-Path $script:state 'revoked.json')
    { New-PkiStoreCaCertificateRevocationList -IssuerCertificate $script:ca -CaFileStem 'device-test-r2-1' -StatePath $script:state -Confirm:$false } | Should -Throw '*invalid SerialNumberHex*'
    (Get-FileHash -LiteralPath $first.CrlPath -Algorithm SHA256).Hash | Should -Be $first.Sha256
    (Get-Content -LiteralPath (Join-Path $script:state 'crlnumber') -Raw) | Should -Be '4096'
  }

  It 'refuses duplicate serials and unknown reasons' {
    $null = New-Item -ItemType Directory -Path $script:state -Force
    '[{"SerialNumberHex":"01","RevokedUtc":"2026-12-03T10:00:00Z"},{"SerialNumberHex":"01","RevokedUtc":"2026-12-03T10:00:00Z"}]' | Set-Content -LiteralPath (Join-Path $script:state 'revoked.json')
    { New-PkiStoreCaCertificateRevocationList -IssuerCertificate $script:ca -CaFileStem 'device-test-r2-1' -StatePath $script:state -Confirm:$false } | Should -Throw '*twice*'
    '[{"SerialNumberHex":"01","RevokedUtc":"2026-12-03T10:00:00Z","Reason":"Bogus"}]' | Set-Content -LiteralPath (Join-Path $script:state 'revoked.json')
    { New-PkiStoreCaCertificateRevocationList -IssuerCertificate $script:ca -CaFileStem 'device-test-r2-1' -StatePath $script:state -Confirm:$false } | Should -Throw '*unknown Reason*'
  }

  It 'refuses a certificate that is not a CA, or a CA without cRLSign' {
    $leaf = New-TestCa -Name 'Leaf' -NotCa
    $noSign = New-TestCa -Name 'No CRL sign' -NoCrlSign
    try {
      { New-PkiStoreCaCertificateRevocationList -IssuerCertificate $leaf -CaFileStem 'device-test-r2-1' -StatePath $script:state -Confirm:$false } | Should -Throw '*not a CA*'
      { New-PkiStoreCaCertificateRevocationList -IssuerCertificate $noSign -CaFileStem 'device-test-r2-1' -StatePath $script:state -Confirm:$false } | Should -Throw '*cRLSign*'
    } finally { $leaf.Dispose(); $noSign.Dispose() }
  }

  It 'caps nextUpdate at the CA NotAfter' {
    $result = New-PkiStoreCaCertificateRevocationList -IssuerCertificate $script:ca -CaFileStem 'device-test-r2-1' -StatePath $script:state -CrlValidityDays 3650 -Confirm:$false
    $result.IsValid | Should -BeTrue
    $result.NextUpdate | Should -BeLessOrEqual $script:ca.NotAfter.ToUniversalTime().AddSeconds(1)
  }

  It 'is validated by Windows CryptoAPI (certutil) as signed by the CA' -Skip:(-not $IsWindows) {
    $result = New-PkiStoreCaCertificateRevocationList -IssuerCertificate $script:ca -CaFileStem 'device-test-r2-1' -StatePath $script:state -Confirm:$false
    $dump = & certutil.exe -dump $result.CrlPath 2>&1 | Out-String
    $LASTEXITCODE | Should -Be 0
    $dump | Should -Match 'CRL Number=1000'
    $verify = & certutil.exe -verify $result.CrlPath $result.CaCertificatePath 2>&1 | Out-String
    $LASTEXITCODE | Should -Be 0
    $verify | Should -Match 'CRL signature is valid'
    $verify | Should -Match 'CA Key Id matches Key Id'
  }
}

Describe 'Test-PkiCertificateRevocationList with a DER CA certificate' -Tag 'Unit' -Skip:$script:openSslMissing {
  # OpenSSL 3.1 cannot read a DER file given to -CAfile; later versions can. Published .crt files
  # and store-CA state folders are DER, so the check must not depend on which openssl is on PATH.
  BeforeAll {
    $script:derCa = New-TestCa -Name 'DER CA'
    $script:derState = Join-Path $TestDrive 'der-state'
    $script:derCrl = New-PkiStoreCaCertificateRevocationList -IssuerCertificate $script:derCa -CaFileStem 'device-der-r2-1' -StatePath $script:derState -Confirm:$false
    $script:pemPath = Join-Path $TestDrive 'der-ca.pem'
    Set-Content -LiteralPath $script:pemPath -Value $script:derCa.ExportCertificatePem() -Encoding ascii
  }
  AfterAll {
    if ($script:derCa) { $script:derCa.Dispose() }
  }

  It 'verifies the signature against a DER and a PEM CA certificate alike' {
    $der = Test-PkiCertificateRevocationList -CrlPath $script:derCrl.CrlPath -CaCertificatePath $script:derCrl.CaCertificatePath
    $pem = Test-PkiCertificateRevocationList -CrlPath $script:derCrl.CrlPath -CaCertificatePath $script:pemPath
    $der.SignatureValid | Should -BeTrue
    $der.IsValid | Should -BeTrue
    $pem.SignatureValid | Should -BeTrue
  }

  It 'verifies a DER CA certificate when OpenSSL 3.1 is first on PATH' {
    # Pins the defect found on UTAT022, where C:\Program Files\OpenSSL\bin (3.1.4) leads the
    # machine PATH that the publisher and health tasks run under.
    $openSsl31 = @(Get-Command -Name 'openssl' -CommandType Application -All -ErrorAction SilentlyContinue) +
      @(Get-Item -LiteralPath (Join-Path $env:ProgramFiles 'OpenSSL\bin\openssl.exe') -ErrorAction SilentlyContinue) |
      ForEach-Object { if ($_.Source) { $_.Source } else { $_.FullName } } |
      Select-Object -Unique |
      Where-Object { (& $_ version 2>$null) -match '^OpenSSL 3\.1\.' } |
      Select-Object -First 1
    if (-not $openSsl31) {
      Set-ItResult -Skipped -Because 'no OpenSSL 3.1.x is installed on this host'
      return
    }
    $savedPath = $env:PATH
    try {
      $env:PATH = (Split-Path -Parent $openSsl31) + [System.IO.Path]::PathSeparator + $savedPath
      # Precondition: this OpenSSL really cannot read the DER CAfile directly.
      $null = & $openSsl31 crl -inform DER -in $script:derCrl.CrlPath -noout -CAfile $script:derCrl.CaCertificatePath 2>&1
      $LASTEXITCODE | Should -Not -Be 0 -Because 'OpenSSL 3.1 rejects a DER -CAfile; otherwise this test proves nothing'
      $result = Test-PkiCertificateRevocationList -CrlPath $script:derCrl.CrlPath -CaCertificatePath $script:derCrl.CaCertificatePath
      $result.SignatureValid | Should -BeTrue
      $result.IsValid | Should -BeTrue
    } finally {
      $env:PATH = $savedPath
    }
  }

  It 'removes its temporary PEM copy' {
    $before = @(Get-ChildItem -LiteralPath ([System.IO.Path]::GetTempPath()) -Filter 'pki-crl-ca-*.pem' -ErrorAction SilentlyContinue).Count
    $null = Test-PkiCertificateRevocationList -CrlPath $script:derCrl.CrlPath -CaCertificatePath $script:derCrl.CaCertificatePath
    @(Get-ChildItem -LiteralPath ([System.IO.Path]::GetTempPath()) -Filter 'pki-crl-ca-*.pem' -ErrorAction SilentlyContinue).Count | Should -Be $before
  }

  It 'still rejects a CRL signed by another CA' {
    $other = New-TestCa -Name 'Other DER CA'
    try {
      $otherCrl = New-PkiStoreCaCertificateRevocationList -IssuerCertificate $other -CaFileStem 'device-other-r2-1' -StatePath (Join-Path $TestDrive 'other-state') -Confirm:$false
      $result = Test-PkiCertificateRevocationList -CrlPath $otherCrl.CrlPath -CaCertificatePath $script:derCrl.CaCertificatePath
      $result.SignatureValid | Should -BeFalse
      $result.IsValid | Should -BeFalse
    } finally { $other.Dispose() }
  }
}
