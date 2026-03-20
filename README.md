# StorageViewer

A PowerShell script that analyzes disk space usage on Windows to help identify where storage is allocated and find cleanup opportunities.

## Features

- **Drive Overview** — Displays total, used, and free space with a color-coded visual bar
- **Top-Level Directory Scan** — Sizes and ranks all top-level directories on the drive
- **Second-Level Drill-Down** — Automatically drills into the 10 largest directories for deeper insight
- **Large File Finder** — Locates the biggest individual files across the drive
- **Cleanup Suggestions** — Checks common cleanup targets (temp files, browser caches, package caches, downloads, etc.)

## Requirements

- Windows with PowerShell 5.1 or later
- Administrator privileges recommended for full access to all directories

## Usage

### From a PowerShell terminal

```powershell
.\storageViewer.ps1
```

### With custom parameters

```powershell
.\storageViewer.ps1 -Drive "D:\" -TopNFiles 30 -TopNFolders 50 -LargeFileThresholdMB 200
```

### Parameters

| Parameter | Default | Description |
|---|---|---|
| `-Drive` | `C:\` | Root drive to analyze |
| `-TopNFiles` | `20` | Number of largest files to display |
| `-TopNFolders` | `30` | Number of largest directories to display |
| `-LargeFileThresholdMB` | `500` | Minimum file size (MB) to include in the large files list |

## Output

Results are color-coded by size:

- **Red** — Very large (>50 GB directories, >5 GB files)
- **Yellow** — Large (>10 GB directories, >1 GB files)
- **Green/White** — Normal

## Cleanup Targets Checked

The script automatically checks the size of common cleanup candidates including:

- Windows Temp and Update files
- Recycle Bin
- User Downloads
- Browser caches (Chrome, Edge, Firefox — all profiles)
- Package manager caches (npm, NuGet, pip)
- Windows Installer and Crash Dumps
