# Shared definitions for the L-5 root ceremony scripts. Dot-sourced by each step script; defines data only.

function Get-L5CeremonyDefinition {
  param([switch] $Rehearsal)
  $artifacts = 'D:\ATAPArtifacts\AgentWork\Sprint0017\UTAT022\PkiDesign-20261129'
  $rehearsalRoot = Join-Path $artifacts 'Rehearsal\L-5'
  $d = [ordered]@{
    Rehearsal      = [bool]$Rehearsal
    Alias          = 'atap-pki'
    Port           = 80
    RootCrlDays    = 365
    DriveA         = 'F:'
    DriveALabel    = 'CAONSITE'
    DriveB         = 'H:'
    DriveBLabel    = 'CAOFFSITE'
    WorkRoot       = 'F:\ATAP-PKI'
    BackupRoot     = 'H:\ATAP-PKI'
    CeremonyDir    = 'C:\ProgramData\ATAP\PKI\Ceremony'
    SecretsDir     = 'C:\ProgramData\ATAP\PKI\Ceremony\secrets'
    PublicOut      = 'C:\ProgramData\ATAP\PKI\Ceremony\public'
    RequestsDir    = 'C:\ProgramData\ATAP\PKI\Requests'
    IssuedDir      = 'C:\ProgramData\ATAP\PKI\Requests\issued'
    CaBase         = 'C:\ProgramData\ATAP\PKI\CA'
    Evidence       = Join-Path $artifacts 'Evidence\L-5'
    InterceptionExcludedDnsName = @('utat01', 'utat022', 'atap-pki', 'localhost', '.lan', '.home.arpa')
  }
  if ($Rehearsal) {
    $d.WorkRoot    = Join-Path $rehearsalRoot 'DriveA\ATAP-PKI'
    $d.BackupRoot  = Join-Path $rehearsalRoot 'DriveB\ATAP-PKI'
    $d.CeremonyDir = Join-Path $rehearsalRoot 'Ceremony'
    $d.SecretsDir  = Join-Path $rehearsalRoot 'Ceremony\secrets'
    $d.PublicOut   = Join-Path $rehearsalRoot 'Ceremony\public'
    $d.IssuedDir   = Join-Path $rehearsalRoot 'issued'
    $d.CaBase      = Join-Path $rehearsalRoot 'CA'
    $d.Evidence    = Join-Path $rehearsalRoot 'Evidence'
  }
  $d.Roots = @(
    [ordered]@{ Org = 'consulting'; Stem = 'root-r2'; CN = 'ATAP Consulting Root CA R2'; O = 'ATAP Consulting'; Secret = 'PKI.RootCA.Passphrase.ATAPConsulting.B'
      IssuingEku = @('serverAuth', 'clientAuth', 'codeSigning', '1.3.6.1.4.1.311.80.1') }
    [ordered]@{ Org = 'foundation'; Stem = 'root-r2'; CN = 'ATAP Foundation Root CA R2'; O = 'ATAP Foundation'; Secret = 'PKI.RootCA.Passphrase.ATAPFoundation.B'
      IssuingEku = @('serverAuth', 'clientAuth', 'codeSigning', '1.3.6.1.4.1.311.80.1') }
    [ordered]@{ Org = 'hhertz'; Stem = 'root-r1'; CN = 'HHERTZ Root CA R1'; O = 'HHERTZ'; Secret = 'PKI.RootCA.Passphrase.HHERTZ.A'
      IssuingEku = @('serverAuth', 'clientAuth', 'codeSigning', 'emailProtection') }
  )
  # What each root signs. Csr is under RequestsDir; Years per design 4.2 and D-19.
  $d.Subordinates = @(
    [ordered]@{ Root = 'consulting'; Csr = 'consulting-issuing-r2-1.csr'; Profile = 'IssuingCA'; Years = 5; Name = 'consulting-issuing-r2-1'; CaCopy = 'consulting\issuing-r2-1\issuing-r2-1.crt' }
    [ordered]@{ Root = 'foundation'; Csr = 'foundation-issuing-r2-1.csr'; Profile = 'IssuingCA'; Years = 5; Name = 'foundation-issuing-r2-1'; CaCopy = 'foundation\issuing-r2-1\issuing-r2-1.crt' }
    [ordered]@{ Root = 'foundation'; Csr = 'foundation-interception-r2-utat022.csr'; Profile = 'InterceptionCA'; Years = 1; Name = 'foundation-interception-r2-utat022'; CaCopy = $null }
    [ordered]@{ Root = 'foundation'; Csr = 'foundation-device-production-r2-1.csr'; Profile = 'DeviceIssuingCA'; Years = 2; Name = 'foundation-device-production-r2-1'; CaCopy = $null }
    [ordered]@{ Root = 'foundation'; Csr = 'foundation-device-nonproduction-r2-1.csr'; Profile = 'DeviceIssuingCA'; Years = 2; Name = 'foundation-device-nonproduction-r2-1'; CaCopy = $null }
    [ordered]@{ Root = 'hhertz'; Csr = 'hhertz-issuing-r1-1.csr'; Profile = 'IssuingCA'; Years = 5; Name = 'hhertz-issuing-r1-1'; CaCopy = 'hhertz\issuing-r1-1\issuing-r1-1.crt' }
  )
  # The CSR hashes recorded at L-4 (Evidence\L-4\L-4-Check.txt). The ceremony refuses a CSR that differs.
  $d.CsrSha256 = @{
    'consulting-issuing-r2-1.csr'              = '6DA967D047F901D826EA36F25831FE21ECE5BA4A94F7756794C07C421A8D562B'
    'foundation-issuing-r2-1.csr'              = 'B54BCFFC771E84EAEFC9E929EBE6FE68857890FEF70FB8B1965DD058208A2B2E'
    'hhertz-issuing-r1-1.csr'                  = 'AC22EBBB8FEB119613534250C45F81040785884372BE9F5889A54B1916A37A70'
    'foundation-interception-r2-utat022.csr'   = '8088CEC5B3AB02D6C47DD5E39E1217A69C661049319248EDC12F8DABC8F78242'
    'foundation-device-production-r2-1.csr'    = '65AF3F06FC2DC17080821F72D875231C64E693846B562580FC8165D60B895760'
    'foundation-device-nonproduction-r2-1.csr' = '08A0E708E013BCEED3E3092FB48D2AAD9C807E98A7692AE400DAA70E758B3117'
  }
  [pscustomobject]$d
}

function Get-L5PassphrasePath {
  param([Parameter(Mandatory)] $Definition, [Parameter(Mandatory)] [string] $Org)
  Join-Path $Definition.SecretsDir "$Org-root.pass"
}

function New-L5RestrictedDirectory {
  param([Parameter(Mandatory)] [string] $Path)
  New-Item -ItemType Directory -Path $Path -Force | Out-Null
  $acl = [System.Security.AccessControl.DirectorySecurity]::new()
  $acl.SetAccessRuleProtection($true, $false)
  foreach ($who in 'BUILTIN\Administrators', 'NT AUTHORITY\SYSTEM') {
    $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new($who, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
  }
  Set-Acl -LiteralPath $Path -AclObject $acl
}

function Remove-L5SecretFile {
  # Zero-overwrites then deletes a passphrase file, using the PKI module's own cleanup.
  param([Parameter(Mandatory)] [string] $Path)
  if (-not (Test-Path -LiteralPath $Path)) { return }
  $module = Get-Module ATAP.Utilities.Security.PKI.PowerShell
  & $module { param($p) Remove-PkiTransientPassphraseFile -Path $p } $Path
  if (Test-Path -LiteralPath $Path) { throw "Could not remove $Path" }
}
