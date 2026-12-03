#Requires -Version 7.0
# Pester 6.2+ tests for CRL delivery: the HTTP server (design test T-8), health signals and the
# publisher's cadence (T-9), and the registration functions (scheduled tasks, URL reservation,
# firewall rule), which are tested with -WhatIf and mocks only. The server listens on a free
# loopback port in 50020-50099. No task, firewall rule, URL reservation, event source, store,
# secret or remote host is touched.

BeforeDiscovery {
  $script:openSslMissing = $null -eq (Get-Command -Name 'openssl' -CommandType Application -ErrorAction SilentlyContinue)
}

BeforeAll {
  $script:ModuleRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
  $script:ModuleName = 'ATAP.Utilities.Security.PKI.PowerShell'
  $script:ManifestPath = Join-Path $script:ModuleRoot "$script:ModuleName.psd1"
  Import-Module $script:ManifestPath -Force -ErrorAction Stop -DisableNameChecking
  $script:OpenSsl = (Get-Command -Name 'openssl' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source

  function script:Invoke-TestOpenSsl {
    param([Parameter(Mandatory)] [string[]] $ArgumentList)
    $output = @(& $script:OpenSsl @ArgumentList 2>&1 | ForEach-Object { [string]$_ })
    [PSCustomObject]@{ ExitCode = $LASTEXITCODE; Text = ($output -join "`n") }
  }

  # A disposable root -> issuing hierarchy laid out as the publisher expects:
  # <CaBase>\<token>\<issuing stem>\ca.cnf
  function script:New-TestCaTree {
    param([Parameter(Mandatory)] [string] $CaBase, [Parameter(Mandatory)] [string] $Token)
    $pass = Join-Path $CaBase "$Token-pass.txt"
    $null = New-Item -ItemType Directory -Path $CaBase -Force
    [System.IO.File]::WriteAllText($pass, "synthetic-test-passphrase`n")
    $rootDir = Join-Path $CaBase "$Token\root-r9"
    $issuingDir = Join-Path $CaBase "$Token\issuing-r9-1"
    $rootConfig = New-PkiCaConfiguration -Role Root -OrganizationToken $Token -CaFileStem 'root-r9' -CaDirectory $rootDir `
      -CaCertificatePath (Join-Path $rootDir 'root-r9.crt') -CaPrivateKeyPath (Join-Path $rootDir 'root-r9.key.pem') -CrlValidityDays 365 -Alias 'atap-pki' -Port 80 -Confirm:$false
    $issuingConfig = New-PkiCaConfiguration -Role Issuing -OrganizationToken $Token -CaFileStem 'issuing-r9-1' -CaDirectory $issuingDir `
      -CaCertificatePath (Join-Path $issuingDir 'issuing-r9-1.crt') -CaPrivateKeyPath (Join-Path $issuingDir 'issuing-r9-1.key.pem') -CrlValidityDays 30 -Alias 'atap-pki' -Port 80 -Confirm:$false
    $null = New-EncryptedPrivateKey -EncryptedPrivateKeyPath (Join-Path $rootDir 'root-r9.key.pem') -EncryptionKeyPassPhrasePath $pass -Confirm:$false
    $null = New-CACertificate -DistinguishedNameHash (New-DistinguishedNameHash -CN "Root R9 $Token" -O 'Test Org' -C 'US') -EncryptedPrivateKeyPath (Join-Path $rootDir 'root-r9.key.pem') `
      -EncryptionKeyPassPhrasePath $pass -ValidityPeriod 15 -ValidityPeriodUnits years -CertificatePath (Join-Path $rootDir 'root-r9.crt') `
      -CertificateRequestConfigPath $rootConfig.ConfigurationPath -ExtensionProfile v3_root -Confirm:$false
    $request = New-PkiIssuingCARequest -DistinguishedNameHash (New-DistinguishedNameHash -CN "Issuing R9-1 $Token" -O 'Test Org' -C 'US') `
      -EncryptedPrivateKeyPath (Join-Path $issuingDir 'issuing-r9-1.key.pem') -CertificateRequestPath (Join-Path $issuingDir 'issuing-r9-1.csr') -EncryptionKeyPassPhrasePath $pass -Confirm:$false
    $null = New-PkiSubordinateCACertificate -CertificateRequestPath $request.CertificateRequestPath -RootConfigurationPath $rootConfig.ConfigurationPath -CaProfile IssuingCA `
      -ValidityPeriod 5 -ValidityPeriodUnits years -CertificatePath (Join-Path $issuingDir 'issuing-r9-1.crt') -EncryptionKeyPassPhrasePath $pass -Confirm:$false
    [PSCustomObject]@{
      Pass = $pass; IssuingConfig = $issuingConfig.ConfigurationPath; IssuingDir = $issuingDir
      IssuingCertificate = Join-Path $issuingDir 'issuing-r9-1.crt'; IssuingKey = Join-Path $issuingDir 'issuing-r9-1.key.pem'
      RootConfig = $rootConfig.ConfigurationPath; RootCertificate = Join-Path $rootDir 'root-r9.crt'
      Organization = @{ Token = $Token; RootGeneration = 'R9'; IssuingCaName = "Test Issuing CA R9-1"; IssuingPassphraseSecretName = "PKI.Test.$Token" }
    }
  }

  # The plan's test range is 50020-50099, but Windows can reserve ports for Hyper-V/WinNAT
  # (netsh int ipv4 show excludedportrange), and http.sys cannot listen there. Skip excluded
  # ranges, fall back to 50441-50999, and prove each candidate with a real HttpListener.
  function script:Get-FreeTestPort {
    $excluded = @(& (Join-Path $env:SystemRoot 'System32\netsh.exe') int ipv4 show excludedportrange protocol=tcp 2>$null |
        ForEach-Object { if ($_ -match '^\s*(\d+)\s+(\d+)') { , @([int]$Matches[1], [int]$Matches[2]) } })
    $candidates = @((50020..50099 | Get-Random -Count 80) + (50441..50999 | Get-Random -Count 200)) |
      Where-Object { $port = $_; -not ($excluded | Where-Object { $port -ge $_[0] -and $port -le $_[1] }) }
    foreach ($candidate in $candidates) {
      $probe = [System.Net.HttpListener]::new()
      $probe.Prefixes.Add("http://localhost:$candidate/pki/")
      try { $probe.Start(); return $candidate } catch { continue } finally { if ($probe.IsListening) { $probe.Stop() }; $probe.Close() }
    }
    throw 'No free port for the CRL server test.'
  }

  # Sends one request with the path exactly as given: canonicalization is disabled so '..' and
  # percent-encoding reach the server unnormalized.
  function script:Invoke-RawHttp {
    param([int] $Port, [string] $Method, [string] $Path)
    $options = [System.UriCreationOptions]::new()
    $options.DangerousDisablePathAndQueryCanonicalization = $true
    $uri = [System.Uri]::new("http://localhost:$Port$Path", [ref]$options)
    $handler = [System.Net.Http.HttpClientHandler]::new()
    $handler.UseProxy = $false
    $client = [System.Net.Http.HttpClient]::new($handler)
    try {
      $message = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::new($Method), $uri)
      [int]$client.SendAsync($message).GetAwaiter().GetResult().StatusCode
    } finally {
      $client.Dispose()
    }
  }
}

AfterAll {
  Remove-Module 'ATAP.Utilities.Security.PKI.PowerShell' -Force -ErrorAction SilentlyContinue
}

Describe 'Start-PkiCrlServer (T-8)' -Tag 'Unit' {
  BeforeAll {
    $script:Publish = Join-Path $TestDrive 'publish'
    $folder = Join-Path $script:Publish 'pki\testorg'
    $null = New-Item -ItemType Directory -Path $folder -Force
    $script:CrlBytes = [byte[]](1..200 | ForEach-Object { $_ % 256 })
    $script:CrtBytes = [byte[]](200..1 | ForEach-Object { $_ % 256 })
    [System.IO.File]::WriteAllBytes((Join-Path $folder 'issuing-r9-1.crl'), $script:CrlBytes)
    [System.IO.File]::WriteAllBytes((Join-Path $folder 'issuing-r9-1.crt'), $script:CrtBytes)
    [System.IO.File]::WriteAllText((Join-Path $script:Publish 'secret.txt'), 'outside the pki tree')

    $script:Port = Get-FreeTestPort
    $script:Server = Start-ThreadJob -ArgumentList $script:ManifestPath, $script:Port, $script:Publish -ScriptBlock {
      param($ManifestPath, $Port, $Publish)
      Import-Module $ManifestPath -Force -DisableNameChecking
      Start-PkiCrlServer -Port $Port -PublishPath $Publish -OrganizationToken 'testorg' -ListenHost 'localhost' -Duration ([timespan]::FromMinutes(2)) -Confirm:$false
    }
    $script:Base = "http://localhost:$($script:Port)"
    $deadline = [datetime]::UtcNow.AddSeconds(20)
    $script:Ready = $false
    while (-not $script:Ready -and [datetime]::UtcNow -lt $deadline) {
      try { $script:Ready = (Invoke-RawHttp -Port $script:Port -Method 'HEAD' -Path '/pki/testorg/issuing-r9-1.crl') -eq 200 } catch { Start-Sleep -Milliseconds 250 }
    }
  }

  AfterAll {
    if ($script:Server) {
      Stop-Job -Job $script:Server -ErrorAction SilentlyContinue
      Remove-Job -Job $script:Server -Force -ErrorAction SilentlyContinue
    }
  }

  It 'starts and answers on the loopback test port' {
    $script:Ready | Should -BeTrue -Because (($script:Server | Receive-Job -Keep -ErrorAction SilentlyContinue) -join ' ')
  }

  It 'serves the exact CRL bytes with application/pkix-crl and a cache header' {
    $response = Invoke-WebRequest -Uri "$script:Base/pki/testorg/issuing-r9-1.crl" -NoProxy
    $response.StatusCode | Should -Be 200
    [string]$response.Headers['Content-Type'] | Should -Be 'application/pkix-crl'
    [string]$response.Headers['Cache-Control'] | Should -Be 'max-age=3600'
    [Convert]::ToHexString($response.Content) | Should -Be ([Convert]::ToHexString($script:CrlBytes))
  }

  It 'serves the CA certificate with application/pkix-cert' {
    $response = Invoke-WebRequest -Uri "$script:Base/pki/testorg/issuing-r9-1.crt" -NoProxy
    [string]$response.Headers['Content-Type'] | Should -Be 'application/pkix-cert'
    [Convert]::ToHexString($response.Content) | Should -Be ([Convert]::ToHexString($script:CrtBytes))
  }

  It 'answers HEAD with 200 and no body' {
    Invoke-RawHttp -Port $script:Port -Method 'HEAD' -Path '/pki/testorg/issuing-r9-1.crl' | Should -Be 200
  }

  It 'answers <Method> with 405' -ForEach @(@{ Method = 'POST' }, @{ Method = 'PUT' }, @{ Method = 'DELETE' }) {
    Invoke-RawHttp -Port $script:Port -Method $Method -Path '/pki/testorg/issuing-r9-1.crl' | Should -Be 405
  }

  It 'answers 404 for <Case>' -ForEach @(
    @{ Case = 'path traversal'; Path = '/pki/testorg/../secret.txt' }
    @{ Case = 'encoded traversal'; Path = '/pki/testorg/%2e%2e/issuing-r9-1.crl' }
    @{ Case = 'an unknown organization'; Path = '/pki/otherorg/issuing-r9-1.crl' }
    @{ Case = 'an unknown extension'; Path = '/pki/testorg/issuing-r9-1.pem' }
    @{ Case = 'a missing file'; Path = '/pki/testorg/issuing-r9-2.crl' }
    @{ Case = 'a directory listing'; Path = '/pki/testorg/' }
    @{ Case = 'upper case'; Path = '/pki/TESTORG/issuing-r9-1.crl' }
  ) {
    Invoke-RawHttp -Port $script:Port -Method 'GET' -Path $Path | Should -Be 404
  }

  It 'serves a file replaced on disk without a restart' {
    $replacement = [byte[]](7, 7, 7, 7)
    [System.IO.File]::WriteAllBytes((Join-Path $script:Publish 'pki\testorg\issuing-r9-1.crl'), $replacement)
    [Convert]::ToHexString((Invoke-WebRequest -Uri "$script:Base/pki/testorg/issuing-r9-1.crl" -NoProxy).Content) | Should -Be '07070707'
  }

  It 'refuses to start without a port or publication folder' {
    Mock -ModuleName $script:ModuleName Resolve-PkiSetting { $null }
    { Start-PkiCrlServer -PublishPath $script:Publish -OrganizationToken 'testorg' } | Should -Throw '*Pki.CrlServerPort*'
    { Start-PkiCrlServer -Port 50001 -OrganizationToken 'testorg' } | Should -Throw '*Pki.CrlPublishPath*'
  }
}

Describe 'Get-PkiCrlHealth signals (T-9)' -Tag 'Unit' -Skip:$script:openSslMissing {
  BeforeAll {
    $script:Tree = New-TestCaTree -CaBase (Join-Path $TestDrive 'health-ca') -Token 'testorg'
    $script:Other = New-TestCaTree -CaBase (Join-Path $TestDrive 'health-other') -Token 'otherorg'
    $script:Served = Join-Path $TestDrive 'served'
    $null = New-Item -ItemType Directory -Path $script:Served -Force
    $make = {
      param($Tree, [string] $Name, [int] $Days)
      $pem = Join-Path $script:Served "$Name.pem"
      $null = Invoke-TestOpenSsl -ArgumentList @('ca', '-gencrl', '-config', $Tree.IssuingConfig, '-passin', "file:$($Tree.Pass)", '-crldays', [string]$Days, '-out', $pem)
      $pem
    }
    $script:Crl = @{
      Healthy = & $make $script:Tree 'healthy' 30
      Warning = & $make $script:Tree 'warning' 10
      Critical = & $make $script:Tree 'critical' 3
      Invalid = & $make $script:Other 'invalid' 30
    }
    $script:Target = @([PSCustomObject]@{ OrganizationToken = 'testorg'; CaFileStem = 'issuing-r9-1'; Kind = 'Issuing' })
  }

  It 'reports <Status> with event <EventId>' -ForEach @(
    @{ Status = 'Healthy'; EventId = 4100 }
    @{ Status = 'Warning'; EventId = 4105 }
    @{ Status = 'Critical'; EventId = 4106 }
    @{ Status = 'Invalid'; EventId = 4104 }
  ) {
    $crlSource = $script:Crl[$Status]
    Mock -ModuleName $script:ModuleName Write-PkiEvent { }
    Mock -ModuleName $script:ModuleName Invoke-WebRequest {
      if ($Uri -like '*.crl') { Copy-Item -LiteralPath $crlSource -Destination $OutFile } else { Copy-Item -LiteralPath $script:Tree.IssuingCertificate -Destination $OutFile }
    }
    $result = Get-PkiCrlHealth -Target $script:Target -Alias 'atap-pki' -Port 80 -WarningDays @{ Issuing = 21 } -CriticalDays @{ Issuing = 7 }
    $result.Status | Should -Be $Status
    $result.EventId | Should -Be $EventId
    Should -Invoke -ModuleName $script:ModuleName Write-PkiEvent -Times 1 -Exactly -ParameterFilter { $EventId -eq $result.EventId }
    Should -Invoke -ModuleName $script:ModuleName Invoke-WebRequest -ParameterFilter { $Uri -eq 'http://atap-pki/pki/testorg/issuing-r9-1.crl' }
  }

  It 'reports FetchFailed with event 4103 when the endpoint does not answer' {
    Mock -ModuleName $script:ModuleName Write-PkiEvent { }
    Mock -ModuleName $script:ModuleName Invoke-WebRequest { throw 'connection refused' }
    $result = Get-PkiCrlHealth -Target $script:Target -Alias 'atap-pki' -Port 80
    $result.Status | Should -Be 'FetchFailed'
    $result.EventId | Should -Be 4103
    $result.Message | Should -Match 'connection refused'
    Should -Invoke -ModuleName $script:ModuleName Write-PkiEvent -Times 1 -Exactly -ParameterFilter { $EventId -eq 4103 -and $EntryType -eq 'Error' }
  }

  It 'uses the interception thresholds for an interception target' {
    Mock -ModuleName $script:ModuleName Write-PkiEvent { }
    Mock -ModuleName $script:ModuleName Invoke-WebRequest {
      if ($Uri -like '*.crl') { Copy-Item -LiteralPath $script:Crl.Critical -Destination $OutFile } else { Copy-Item -LiteralPath $script:Tree.IssuingCertificate -Destination $OutFile }
    }
    $result = Get-PkiCrlHealth -Target @() -AdditionalTarget @{ OrganizationToken = 'testorg'; CaFileStem = 'issuing-r9-1'; Kind = 'Interception' } -Alias 'atap-pki' -Port 80 -NoEvent
    $result.Status | Should -Be 'Warning'
    $result.CriticalDays | Should -Be 2
    Should -Invoke -ModuleName $script:ModuleName Write-PkiEvent -Times 0
  }
}

Describe 'Invoke-PkiCrlPublisher (T-9 cadence and failures)' -Tag 'Unit' -Skip:$script:openSslMissing {
  BeforeAll {
    $script:CaBase = Join-Path $TestDrive 'publisher-ca'
    $script:PubTree = New-TestCaTree -CaBase $script:CaBase -Token 'testorg'
    $script:PubPublish = Join-Path $TestDrive 'publisher-publish'
    $script:Common = @{
      CaBasePath = $script:CaBase; PublishPath = $script:PubPublish; DeliveryHost = 'localhost'; Cadence = 'OnRevocationPlusResign'
      ResignIntervalDays = 7; Organization = @($script:PubTree.Organization); SkipHealthCheck = $true; Confirm = $false
      # Bound so the host's real Pki.StoreCas setting (the device CAs) never enters these tests.
      StoreCa = @()
    }
  }

  BeforeEach {
    Mock -ModuleName $script:ModuleName Get-SecretATAP { 'synthetic-test-passphrase' }
    Mock -ModuleName $script:ModuleName Write-PkiEvent { }
  }

  It 'signs and publishes when there is no CRL yet, then signs nothing on the next run' {
    $first = Invoke-PkiCrlPublisher @script:Common
    $first.Signed | Should -BeTrue
    $first.Published | Should -BeTrue
    $first.Reason | Should -Be 'No CRL yet'
    Test-Path -LiteralPath (Join-Path $script:PubPublish 'pki\testorg\issuing-r9-1.crl') | Should -BeTrue
    Test-Path -LiteralPath (Join-Path $script:PubPublish 'pki\testorg\issuing-r9-1.crt') | Should -BeTrue

    $second = Invoke-PkiCrlPublisher @script:Common
    $second.Signed | Should -BeFalse
    $second.Status | Should -Be 'Succeeded'
    $second.Reason | Should -Match '^Not due'
  }

  It 'signs again after a revocation that was not published' {
    Start-Sleep -Milliseconds 1100
    $key = Join-Path $script:PubTree.IssuingDir 'leaf.key.pem'
    $csr = Join-Path $script:PubTree.IssuingDir 'leaf.csr'
    $null = Invoke-TestOpenSsl -ArgumentList @('genpkey', '-quiet', '-algorithm', 'RSA', '-pkeyopt', 'rsa_keygen_bits:2048', '-out', $key)
    $null = Invoke-TestOpenSsl -ArgumentList @('req', '-new', '-batch', '-key', $key, '-subj', '/CN=leaf', '-out', $csr)
    $leaf = New-SignedCertificate -CertificateRequestPath $csr -CACertificatePath $script:PubTree.IssuingCertificate -CAEncryptedPrivateKeyPath $script:PubTree.IssuingKey `
      -CAEncryptionKeyPassPhrasePath $script:PubTree.Pass -CASigningCertificatesCertificatesIssuedDBPath (Join-Path $script:PubTree.IssuingDir 'index.txt') `
      -CertificateRequestConfigPath $script:PubTree.IssuingConfig -CertificateProfile ClientAuthentication -ValidityPeriod 30 -ValidityPeriodUnits days `
      -CertificatePath (Join-Path $script:PubTree.IssuingDir 'leaf.crt') -Confirm:$false
    $null = Revoke-PkiCertificate -ConfigurationPath $script:PubTree.IssuingConfig -CertificatePath $leaf.FullName -Reason superseded -EncryptionKeyPassPhrasePath $script:PubTree.Pass -Confirm:$false

    $run = Invoke-PkiCrlPublisher @script:Common
    $run.Signed | Should -BeTrue
    $run.Reason | Should -Match 'database changed'
    (Test-PkiCertificateRevocationList -CrlPath (Join-Path $script:PubPublish 'pki\testorg\issuing-r9-1.crl') -CaCertificatePath $script:PubTree.IssuingCertificate).RevokedSerialNumbers |
      Should -Contain ([System.Security.Cryptography.X509Certificates.X509Certificate2]::new($leaf.FullName).SerialNumber)
  }

  It 'always signs under the Daily cadence' {
    $daily = @{} + $script:Common
    $daily.Cadence = 'Daily'
    (Invoke-PkiCrlPublisher @daily).Signed | Should -BeTrue
  }

  It 'raises event 4101 when regeneration fails, and continues' {
    Mock -ModuleName $script:ModuleName New-PkiCertificateRevocationList { throw 'openssl failed' }
    $daily = @{} + $script:Common
    $daily.Cadence = 'Daily'
    $run = Invoke-PkiCrlPublisher @daily
    $run.Status | Should -Be 'Failed'
    Should -Invoke -ModuleName $script:ModuleName Write-PkiEvent -Times 1 -Exactly -ParameterFilter { $EventId -eq 4101 }
    Should -Invoke -ModuleName $script:ModuleName Write-PkiEvent -Times 0 -ParameterFilter { $EventId -eq 4102 }
  }

  It 'raises event 4102 when publication fails' {
    Mock -ModuleName $script:ModuleName Publish-PkiCertificateRevocationList { throw 'share offline' }
    $run = Invoke-PkiCrlPublisher @script:Common
    $run.Status | Should -Be 'Failed'
    Should -Invoke -ModuleName $script:ModuleName Write-PkiEvent -Times 1 -Exactly -ParameterFilter { $EventId -eq 4102 }
  }

  It 'publishes to a remote delivery host over remoting' {
    Mock -ModuleName $script:ModuleName Publish-PkiCertificateRevocationList { [PSCustomObject]@{ Status = 'Published' } }
    $remote = @{} + $script:Common
    $remote.DeliveryHost = 'delivery-test-host'
    $null = Invoke-PkiCrlPublisher @remote
    Should -Invoke -ModuleName $script:ModuleName Publish-PkiCertificateRevocationList -ParameterFilter { $ComputerName -eq 'delivery-test-host' }
  }

  It 'forwards only the interception CRL with -ForwardOnly' {
    Mock -ModuleName $script:ModuleName Publish-PkiCertificateRevocationList { [PSCustomObject]@{ Status = 'Published' } }
    $outbox = Join-Path $TestDrive 'outbox'
    $null = New-Item -ItemType Directory -Path $outbox -Force
    $run = @(Invoke-PkiCrlPublisher -ForwardOnly -InterceptionOutboxPath $outbox -InterceptionCaCertificatePath $script:PubTree.IssuingCertificate `
        -InterceptionCaFileStem 'interception-r9-test' -PublishPath $script:PubPublish -DeliveryHost 'localhost' -SkipHealthCheck -Confirm:$false)
    $run.Count | Should -Be 1
    $run[0].CaFileStem | Should -Be 'interception-r9-test'
    Should -Invoke -ModuleName $script:ModuleName Publish-PkiCertificateRevocationList -Times 1 -Exactly -ParameterFilter { $ForwardFrom -eq $outbox }
  }
}

Describe 'Invoke-PkiCrlPublisher store-key CAs (H30, -StoreCa and Pki.StoreCas)' -Tag 'Unit' -Skip:$script:openSslMissing {
  # The store signer normally opens LocalMachine\My by thumbprint. Here it is mocked to call the real
  # function with a throwaway in-memory CA, so no certificate store is touched.
  BeforeAll {
    $script:StoreCaBase = Join-Path $TestDrive 'storeca-ca'
    $script:StoreTree = New-TestCaTree -CaBase $script:StoreCaBase -Token 'testorg'
    $script:StorePublish = Join-Path $TestDrive 'storeca-publish'
    $rsa = [System.Security.Cryptography.RSA]::Create(3072)
    $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new('CN=Test Store Device CA, O=ATAP Test', $rsa, 'SHA384', [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($true, $true, 0, $true))
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509KeyUsageExtension]::new(
        [System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]::KeyCertSign -bor [System.Security.Cryptography.X509Certificates.X509KeyUsageFlags]::CrlSign, $true))
    $request.CertificateExtensions.Add([System.Security.Cryptography.X509Certificates.X509SubjectKeyIdentifierExtension]::new($request.PublicKey, $false))
    $script:StoreCa = $request.CreateSelfSigned([datetimeoffset]::UtcNow.AddDays(-1), [datetimeoffset]::UtcNow.AddYears(2))
    $script:RealStoreSigner = (Get-Command -Module $script:ModuleName -Name 'New-PkiStoreCaCertificateRevocationList').ScriptBlock
    $script:StoreEntry = @{ OrganizationToken = 'testorg'; CaFileStem = 'device-test-r9-1'; Thumbprint = $script:StoreCa.Thumbprint }
    $script:StoreCommon = @{
      CaBasePath = $script:StoreCaBase; PublishPath = $script:StorePublish; DeliveryHost = 'localhost'; Cadence = 'OnRevocationPlusResign'
      ResignIntervalDays = 7; Organization = @($script:StoreTree.Organization); StoreCa = @($script:StoreEntry); SkipHealthCheck = $true; Confirm = $false
    }
    $script:StoreState = Join-Path $script:StoreCaBase 'testorg\device-test-r9-1'
  }

  AfterAll {
    if ($script:StoreCa) { $script:StoreCa.Dispose() }
  }

  BeforeEach {
    Mock -ModuleName $script:ModuleName Get-SecretATAP { 'synthetic-test-passphrase' }
    Mock -ModuleName $script:ModuleName Write-PkiEvent { }
    Mock -ModuleName $script:ModuleName New-PkiStoreCaCertificateRevocationList {
      & $script:RealStoreSigner -IssuerCertificate $script:StoreCa -CaFileStem $CaFileStem -StatePath $StatePath -CrlValidityDays $CrlValidityDays -Confirm:$false
    }
  }

  It 'reports WouldSign and writes nothing for a store-key CA under -WhatIf' {
    $whatIf = @{} + $script:StoreCommon
    $whatIf.Remove('Confirm')
    $run = @(Invoke-PkiCrlPublisher @whatIf -WhatIf | Where-Object CaFileStem -eq 'device-test-r9-1')
    $run.Count | Should -Be 1
    $run[0].Status | Should -Be 'WouldSign'
    $run[0].Reason | Should -Be 'No CRL yet'
    Test-Path -LiteralPath $script:StoreState | Should -BeFalse
    Should -Invoke -ModuleName $script:ModuleName New-PkiStoreCaCertificateRevocationList -Times 0
  }

  It 'signs and publishes a store-key CA with no CRL yet, then signs nothing on the next run' {
    $first = @(Invoke-PkiCrlPublisher @script:StoreCommon | Where-Object CaFileStem -eq 'device-test-r9-1')
    $first.Count | Should -Be 1
    $first[0].Status | Should -Be 'Succeeded'
    $first[0].Signed | Should -BeTrue
    $first[0].Published | Should -BeTrue
    $first[0].Reason | Should -Be 'No CRL yet'
    Should -Invoke -ModuleName $script:ModuleName New-PkiStoreCaCertificateRevocationList -Times 1 -Exactly -ParameterFilter {
      $CaThumbprint -eq $script:StoreCa.Thumbprint -and $CaFileStem -eq 'device-test-r9-1' -and $StatePath -eq $script:StoreState -and $CrlValidityDays -eq 30
    }
    $published = Join-Path $script:StorePublish 'pki\testorg\device-test-r9-1.crl'
    Test-Path -LiteralPath $published | Should -BeTrue
    Test-Path -LiteralPath (Join-Path $script:StorePublish 'pki\testorg\device-test-r9-1.crt') | Should -BeTrue
    (Test-PkiCertificateRevocationList -CrlPath $published -CaCertificatePath (Join-Path $script:StoreState 'device-test-r9-1.crt')).IsValid | Should -BeTrue

    $second = @(Invoke-PkiCrlPublisher @script:StoreCommon | Where-Object CaFileStem -eq 'device-test-r9-1')
    $second[0].Signed | Should -BeFalse
    $second[0].Status | Should -Be 'Succeeded'
    $second[0].Reason | Should -Match '^Not due'
  }

  It 're-signs a store-key CA after revoked.json changes, listing the serial' {
    Start-Sleep -Milliseconds 1100
    @([ordered]@{ SerialNumberHex = '1A2B3C4D5E6F708192A3B4C5D6E7F801'; RevokedUtc = '2026-12-03T10:00:00Z'; Reason = 'KeyCompromise' }) |
      ConvertTo-Json -AsArray | Set-Content -LiteralPath (Join-Path $script:StoreState 'revoked.json')
    $run = @(Invoke-PkiCrlPublisher @script:StoreCommon | Where-Object CaFileStem -eq 'device-test-r9-1')
    $run[0].Signed | Should -BeTrue
    $run[0].Reason | Should -Match 'revoked\.json changed'
    (Test-PkiCertificateRevocationList -CrlPath (Join-Path $script:StorePublish 'pki\testorg\device-test-r9-1.crl') -CaCertificatePath (Join-Path $script:StoreState 'device-test-r9-1.crt')).RevokedSerialNumbers |
      Should -Contain '1A2B3C4D5E6F708192A3B4C5D6E7F801'
  }

  It 'raises event 4101 when the store signer fails, and the issuing CA still succeeds' {
    Mock -ModuleName $script:ModuleName New-PkiStoreCaCertificateRevocationList { throw 'key not readable' }
    $daily = @{} + $script:StoreCommon
    $daily.Cadence = 'Daily'
    $run = @(Invoke-PkiCrlPublisher @daily)
    ($run | Where-Object CaFileStem -eq 'device-test-r9-1').Status | Should -Be 'Failed'
    ($run | Where-Object CaFileStem -eq 'device-test-r9-1').Error | Should -Match 'key not readable'
    ($run | Where-Object CaFileStem -eq 'issuing-r9-1').Status | Should -Be 'Succeeded'
    Should -Invoke -ModuleName $script:ModuleName Write-PkiEvent -Times 1 -Exactly -ParameterFilter { $EventId -eq 4101 -and $Message -like '*testorg/device-test-r9-1*' }
  }

  It 'raises event 4102 when publishing a store-key CA fails' {
    Mock -ModuleName $script:ModuleName Publish-PkiCertificateRevocationList -ParameterFilter { $CaFileStem -eq 'device-test-r9-1' } -MockWith { throw 'share offline' }
    $run = @(Invoke-PkiCrlPublisher @script:StoreCommon | Where-Object CaFileStem -eq 'device-test-r9-1')
    $run[0].Status | Should -Be 'Failed'
    Should -Invoke -ModuleName $script:ModuleName Write-PkiEvent -Times 1 -Exactly -ParameterFilter { $EventId -eq 4102 -and $Message -like '*testorg/device-test-r9-1*' }
  }

  It 'refuses a malformed store-key CA entry: <Case>' -ForEach @(
    @{ Case = 'uppercase stem'; Entry = @{ OrganizationToken = 'testorg'; CaFileStem = 'Device-Test'; Thumbprint = ('A' * 40) } }
    @{ Case = 'short thumbprint'; Entry = @{ OrganizationToken = 'testorg'; CaFileStem = 'device-test-r9-1'; Thumbprint = 'ABC' } }
    @{ Case = 'missing token'; Entry = @{ CaFileStem = 'device-test-r9-1'; Thumbprint = ('A' * 40) } }
  ) {
    $bad = @{} + $script:StoreCommon
    $bad.StoreCa = @($Entry)
    { Invoke-PkiCrlPublisher @bad } | Should -Throw '*Pki.StoreCas entry*'
  }

  It 'reads Pki.StoreCas from the host settings when -StoreCa is not given, and accepts PSCustomObject entries' {
    Mock -ModuleName $script:ModuleName Resolve-PkiSetting {
      switch ($Member) { 'StoreCas' { , @([PSCustomObject]$script:StoreEntry) } 'IssuingCrlValidityDays' { 30 } default { $null } }
    }
    $fromSettings = @{} + $script:StoreCommon
    $fromSettings.Remove('StoreCa')
    $run = @(Invoke-PkiCrlPublisher @fromSettings | Where-Object CaFileStem -eq 'device-test-r9-1')
    $run.Count | Should -Be 1
    $run[0].Status | Should -Be 'Succeeded' -Because "error: $($run[0].Error)"
  }

  It 'does nothing for store-key CAs when Pki.StoreCas is not set' {
    Mock -ModuleName $script:ModuleName Resolve-PkiSetting { if ($Member -eq 'IssuingCrlValidityDays') { 30 } else { $null } }
    $none = @{} + $script:StoreCommon
    $none.Remove('StoreCa')
    $run = @(Invoke-PkiCrlPublisher @none)
    ($run | Where-Object CaFileStem -eq 'issuing-r9-1').Status | Should -Be 'Succeeded'
    @($run | Where-Object CaFileStem -eq 'device-test-r9-1').Count | Should -Be 0
    Should -Invoke -ModuleName $script:ModuleName New-PkiStoreCaCertificateRevocationList -Times 0
  }

  It 'adds store-key CAs to the health check as Kind Issuing' {
    Mock -ModuleName $script:ModuleName Get-PkiCrlHealth { }
    $health = @{} + $script:StoreCommon
    $health.Remove('SkipHealthCheck')
    $null = Invoke-PkiCrlPublisher @health
    Should -Invoke -ModuleName $script:ModuleName Get-PkiCrlHealth -Times 1 -Exactly -ParameterFilter {
      @($AdditionalTarget | Where-Object { $_.OrganizationToken -eq 'testorg' -and $_.CaFileStem -eq 'device-test-r9-1' -and $_.Kind -eq 'Issuing' }).Count -eq 1
    }
  }
}

Describe 'Registration functions (WhatIf and mocks only)' -Tag 'Unit' {
  BeforeEach {
    Mock -ModuleName $script:ModuleName Initialize-PkiEventSource { [PSCustomObject]@{ Item = 'EventSource'; Status = 'Unchanged'; Detail = 'ATAP.PKI' } }
    Mock -ModuleName $script:ModuleName Get-ScheduledTask { $null }
    Mock -ModuleName $script:ModuleName Register-ScheduledTask { }
    Mock -ModuleName $script:ModuleName Unregister-ScheduledTask { }
    Mock -ModuleName $script:ModuleName Stop-ScheduledTask { }
    Mock -ModuleName $script:ModuleName Get-NetFirewallRule { $null }
    Mock -ModuleName $script:ModuleName New-NetFirewallRule { }
    Mock -ModuleName $script:ModuleName Remove-NetFirewallRule { }
    Mock -ModuleName $script:ModuleName Invoke-PkiNetsh { [PSCustomObject]@{ ExitCode = 0; Output = @() } }
    Mock -ModuleName $script:ModuleName Set-Acl { }
    Mock -ModuleName $script:ModuleName Get-SecretATAP { if ($SecretField -eq 'username') { $env:USERNAME } else { 'synthetic-account-password' } }
  }

  It 'Register-PkiCrlServer -WhatIf shows the whole plan and changes nothing' {
    $publish = Join-Path $TestDrive 'reg-whatif'
    $plan = @(Register-PkiCrlServer -Port 80 -PublishPath $publish -WhatIf)
    @($plan | ForEach-Object { $_.Item }) | Should -Be @('EventSource', 'PublicationFolder', 'UrlReservation', 'FirewallRule', 'ScheduledTask')
    ($plan | Where-Object Item -ne 'EventSource').Status | ForEach-Object { $_ | Should -BeLike 'Would*' }
    ($plan | Where-Object Item -eq 'UrlReservation').Detail | Should -BeLike 'http://+:80/pki/ for *\SvcPkiCrlServer'
    ($plan | Where-Object Item -eq 'FirewallRule').Detail | Should -Be 'TCP 80 inbound, Private profile, LocalSubnet'
    Test-Path -LiteralPath $publish | Should -BeFalse
    Should -Invoke -ModuleName $script:ModuleName Register-ScheduledTask -Times 0
    Should -Invoke -ModuleName $script:ModuleName New-NetFirewallRule -Times 0
    Should -Invoke -ModuleName $script:ModuleName Set-Acl -Times 0
    Should -Invoke -ModuleName $script:ModuleName Get-SecretATAP -Times 0
    Should -Invoke -ModuleName $script:ModuleName Invoke-PkiNetsh -Times 0 -ParameterFilter { $ArgumentList[1] -ne 'show' }
  }

  It 'Register-PkiCrlServer creates the reservation, LocalSubnet rule and a startup task that keeps the profiles' {
    $publish = Join-Path $TestDrive 'reg-live'
    $result = @(Register-PkiCrlServer -Port 80 -PublishPath $publish -RunAsAccount $env:USERNAME -Confirm:$false)
    ($result | Where-Object Item -ne 'EventSource').Status | ForEach-Object { $_ | Should -Be 'Created' }
    Should -Invoke -ModuleName $script:ModuleName Invoke-PkiNetsh -Times 1 -Exactly -ParameterFilter { ($ArgumentList -join ' ') -eq "http add urlacl url=http://+:80/pki/ user=$env:COMPUTERNAME\$env:USERNAME" }
    Should -Invoke -ModuleName $script:ModuleName New-NetFirewallRule -Times 1 -Exactly -ParameterFilter { $LocalPort -eq 80 -and $RemoteAddress -eq 'LocalSubnet' -and $Profile -eq 'Private' -and $Direction -eq 'Inbound' }
    Should -Invoke -ModuleName $script:ModuleName Register-ScheduledTask -Times 1 -Exactly -ParameterFilter {
      $TaskPath -eq '\ATAP\PKI\' -and $TaskName -eq 'CrlServer' -and $User -eq "$env:COMPUTERNAME\$env:USERNAME" -and $Password -eq 'synthetic-account-password' -and
      $Action.Arguments -match 'Start-PkiCrlServer' -and $Action.Arguments -notmatch '-NoProfile' -and @($Trigger).Count -eq 1
    }
    Should -Invoke -ModuleName $script:ModuleName Get-SecretATAP -Times 2 -Exactly -ParameterFilter { $SecretName -eq "$env:USERNAME.$($env:COMPUTERNAME.ToLowerInvariant())" }
  }

  It 'Register-PkiCrlServer leaves a matching task unchanged' {
    $pwsh = (Get-Command -Name 'pwsh' -CommandType Application | Select-Object -First 1).Source
    Mock -ModuleName $script:ModuleName Get-ScheduledTask {
      [PSCustomObject]@{
        Actions = @([PSCustomObject]@{ Execute = $pwsh; Arguments = '-NoLogo -NonInteractive -Command "Import-Module ATAP.Utilities.Security.PKI.PowerShell -ErrorAction Stop; Start-PkiCrlServer"' })
        Principal = [PSCustomObject]@{ UserId = "$env:COMPUTERNAME\$env:USERNAME" }
        Triggers = @([PSCustomObject]@{ CimClass = [PSCustomObject]@{ CimClassName = 'MSFT_TaskBootTrigger' } })
      }
    }
    $task = Register-PkiCrlServer -Port 80 -PublishPath (Join-Path $TestDrive 'reg-same') -RunAsAccount $env:USERNAME -Confirm:$false | Where-Object Item -eq 'ScheduledTask'
    $task.Status | Should -Be 'Unchanged'
    Should -Invoke -ModuleName $script:ModuleName Register-ScheduledTask -Times 0
  }

  It 'Register-PkiCrlServer registers nothing when the service-login secret names another account' {
    Mock -ModuleName $script:ModuleName Get-SecretATAP { if ($SecretField -eq 'username') { 'SvcSomeoneElse' } else { 'synthetic-account-password' } }
    { Register-PkiCrlServer -Port 80 -PublishPath (Join-Path $TestDrive 'reg-wronguser') -RunAsAccount $env:USERNAME -Confirm:$false } |
      Should -Throw '*names a different account*'
    $err = $null; try { Register-PkiCrlServer -Port 80 -PublishPath (Join-Path $TestDrive 'reg-wronguser2') -RunAsAccount $env:USERNAME -Confirm:$false } catch { $err = $_.Exception.Message }
    $err | Should -Not -BeLike '*SvcSomeoneElse*'
    Should -Invoke -ModuleName $script:ModuleName Register-ScheduledTask -Times 0
  }

  It 'Register-PkiCrlServer registers nothing and does not echo a secret that is not service-login JSON' {
    Mock -ModuleName $script:ModuleName Get-SecretATAP { 'synthetic-plain-value' }
    $failure = $null
    try { Register-PkiCrlServer -Port 80 -PublishPath (Join-Path $TestDrive 'reg-plain') -RunAsAccount $env:USERNAME -Confirm:$false } catch { $failure = $_.Exception.Message }
    $failure | Should -BeLike '*is not a service-login JSON object*'
    $failure | Should -Not -BeLike '*synthetic-plain-value*'
    Should -Invoke -ModuleName $script:ModuleName Register-ScheduledTask -Times 0
  }

  It 'Register-PkiCrlServer registers nothing when the service-login JSON lacks a username' {
    # Get-SecretATAP returns the raw value when the requested field is missing.
    Mock -ModuleName $script:ModuleName Get-SecretATAP { if ($SecretField -eq 'username') { '{"password":"synthetic-account-password"}' } else { 'synthetic-account-password' } }
    $failure = $null
    try { Register-PkiCrlServer -Port 80 -PublishPath (Join-Path $TestDrive 'reg-nouser') -RunAsAccount $env:USERNAME -Confirm:$false } catch { $failure = $_.Exception.Message }
    $failure | Should -BeLike '*is not a service-login JSON object*'
    $failure | Should -Not -BeLike '*synthetic-account-password*'
    Should -Invoke -ModuleName $script:ModuleName Register-ScheduledTask -Times 0
  }

  It 'Register-PkiCrlServer refuses an account that does not exist before changing anything' {
    { Register-PkiCrlServer -Port 80 -PublishPath (Join-Path $TestDrive 'reg-noacct') -RunAsAccount 'NoSuchPkiAccount9' -Confirm:$false } | Should -Throw '*does not exist*'
    Should -Invoke -ModuleName $script:ModuleName New-NetFirewallRule -Times 0
    Should -Invoke -ModuleName $script:ModuleName Register-ScheduledTask -Times 0
  }

  It 'Unregister-PkiCrlServer -WhatIf removes nothing' {
    Mock -ModuleName $script:ModuleName Get-ScheduledTask { [PSCustomObject]@{ TaskName = 'CrlServer' } }
    Mock -ModuleName $script:ModuleName Get-NetFirewallRule { [PSCustomObject]@{ DisplayName = 'ATAP PKI CRL Server (TCP-In)' } }
    Mock -ModuleName $script:ModuleName Invoke-PkiNetsh { [PSCustomObject]@{ ExitCode = 0; Output = @('Reserved URL : http://+:80/pki/') } }
    $plan = @(Unregister-PkiCrlServer -Port 80 -WhatIf)
    $plan.Status | Sort-Object -Unique | Should -Be 'WouldRemove'
    Should -Invoke -ModuleName $script:ModuleName Unregister-ScheduledTask -Times 0
    Should -Invoke -ModuleName $script:ModuleName Remove-NetFirewallRule -Times 0
  }

  It 'Register-PkiCrlPublisher -WhatIf plans a daily and delayed-startup task in forward-only mode' {
    $plan = @(Register-PkiCrlPublisher -ForwardOnly -InterceptionOutboxPath 'C:\ProgramData\ATAP\outbox' -InterceptionCaCertificatePath 'C:\ProgramData\ATAP\Pins\x.crt' `
        -InterceptionCaFileStem 'interception-r2-utat022' -WhatIf)
    $task = $plan | Where-Object Item -eq 'ScheduledTask'
    $task.Status | Should -Be 'WouldCreate'
    $task.Detail | Should -Match 'AtStartup\(delay 00:10:00\), Daily\(03:15\)'
    $task.Detail | Should -Match "Invoke-PkiCrlPublisher -InterceptionOutboxPath 'C:\\ProgramData\\ATAP\\outbox'"
    $task.Detail | Should -Match '-ForwardOnly'
    Should -Invoke -ModuleName $script:ModuleName Register-ScheduledTask -Times 0
  }

  It 'Register-PkiCrlServer uses an explicit -PasswordSecretName unchanged' {
    $null = @(Register-PkiCrlServer -Port 80 -PublishPath (Join-Path $TestDrive 'reg-explicit') -RunAsAccount $env:USERNAME -PasswordSecretName 'SvcPkiCrlServer.otherhost' -Confirm:$false)
    Should -Invoke -ModuleName $script:ModuleName Get-SecretATAP -Times 2 -Exactly -ParameterFilter { $SecretName -eq 'SvcPkiCrlServer.otherhost' }
  }

  It 'Register-PkiCrlPublisher defaults the password SecretName to the account name dot the lower-case host name' {
    $null = @(Register-PkiCrlPublisher -RunAsAccount ".\$env:USERNAME" -Confirm:$false)
    Should -Invoke -ModuleName $script:ModuleName Get-SecretATAP -Times 2 -Exactly -ParameterFilter { $SecretName -eq "$env:USERNAME.$($env:COMPUTERNAME.ToLowerInvariant())" }
  }
  It 'Register-PkiCrlPublisher refuses a path with a quote' {
    { Register-PkiCrlPublisher -MirrorPath "C:\bad'path" -WhatIf } | Should -Throw '*quote*'
  }

  It 'Register-PkiCrlHealthTask creates a LOCAL SERVICE task that needs no secret' {
    $result = Register-PkiCrlHealthTask -InterceptionCaFileStem 'interception-r2-utat022' -Confirm:$false | Where-Object Item -eq 'ScheduledTask'
    $result.Status | Should -Be 'Created'
    $result.Detail | Should -Match "CaFileStem = 'interception-r2-utat022'; Kind = 'Interception'"
    Should -Invoke -ModuleName $script:ModuleName Register-ScheduledTask -Times 1 -Exactly -ParameterFilter { $Principal.UserId -match 'LOCAL SERVICE' }
    Should -Invoke -ModuleName $script:ModuleName Get-SecretATAP -Times 0
  }
}
