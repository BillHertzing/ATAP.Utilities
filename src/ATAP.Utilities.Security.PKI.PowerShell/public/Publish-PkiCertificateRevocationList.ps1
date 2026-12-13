function Publish-PkiCertificateRevocationList {
  <#
  .SYNOPSIS
  Publishes a checked CRL (and optionally its CA certificate) to the CRL server's publication folder and an optional mirror.
  .DESCRIPTION
  The CRL is checked with Test-PkiCertificateRevocationList against the pinned CA certificate
  before any file is written. An invalid, expired or wrongly signed CRL is never published.

  Each local destination is written atomically (temporary file, then rename), and the written
  file's SHA-256 must equal the source's. A destination that already holds a CRL with the same
  or a higher CRL number is not overwritten (rollback protection), unless it is byte-identical,
  which is reported as Unchanged.

  Forward mode (-ForwardFrom) publishes a CRL that was signed elsewhere, such as the interception
  CA's CRL that the AIProxy service writes to its crl-outbox (design section 6.3a). The CRL must
  verify against the pinned CA certificate, so a CRL signed by any other key is refused. The
  service never needs write access to the publication folder.

  With -ComputerName, the publication folder is on that host and is written over PowerShell 7
  remoting (-SessionConfigurationName). Only public bytes are sent. The rollback check runs only
  for local destinations; the remote write still verifies its hash.
  .PARAMETER CrlPath
  CRL to publish (DER or PEM; DER is published as is).
  .PARAMETER ForwardFrom
  Outbox folder holding <CaFileStem>.crl, instead of -CrlPath.
  .PARAMETER CaCertificatePath
  Pinned certificate of the CA that must have signed the CRL.
  .PARAMETER OrganizationToken
  URL token of the organization.
  .PARAMETER CaFileStem
  File stem of the CA.
  .PARAMETER PublishPath
  Publication folder served by the CRL server. Default: the Pki.CrlPublishPath setting.
  .PARAMETER MirrorPath
  Optional mirror folder (for example the Dropbox copy for other hosts), always local.
  .PARAMETER ComputerName
  Host that holds the publication folder, when it is not this host.
  .PARAMETER SessionConfigurationName
  PowerShell 7 remoting endpoint (R-39).
  .PARAMETER IncludeCaCertificate
  Also publish the CA certificate (DER) at its AIA path.
  .OUTPUTS
  System.Management.Automation.PSCustomObject, one per file written or checked.
  .EXAMPLE
  Publish-PkiCertificateRevocationList -CrlPath 'C:\ProgramData\ATAP\PKI\CA\foundation\issuing-r2-1\crl\issuing-r2-1.crl' -CaCertificatePath 'C:\ProgramData\ATAP\PKI\CA\foundation\issuing-r2-1\issuing-r2-1.crt' -OrganizationToken foundation -CaFileStem issuing-r2-1 -IncludeCaCertificate
  .EXAMPLE
  Publish-PkiCertificateRevocationList -ForwardFrom 'C:\ProgramData\ATAP\AceOutpost\crl-outbox' -CaCertificatePath '.\interception-r2-utat022.crt' -OrganizationToken foundation -CaFileStem interception-r2-utat022
  .NOTES
  Publishes public data only. No key or passphrase is read.
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium', DefaultParameterSetName = 'Crl')]
  [OutputType([PSCustomObject])]
  param(
    [Parameter(Mandatory, ParameterSetName = 'Crl')] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $CrlPath,
    [Parameter(Mandatory, ParameterSetName = 'Forward')] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Container })] [string] $ForwardFrom,
    [Parameter(Mandatory)] [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })] [string] $CaCertificatePath,
    [Parameter(Mandatory)] [ValidatePattern('(?-i)^[a-z0-9]+(-[a-z0-9]+)*$')] [string] $OrganizationToken,
    [Parameter(Mandatory)] [ValidatePattern('(?-i)^[a-z0-9]+(-[a-z0-9]+)*$')] [string] $CaFileStem,
    [string] $PublishPath,
    [string] $MirrorPath,
    [string] $ComputerName,
    [ValidateNotNullOrEmpty()] [string] $SessionConfigurationName = 'ATAP.PS7.Profiled',
    [switch] $IncludeCaCertificate
  )
  begin {
    $fn = 'Publish-PkiCertificateRevocationList'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'

    $publishRoot = $PublishPath
    if ([string]::IsNullOrWhiteSpace($publishRoot)) {
      $publishRoot = [string](Resolve-PkiSetting -Member 'CrlPublishPath')
      if ([string]::IsNullOrWhiteSpace($publishRoot)) { throw 'No publication folder: pass -PublishPath or set the Pki.CrlPublishPath host setting.' }
    }
    # Only the relative paths are used here; the alias and port do not affect them.
    $urls = Get-PkiDistributionUrl -OrganizationToken $OrganizationToken -CaFileStem $CaFileStem -Alias 'publication' -Port 80
    $isRemote = -not [string]::IsNullOrWhiteSpace($ComputerName) -and $ComputerName -notin @('.', 'localhost', $env:COMPUTERNAME)

    $remoteWrite = {
      param([string] $Root, [string] $RelativePath, [byte[]] $Bytes, [string] $ExpectedSha256)
      $destination = Join-Path $Root ($RelativePath.Replace('/', [System.IO.Path]::DirectorySeparatorChar))
      $directory = Split-Path -Parent $destination
      if (-not (Test-Path -LiteralPath $directory -PathType Container)) { $null = New-Item -ItemType Directory -Path $directory -Force }
      $temporary = Join-Path $directory ('.{0}.{1}.tmp' -f (Split-Path -Leaf $destination), [guid]::NewGuid().ToString('N'))
      try {
        [System.IO.File]::WriteAllBytes($temporary, $Bytes)
        Move-Item -LiteralPath $temporary -Destination $destination -Force
      } finally {
        Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
      }
      $actual = (Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash
      [PSCustomObject]@{ Path = $destination; Sha256 = $actual; HashMatches = ($actual -eq $ExpectedSha256) }
    }
  }
  process {
    if ($PSCmdlet.ParameterSetName -eq 'Forward') {
      $CrlPath = Join-Path $ForwardFrom "$CaFileStem.crl"
      if (-not (Test-Path -LiteralPath $CrlPath -PathType Leaf)) { throw "The outbox holds no '$CaFileStem.crl': '$ForwardFrom'." }
    }

    $check = Test-PkiCertificateRevocationList -CrlPath $CrlPath -CaCertificatePath $CaCertificatePath
    if (-not $check.IsValid) {
      Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Refusing to publish '$CrlPath': $($check.Failures -join ' ')" -Tag 'Publish'
      throw "Refusing to publish '$CrlPath': $($check.Failures -join ' ')"
    }

    $crlBytes = if ($check.Encoding -eq 'DER') {
      [System.IO.File]::ReadAllBytes($CrlPath)
    } else {
      $derTemporary = Join-Path ([System.IO.Path]::GetTempPath()) ('crl-{0}.der' -f [guid]::NewGuid().ToString('N'))
      try {
        Invoke-OpenSslCommand -Operation 'convert CRL to DER' -ArgumentList @('crl', '-in', $CrlPath, '-outform', 'DER', '-out', $derTemporary) | Out-Null
        [System.IO.File]::ReadAllBytes($derTemporary)
      } finally {
        Remove-Item -LiteralPath $derTemporary -Force -ErrorAction SilentlyContinue -WhatIf:$false -Confirm:$false
      }
    }
    $items = [System.Collections.Generic.List[object]]::new()
    $items.Add([PSCustomObject]@{ Kind = 'Crl'; RelativePath = $urls.CrlRelativePath; Bytes = $crlBytes })
    if ($IncludeCaCertificate) {
      $items.Add([PSCustomObject]@{ Kind = 'Certificate'; RelativePath = $urls.CertificateRelativePath; Bytes = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($CaCertificatePath).RawData })
    }

    $destinations = @([PSCustomObject]@{ Name = 'Publication'; Root = $publishRoot; Remote = $isRemote })
    if ($MirrorPath) { $destinations += [PSCustomObject]@{ Name = 'Mirror'; Root = $MirrorPath; Remote = $false } }

    foreach ($destination in $destinations) {
      foreach ($item in $items) {
        $sourceHash = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([byte[]]$item.Bytes))
        $target = Join-Path $destination.Root ($item.RelativePath.Replace('/', [System.IO.Path]::DirectorySeparatorChar))
        $record = [ordered]@{
          Destination = $destination.Name
          ComputerName = if ($destination.Remote) { $ComputerName } else { $env:COMPUTERNAME }
          Kind = $item.Kind
          RelativePath = $item.RelativePath
          Path = $target
          Sha256 = $sourceHash
          CrlNumberHex = if ($item.Kind -eq 'Crl') { $check.CrlNumberHex } else { $null }
          NextUpdate = if ($item.Kind -eq 'Crl') { $check.NextUpdate } else { $null }
          Status = $null
        }

        if (-not $destination.Remote -and (Test-Path -LiteralPath $target -PathType Leaf)) {
          if ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -eq $sourceHash) {
            $record.Status = 'Unchanged'
            [PSCustomObject]$record
            continue
          }
          if ($item.Kind -eq 'Crl') {
            $existing = Test-PkiCertificateRevocationList -CrlPath $target -CaCertificatePath $CaCertificatePath
            if ($existing.SignatureValid -and $null -ne $existing.CrlNumber -and [System.Numerics.BigInteger]::Parse($existing.CrlNumber) -ge [System.Numerics.BigInteger]::Parse($check.CrlNumber)) {
              throw "Refusing to replace '$target': it holds CRL number $($existing.CrlNumberHex), not lower than $($check.CrlNumberHex)."
            }
          }
        }

        if (-not $PSCmdlet.ShouldProcess($target, "Publish $($item.Kind) ($($destination.Name))")) { continue }

        if ($destination.Remote) {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Calling Invoke-Command on $ComputerName" -Tag 'InvokeCommandCall'
          try {
            $remote = Invoke-Command -ComputerName $ComputerName -ConfigurationName $SessionConfigurationName -ScriptBlock $remoteWrite `
              -ArgumentList $destination.Root, $item.RelativePath, ([byte[]]$item.Bytes), $sourceHash -ErrorAction Stop
          } catch {
            Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Publishing to $ComputerName failed: $($_.Exception.Message)"
            throw
          }
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Successfully returned from Invoke-Command on $ComputerName" -Tag 'InvokeCommandCall'
          $writtenHash = $remote.Sha256
        } else {
          $writtenHash = Copy-PkiPublicationFile -Bytes ([byte[]]$item.Bytes) -Destination $target
        }

        if ($writtenHash -ne $sourceHash) {
          Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message "Hash mismatch after publishing '$target': expected $sourceHash, found $writtenHash." -Tag 'Publish'
          throw "Hash mismatch after publishing '$target': expected $sourceHash, found $writtenHash."
        }
        $record.Status = 'Published'
        Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Important -Message "Published $($item.Kind) '$($item.RelativePath)' to $($destination.Name) ($sourceHash)." -Tag 'Publish'
        [PSCustomObject]$record
      }
    }
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
