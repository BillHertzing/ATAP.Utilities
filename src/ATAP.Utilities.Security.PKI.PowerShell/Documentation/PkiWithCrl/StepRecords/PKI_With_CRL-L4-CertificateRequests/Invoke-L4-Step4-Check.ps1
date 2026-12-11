$ErrorActionPreference = 'Stop'
$caBase   = 'C:\ProgramData\ATAP\PKI\CA'
$requests = 'C:\ProgramData\ATAP\PKI\Requests'
$evidence = 'D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129\Evidence\L-4'
$openssl  = (Get-Command openssl -CommandType Application | Select-Object -First 1).Source

$lines = [System.Collections.Generic.List[string]]::new()
$lines.Add("L-4 check, UTAT022, $(Get-Date -Format 'yyyy-MM-ddTHH:mm:ssK')")
$lines.Add('')
$lines.Add('== CSRs')
foreach ($csr in Get-ChildItem -LiteralPath $requests -Filter '*.csr' | Sort-Object Name) {
  $subject = (& $openssl req -in $csr.FullName -noout -subject -nameopt RFC2253) -join ' '
  $verify  = (& $openssl req -in $csr.FullName -noout -verify 2>&1) -join ' '
  $text    = & $openssl req -in $csr.FullName -noout -text
  $alg     = (($text | Select-String 'Public Key Algorithm|Public-Key:|ASN1 OID|NIST CURVE|Signature Algorithm' | ForEach-Object { $_.Line.Trim() }) | Select-Object -Unique) -join '; '
  $lines.Add(('{0} | {1} | {2} | {3} | SHA256 {4}' -f $csr.Name, $subject, $verify, $alg, (Get-FileHash -LiteralPath $csr.FullName).Hash))
}
$lines.Add('')
$lines.Add('== Issuing CA key files (first line only)')
foreach ($key in Get-ChildItem -LiteralPath $caBase -Recurse -Filter '*.key.pem') {
  $lines.Add(('{0}: {1}' -f $key.FullName, (Get-Content -LiteralPath $key.FullName -TotalCount 1)))
}
$other = @(Get-ChildItem -LiteralPath $caBase -Recurse -File | Where-Object { $_.Name -notlike '*.key.pem' })
$lines.Add("Other files under the CA tree: $($other.Count)")
$lines.Add('')
$lines.Add('== Pending requests in LocalMachine\REQUEST')
foreach ($c in Get-ChildItem Cert:\LocalMachine\REQUEST) {
  $policy = 'unknown'
  try {
    $rsa = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($c)
    if ($rsa -is [System.Security.Cryptography.RSACng]) {
      $policy = "$($rsa.Key.ExportPolicy); Provider=$($rsa.Key.Provider.Provider); KeySize=$($rsa.KeySize); MachineKey=$($rsa.Key.IsMachineKey)"
    }
  } catch { $policy = "key check failed: $($_.Exception.Message)" }
  $lines.Add(('{0} | {1} | {2}' -f $c.Subject, $c.Thumbprint, $policy))
}
$lines | Set-Content -LiteralPath (Join-Path $evidence 'L-4-Check.txt')
$lines
