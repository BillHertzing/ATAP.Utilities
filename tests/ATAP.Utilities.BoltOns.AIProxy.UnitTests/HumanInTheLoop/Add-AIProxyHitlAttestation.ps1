#Requires -Version 7.0
# Standalone operator/test-support script run with pwsh -File; not a module function file, so the module cmdlet-shape
# and PSFramework-logging rules do not apply. Its output is results, not logs.
<#
.SYNOPSIS
  Adds one operator attestation to the AI Proxy human-in-the-loop record read by the attested xUnit tests.

.DESCRIPTION
  Run by the recording chat after the operator states an attestation in a chat message. -Attestation is the
  operator's message text, verbatim, and must name the case. The record is created if absent; entries are
  appended, never rewritten, and a later entry for the same case supersedes an earlier one when tests read it.
  Point ATAP_AIPROXY_HITL_RECORD at the record to run the attested tests.

.EXAMPLE
  pwsh -NonInteractive -File .\Add-AIProxyHitlAttestation.ps1 -Record D:\ATAPArtifacts\AgentWork\AIProxy-HumanInTheLoop\AIProxy-HITL-Record-0.1.4.json `
    -ProductVersion 0.1.4 -ProductCommit 7674adba8 -Case HITL-09 -Result Pass -AttestedBy Bill `
    -Attestation 'ATTEST HITL-09 PASS: Claude Code completed a prompt through the 0.1.4 proxy at 14:05.' `
    -RecordedBy 'local_92ec578a (Claude Desktop Coordinator)' -Evidence 'chat message 2026-11-29 14:06'
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$Record,
  [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$ProductVersion,
  [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{7,40}$')][string]$ProductCommit,
  [Parameter(Mandatory)][ValidatePattern('^HITL-\d{2}$')][string]$Case,
  [Parameter(Mandatory)][ValidateSet('Pass', 'Fail', 'NotRun')][string]$Result,
  [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$AttestedBy,
  [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Attestation,
  [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$RecordedBy,
  [DateTimeOffset]$AttestedAtUtc = [DateTimeOffset]::UtcNow,
  [string]$Evidence
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($Attestation -notmatch [regex]::Escape($Case)) { throw "The attestation text must name $Case; record the operator's message verbatim." }
if ($Record -match '\\Dropbox\\|/Dropbox/') { throw 'Keep the record in the ATAP artifacts tree, not in Dropbox or the repository.' }

if (Test-Path -LiteralPath $Record) {
  $document = Get-Content -LiteralPath $Record -Raw | ConvertFrom-Json -AsHashtable
  if ($document.schemaVersion -ne 1) { throw 'Unsupported record schemaVersion.' }
  if ($document.productVersion -ne $ProductVersion -or $document.productCommit -ne $ProductCommit) {
    throw "The record is for $($document.productVersion) at $($document.productCommit); start a new record for another build."
  }
} else {
  $null = New-Item -ItemType Directory -Path (Split-Path -Parent $Record) -Force
  $document = [ordered]@{ schemaVersion = 1; productVersion = $ProductVersion; productCommit = $ProductCommit
    host = $env:COMPUTERNAME; cases = @() }
}

$entry = [ordered]@{ id = $Case; result = $Result; attestedBy = $AttestedBy
  attestedAtUtc = $AttestedAtUtc.ToUniversalTime().ToString('o'); attestation = $Attestation; recordedBy = $RecordedBy }
if ($Evidence) { $entry.evidence = $Evidence }
$document.cases = @($document.cases) + @($entry)
$document | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $Record -Encoding utf8NoBOM
"Recorded $Case $Result in $Record ($(@($document.cases).Count) entries)."
