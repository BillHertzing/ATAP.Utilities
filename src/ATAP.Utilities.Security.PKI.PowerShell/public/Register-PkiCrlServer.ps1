function Register-PkiCrlServer {
  <#
  .SYNOPSIS
  Sets up the CRL server on the delivery host: startup task, URL reservation, firewall rule, folder ACL and event source.
  .DESCRIPTION
  Idempotent and elevated (design section 6.2). Each item is reported as Created, Updated,
  Unchanged or, under -WhatIf, WouldCreate / WouldUpdate, so -WhatIf shows the whole plan:

  1. Event log source ATAP.PKI (Application log).
  2. Publication folder, with read and execute for the run-as account.
  3. http.sys URL reservation http://+:<port>/pki/ for the run-as account.
  4. Inbound firewall rule: TCP <port>, Private profile, remote addresses LocalSubnet.
  5. Scheduled task \ATAP\PKI\CrlServer: at system startup, runs whether or not anyone is logged
     on, restarts every minute on failure (up to 999 times), no execution time limit, running
     Start-PkiCrlServer with the normal PowerShell profiles.

  The run-as account (default SvcPkiCrlServer) must already exist; creating accounts is a HITL
  step (plan L-3). Its password is read by SecretName only when the task is registered.
  .PARAMETER RunAsAccount
  Local account that runs the server.
  .PARAMETER PasswordSecretName
  SecretName of that account's password. Default: <account>.<host>, lower-case host, following the
  Bitwarden service-account convention (for example SvcPkiCrlServer.utat022).
  .PARAMETER SecretStoreType
  Secret store selector passed to Get-SecretATAP.
  .PARAMETER Port
  Listener port. Default: the Pki.CrlServerPort setting.
  .PARAMETER PublishPath
  Publication folder. Default: the Pki.CrlPublishPath setting.
  .PARAMETER TaskPath
  Scheduled task folder.
  .PARAMETER TaskName
  Scheduled task name.
  .PARAMETER FirewallRuleName
  Display name of the firewall rule.
  .OUTPUTS
  System.Management.Automation.PSCustomObject, one per item.
  .EXAMPLE
  Register-PkiCrlServer -WhatIf
  .EXAMPLE
  Register-PkiCrlServer -RunAsAccount 'SvcPkiCrlServer'
  .NOTES
  A live registration is a HITL step (plan L-8).
  .LINK
  https://github.com/whertzing/ATAP.Utilities
  #>
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
  [OutputType([PSCustomObject])]
  param(
    [ValidatePattern('^[A-Za-z0-9._\\-]+$')] [string] $RunAsAccount = 'SvcPkiCrlServer',
    [string] $PasswordSecretName,
    [ValidateNotNullOrEmpty()] [string] $SecretStoreType = 'BitwardenSecretsManager',
    [ValidateRange(1, 65535)] [int] $Port,
    [string] $PublishPath,
    [ValidatePattern('^\\.*\\$')] [string] $TaskPath = '\ATAP\PKI\',
    [string] $TaskName = 'CrlServer',
    [string] $FirewallRuleName = 'ATAP PKI CRL Server (TCP-In)'
  )
  begin {
    $fn = 'Register-PkiCrlServer'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Entering function.' -Tag 'Trace'
    if (-not $IsWindows) { throw 'Register-PkiCrlServer is supported only on Windows.' }

    $listenPort = $Port
    if (-not $PSBoundParameters.ContainsKey('Port')) {
      $configured = Resolve-PkiSetting -Member 'CrlServerPort'
      if ($null -eq $configured) { throw 'No CRL server port: pass -Port or set the Pki.CrlServerPort host setting.' }
      $listenPort = [int]$configured
    }
    $root = $PublishPath
    if ([string]::IsNullOrWhiteSpace($root)) {
      $root = [string](Resolve-PkiSetting -Member 'CrlPublishPath')
      if ([string]::IsNullOrWhiteSpace($root)) { throw 'No publication folder: pass -PublishPath or set the Pki.CrlPublishPath host setting.' }
    }
    $url = "http://+:$listenPort/pki/"
    $account = if ($RunAsAccount -match '\\') { $RunAsAccount } else { "$env:COMPUTERNAME\$RunAsAccount" }
    if ([string]::IsNullOrWhiteSpace($PasswordSecretName)) {
      $accountHost, $accountLeaf = $account -split '\\', 2
      if ($accountHost -eq '.') { $accountHost = $env:COMPUTERNAME }
      $PasswordSecretName = "$accountLeaf.$($accountHost.ToLowerInvariant())"
    }
    $record = { param([string] $Item, [string] $Status, [string] $Detail) [PSCustomObject]@{ Item = $Item; Status = $Status; Detail = $Detail } }
    if (-not $WhatIfPreference) {
      try {
        $null = [System.Security.Principal.NTAccount]::new($account).Translate([System.Security.Principal.SecurityIdentifier])
      } catch {
        throw "The run-as account '$account' does not exist. Create it first (plan L-3); nothing was changed."
      }
    }
  }
  process {
    # 1. Event source.
    Initialize-PkiEventSource

    # 2. Publication folder and read ACL.
    $folderExists = Test-Path -LiteralPath $root -PathType Container
    $hasRead = $false
    if ($folderExists) {
      $hasRead = [bool](@((Get-Acl -LiteralPath $root).Access) | Where-Object {
          $_.IdentityReference.Value -eq $account -and $_.AccessControlType -eq 'Allow' -and ($_.FileSystemRights -band [System.Security.AccessControl.FileSystemRights]::ReadAndExecute) -eq [System.Security.AccessControl.FileSystemRights]::ReadAndExecute })
    }
    if ($folderExists -and $hasRead) {
      & $record 'PublicationFolder' 'Unchanged' "$root (read for $account)"
    } elseif ($PSCmdlet.ShouldProcess($root, "Create the publication folder and grant read to $account")) {
      if (-not $folderExists) { $null = New-Item -ItemType Directory -Path $root -Force }
      $acl = Get-Acl -LiteralPath $root
      $rule = [System.Security.AccessControl.FileSystemAccessRule]::new($account, 'ReadAndExecute', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
      $acl.AddAccessRule($rule)
      Set-Acl -LiteralPath $root -AclObject $acl
      & $record 'PublicationFolder' $(if ($folderExists) { 'Updated' } else { 'Created' }) "$root (read for $account)"
    } else {
      & $record 'PublicationFolder' $(if ($folderExists) { 'WouldUpdate' } else { 'WouldCreate' }) "$root (read for $account)"
    }

    # 3. URL reservation.
    $show = Invoke-PkiNetsh -ArgumentList @('http', 'show', 'urlacl', "url=$url")
    $reserved = ($show.Output -join "`n") -match [regex]::Escape($url)
    $reservedForAccount = $reserved -and (($show.Output -join "`n") -match [regex]::Escape($account))
    if ($reservedForAccount) {
      & $record 'UrlReservation' 'Unchanged' "$url for $account"
    } elseif ($PSCmdlet.ShouldProcess($url, "Reserve for $account")) {
      if ($reserved) { $null = Invoke-PkiNetsh -ArgumentList @('http', 'delete', 'urlacl', "url=$url") }
      $add = Invoke-PkiNetsh -ArgumentList @('http', 'add', 'urlacl', "url=$url", "user=$account")
      if ($add.ExitCode -ne 0) { throw "netsh could not reserve $($url): $($add.Output -join ' ')" }
      & $record 'UrlReservation' $(if ($reserved) { 'Updated' } else { 'Created' }) "$url for $account"
    } else {
      & $record 'UrlReservation' $(if ($reserved) { 'WouldUpdate' } else { 'WouldCreate' }) "$url for $account"
    }

    # 4. Firewall rule.
    $rule = Get-NetFirewallRule -DisplayName $FirewallRuleName -ErrorAction SilentlyContinue | Select-Object -First 1
    $ruleDetail = "TCP $listenPort inbound, Private profile, LocalSubnet"
    $ruleMatches = $false
    if ($rule) {
      $portFilter = $rule | Get-NetFirewallPortFilter
      $addressFilter = $rule | Get-NetFirewallAddressFilter
      $ruleMatches = [string]$portFilter.LocalPort -eq [string]$listenPort -and [string]$portFilter.Protocol -eq 'TCP' -and
        (@($addressFilter.RemoteAddress) -join ',') -eq 'LocalSubnet' -and [string]$rule.Profile -eq 'Private' -and [string]$rule.Action -eq 'Allow' -and [string]$rule.Direction -eq 'Inbound'
    }
    if ($ruleMatches) {
      & $record 'FirewallRule' 'Unchanged' $ruleDetail
    } elseif ($PSCmdlet.ShouldProcess($FirewallRuleName, "Allow $ruleDetail")) {
      if ($rule) { $rule | Remove-NetFirewallRule }
      $null = New-NetFirewallRule -DisplayName $FirewallRuleName -Direction Inbound -Protocol TCP -LocalPort $listenPort -Profile Private -RemoteAddress LocalSubnet -Action Allow
      & $record 'FirewallRule' $(if ($rule) { 'Updated' } else { 'Created' }) $ruleDetail
    } else {
      & $record 'FirewallRule' $(if ($rule) { 'WouldUpdate' } else { 'WouldCreate' }) $ruleDetail
    }

    # 5. Startup task.
    $task = Set-PkiScheduledTask -TaskPath $TaskPath -TaskName $TaskName -RunAsAccount $account -PasswordSecretName $PasswordSecretName -SecretStoreType $SecretStoreType `
      -Command 'Import-Module ATAP.Utilities.Security.PKI.PowerShell -ErrorAction Stop; Start-PkiCrlServer' -AtStartup -NoTimeLimit `
      -Description 'ATAP PKI: serves CRLs and CA certificates over HTTP (Start-PkiCrlServer).'
    & $record 'ScheduledTask' $task.Status "$TaskPath$TaskName ($($task.Definition.Triggers), as $account)"
  }
  end {
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message 'Leaving function.' -Tag 'Trace'
  }
}
