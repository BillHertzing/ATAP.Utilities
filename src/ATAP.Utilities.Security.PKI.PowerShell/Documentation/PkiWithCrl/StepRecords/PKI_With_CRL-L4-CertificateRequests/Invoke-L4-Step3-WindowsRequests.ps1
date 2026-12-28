$ErrorActionPreference = 'Stop'
$requests = 'C:\ProgramData\ATAP\PKI\Requests'
$windowsRequests = @(
  @{ File = 'foundation-interception-r2-utat022';   Subject = 'CN=ATAP Foundation Interception CA R2-UTAT022, OU=AceOutpost, O=ATAP Foundation, C=US' }
  @{ File = 'foundation-device-production-r2-1';    Subject = 'CN=ATAP Foundation Device Issuing CA R2-Production, OU=AceCommander, O=ATAP Foundation, C=US' }
  @{ File = 'foundation-device-nonproduction-r2-1'; Subject = 'CN=ATAP Foundation Device Issuing CA R2-NonProduction, OU=AceCommander, O=ATAP Foundation, C=US' }
)
foreach ($r in $windowsRequests) {
  $inf = Join-Path $requests "$($r.File).inf"
  $csr = Join-Path $requests "$($r.File).csr"
  if (Test-Path -LiteralPath $csr) { throw "Already exists: $csr" }
  @"
[Version]
Signature = "`$Windows NT`$"

[NewRequest]
Subject = "$($r.Subject)"
KeyAlgorithm = RSA
KeyLength = 3072
HashAlgorithm = SHA384
Exportable = FALSE
MachineKeySet = TRUE
ProviderName = "Microsoft Software Key Storage Provider"
KeyUsage = "CERT_KEY_CERT_SIGN_KEY_USAGE | CERT_CRL_SIGN_KEY_USAGE"
KeyUsageProperty = "NCRYPT_ALLOW_SIGNING_FLAG"
RequestType = PKCS10
FriendlyName = "$($r.File)"
"@ | Set-Content -LiteralPath $inf -Encoding ascii
  $out = certreq.exe -new -q -machine $inf $csr 2>&1
  "== $($r.File): exit $LASTEXITCODE"
  $out
  if ($LASTEXITCODE -ne 0) { throw "certreq failed for $($r.File): $LASTEXITCODE" }
}
