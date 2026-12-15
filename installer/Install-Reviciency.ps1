<#
.SYNOPSIS
    Installs (or removes) Reviciency for the current Windows user. No administrator rights needed.

.DESCRIPTION
    For every installed Revit version (2025, 2026, 2027) this script:
      1. downloads the newest Reviciency release of the chosen channel from the public releases repository
         (or takes the zip files from -PackageFolder, for an offline install),
      2. checks the SHA-256 of each zip,
      3. unpacks it to  %APPDATA%\Autodesk\Revit\Addins\<year>\Reviciency\<version>\
      4. installs the fixed loader once in  ...\Reviciency\Loader\<n>\Reviciency.dll  and writes the version folder's
         name to  ...\Reviciency\active.txt  (updates only change active.txt, so Revit doesn't ask "Always Load" again)
      5. writes the manifest %APPDATA%\Autodesk\Revit\Addins\<year>\Reviciency.addin (pointing at the loader)
      6. optionally stores the shared network location in the user's Reviciency settings.
    After that, Reviciency keeps itself up to date: Revit downloads new versions in the background.

.PARAMETER Channel
    "stable" (default) or "beta".

.PARAMETER NetworkLocation
    Shared folder for usage logs, registered ACC projects and shared Revit files.
    Only written when given, or when the user has no settings yet (then the company default is used by the add-in).

.PARAMETER RevitYears
    Install only for these Revit years. Default: every installed Revit 2025 or newer.

.PARAMETER PackageFolder
    Folder with Reviciency-<version>-Revit<year>.zip files, for installing without internet.

.PARAMETER Version
    Install exactly this version (e.g. 1.0.1) instead of the newest one, and PIN this user to it:
    automatic updates are switched off for this user until the script is run again without -Version.
    Use it to roll back a single PC. (To roll back everyone, use Actions > Rollback in the Reviciency repo.)

.PARAMETER Uninstall
    Removes Reviciency for the current user (manifests and program files; the Data folder is kept unless -RemoveData).

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install-Reviciency.ps1
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install-Reviciency.ps1 -NetworkLocation "\\server\share\02 Shared resources"
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install-Reviciency.ps1 -Version 1.0.1
.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install-Reviciency.ps1 -Uninstall
#>
[CmdletBinding()]
param(
    [ValidateSet('stable', 'beta')]
    [string]$Channel = 'stable',
    [string]$NetworkLocation,
    [int[]]$RevitYears,
    [string]$PackageFolder,
    [string]$Version,
    [switch]$Uninstall,
    [switch]$RemoveData
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# ---- must match GitHubReleasesSource in src/Reviciency.Shell/Updates/UpdateService.cs ----
$ReleasesOwner = 'wubbenchan'
$ReleasesRepo  = 'Reviciency-Releases'
$ReleasesBranch = 'main'
# ---- must match Globals.AddInId in src/Reviciency.Shell/Globals.cs ----
$AddInId = '6f0e2a4b-8c1d-4e57-9b3a-2d5c7e9f1a64'
$SupportedYears = 2025, 2026, 2027

function Write-Step($text) { Write-Host "  $text" }

function Get-AddinsFolder([int]$year) {
    Join-Path $env:APPDATA "Autodesk\Revit\Addins\$year"
}

function Get-InstalledRevitYears {
    $SupportedYears | Where-Object {
        Test-Path (Join-Path $env:ProgramFiles "Autodesk\Revit $_\Revit.exe")
    }
}

function Write-Manifest([string]$manifestPath, [string]$assemblyPath) {
    $escaped = [Security.SecurityElement]::Escape($assemblyPath)
    $xml = @"
<?xml version="1.0" encoding="utf-8"?>
<RevitAddIns>
  <AddIn Type="Application">
    <Name>Reviciency</Name>
    <Assembly>$escaped</Assembly>
    <FullClassName>ReviciencyExtApp.Application</FullClassName>
    <AddInId>$AddInId</AddInId>
    <VendorId>WubbenChan</VendorId>
    <VendorDescription>Wubben Chan, www.wubbenchan.nl</VendorDescription>
  </AddIn>
</RevitAddIns>
"@
    New-Item -ItemType Directory -Force -Path (Split-Path $manifestPath) | Out-Null
    [IO.File]::WriteAllText($manifestPath, $xml, (New-Object Text.UTF8Encoding($false)))
}

function Set-Settings([string]$dataFolder, [hashtable]$values) {
    $settingsFile = Join-Path $dataFolder 'settings.json'
    New-Item -ItemType Directory -Force -Path $dataFolder | Out-Null
    $settings = [ordered]@{}
    if (Test-Path $settingsFile) {
        (Get-Content $settingsFile -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $settings[$_.Name] = $_.Value }
    }
    foreach ($key in $values.Keys) { $settings[$key] = $values[$key] }
    ($settings | ConvertTo-Json) | Set-Content -Path $settingsFile -Encoding UTF8
}

$years = if ($RevitYears) { $RevitYears } else { @(Get-InstalledRevitYears) }
if (-not $years -or $years.Count -eq 0) {
    Write-Warning "No Revit 2025 or newer found in '$env:ProgramFiles\Autodesk'. Use -RevitYears 2026 to install anyway."
    exit 1
}

if (Get-Process -Name Revit -ErrorAction SilentlyContinue) {
    Write-Warning "Revit is running. Reviciency will be active after Revit is restarted."
}

# ------------------------------------------------------------------ uninstall
if ($Uninstall) {
    foreach ($year in $years) {
        $addins = Get-AddinsFolder $year
        Write-Host "Revit ${year}:"
        Remove-Item (Join-Path $addins 'Reviciency.addin') -Force -ErrorAction SilentlyContinue
        $root = Join-Path $addins 'Reviciency'
        Remove-Item (Join-Path $root 'active.txt') -Force -ErrorAction SilentlyContinue
        if (Test-Path $root) {
            Get-ChildItem $root -Directory | Where-Object { $RemoveData -or $_.Name -ne 'Data' } |
                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
            if ($RemoveData) { Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue }
        }
        Write-Step 'removed'
    }
    Write-Host "Reviciency was removed."
    exit 0
}

# ------------------------------------------------------------------ install
$release = $null
$Version = if ($Version) { $Version.Trim().TrimStart('v') } else { $null }
if (-not $PackageFolder) {
    $base = "https://raw.githubusercontent.com/$ReleasesOwner/$ReleasesRepo/$ReleasesBranch"
    if ($Version) {
        Write-Host "Reading release $Version..."
        try {
            $release = Invoke-RestMethod -Uri "$base/versions/$Version.json" -UseBasicParsing
        } catch {
            # releases published before versions/ existed: use the standard download names (no checksum)
            $packages = [ordered]@{}
            foreach ($y in $SupportedYears) {
                $packages["$y"] = [pscustomobject]@{ url = "https://github.com/$ReleasesOwner/$ReleasesRepo/releases/download/v$Version/Reviciency-$Version-Revit$y.zip"; sha256 = $null }
            }
            $release = [pscustomobject]@{ version = $Version; packages = [pscustomobject]$packages }
        }
    } else {
        Write-Host "Reading the latest '$Channel' release..."
        $release = Invoke-RestMethod -Uri "$base/channels/$Channel.json" -UseBasicParsing
    }
    Write-Step "version $($release.version)"
}

$temp = Join-Path $env:TEMP "Reviciency-install-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Force -Path $temp | Out-Null

try {
    foreach ($year in $years) {
        Write-Host "Revit ${year}:"
        if ($PackageFolder) {
            $zipFile = Get-ChildItem $PackageFolder -Filter "Reviciency-*-Revit$year.zip" | Sort-Object Name -Descending | Select-Object -First 1
            if (-not $zipFile) { Write-Warning "No package for Revit $year in $PackageFolder"; continue }
            $zip = $zipFile.FullName
            $pkgVersion = ($zipFile.BaseName -replace '^Reviciency-', '') -replace "-Revit$year$", ''
            $expectedHash = $null
        } else {
            $package = $release.packages."$year"
            if (-not $package) { Write-Warning "This release has no package for Revit $year."; continue }
            $pkgVersion = $release.version
            $zip = Join-Path $temp "Reviciency-$pkgVersion-Revit$year.zip"
            Write-Step 'downloading...'
            Invoke-WebRequest -Uri $package.url -OutFile $zip -UseBasicParsing
            $expectedHash = $package.sha256
        }

        if ($expectedHash) {
            $actual = (Get-FileHash $zip -Algorithm SHA256).Hash
            if ($actual -ne $expectedHash.ToUpperInvariant()) { throw "SHA-256 mismatch for $zip" }
        }

        $addins = Get-AddinsFolder $year
        $root = Join-Path $addins 'Reviciency'
        $target = Join-Path $root $pkgVersion
        if (Test-Path $target) { Remove-Item $target -Recurse -Force }
        New-Item -ItemType Directory -Force -Path $target | Out-Null
        Expand-Archive -Path $zip -DestinationPath $target -Force
        Get-ChildItem $target -Recurse -File | Unblock-File

        $assembly = Join-Path $target 'Reviciency.dll'
        if (-not (Test-Path $assembly)) { throw "The package for Revit $year does not contain Reviciency.dll" }
        $activeFile = Join-Path $root 'active.txt'
        if (Test-Path (Join-Path $target 'Reviciency.Shell.dll')) {
            # 1.2 and newer: Reviciency.dll is the fixed loader. Install it once; an existing (in use) copy is never replaced.
            $loaderVersion = [Diagnostics.FileVersionInfo]::GetVersionInfo($assembly).FileMajorPart
            if ($loaderVersion -lt 1) { $loaderVersion = 1 }
            $loader = Join-Path $root "Loader\$loaderVersion\Reviciency.dll"
            if (-not (Test-Path $loader)) {
                New-Item -ItemType Directory -Force -Path (Split-Path $loader) | Out-Null
                Copy-Item $assembly $loader
            }
            [IO.File]::WriteAllText($activeFile, $pkgVersion, (New-Object Text.UTF8Encoding($false)))
            Write-Manifest (Join-Path $addins 'Reviciency.addin') $loader
        } else {
            # an older release (e.g. -Version 1.1.1): Revit loads its Reviciency.dll directly
            Remove-Item $activeFile -Force -ErrorAction SilentlyContinue
            Write-Manifest (Join-Path $addins 'Reviciency.addin') $assembly
        }
        Write-Step "installed $pkgVersion"

        $dataFolder = Join-Path $root 'Data'
        $settings = @{ UpdateChannel = $Channel; CheckForUpdates = (-not $Version) }
        if ($NetworkLocation) { $settings['NetworkLocation'] = $NetworkLocation }
        Set-Settings $dataFolder $settings
        if ($NetworkLocation) { Write-Step "network location: $NetworkLocation" }
        if ($Version) { Write-Step "pinned to $($Version): automatic updates are OFF for this user (run again without -Version to resume)" }
        else { Write-Step "channel: $Channel, automatic updates on" }

        # remove older version folders (not in use: Revit loads the folder the manifest points to)
        Get-ChildItem $root -Directory | Where-Object { $_.Name -ne 'Data' -and $_.Name -ne 'Loader' -and $_.FullName -ne $target } |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
}
finally {
    Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue
}

$legacy = $years | ForEach-Object { Join-Path $env:ProgramData "Autodesk\Revit\Addins\$_\Reviciency.addin" } | Where-Object { Test-Path $_ }
if ($legacy) {
    Write-Warning ("The old server-based Reviciency is still installed. Ask IT to run Remove-LegacyReviciency.ps1 as administrator:`n  " + ($legacy -join "`n  "))
}

Write-Host ""
Write-Host "Done. Start (or restart) Revit to use Reviciency."
