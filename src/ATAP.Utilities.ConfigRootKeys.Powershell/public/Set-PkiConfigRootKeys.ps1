# AI assisted using Powershell.instructions.md as guidelines

<#
.SYNOPSIS
Adds PKI (certificate authority and CRL delivery) key constants to $global:configRootKeys.

.DESCRIPTION
Registers the section key and member key names for the ATAP two-tier PKI with revocation
(Sprint 0017 PKI design, section 7). The values live in one structured host setting:

  $global:settings['Pki'] = @{ SchemaVersion = 1; CrlDeliveryHost = 'utat022'; ... }

Consumers read a member with a Get-PVal dotted path built from the section name and the member
name, for example:

  $k = $global:configRootKeys
  Get-PVal -ParameterName 'ComputerName' -originalPSBoundParameters $PSBoundParameters `
    -dottedPath ('{0}.{1}' -f $k['PkiConfigRootKey'], $k['PkiCrlFlushHostsConfigRootKey']) `
    -Settings $global:settings -AllowMissing

The Pki section and its nested values must be plain hashtables: Get-PVal does not walk ordered
dictionaries.

This function defines only key-name constants. Host-specific values come from ATAP.IAC
HostSettings.IAC.Fragment.Pki.ps1. CrlDeliveryHost is the DPOM variable: changing it moves CRL
delivery to another host without re-issuing any certificate; CrlDeliveryAddress, the LAN address that
every host's atap-pki hosts-file line points to, changes with it. CrlAlias and CrlServerPort are
compiled into every issued CDP and AIA URL, so changing them requires re-issuance.

Requires $global:configRootKeys to already exist (initialized by
Set-CoreConfigRootKeys through Set-GlobalConfigRootKeys).

.OUTPUTS
None. Populates $global:configRootKeys as a side effect.

.EXAMPLE
Set-PkiConfigRootKeys

Adds the PKI key constants.

.EXAMPLE
Set-PkiConfigRootKeys -WhatIf

Shows the operation without modifying $global:configRootKeys.

.NOTES
Member meanings:
  SchemaVersion                 schema version of the Pki settings section (1)
  CrlDeliveryHost               host that runs the CRL server; the alias points to it
  CrlDeliveryAddress            LAN IP address of CrlDeliveryHost, written to each host's atap-pki hosts-file line
  CrlAlias                      host name compiled into every CDP and AIA (atap-pki)
  CrlServerPort                 CRL server listener port (80)
  CrlPublishPath                folder served by the CRL server
  IssuingHost                   host that holds the issuing-CA keys and runs the publisher
  CaBasePath                    issuing-CA working tree (outside Dropbox)
  IssuingCrlValidityDays        issuing CRL nextUpdate (30)
  RootCrlValidityDays           root CRL nextUpdate (365)
  InterceptionCrlValidityDays   interception CRL nextUpdate (7)
  CrlCadence                    OnRevocationPlusResign or Daily
  CrlResignIntervalDays         cadence B re-sign interval (7)
  CrlWarningDays                hashtable Issuing/Root/Interception warning thresholds
  CrlCriticalDays               hashtable Issuing/Root/Interception critical thresholds
  CrlFlushHosts                 default target hosts of Clear-PkiCrlCache
  Organizations                 per-organization CA data (token, names, generation, SecretNames)
  StoreCas                      CAs whose key is a non-exportable key in LocalMachine\My (OrganizationToken,
                                CaFileStem, Thumbprint); Invoke-PkiCrlPublisher signs and publishes their CRLs (0.1.22)

.LINK
https://github.com/BillHertzing/ATAP.Utilities
#>

function Set-PkiConfigRootKeys {
  [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
  [Alias()]
  [OutputType([void])]
  param()

  begin {
    $fn = 'Set-PkiConfigRootKeys'
    $mn = 'ATAP.Utilities.ConfigRootKeys.PowerShell'
    if (Get-Module -Name PSFramework) { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Entering function $fn" }

    if ($null -eq $global:configRootKeys) {
      $errorMessage = '$global:configRootKeys is not initialized. Run Set-GlobalConfigRootKeys (which loads Set-CoreConfigRootKeys first).'
      if (Get-Module -Name PSFramework) { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage }
      throw $errorMessage
    }
  }

  process {
    try {
      if ($PSCmdlet.ShouldProcess('$global:configRootKeys', 'Add PKI key constants')) {
        $global:configRootKeys.Add('PkiConfigRootKey', 'Pki')
        $global:configRootKeys.Add('PkiSchemaVersionConfigRootKey', 'SchemaVersion')
        $global:configRootKeys.Add('PkiCrlDeliveryHostConfigRootKey', 'CrlDeliveryHost')
        $global:configRootKeys.Add('PkiCrlDeliveryAddressConfigRootKey', 'CrlDeliveryAddress')
        $global:configRootKeys.Add('PkiCrlAliasConfigRootKey', 'CrlAlias')
        $global:configRootKeys.Add('PkiCrlServerPortConfigRootKey', 'CrlServerPort')
        $global:configRootKeys.Add('PkiCrlPublishPathConfigRootKey', 'CrlPublishPath')
        $global:configRootKeys.Add('PkiIssuingHostConfigRootKey', 'IssuingHost')
        $global:configRootKeys.Add('PkiCaBasePathConfigRootKey', 'CaBasePath')
        $global:configRootKeys.Add('PkiIssuingCrlValidityDaysConfigRootKey', 'IssuingCrlValidityDays')
        $global:configRootKeys.Add('PkiRootCrlValidityDaysConfigRootKey', 'RootCrlValidityDays')
        $global:configRootKeys.Add('PkiInterceptionCrlValidityDaysConfigRootKey', 'InterceptionCrlValidityDays')
        $global:configRootKeys.Add('PkiCrlCadenceConfigRootKey', 'CrlCadence')
        $global:configRootKeys.Add('PkiCrlResignIntervalDaysConfigRootKey', 'CrlResignIntervalDays')
        $global:configRootKeys.Add('PkiCrlWarningDaysConfigRootKey', 'CrlWarningDays')
        $global:configRootKeys.Add('PkiCrlCriticalDaysConfigRootKey', 'CrlCriticalDays')
        $global:configRootKeys.Add('PkiCrlFlushHostsConfigRootKey', 'CrlFlushHosts')
        $global:configRootKeys.Add('PkiOrganizationsConfigRootKey', 'Organizations')
        $global:configRootKeys.Add('PkiStoreCasConfigRootKey', 'StoreCas')
        if (Get-Module -Name PSFramework) { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Verbose -Message 'Added PKI key constants.' }
      }
    } catch {
      $errorMessage = "Unhandled error in $fn. Exception: $($_.Exception.Message)"
      if (Get-Module -Name PSFramework) { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Error -Message $errorMessage }
      throw
    } finally {
      if (Get-Module -Name PSFramework) { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Leaving process block in $fn" }
    }
  }

  end {
    if (Get-Module -Name PSFramework) { Write-PSFMessage -FunctionName $fn -ModuleName $mn -Level Debug -Message "Leaving function $fn" }
  }
}
