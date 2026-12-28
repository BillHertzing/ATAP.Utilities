function New-PkiRestrictedDirectory {
  <#
  .SYNOPSIS
  Creates a directory readable only by SYSTEM, Administrators and the current identity, with inheritance removed.
  .DESCRIPTION
  Used for short-lived working folders that may hold a transient passphrase file or a restored CA
  tree. The ACL is applied before the caller writes anything into the folder.
  .PARAMETER Path
  Directory to create. An existing directory gets the same protected ACL.
  .OUTPUTS
  System.String (the full path).
  #>
  [CmdletBinding()]
  [OutputType([string])]
  param([Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $Path)
  begin {
    $fn = 'New-PkiRestrictedDirectory'
    $mn = 'ATAP.Utilities.Security.PKI.PowerShell'
  }
  process {
    $full = [System.IO.Path]::GetFullPath($Path)
    $null = New-Item -ItemType Directory -Path $full -Force -WhatIf:$false
    if ($IsWindows) {
      $acl = [System.Security.AccessControl.DirectorySecurity]::new()
      $acl.SetAccessRuleProtection($true, $false)
      foreach ($identity in @('NT AUTHORITY\SYSTEM', 'BUILTIN\Administrators', [System.Security.Principal.WindowsIdentity]::GetCurrent().Name)) {
        $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new($identity, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
      }
      Set-Acl -LiteralPath $full -AclObject $acl -WhatIf:$false
    }
    Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Created restricted directory '$full'." -Tag 'Acl'
    $full
  }
  end {}
}
