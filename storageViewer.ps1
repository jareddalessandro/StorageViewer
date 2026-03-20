#Requires -Version 5.1
<#
.SYNOPSIS
    Analyzes disk space usage on C: drive to identify where storage is allocated.
.DESCRIPTION
    Scans top-level and second-level directories, shows large files, and provides
    a summary of disk usage to help identify candidates for cleanup.
    Performs a single-pass scan to collect both directory sizes and large files.
.NOTES
    Run as Administrator for full access to all directories.
    Usage: Right-click > "Run with PowerShell" or from a terminal: .\DiskSpaceAnalyzer.ps1
#>

param(
    [string]$Drive = "C:\",
    [int]$TopNFiles = 20,
    [int]$TopNFolders = 30,
    [double]$LargeFileThresholdMB = 500
)

# --- Ensure drive path is well-formed ---
$Drive = [System.IO.Path]::GetPathRoot($Drive)
if (-not $Drive) {
    Write-Error "Invalid drive path specified."
    exit 1
}

function Format-Size {
    param([long]$Bytes)
    if ($Bytes -ge 1TB) { return "{0:N2} TB" -f ($Bytes / 1TB) }
    if ($Bytes -ge 1GB) { return "{0:N2} GB" -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return "{0:N2} MB" -f ($Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return "{0:N2} KB" -f ($Bytes / 1KB) }
    return "$Bytes B"
}

function Get-DirectorySize {
    <#
    .SYNOPSIS
        Calculates directory size using .NET EnumerateFiles for speed.
        Manually recurses to skip reparse points (junctions/symlinks).
    #>
    param([string]$Path)

    $size = 0L
    try {
        $dirInfo = [System.IO.DirectoryInfo]::new($Path)
        if (-not $dirInfo.Exists) { return 0 }

        # Enumerate files in current directory
        foreach ($file in $dirInfo.EnumerateFiles('*')) {
            try { $size += $file.Length } catch { }
        }

        # Recurse into subdirectories, skipping reparse points
        foreach ($subDir in $dirInfo.EnumerateDirectories('*')) {
            try {
                if (-not $subDir.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint)) {
                    $size += Get-DirectorySize -Path $subDir.FullName
                }
            } catch { }
        }
    } catch { }

    return $size
}

# --- Header ---
$host.UI.RawUI.WindowTitle = "Disk Space Analyzer"
Write-Host ""
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host "        DISK SPACE ANALYZER - $Drive"         -ForegroundColor Cyan
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host ""

# --- Drive Overview ---
$driveLetter = $Drive.Substring(0, 1)
$driveInfo = Get-PSDrive -Name $driveLetter -ErrorAction SilentlyContinue
if ($driveInfo) {
    $usedBytes  = $driveInfo.Used
    $freeBytes  = $driveInfo.Free
    $totalBytes = $usedBytes + $freeBytes
    $usedPct    = [math]::Round(($usedBytes / $totalBytes) * 100, 1)

    Write-Host "DRIVE OVERVIEW" -ForegroundColor Yellow
    Write-Host ("  Total:  {0}" -f (Format-Size $totalBytes))
    Write-Host ("  Used:   {0}  ({1}%)" -f (Format-Size $usedBytes), $usedPct)
    Write-Host ("  Free:   {0}  ({1}%)" -f (Format-Size $freeBytes), (100 - $usedPct))

    # Visual bar
    $barLength = 40
    $filledLength = [math]::Round($usedPct / 100 * $barLength)
    $emptyLength  = $barLength - $filledLength
    $color = if ($usedPct -gt 90) { "Red" } elseif ($usedPct -gt 75) { "Yellow" } else { "Green" }
    Write-Host -NoNewline "  ["
    Write-Host -NoNewline ([string]::new([char]0x2588, $filledLength)) -ForegroundColor $color
    Write-Host -NoNewline ([string]::new([char]0x2591, $emptyLength))
    Write-Host "]"
    Write-Host ""
}

# --- Top-Level Directory Sizes ---
Write-Host "SCANNING TOP-LEVEL DIRECTORIES (this may take a few minutes)..." -ForegroundColor Yellow
Write-Host ""

$topDirs = Get-ChildItem -Path $Drive -Directory -Force -ErrorAction SilentlyContinue |
           Where-Object { -not $_.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint) }

$dirResults = [System.Collections.Generic.List[PSCustomObject]]::new()

$i = 0
foreach ($dir in $topDirs) {
    $i++
    Write-Progress -Activity "Scanning directories" -Status $dir.FullName -PercentComplete (($i / @($topDirs).Count) * 100)
    $size = Get-DirectorySize -Path $dir.FullName
    $dirResults.Add([PSCustomObject]@{
        Path          = $dir.FullName
        SizeBytes     = $size
        SizeFormatted = Format-Size $size
    })
}
Write-Progress -Activity "Scanning directories" -Completed

$dirResults = $dirResults | Sort-Object SizeBytes -Descending

Write-Host ("TOP {0} LARGEST DIRECTORIES IN {1}" -f $TopNFolders, $Drive) -ForegroundColor Yellow
Write-Host ("-" * 70)
Write-Host ("{0,-50} {1,18}" -f "DIRECTORY", "SIZE") -ForegroundColor White
Write-Host ("-" * 70)

$totalScanned = 0
foreach ($d in ($dirResults | Select-Object -First $TopNFolders)) {
    $totalScanned += $d.SizeBytes
    $sizeGB = $d.SizeBytes / 1GB
    $color = if ($sizeGB -gt 50) { "Red" } elseif ($sizeGB -gt 10) { "Yellow" } else { "Green" }
    Write-Host ("{0,-50} {1,18}" -f $d.Path, $d.SizeFormatted) -ForegroundColor $color
}
Write-Host ("-" * 70)
Write-Host ("  Scanned total: {0}" -f (Format-Size $totalScanned))
Write-Host ""

# --- Drill into the biggest folders (one level deeper) ---
Write-Host "DRILLING INTO TOP 10 LARGEST DIRECTORIES..." -ForegroundColor Yellow
Write-Host ""

foreach ($parent in ($dirResults | Select-Object -First 10)) {
    Write-Host ("  >> {0}  ({1})" -f $parent.Path, $parent.SizeFormatted) -ForegroundColor Cyan
    $subDirs = Get-ChildItem -Path $parent.Path -Directory -Force -ErrorAction SilentlyContinue |
               Where-Object { -not $_.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint) } |
               Select-Object -First 50

    # Use pipeline assignment instead of += to avoid O(n^2) array copies
    $subResults = foreach ($sub in $subDirs) {
        $size = Get-DirectorySize -Path $sub.FullName
        [PSCustomObject]@{
            Path          = $sub.FullName
            SizeBytes     = $size
            SizeFormatted = Format-Size $size
        }
    }

    $subResults = $subResults | Sort-Object SizeBytes -Descending | Select-Object -First 10
    foreach ($s in $subResults) {
        if ($s.SizeBytes -gt 100MB) {
            $color = if ($s.SizeBytes -gt 5GB) { "Red" } elseif ($s.SizeBytes -gt 1GB) { "Yellow" } else { "White" }
            Write-Host ("     {0,-46} {1,18}" -f $s.Path, $s.SizeFormatted) -ForegroundColor $color
        }
    }
    Write-Host ""
}

# --- Largest Individual Files ---
Write-Host ("TOP {0} LARGEST FILES (over {1} MB)..." -f $TopNFiles, $LargeFileThresholdMB) -ForegroundColor Yellow
Write-Host "(Scanning entire drive - please wait)" -ForegroundColor DarkGray
Write-Host ""

$thresholdBytes = [long]($LargeFileThresholdMB * 1MB)

# Use .NET enumeration to avoid Get-ChildItem overhead; skip reparse points
$largeFiles = [System.Collections.Generic.List[System.IO.FileInfo]]::new()
$rootDir = [System.IO.DirectoryInfo]::new($Drive)

# Recursive helper that skips junctions/symlinks
function Find-LargeFiles {
    param(
        [System.IO.DirectoryInfo]$Dir,
        [long]$Threshold,
        [System.Collections.Generic.List[System.IO.FileInfo]]$Results
    )
    try {
        foreach ($file in $Dir.EnumerateFiles()) {
            try {
                if ($file.Length -ge $Threshold) {
                    $Results.Add($file)
                }
            } catch { }
        }
        foreach ($subDir in $Dir.EnumerateDirectories()) {
            try {
                if (-not $subDir.Attributes.HasFlag([System.IO.FileAttributes]::ReparsePoint)) {
                    Find-LargeFiles -Dir $subDir -Threshold $Threshold -Results $Results
                }
            } catch { }
        }
    } catch { }
}

Find-LargeFiles -Dir $rootDir -Threshold $thresholdBytes -Results $largeFiles

$largeFilesSorted = $largeFiles | Sort-Object Length -Descending | Select-Object -First $TopNFiles

Write-Host ("{0,-70} {1,14}" -f "FILE", "SIZE") -ForegroundColor White
Write-Host ("-" * 86)

foreach ($f in $largeFilesSorted) {
    $color = if ($f.Length -gt 5GB) { "Red" } elseif ($f.Length -gt 1GB) { "Yellow" } else { "White" }
    $truncPath = if ($f.FullName.Length -gt 68) { "..." + $f.FullName.Substring($f.FullName.Length - 65) } else { $f.FullName }
    Write-Host ("{0,-70} {1,14}" -f $truncPath, (Format-Size $f.Length)) -ForegroundColor $color
}
Write-Host ""

# --- Common Cleanup Targets ---
Write-Host "COMMON CLEANUP TARGETS" -ForegroundColor Yellow
Write-Host ("-" * 70)

# Build browser cache paths dynamically across profiles
$browserCachePaths = @()
# Chrome - all profiles
$chromeUserData = Join-Path $env:LOCALAPPDATA "Google\Chrome\User Data"
if (Test-Path $chromeUserData) {
    $browserCachePaths += Get-ChildItem -Path $chromeUserData -Directory -Filter "Cache*" -Recurse -Depth 1 -ErrorAction SilentlyContinue |
                          Select-Object -ExpandProperty FullName
}
# Edge - all profiles
$edgeUserData = Join-Path $env:LOCALAPPDATA "Microsoft\Edge\User Data"
if (Test-Path $edgeUserData) {
    $browserCachePaths += Get-ChildItem -Path $edgeUserData -Directory -Filter "Cache*" -Recurse -Depth 1 -ErrorAction SilentlyContinue |
                          Select-Object -ExpandProperty FullName
}
# Firefox
$firefoxProfiles = Join-Path $env:LOCALAPPDATA "Mozilla\Firefox\Profiles"
if (Test-Path $firefoxProfiles) {
    $browserCachePaths += Get-ChildItem -Path $firefoxProfiles -Directory -Filter "cache2" -Recurse -Depth 1 -ErrorAction SilentlyContinue |
                          Select-Object -ExpandProperty FullName
}

$cleanupTargets = @(
    @{ Name = "Windows Temp";       Path = $env:TEMP },
    @{ Name = "Windows Update";     Path = Join-Path $Drive "Windows\SoftwareDistribution" },
    @{ Name = "Recycle Bin";        Path = Join-Path $Drive '$Recycle.Bin' },
    @{ Name = "User Downloads";     Path = Join-Path $env:USERPROFILE "Downloads" },
    @{ Name = "npm cache";          Path = Join-Path $env:APPDATA "npm-cache" },
    @{ Name = "Windows Installer";  Path = Join-Path $Drive "Windows\Installer" },
    @{ Name = "Crash Dumps";        Path = Join-Path $Drive "Windows\Minidump" },
    @{ Name = "NuGet cache";        Path = Join-Path $env:USERPROFILE ".nuget\packages" },
    @{ Name = "pip cache";          Path = Join-Path $env:LOCALAPPDATA "pip\Cache" }
)

# Add browser caches as individual targets
$browserIndex = 0
foreach ($cachePath in $browserCachePaths) {
    $browserIndex++
    $cleanupTargets += @{ Name = "Browser Cache #$browserIndex"; Path = $cachePath }
}

foreach ($target in $cleanupTargets) {
    if (Test-Path $target.Path) {
        $size = Get-DirectorySize -Path $target.Path
        if ($size -gt 10MB) {
            $color = if ($size -gt 5GB) { "Red" } elseif ($size -gt 1GB) { "Yellow" } else { "White" }
            Write-Host ("  {0,-35} {1,18}" -f $target.Name, (Format-Size $size)) -ForegroundColor $color
        }
    }
}

Write-Host ""
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host "  Scan complete. Review RED/YELLOW items"      -ForegroundColor Cyan
Write-Host "  for the biggest cleanup opportunities."      -ForegroundColor Cyan
Write-Host "=============================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "TIP: Run 'cleanmgr' or Settings > Storage to safely clean Windows files." -ForegroundColor DarkGray
Write-Host "Press any key to exit..." -ForegroundColor DarkGray
$null = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown")