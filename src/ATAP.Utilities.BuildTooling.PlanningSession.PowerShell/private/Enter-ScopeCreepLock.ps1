function Enter-ScopeCreepLock {
  <#
  .SYNOPSIS
    Wait for the right to change a scope-creep inbox. Every function that writes one uses it.
  .DESCRIPTION
    One lock covers every inbox on this computer. Take it before looking for the _Planning folder:
    an inbox is briefly absent while it is saved, and the search would then pass over its folder.

    It is a named Windows mutex, so nothing is written to disk and Windows releases it when a
    process ends for any reason. Release it with:
      $lock.ReleaseMutex(); $lock.Dispose()
    It does not stop programs that do not ask for it, such as an editor or Dropbox.
  .PARAMETER TimeoutSeconds
    How long to wait for another process before failing.
  .PARAMETER Name
    The mutex name. Only tests change it, to stay clear of real use.
  .OUTPUTS
    System.Threading.Mutex, owned by the calling thread.
  #>
  [CmdletBinding()]
  [OutputType([System.Threading.Mutex])]
  param(
    [ValidateRange(1, 3600)]
    [int]$TimeoutSeconds = 30,

    [ValidateNotNullOrEmpty()]
    [string]$Name = 'Global\ATAP-ScopeCreepInbox'
  )

  process {
    $mutex = if ($IsWindows) {
      # Let other accounts on this computer use the same lock. Opening an existing one asks for full control.
      $everyone = [System.Security.Principal.SecurityIdentifier]::new([System.Security.Principal.WellKnownSidType]::AuthenticatedUserSid, $null)
      $security = [System.Security.AccessControl.MutexSecurity]::new()
      $security.AddAccessRule([System.Security.AccessControl.MutexAccessRule]::new($everyone, 'FullControl', 'Allow'))
      $createdNew = $false
      [System.Threading.MutexAcl]::Create($false, $Name, [ref]$createdNew, $security)
    } else {
      [System.Threading.Mutex]::new($false, $Name)
    }

    $owned = $false
    try {
      # Short waits keep Ctrl+C working.
      $clock = [System.Diagnostics.Stopwatch]::StartNew()
      while (-not $owned -and $clock.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
        try {
          $owned = $mutex.WaitOne(200)
        } catch [System.Threading.AbandonedMutexException] {
          # The previous owner ended without releasing it; the lock is now ours.
          $owned = $true
        }
      }
      if (-not $owned) {
        throw "Another process has been updating the scope-creep inbox for more than $TimeoutSeconds seconds. Nothing was changed; try again."
      }
      return $mutex
    } finally {
      if (-not $owned) { $mutex.Dispose() }
    }
  }
}
