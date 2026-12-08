param([switch]$Unregister)
$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$Assembly = Join-Path $Here 'VectorCraft.ThumbnailProvider.dll'
$Clsid = '{A3B1B4A0-3E5D-4D95-9D2E-81E12A67C402}'
$Handler = '{E357FCCD-A995-4576-B01F-234630154E96}'
$Record = '{30C258D0-2D43-3C2B-9C81-035975A2EB0B}'
$RegAsm = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\RegAsm.exe'
if (-not (Test-Path $RegAsm)) { $RegAsm = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\RegAsm.exe' }
if (-not (Test-Path $RegAsm)) { throw '.NET Framework 4.x RegAsm is not installed.' }
if (-not (Test-Path $Assembly)) { throw "Missing thumbnail provider: $Assembly" }
$Classes = 'HKCU:\Software\Classes'
$ExtensionKey = "$Classes\.vectorcraft\ShellEx\$Handler"
$SystemAssociationKey = "$Classes\SystemFileAssociations\.vectorcraft\ShellEx\$Handler"

if ($Unregister) {
  Remove-Item "$Classes\CLSID\$Clsid" -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item "$Classes\VectorCraft.ThumbnailProvider.ThumbnailProvider" -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item "$Classes\Record\$Record" -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item $ExtensionKey -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item $SystemAssociationKey -Recurse -Force -ErrorAction SilentlyContinue
} else {
  # RegAsm's /regfile emits the official CLR COM registration without writing HKCR. Redirect
  # those entries into this user's Classes hive so a portable install never needs elevation.
  $RegFile = Join-Path $env:TEMP ("VectorCraftThumbnail-" + [Guid]::NewGuid().ToString('N') + '.reg')
  try {
    & $RegAsm $Assembly "/regfile:$RegFile" /codebase
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $RegFile)) { throw "RegAsm could not generate COM registration (exit $LASTEXITCODE)." }
    $RegistryText = [IO.File]::ReadAllText($RegFile)
    $RegistryText = $RegistryText.Replace('HKEY_CLASSES_ROOT\', 'HKEY_CURRENT_USER\Software\Classes\')
    [IO.File]::WriteAllText($RegFile, $RegistryText, [Text.Encoding]::Unicode)
    & reg.exe import $RegFile
    if ($LASTEXITCODE -ne 0) { throw "Per-user COM registration failed (exit $LASTEXITCODE)." }
  } finally {
    Remove-Item $RegFile -Force -ErrorAction SilentlyContinue
  }
  New-Item -Path $ExtensionKey -Force | Out-Null
  Set-Item -Path $ExtensionKey -Value $Clsid
  New-Item -Path $SystemAssociationKey -Force | Out-Null
  Set-Item -Path $SystemAssociationKey -Value $Clsid
}

if (-not ('VectorCraftShellNotify' -as [type])) {
  Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class VectorCraftShellNotify {
  [DllImport("shell32.dll")] public static extern void SHChangeNotify(uint eventId, uint flags, IntPtr item1, IntPtr item2);
}
'@
}
[VectorCraftShellNotify]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
if ($Unregister) { Write-Host 'VectorCraft thumbnails unregistered for this Windows user.' }
else { Write-Host 'VectorCraft thumbnails registered for this Windows user.' }
