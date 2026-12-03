$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$Framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
if (-not (Test-Path (Join-Path $Framework 'mscorlib.dll'))) {
  $Framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319'
}
if (-not (Test-Path (Join-Path $Framework 'mscorlib.dll'))) { throw '.NET Framework 4.x runtime assemblies were not found.' }
$SdkRoot = Join-Path $env:ProgramFiles 'dotnet\sdk'
$Sdk = Get-ChildItem -LiteralPath $SdkRoot -Directory |
  Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } |
  Sort-Object { [version]$_.Name } -Descending |
  Select-Object -First 1
if (-not $Sdk) { throw '.NET SDK is required to compile the Windows thumbnail provider.' }
$Compiler = Join-Path $Sdk.FullName 'Roslyn\bincore\csc.dll'
if (-not (Test-Path $Compiler)) { throw 'The .NET SDK Roslyn compiler was not found.' }
$Key = Join-Path $Here 'VectorCraft.ThumbnailProvider.snk'
if (-not (Test-Path $Key)) { throw 'The strong-name key file is missing.' }
$Output = Join-Path $Here 'bin\Release\net48'
New-Item -ItemType Directory -Force -Path $Output | Out-Null
$References = @(
  "/reference:$Framework\mscorlib.dll",
  "/reference:$Framework\System.dll",
  "/reference:$Framework\System.Core.dll",
  "/reference:$Framework\System.Drawing.dll"
)
$Sources = @(
  (Join-Path $Here 'AssemblyInfo.cs'),
  (Join-Path $Here 'ThumbnailProvider.cs')
)
& dotnet $Compiler /nologo /noconfig /nostdlib+ /target:library /platform:anycpu /optimize+ /debug- /keyfile:$Key "/out:$(Join-Path $Output 'VectorCraft.ThumbnailProvider.dll')" @References @Sources
if ($LASTEXITCODE -ne 0) { throw "Thumbnail provider compilation failed (exit $LASTEXITCODE)." }
Write-Output "Built $(Join-Path $Output 'VectorCraft.ThumbnailProvider.dll')"
