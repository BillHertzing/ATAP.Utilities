# Same logic as the pinned Communications Probe-Descriptor.ps1 (979F32F4...), plus a probe-only fallback for
# host-provided assemblies that AIProxy does not ship (Core supplies them at run time). Nothing here is packaged.
param($app, $entry, $type, [string] $hostDirList)
$hostDirs = @($hostDirList -split ';' | Where-Object { $_ })
$ErrorActionPreference = 'Stop'
$alc = [Runtime.Loader.AssemblyLoadContext]::new('probe', $true)
$alc.add_Resolving({
  param($c, $n)
  foreach ($dir in @($app) + @($hostDirs)) {
    $p = Join-Path $dir "$($n.Name).dll"
    if (Test-Path -LiteralPath $p) { return $c.LoadFromAssemblyPath($p) }
  }
})
$asm = $alc.LoadFromAssemblyPath((Join-Path $app $entry))
$t = $asm.GetType($type, $true, $false)
$d = [Activator]::CreateInstance($t)
$iface = $t.GetInterfaces() | Where-Object FullName -eq 'ATAP.Utilities.BoltOnFoundation.IBoltOnDescriptor' | Select-Object -First 1
if (-not $iface) { throw "$type does not implement IBoltOnDescriptor." }
$consentsProperty = $iface.GetProperty('Consents')
$consents = @(if ($consentsProperty) { foreach ($c in @($consentsProperty.GetValue($d))) {
  [ordered]@{ ConsentId = $c.ConsentId; Version = $c.Version; TermsSha256 = $c.TermsSha256; TermsPackagePath = $c.TermsPackagePath } } })
[ordered]@{ AssemblyName = $asm.GetName().Name; Consents = $consents; ConsentsMemberPresent = [bool]$consentsProperty; IsPublic = $t.IsPublic; ProductCode = $d.ProductCode; Version = $d.Version; RequiredHostContractVersion = $d.RequiredHostContractVersion
  HostFallbackLoads = @($alc.Assemblies | Where-Object { $p = $_.Location; @($hostDirs | Where-Object { $p.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }).Count } | ForEach-Object { $_.GetName().FullName }) } | ConvertTo-Json -Depth 4 -Compress
