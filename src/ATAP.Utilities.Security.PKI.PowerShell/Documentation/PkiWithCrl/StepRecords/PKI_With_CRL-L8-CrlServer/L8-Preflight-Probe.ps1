# L-8 read-only probe: PKI settings, publication folder, staging contents, and whether any CRL-server piece already exists.
$ErrorActionPreference = 'Stop'
Import-Module ATAP.Utilities.Security.PowerShell -WarningAction SilentlyContinue
$mod = Get-Module ATAP.Utilities.Security.PKI.PowerShell
"PKI module: $($mod.Version)"
$pki = $global:settings[$global:configRootKeys['PkiConfigRootKey']]
foreach ($k in ($pki.Keys | Sort-Object)) { $v = $pki[$k]; if ($v -is [System.Collections.IEnumerable] -and $v -isnot [string]) { $v = ($v | ConvertTo-Json -Compress -Depth 4) }; "Pki.$k = $v" }
"Organizations: " + ((& $mod { Get-PkiOrganizationSetting }) | ForEach-Object { $_.Token }) -join ', '
$pub = [string]$pki['CrlPublishPath']
"--- Publication folder $pub exists: $(Test-Path -LiteralPath $pub)"
if (Test-Path -LiteralPath $pub) { Get-ChildItem -LiteralPath $pub -Recurse -Force | ForEach-Object { "  $($_.FullName)" }; (Get-Acl -LiteralPath $pub).Access | ForEach-Object { "  ACL $($_.IdentityReference) $($_.FileSystemRights) $($_.AccessControlType) inherited=$($_.IsInherited)" } }
$stage = 'C:\ProgramData\ATAP\PKI\Ceremony\public\pki'
"--- Staging $stage"
Get-ChildItem -LiteralPath $stage -Recurse -File | ForEach-Object { "  $($_.FullName.Substring($stage.Length+1)) $($_.Length) $((Get-FileHash -LiteralPath $_.FullName).Hash.Substring(0,16))" }
"--- Existing pieces"
"Task: " + [bool](Get-ScheduledTask -TaskPath '\ATAP\PKI\' -TaskName 'CrlServer' -ErrorAction SilentlyContinue)
"Firewall: " + [bool](Get-NetFirewallRule -DisplayName 'ATAP PKI CRL Server (TCP-In)' -ErrorAction SilentlyContinue)
$port = $pki['CrlServerPort']
"urlacl: " + ((& netsh http show urlacl "url=http://+:$port/pki/") -join ' ').Trim()
"Port $port listeners: " + ((Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | ForEach-Object { "$($_.LocalAddress) pid $($_.OwningProcess)" }) -join '; ')
"Other urlacl on port $($port): " + ((& netsh http show urlacl) | Select-String ":$port/" | ForEach-Object { $_.Line.Trim() }) -join ' | '
"EventSource ATAP.PKI: " + [System.Diagnostics.EventLog]::SourceExists('ATAP.PKI')
"Account SvcPkiCrlServer: " + [bool](Get-LocalUser -Name SvcPkiCrlServer -ErrorAction SilentlyContinue)
try { $v = Get-SecretATAP -SecretName 'SvcPkiCrlServer.utat022' -SecretStoreType 'BitwardenSecretsManager'; "Secret SvcPkiCrlServer.utat022 resolves: $([bool]$v)" } catch { "Secret FAILED: $($_.Exception.Message)" } finally { $v = $null }
"Network profile: " + ((Get-NetConnectionProfile | ForEach-Object { "$($_.InterfaceAlias)=$($_.NetworkCategory)" }) -join ', ')
