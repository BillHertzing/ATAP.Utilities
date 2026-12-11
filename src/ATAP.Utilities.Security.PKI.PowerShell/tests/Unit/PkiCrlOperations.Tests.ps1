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
