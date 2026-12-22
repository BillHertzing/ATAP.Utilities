Set-StrictMode -Version Latest

# BoltOn release independent verifier (BoltOnRelease-5Stage, Verify action).
#
# This file shares no code with the signing step. It reads only closed files: the frozen unsigned
# inventory, the signed output folder and the signing record. It uses no private key and no secret.
# It runs as the BuildMaster service identity (Bill, 2026-12-10: the verifier is a separate script
# that reads only closed output). Dot-sourcing defines functions only.
#
# What it protects: release signing of BoltOns and the Developer Installer shipped to customers.
# Rules it enforces: Authenticode Valid; pinned leaf, issuing CA and root (SHA-256); pinned RFC 3161
# authority; the RFC 3161 genTime inside the recorded SignTool window +/- the tolerance (A2, A13);
# signed PE equal to the unsigned input except checksum and certificate table; all other files unchanged.
# A retained signed file (already signed when it arrives) must carry the Foundation signer's exact leaf and chain and
# the same pinned timestamp responder. The runner also calls that one check at Prepare, before Bill is asked to approve.

function Get-BoltOnReleasePeLayout {
  <#
  .SYNOPSIS
    Returns the offsets of the checksum field and the certificate-table directory entry of a PE image.
  .DESCRIPTION
    Pure parser over a byte array. Throws when the bytes are not a PE32 or PE32+ image.
  .PARAMETER Bytes
    The complete file content.
  .OUTPUTS
    PSCustomObject with ChecksumOffset, SecurityDirectoryOffset, CertificateTableOffset, CertificateTableSize.
  .EXAMPLE
    Get-BoltOnReleasePeLayout -Bytes ([IO.File]::ReadAllBytes($path))
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param([Parameter(Mandatory)][byte[]]$Bytes)
  if ($Bytes.Length -lt 0x100 -or $Bytes[0] -ne 0x4D -or $Bytes[1] -ne 0x5A) { throw 'Not a PE image (no MZ header).' }
  $pe = [BitConverter]::ToInt32($Bytes, 0x3C)
  if ($pe -le 0 -or $pe + 24 + 240 -gt $Bytes.Length -or [BitConverter]::ToUInt32($Bytes, $pe) -ne 0x00004550) { throw 'Not a PE image (no PE signature).' }
  $optional = $pe + 24
  $magic = [BitConverter]::ToUInt16($Bytes, $optional)
  $directories = switch ($magic) { 0x10B { $optional + 96 } 0x20B { $optional + 112 } default { throw "Unknown PE optional-header magic 0x$($magic.ToString('X'))." } }
  $security = $directories + (4 * 8)
  [pscustomobject]@{
    ChecksumOffset          = $optional + 64
    SecurityDirectoryOffset = $security
    CertificateTableOffset  = [int][BitConverter]::ToUInt32($Bytes, $security)
    CertificateTableSize    = [int][BitConverter]::ToUInt32($Bytes, $security + 4)
  }
}

function Test-BoltOnReleasePeEquivalence {
  <#
  .SYNOPSIS
    Throws unless the signed PE equals the unsigned PE apart from the checksum and the certificate table.
  .DESCRIPTION
    The unsigned input must carry no certificate table. The signed file must equal it byte for byte up to the
    certificate table once the checksum and the certificate-table directory entry are zeroed in both; SignTool
    may add up to seven zero bytes of alignment padding before the table.
  .PARAMETER UnsignedPath
    The frozen unsigned input.
  .PARAMETER SignedPath
    The signed output.
  .OUTPUTS
    System.Boolean. Always $true; a difference is a throw.
  .EXAMPLE
    Test-BoltOnReleasePeEquivalence -UnsignedPath $u -SignedPath $s
  #>
  [CmdletBinding()]
  [OutputType([bool])]
  param(
    [Parameter(Mandatory)][string]$UnsignedPath,
    [Parameter(Mandatory)][string]$SignedPath
  )
  $unsigned = [IO.File]::ReadAllBytes($UnsignedPath)
  $signed = [IO.File]::ReadAllBytes($SignedPath)
  $u = Get-BoltOnReleasePeLayout -Bytes $unsigned
  $s = Get-BoltOnReleasePeLayout -Bytes $signed
  $name = Split-Path -Leaf $SignedPath
  if ($u.CertificateTableSize -ne 0) { throw "Unsigned input '$name' already carries a certificate table." }
  if ($s.CertificateTableSize -le 0 -or $s.CertificateTableOffset -le 0) { throw "Signed file '$name' carries no certificate table." }
  if ($s.CertificateTableOffset + $s.CertificateTableSize -ne $signed.Length) { throw "Signed file '$name' has bytes after its certificate table." }
  $padding = $s.CertificateTableOffset - $unsigned.Length
  if ($padding -lt 0 -or $padding -gt 7) { throw "Signed file '$name' body length differs from the unsigned input by $padding bytes." }
  foreach ($pair in @(@($unsigned, $u), @($signed, $s))) {
    [Array]::Clear($pair[0], $pair[1].ChecksumOffset, 4)
    [Array]::Clear($pair[0], $pair[1].SecurityDirectoryOffset, 8)
  }
  # ByRef-like spans are not usable from PowerShell; compare the equal-length regions by SHA-256.
  $sha = [System.Security.Cryptography.SHA256]::Create()
  try {
    $unsignedHash = [Convert]::ToHexString($sha.ComputeHash($unsigned, 0, $unsigned.Length))
    $signedHash = [Convert]::ToHexString($sha.ComputeHash($signed, 0, $unsigned.Length))
  } finally { $sha.Dispose() }
  if ($unsignedHash -cne $signedHash) {
    throw "Signed file '$name' differs from the unsigned input outside the checksum and certificate table."
  }
  for ($i = $unsigned.Length; $i -lt $s.CertificateTableOffset; $i++) {
    if ($signed[$i] -ne 0) { throw "Signed file '$name' has non-zero alignment padding." }
  }
  return $true
}

function Get-BoltOnReleaseTimestampToken {
  <#
  .SYNOPSIS
    Returns the RFC 3161 timestamp facts from a signed PE file's Authenticode signature.
  .DESCRIPTION
    Reads the certificate table, decodes the PKCS #7 signature, and decodes the RFC 3161 token held in the
    signer's unsigned attribute 1.3.6.1.4.1.311.3.3.1. Throws when there is no such token.
  .PARAMETER Path
    The signed PE file.
  .OUTPUTS
    PSCustomObject with GenTimeUtc, PolicyId, TimestampSignerThumbprint, TimestampSignerSha256, TimestampSignerSubject, TimestampIssuerSubject.
  .EXAMPLE
    (Get-BoltOnReleaseTimestampToken -Path $dll).GenTimeUtc
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param([Parameter(Mandatory)][string]$Path)
  $bytes = [IO.File]::ReadAllBytes($Path)
  $layout = Get-BoltOnReleasePeLayout -Bytes $bytes
  $name = Split-Path -Leaf $Path
  if ($layout.CertificateTableSize -le 8) { throw "File '$name' carries no Authenticode signature." }
  $length = [int][BitConverter]::ToUInt32($bytes, $layout.CertificateTableOffset)
  $type = [BitConverter]::ToUInt16($bytes, $layout.CertificateTableOffset + 6)
  if ($type -ne 2 -or $length -le 8 -or $layout.CertificateTableOffset + $length -gt $bytes.Length) { throw "File '$name' has an unexpected certificate-table entry." }
  $pkcs = [byte[]]::new($length - 8)
  [Array]::Copy($bytes, $layout.CertificateTableOffset + 8, $pkcs, 0, $pkcs.Length)
  $cms = [System.Security.Cryptography.Pkcs.SignedCms]::new()
  $cms.Decode($pkcs)
  if ($cms.SignerInfos.Count -ne 1) { throw "File '$name' has $($cms.SignerInfos.Count) signers; exactly one is expected." }
  $raw = $null
  foreach ($attribute in $cms.SignerInfos[0].UnsignedAttributes) {
    if ($attribute.Oid.Value -ceq '1.3.6.1.4.1.311.3.3.1' -and $attribute.Values.Count -ge 1) { $raw = $attribute.Values[0].RawData }
  }
  if ($null -eq $raw) { throw "File '$name' carries no RFC 3161 timestamp token." }
  $token = $null
  $read = 0
  if (-not [System.Security.Cryptography.Pkcs.Rfc3161TimestampToken]::TryDecode([ReadOnlyMemory[byte]]::new($raw), [ref]$token, [ref]$read)) {
    throw "File '$name' has an RFC 3161 token that does not decode."
  }
  $tokenCms = $token.AsSignedCms()
  $tsaCertificate = $tokenCms.SignerInfos[0].Certificate
  [pscustomobject]@{
    GenTimeUtc                = $token.TokenInfo.Timestamp.UtcDateTime
    PolicyId                  = $token.TokenInfo.PolicyId.Value
    TimestampSignerThumbprint = if ($null -ne $tsaCertificate) { $tsaCertificate.Thumbprint } else { $null }
    TimestampSignerSha256     = if ($null -ne $tsaCertificate) { [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($tsaCertificate.RawData)) } else { $null }
    TimestampSignerSubject    = if ($null -ne $tsaCertificate) { $tsaCertificate.Subject } else { $null }
    TimestampIssuerSubject    = if ($null -ne $tsaCertificate) { $tsaCertificate.Issuer } else { $null }
  }
}

function Test-BoltOnReleaseTimestampWindow {
  <#
  .SYNOPSIS
    Throws unless GenTimeUtc lies inside the recorded signing window widened by the tolerance.
  .DESCRIPTION
    Decisions A2 and A13: every timestamped signature must satisfy
    start - tolerance <= genTime <= end + tolerance, where start and end are the UTC instants recorded
    immediately before and after the single SignTool call.
  .PARAMETER GenTimeUtc
    The RFC 3161 genTime.
  .PARAMETER SignStartUtc
    Recorded UTC instant before the SignTool call.
  .PARAMETER SignEndUtc
    Recorded UTC instant after the SignTool call.
  .PARAMETER ToleranceSeconds
    Allowed clock difference; 2 by decision A2.
  .OUTPUTS
    PSCustomObject with SecondsAfterStart and SecondsBeforeEnd. A value outside the window is a throw.
  .EXAMPLE
    Test-BoltOnReleaseTimestampWindow -GenTimeUtc $g -SignStartUtc $a -SignEndUtc $b
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][datetime]$GenTimeUtc,
    [Parameter(Mandatory)][datetime]$SignStartUtc,
    [Parameter(Mandatory)][datetime]$SignEndUtc,
    [ValidateRange(0, 60)][double]$ToleranceSeconds = 2
  )
  $gen = $GenTimeUtc.ToUniversalTime()
  $start = $SignStartUtc.ToUniversalTime()
  $end = $SignEndUtc.ToUniversalTime()
  if ($end -lt $start) { throw 'The recorded signing window ends before it starts.' }
  $afterStart = ($gen - $start).TotalSeconds
  $beforeEnd = ($end - $gen).TotalSeconds
  if ($afterStart -lt -$ToleranceSeconds -or $beforeEnd -lt -$ToleranceSeconds) {
    throw ("RFC 3161 genTime {0:o} is outside the recorded signing window {1:o} to {2:o} by more than {3} seconds." -f $gen, $start, $end, $ToleranceSeconds)
  }
  [pscustomobject]@{ SecondsAfterStart = [math]::Round($afterStart, 3); SecondsBeforeEnd = [math]::Round($beforeEnd, 3) }
}

function Test-BoltOnReleaseSignedFile {
  <#
  .SYNOPSIS
    Verifies one signed file against its pinned signer, timestamp authority and recorded signing window.
  .DESCRIPTION
    Checks Authenticode status Valid, the leaf thumbprint, the chain to the pinned issuing CA and root by
    SHA-256 with the code-signing EKU and online revocation, the pinned timestamp responder certificate, and the
    RFC 3161 genTime window. With UnsignedPath it also checks PE equivalence.
  .PARAMETER Path
    The signed file.
  .PARAMETER UnsignedPath
    Optional frozen unsigned input for the PE-equivalence check.
  .PARAMETER Signer
    Object with Thumbprint, IssuingCaSha256 and RootSha256 (from the owner's CodeSigningSigner.json).
  .PARAMETER SignStartUtc
    Recorded UTC instant before the SignTool call.
  .PARAMETER SignEndUtc
    Recorded UTC instant after the SignTool call.
  .PARAMETER TimestampSignerSha256
    Pinned SHA-256 of the RFC 3161 responder certificate.
  .PARAMETER ToleranceSeconds
    Allowed clock difference in seconds.
  .OUTPUTS
    PSCustomObject describing the verified file. Any failed check is a throw.
  .EXAMPLE
    Test-BoltOnReleaseSignedFile -Path $s -Signer $signer -SignStartUtc $a -SignEndUtc $b -TimestampSignerSha256 $tsaPin
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][string]$Path,
    [string]$UnsignedPath,
    [Parameter(Mandatory)][pscustomobject]$Signer,
    [Parameter(Mandatory)][datetime]$SignStartUtc,
    [Parameter(Mandatory)][datetime]$SignEndUtc,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9A-F]{64}\z')][string]$TimestampSignerSha256,
    [double]$ToleranceSeconds = 2
  )
  $name = Split-Path -Leaf $Path
  $signature = Get-AuthenticodeSignature -LiteralPath $Path
  if ([string]$signature.Status -cne 'Valid') { throw "Authenticode status of '$name' is '$($signature.Status)': $($signature.StatusMessage)" }
  if ($signature.SignerCertificate.Thumbprint -cne $Signer.Thumbprint) { throw "'$name' is signed by '$($signature.SignerCertificate.Thumbprint)', not the pinned '$($Signer.Thumbprint)'." }
  if ($null -eq $signature.TimeStamperCertificate) { throw "'$name' carries no timestamp." }
  $chain = [System.Security.Cryptography.X509Certificates.X509Chain]::new()
  try {
    $chain.ChainPolicy.RevocationMode = [System.Security.Cryptography.X509Certificates.X509RevocationMode]::Online
    $chain.ChainPolicy.RevocationFlag = [System.Security.Cryptography.X509Certificates.X509RevocationFlag]::ExcludeRoot
    $chain.ChainPolicy.DisableCertificateDownloads = $true
    $null = $chain.ChainPolicy.ApplicationPolicy.Add([System.Security.Cryptography.Oid]::new('1.3.6.1.5.5.7.3.3'))
    if (-not $chain.Build($signature.SignerCertificate)) { throw "'$name' signer does not build a valid code-signing chain: $(@($chain.ChainStatus.Status) -join ', ')." }
    $sha = @($chain.ChainElements | ForEach-Object { [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($_.Certificate.RawData)) })
    if ($sha.Count -ne 3 -or $sha[1] -cne $Signer.IssuingCaSha256 -or $sha[2] -cne $Signer.RootSha256) {
      throw "'$name' signer chains to issuing CA '$($sha[1])' and root '$($sha[-1])', not the pinned chain."
    }
  } finally { $chain.Dispose() }
  $token = Get-BoltOnReleaseTimestampToken -Path $Path
  if ([string]$token.TimestampSignerSha256 -cne $TimestampSignerSha256) { throw "'$name' timestamp responder '$($token.TimestampSignerSubject)' ($($token.TimestampSignerSha256)) is not the pinned responder." }
  $window = Test-BoltOnReleaseTimestampWindow -GenTimeUtc $token.GenTimeUtc -SignStartUtc $SignStartUtc -SignEndUtc $SignEndUtc -ToleranceSeconds $ToleranceSeconds
  if (-not [string]::IsNullOrEmpty($UnsignedPath)) { $null = Test-BoltOnReleasePeEquivalence -UnsignedPath $UnsignedPath -SignedPath $Path }
  [pscustomobject]@{
    name                      = $name
    sha256                    = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    signerThumbprint          = $signature.SignerCertificate.Thumbprint
    genTimeUtc                = $token.GenTimeUtc.ToString('o')
    secondsAfterStart         = $window.SecondsAfterStart
    secondsBeforeEnd          = $window.SecondsBeforeEnd
    timestampPolicyId         = $token.PolicyId
    timestampSignerThumbprint = $token.TimestampSignerThumbprint
    peEquivalent              = -not [string]::IsNullOrEmpty($UnsignedPath)
  }
}

function Test-BoltOnReleaseRetainedFile {
  <#
  .SYNOPSIS
    Verifies one file that arrives already signed: its exact signer, its chain and its timestamp responder.
  .DESCRIPTION
    Checks Authenticode status Valid, the leaf by SHA-256 (a certificate with the same name but another key is
    refused), the pinned RFC 3161 responder, and the chain to the pinned issuing CA and root with the code-signing
    EKU and online revocation, evaluated at the timestamp's genTime as the installer does. There is no signing window,
    because this pipeline did not sign the file. The hash is not pinned; Prepare freezes it in the approval request.
  .PARAMETER Path
    The signed file.
  .PARAMETER Signer
    Object with LeafSha256, IssuingCaSha256 and RootSha256 (Get-ApplicationReleaseOwnerSigner -Owner Foundation).
  .PARAMETER TimestampSignerSha256
    Pinned SHA-256 of the RFC 3161 responder certificate.
  .OUTPUTS
    PSCustomObject describing the verified file. Any failed check is a throw.
  .EXAMPLE
    Test-BoltOnReleaseRetainedFile -Path $dll -Signer $foundation -TimestampSignerSha256 $tsaPin
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][string]$Path,
    [Parameter(Mandatory)][pscustomobject]$Signer,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9A-F]{64}\z')][string]$TimestampSignerSha256
  )
  $name = Split-Path -Leaf $Path
  $signature = Get-AuthenticodeSignature -LiteralPath $Path
  if ([string]$signature.Status -cne 'Valid') { throw "Retained signed file '$name' does not carry a Valid signature: '$($signature.Status)'." }
  $leaf = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($signature.SignerCertificate.RawData))
  if ($leaf -cne $Signer.LeafSha256) { throw "Retained signed file '$name' is signed by '$($signature.SignerCertificate.Subject)' ($leaf), not the pinned leaf '$($Signer.LeafSha256)'." }
  if ($null -eq $signature.TimeStamperCertificate) { throw "Retained signed file '$name' carries no timestamp." }
  # Windows validated TimeStamperCertificate; the token supplies genTime. Both must name the pinned responder.
  $token = Get-BoltOnReleaseTimestampToken -Path $Path
  $stamper = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($signature.TimeStamperCertificate.RawData))
  if ($stamper -cne $TimestampSignerSha256 -or [string]$token.TimestampSignerSha256 -cne $TimestampSignerSha256) {
    throw "Retained signed file '$name' timestamp responder '$($signature.TimeStamperCertificate.Subject)' ($stamper) is not the pinned responder."
  }
  $chain = [System.Security.Cryptography.X509Certificates.X509Chain]::new()
  try {
    $chain.ChainPolicy.RevocationMode = [System.Security.Cryptography.X509Certificates.X509RevocationMode]::Online
    $chain.ChainPolicy.RevocationFlag = [System.Security.Cryptography.X509Certificates.X509RevocationFlag]::ExcludeRoot
    $chain.ChainPolicy.DisableCertificateDownloads = $true
    $chain.ChainPolicy.VerificationTime = $token.GenTimeUtc
    $null = $chain.ChainPolicy.ApplicationPolicy.Add([System.Security.Cryptography.Oid]::new('1.3.6.1.5.5.7.3.3'))
    if (-not $chain.Build($signature.SignerCertificate)) { throw "Retained signed file '$name' signer does not build a valid code-signing chain at $($token.GenTimeUtc.ToString('o')): $(@($chain.ChainStatus | ForEach-Object { $_.Status }) -join ', ')." }
    $sha = @($chain.ChainElements | ForEach-Object { [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($_.Certificate.RawData)) })
    if ($sha.Count -ne 3 -or $sha[1] -cne $Signer.IssuingCaSha256 -or $sha[2] -cne $Signer.RootSha256) {
      throw "Retained signed file '$name' signer does not chain to the pinned issuing CA and root: $($sha -join ', ')."
    }
  } finally { $chain.Dispose() }
  [pscustomobject]@{
    name                  = $name
    sha256                = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    signerSha256          = $leaf
    genTimeUtc            = $token.GenTimeUtc.ToString('o')
    timestampSignerSha256 = $stamper
  }
}

function Test-BoltOnReleaseSignedOutput {
  <#
  .SYNOPSIS
    Verifies a whole signed output folder against the frozen unsigned inventory and the signing record.
  .DESCRIPTION
    Every file named in the inventory must exist in the signed folder and nothing else may be there. Files in
    SignedFileNames are verified with Test-BoltOnReleaseSignedFile, using the window recorded for that file.
    Every other file must have the SHA-256 the inventory recorded. Files in RetainedSignedFileNames must in
    addition pass Test-BoltOnReleaseRetainedFile against RetainedSigner.
  .PARAMETER UnsignedRoot
    Folder holding the frozen unsigned payload.
  .PARAMETER SignedRoot
    Folder holding the signed payload.
  .PARAMETER Inventory
    Array of objects with path and sha256 (the frozen unsigned inventory rows).
  .PARAMETER SignedFileNames
    Relative paths the pipeline signed.
  .PARAMETER RetainedSignedFileNames
    Relative paths that arrive already signed and must be unchanged.
  .PARAMETER RetainedSigner
    Pinned signer object of the retained files. Required when RetainedSignedFileNames is not empty.
  .PARAMETER SigningWindows
    Hashtable from relative path to an object with signStartUtc and signEndUtc.
  .PARAMETER Signer
    Pinned signer object.
  .PARAMETER TimestampSignerSha256
    Pinned SHA-256 of the RFC 3161 responder certificate.
  .PARAMETER ToleranceSeconds
    Allowed clock difference in seconds.
  .OUTPUTS
    PSCustomObject with verified, signedFiles, retainedFiles and unchangedFileCount. Any failed check is a throw.
  .EXAMPLE
    Test-BoltOnReleaseSignedOutput -UnsignedRoot $u -SignedRoot $s -Inventory $rows -SignedFileNames $names -SigningWindows $w -Signer $signer -TimestampSignerSha256 $tsaPin
  #>
  [CmdletBinding()]
  [OutputType([pscustomobject])]
  param(
    [Parameter(Mandatory)][string]$UnsignedRoot,
    [Parameter(Mandatory)][string]$SignedRoot,
    [Parameter(Mandatory)][object[]]$Inventory,
    [Parameter(Mandatory)][string[]]$SignedFileNames,
    [string[]]$RetainedSignedFileNames = @(),
    [pscustomobject]$RetainedSigner,
    [Parameter(Mandatory)][hashtable]$SigningWindows,
    [Parameter(Mandatory)][pscustomobject]$Signer,
    [Parameter(Mandatory)][ValidatePattern('\A[0-9A-F]{64}\z')][string]$TimestampSignerSha256,
    [double]$ToleranceSeconds = 2
  )
  if ($RetainedSignedFileNames.Count -and $null -eq $RetainedSigner) { throw 'Retained signed files need their own pinned signer (RetainedSigner).' }
  $expected = @($Inventory | ForEach-Object { ([string]$_.path).Replace('\', '/') })
  $actual = @(Get-ChildItem -LiteralPath $SignedRoot -Recurse -File -Force | ForEach-Object { [IO.Path]::GetRelativePath($SignedRoot, $_.FullName).Replace('\', '/') })
  $missing = @($expected | Where-Object { $actual -cnotcontains $_ })
  $extra = @($actual | Where-Object { $expected -cnotcontains $_ })
  if ($missing.Count -or $extra.Count) { throw "Signed output does not match the inventory. Missing: $($missing -join ', '). Extra: $($extra -join ', ')." }
  foreach ($signedName in $SignedFileNames) {
    if ($expected -cnotcontains $signedName) { throw "Signed file '$signedName' is not in the unsigned inventory." }
  }
  foreach ($retainedName in $RetainedSignedFileNames) {
    if ($expected -cnotcontains $retainedName) { throw "Retained signed file '$retainedName' is not in the unsigned inventory." }
  }
  $signedResults = [System.Collections.Generic.List[object]]::new()
  $retainedResults = [System.Collections.Generic.List[object]]::new()
  $unchanged = 0
  foreach ($row in $Inventory) {
    $relative = ([string]$row.path).Replace('\', '/')
    $signedPath = Join-Path $SignedRoot $relative
    if ($SignedFileNames -ccontains $relative) {
      if (-not $SigningWindows.ContainsKey($relative)) { throw "No signing window is recorded for '$relative'." }
      $window = $SigningWindows[$relative]
      $signedResults.Add((Test-BoltOnReleaseSignedFile -Path $signedPath -UnsignedPath (Join-Path $UnsignedRoot $relative) -Signer $Signer `
            -SignStartUtc ([datetime]$window.signStartUtc) -SignEndUtc ([datetime]$window.signEndUtc) `
            -TimestampSignerSha256 $TimestampSignerSha256 -ToleranceSeconds $ToleranceSeconds))
      continue
    }
    $hash = (Get-FileHash -LiteralPath $signedPath -Algorithm SHA256).Hash
    if ($hash -ine [string]$row.sha256) { throw "File '$relative' changed between the unsigned inventory and the signed output." }
    if ($RetainedSignedFileNames -ccontains $relative) {
      $retainedResults.Add((Test-BoltOnReleaseRetainedFile -Path $signedPath -Signer $RetainedSigner -TimestampSignerSha256 $TimestampSignerSha256))
    }
    $unchanged++
  }
  [pscustomobject]@{ verified = $true; signedFiles = $signedResults.ToArray(); retainedFiles = $retainedResults.ToArray(); unchangedFileCount = $unchanged }
}
