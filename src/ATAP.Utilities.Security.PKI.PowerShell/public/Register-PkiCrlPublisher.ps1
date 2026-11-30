function Register-PkiCrlPublisher {
  <#
  .SYNOPSIS
  Creates the \ATAP\PKI\CrlPublisher scheduled task that runs Invoke-PkiCrlPublisher daily and after startup.
  .DESCRIPTION
  Idempotent and elevated (design sections 6.3 and 6.3a). The task runs daily at -DailyAt
  (default 03:15) and 10 minutes after startup, as the publisher account, with the normal
  PowerShell profiles. The cadence is not fixed here: each run reads Pki.CrlCadence, so a
  daily run under cadence B only re-signs when a CRL is due.

  On the issuing host the task signs and publishes the issuing CRLs. On an AceOutpost host that is
  not the issuing host, use -ForwardOnly with the interception parameters: the task then only
  forwards the CRL that the AIProxy service signed. Both roles can be combined on one host.

  Also ensures the ATAP.PKI event source. The run-as account (default SvcPkiPublisher) must
  already exist with the ACLs of design section 6.3; creating it is a HITL step (plan L-3).
  .PARAMETER RunAsAccount
  Local account that runs the publisher.
  .PARAMETER PasswordSecretName
  SecretName of that account's password. Default: <account>.<host>, lower-case host, following the
  Bitwarden service-account convention (for example SvcPkiPublisher.utat022).
  .PARAMETER SecretStoreType
  Secret store selector passed to Get-SecretATAP.
  .PARAMETER DailyAt
  Daily run time.
  .PARAMETER ForwardOnly
  Forward the interception CRL only.
  .PARAMETER InterceptionOutboxPath
  The AIProxy service's crl-outbox folder.
  .PARAMETER InterceptionCaCertificatePath
  Pinned interception CA certificate.
  .PARAMETER InterceptionCaFileStem
  File stem of the interception CA.
  .PARAMETER MirrorPath
  Optional mirror folder passed to each run.
  .PARAMETER TaskPath
  Scheduled task folder.
  .PARAMETER TaskName
  Scheduled task name.
  .OUTPUTS
  System.Management.Automation.PSCustomObject, one per item.
  .EXAMPLE
  Register-PkiCrlPublisher -MirrorPath 'C:\Dropbox\Security\PKI\Publish' -WhatIf
  .NOTES
  A live registration is a HITL step (plan L-11).
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
  [OutputType([PSCustomObject])]
  param(
    [ValidatePattern('^[A-Za-z0-9._\\-]+$')] [string] $RunAsAccount = 'SvcPkiPublisher',
    [string] $PasswordSecretName,
    [ValidateNotNullOrEmpty()] [string] $SecretStoreType = 'BitwardenSecretsManager',
    [ValidatePattern('^\d{2}:\d{2}$')] [string] $DailyAt = '03:15',
    [switch] $ForwardOnly,
    [string] $InterceptionOutboxPath,
    [string] $InterceptionCaCertificatePath,
    [ValidatePattern('(?-i)^[a-z0-9]+(-[a-z0-9]+)*$')] [string] $InterceptionCaFileStem,
    [string] $MirrorPath,
    [ValidatePattern('^\\.*\\$')] [string] $TaskPath = '\ATAP\PKI\',
    [string] $TaskName = 'CrlPublisher'
  )
  begin {
    $fn = 'Register-PkiCrlPublisher'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'
    if (-not $IsWindows) { throw 'Register-PkiCrlPublisher is supported only on Windows.' }

    $quote = {
      param([string] $Value, [string] $Name)
      if ($Value -match "['`"`r`n]") { throw "$Name contains a quote or a line break: '$Value'." }
      "'$Value'"
    }
    $commandParts = @('Import-Module ATAP.Utilities.Security.PKI.PowerShell -ErrorAction Stop;', 'Invoke-PkiCrlPublisher')
    $hasInterception = -not [string]::IsNullOrWhiteSpace($InterceptionOutboxPath)
    if ($hasInterception) {
      if (-not $InterceptionCaCertificatePath -or -not $InterceptionCaFileStem) { throw '-InterceptionOutboxPath needs -InterceptionCaCertificatePath and -InterceptionCaFileStem.' }
      $commandParts += @('-InterceptionOutboxPath', (& $quote $InterceptionOutboxPath 'InterceptionOutboxPath'),
        '-InterceptionCaCertificatePath', (& $quote $InterceptionCaCertificatePath 'InterceptionCaCertificatePath'),
        '-InterceptionCaFileStem', $InterceptionCaFileStem)
    }
    if ($ForwardOnly) {
      if (-not $hasInterception) { throw '-ForwardOnly needs -InterceptionOutboxPath.' }
      $commandParts += '-ForwardOnly'
    }
    if ($MirrorPath) { $commandParts += @('-MirrorPath', (& $quote $MirrorPath 'MirrorPath')) }
    $commandParts += @('-Confirm:$false', '| Out-Null')
    $command = $commandParts -join ' '
    $account = if ($RunAsAccount -match '\\') { $RunAsAccount } else { "$env:COMPUTERNAME\$RunAsAccount" }
    if ([string]::IsNullOrWhiteSpace($PasswordSecretName)) {
      $accountHost, $accountLeaf = $account -split '\\', 2
      if ($accountHost -eq '.') { $accountHost = $env:COMPUTERNAME }
      $PasswordSecretName = "$accountLeaf.$($accountHost.ToLowerInvariant())"
    }
  }
  process {
    Initialize-PkiEventSource
    $task = Set-PkiScheduledTask -TaskPath $TaskPath -TaskName $TaskName -RunAsAccount $account -PasswordSecretName $PasswordSecretName -SecretStoreType $SecretStoreType `
      -Command $command -AtStartup -StartupDelay ([timespan]::FromMinutes(10)) -DailyAt $DailyAt `
      -Description 'ATAP PKI: re-signs, publishes and forwards CRLs (Invoke-PkiCrlPublisher).'
    [PSCustomObject]@{ Item = 'ScheduledTask'; Status = $task.Status; Detail = "$TaskPath$TaskName ($($task.Definition.Triggers), as $account): $command" }
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
