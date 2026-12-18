param(
    [string]$Version,
    # Only print the version Cargo.toml holds now.
    [switch]$ShowCurrent
)

# Sets the app version for every VectorCraft crate: the `[workspace.package]` version in Cargo.toml,
# then the workspace entries in Cargo.lock. Nothing else in the repository holds the version; the
# packaging scripts read it from Cargo. On any failure every file is put back as it was.

$ErrorActionPreference = 'Stop'

$workspacePattern = '(?m)(^\[workspace\.package\]\r?\nversion\s*=\s*")([^"]+)(")'

if ($ShowCurrent) {
    $current = [regex]::Match([System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Cargo.toml')), $workspacePattern)
    if (-not $current.Success) {
        Write-Host 'Current version: (not found in Cargo.toml)'
        exit 0
    }
    $now = $current.Groups[2].Value
    Write-Host "  Current version : $now" -ForegroundColor Yellow
    $parts = [regex]::Match($now, '^(\d+)\.(\d+)\.(\d+)')
    if ($parts.Success) {
        $major = [int]$parts.Groups[1].Value
        $minor = [int]$parts.Groups[2].Value
        $patch = [int]$parts.Groups[3].Value
        Write-Host ''
        Write-Host '  Next version suggestions:'
        Write-Host ("    Bug fixes only    : {0}.{1}.{2}" -f $major, $minor, ($patch + 1)) -ForegroundColor Green
        Write-Host ("    New features      : {0}.{1}.0" -f $major, ($minor + 1))
        Write-Host ("    Big release       : {0}.0.0" -f ($major + 1))
    }
    exit 0
}

if ($Version -notmatch '^\d+\.\d+\.\d+$') {
    throw "Invalid version '$Version'. Use numeric major.minor.patch format, for example 0.25.4."
}

$root = $PSScriptRoot
$cargoTomlPath = Join-Path $root 'Cargo.toml'
$lockPath = Join-Path $root 'Cargo.lock'
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

$cargoOriginal = [System.IO.File]::ReadAllText($cargoTomlPath)
$lockOriginal = [System.IO.File]::ReadAllText($lockPath)

$found = [regex]::Matches($cargoOriginal, $workspacePattern)
if ($found.Count -ne 1) {
    throw "Expected exactly one [workspace.package] version in '$cargoTomlPath'; found $($found.Count). Nothing was changed."
}
$oldVersion = $found[0].Groups[2].Value
if ($oldVersion -eq $Version) {
    Write-Host "VectorCraft is already at version $Version. Nothing to change."
    exit 0
}
$cargoText = [regex]::Replace($cargoOriginal, $workspacePattern, ('${1}' + $Version + '${3}'))

try {
    [System.IO.File]::WriteAllText($cargoTomlPath, $cargoText, $utf8NoBom)

    Push-Location $root
    try {
        Write-Host 'Syncing Cargo.lock with the workspace version...'
        & cargo update --workspace --offline
        if ($LASTEXITCODE -ne 0) {
            Write-Warning 'Offline lockfile sync failed; retrying Cargo with network access.'
            & cargo update --workspace
        }
        if ($LASTEXITCODE -ne 0) {
            throw 'Cargo could not sync Cargo.lock. The version change was rolled back.'
        }
    } finally {
        Pop-Location
    }
} catch {
    [System.IO.File]::WriteAllText($cargoTomlPath, $cargoOriginal, $utf8NoBom)
    [System.IO.File]::WriteAllText($lockPath, $lockOriginal, $utf8NoBom)
    throw
}

Write-Host "`nVectorCraft version updated from $oldVersion to $Version in:"
Write-Host '  Cargo.toml ([workspace.package] version)'
Write-Host '  Cargo.lock (workspace crate entries)'
