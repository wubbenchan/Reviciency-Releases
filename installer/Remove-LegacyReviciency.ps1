<#
.SYNOPSIS
    Removes the OLD server-based Reviciency (ReviciencyAppLoader in C:\ProgramData). Run once per PC, as administrator.

.DESCRIPTION
    The old version was installed machine-wide by SetupFromServer:
      - manifests  C:\ProgramData\Autodesk\Revit\Addins\<year>\Reviciency.addin  (and "WCH Automation.addin")
      - files      C:\ProgramData\WubbenChan\Reviciency, ...\WCH Automation, C:\ProgramData\Reviciency, C:\ProgramData\WCH Automation
    Removing these needs administrator rights. The new per-user Reviciency is not touched.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Remove-LegacyReviciency.ps1
#>
[CmdletBinding()]
param()

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Warning "Please run this script as administrator."
    exit 1
}
if (Get-Process -Name Revit -ErrorAction SilentlyContinue) {
    Write-Warning "Please close Revit first."
    exit 1
}

$programData = $env:ProgramData
foreach ($year in 2021..2027) {
    foreach ($name in 'Reviciency.addin', 'WCH Automation.addin') {
        $manifest = Join-Path $programData "Autodesk\Revit\Addins\$year\$name"
        if (Test-Path $manifest) {
            Remove-Item $manifest -Force
            Write-Host "Deleted $manifest"
        }
    }
}

foreach ($dir in 'WubbenChan\Reviciency', 'WubbenChan\WCH Automation', 'Reviciency', 'WCH Automation') {
    $path = Join-Path $programData $dir
    if (Test-Path $path) {
        Remove-Item $path -Recurse -Force
        Write-Host "Deleted $path"
    }
}

Write-Host "The old Reviciency was removed."
