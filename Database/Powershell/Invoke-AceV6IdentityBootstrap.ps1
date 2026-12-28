#Requires -Version 7.0

function Get-AceV6BootstrapIdentity {
  <#
  .SYNOPSIS
    Reads the recorded V00041 identity and resolves an approved target without connecting to SQL.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)]
    [ValidateSet('Experimental', 'Development', 'Integration', 'QA', 'Production', IgnoreCase = $false)]
    [string] $Tier,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string] $IdentityPath = (Join-Path $PSScriptRoot 'AceV6BootstrapIdentity.json')
  )

  function Assert-IdentityFields {
    param(
      [System.Text.Json.JsonElement] $Object,
      [string[]] $Fields,
      [string] $Label
    )

    if ($Object.ValueKind -ne [System.Text.Json.JsonValueKind]::Object) {
      throw "$Label must be a JSON object."
    }

    $names = @(foreach ($property in $Object.EnumerateObject()) { $property.Name })
    if ($names.Count -ne $Fields.Count -or @($Fields | Where-Object { $_ -cnotin $names }).Count -ne 0) {
      throw "$Label must contain exactly these fields, once each: $($Fields -join ', ')."
    }
  }

  $idFields = @('UserId', 'AccountPhiloteId', 'PersonId', 'OrganizationId', 'MembershipId',
    'HostId', 'HostOrganizationLinkId')
  $instances = @{
    Experimental = 'UTAT022\EXPWHERTZING'
    Development  = 'UTAT022\DEVWHERTZING'
    Integration  = 'UTAT022\INTEGRATION'
    QA           = 'UTAT022\QA'
    Production   = 'UTAT022\PRODUCTION'
  }
  $database = 'ATAPUtilities'
  $document = [System.Text.Json.JsonDocument]::Parse((Get-Content -LiteralPath $IdentityPath -Raw -ErrorAction Stop))

  try {
    $root = $document.RootElement
    Assert-IdentityFields $root @('schemaVersion', 'identity', 'targets') 'Bootstrap identity record'
    $version = $root.GetProperty('schemaVersion')
    if ($version.ValueKind -ne [System.Text.Json.JsonValueKind]::Number -or $version.GetRawText() -cne '1') {
      throw 'Bootstrap identity record requires schemaVersion 1.'
    }

    $identity = $root.GetProperty('identity')
    Assert-IdentityFields $identity $idFields 'Bootstrap identity'
    $result = [ordered]@{
      Tier        = $Tier
      SqlInstance = $instances[$Tier]
      Database    = $database
    }
    $seenIds = [System.Collections.Generic.HashSet[guid]]::new()
    foreach ($name in $idFields) {
      $value = $identity.GetProperty($name)
      $id = [guid]::Empty
      if ($value.ValueKind -ne [System.Text.Json.JsonValueKind]::String -or
          -not [guid]::TryParseExact($value.GetString(), 'D', [ref] $id) -or $id -eq [guid]::Empty) {
        throw "$name must be a nonempty GUID in D format."
      }
      if (-not $seenIds.Add($id)) {
        throw "$name duplicates another bootstrap identity GUID."
      }
      $result[$name] = $id
    }

    $targets = $root.GetProperty('targets')
    Assert-IdentityFields $targets @($instances.Keys) 'Bootstrap targets'
    foreach ($targetTier in $instances.Keys) {
      $target = $targets.GetProperty($targetTier)
      Assert-IdentityFields $target @('SqlInstance', 'Database') "$targetTier target"
      $instanceValue = $target.GetProperty('SqlInstance')
      $databaseValue = $target.GetProperty('Database')
      if ($instanceValue.ValueKind -ne [System.Text.Json.JsonValueKind]::String -or
          $databaseValue.ValueKind -ne [System.Text.Json.JsonValueKind]::String -or
          $instanceValue.GetString() -cne $instances[$targetTier] -or $databaseValue.GetString() -cne $database) {
        throw "$targetTier target must specify $($instances[$targetTier]) and $database."
      }
    }

    [pscustomobject] $result
  } finally {
    $document.Dispose()
  }
}

function Invoke-AceV6BootstrapFirstUser {
  <#
  .SYNOPSIS
    Runs V00041 step 1 with the recorded user, person, organization, and membership IDs.
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
  param(
    [Parameter(Mandatory)]
    [ValidateSet('Experimental', 'Development', 'Integration', 'QA', 'Production', IgnoreCase = $false)]
    [string] $Tier,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string] $IdentityPath = (Join-Path $PSScriptRoot 'AceV6BootstrapIdentity.json')
  )

  $identity = Get-AceV6BootstrapIdentity -Tier $Tier -IdentityPath $IdentityPath
  if ($PSCmdlet.ShouldProcess("$($identity.SqlInstance) / $($identity.Database)", 'Execute Ace.BootstrapFirstUser')) {
    $sqlParameters = @{
      UserId                     = $identity.UserId
      AccountPhiloteId           = $identity.AccountPhiloteId
      PersonId                   = $identity.PersonId
      PersonDisplayName          = 'Bill Hertzing'
      OrganizationId             = $identity.OrganizationId
      OrganizationEntityTypeCode = 'Household'
      OrganizationDisplayName    = 'Hertzing Household'
      MembershipId               = $identity.MembershipId
      TimeZoneId                 = 'America/Denver'
      SourceReference            = 'V00041 runbook, step 1'
    }
    $query = @'
EXEC Ace.BootstrapFirstUser @UserId = @UserId, @AccountPhiloteId = @AccountPhiloteId, @PersonId = @PersonId,
    @PersonDisplayName = @PersonDisplayName, @OrganizationId = @OrganizationId,
    @OrganizationEntityTypeCode = @OrganizationEntityTypeCode, @OrganizationDisplayName = @OrganizationDisplayName,
    @MembershipId = @MembershipId, @TimeZoneId = @TimeZoneId, @SourceReference = @SourceReference;
'@
    Invoke-DbaQuery -SqlInstance $identity.SqlInstance -Database $identity.Database -SqlParameter $sqlParameters -Query $query -As PSObject -EnableException
  }
}

function Invoke-AceV6RegisterHost {
  <#
  .SYNOPSIS
    Runs V00041 step 2 with the recorded UTAT022 host and owner-link IDs.
  #>
  [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
  param(
    [Parameter(Mandatory)]
    [ValidateSet('Experimental', 'Development', 'Integration', 'QA', 'Production', IgnoreCase = $false)]
    [string] $Tier,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string] $IdentityPath = (Join-Path $PSScriptRoot 'AceV6BootstrapIdentity.json')
  )

  $identity = Get-AceV6BootstrapIdentity -Tier $Tier -IdentityPath $IdentityPath
  if ($PSCmdlet.ShouldProcess("$($identity.SqlInstance) / $($identity.Database)", 'Execute Ace.RegisterHost')) {
    $sqlParameters = @{
      HostId                 = $identity.HostId
      HostDisplayName        = 'UTAT022'
      OrganizationId         = $identity.OrganizationId
      HostOrganizationLinkId = $identity.HostOrganizationLinkId
      SourceReference        = 'V00041 runbook, step 2'
      CreatedByUserId        = $identity.UserId
    }
    $query = @'
EXEC Ace.RegisterHost @HostId = @HostId, @HostDisplayName = @HostDisplayName, @OrganizationId = @OrganizationId,
    @HostOrganizationLinkId = @HostOrganizationLinkId, @SourceReference = @SourceReference, @CreatedByUserId = @CreatedByUserId;
'@
    Invoke-DbaQuery -SqlInstance $identity.SqlInstance -Database $identity.Database -SqlParameter $sqlParameters -Query $query -As PSObject -EnableException
  }
}
