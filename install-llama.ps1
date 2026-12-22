<#
.SYNOPSIS
    Download and install a Windows llama.cpp release, and add its folder to the User PATH.

.DESCRIPTION
    Finds the newest llama.cpp GitHub release that ships Windows binaries, lists all of its
    assets, lets you pick a main binary, automatically pairs CUDA builds with the matching
    cudart runtime zip, verifies SHA-256 digests, extracts everything into one folder and
    optionally adds the folder containing llama-server.exe to your User PATH.

    Default install folder: %LOCALAPPDATA%\llama.cpp\<release-tag>

    If the chosen folder needs administrator rights (for example C:\Program Files\llama.cpp),
    the script requests elevation through the Windows UAC prompt and continues automatically.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\install-llama.ps1

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\install-llama.ps1 -List

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\install-llama.ps1 -Asset llama-b13604-bin-win-cuda-12.4-x64.zip -NoPath

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\install-llama.ps1 -InstallDir "C:\Program Files\llama.cpp"
#>

[CmdletBinding()]
param(
    [string]$Asset,
    [string[]]$ExtraAssets = @(),
    [string]$InstallDir,
    [switch]$List,
    [switch]$NoPath,
    [switch]$Force,
    [string]$ElevatedPayload
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$script:IsElevatedChild = $false

[System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12

$RepoApiUrl = 'https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=100'
$UserAgent = 'llama-manager-install-llama'
$MainPattern = '^llama-b\d+-bin-win-.*\.zip$'
$CudartPattern = '^cudart-.*-win-.*\.zip$'

function Get-ReleaseAssets {
    $headers = @{
        'User-Agent' = $UserAgent
        'Accept'     = 'application/vnd.github+json'
    }
    if ($env:GITHUB_TOKEN) {
        $headers['Authorization'] = "Bearer $($env:GITHUB_TOKEN)"
    }

    $releases = Invoke-RestMethod -Uri $RepoApiUrl -Headers $headers -UseBasicParsing
    $release = $null
    foreach ($candidate in $releases) {
        if ($candidate.draft) { continue }
        $windowsMain = @($candidate.assets | Where-Object { $_.name -match $MainPattern })
        if ($windowsMain.Count -gt 0) {
            $release = $candidate
            break
        }
    }

    if (-not $release) {
        throw 'No llama.cpp release with Windows binaries was found.'
    }
    return $release
}

function Get-AssetCategory([string]$name) {
    if ($name -match $MainPattern) { return 'windows-main' }
    if ($name -match $CudartPattern) { return 'windows-runtime' }
    if ($name -match 'win') { return 'windows-other' }
    return 'other'
}

function Get-OrderedAssets($release) {
    $all = @($release.assets)
    $main = @($all | Where-Object { $_.name -match $MainPattern })
    $runtime = @($all | Where-Object { $_.name -match $CudartPattern })
    $otherWin = @($all | Where-Object {
        $_.name -notmatch $MainPattern -and $_.name -notmatch $CudartPattern -and $_.name -match 'win'
    })
    $other = @($all | Where-Object {
        $_.name -notmatch $MainPattern -and $_.name -notmatch $CudartPattern -and $_.name -notmatch 'win'
    })
    return (@($main) + @($runtime) + @($otherWin) + @($other))
}

function Format-Size([double]$bytes) {
    if ($bytes -ge 1GB) { return ('{0:N2} GB' -f ($bytes / 1GB)) }
    return ('{0:N1} MB' -f ($bytes / 1MB))
}

function Show-Assets($ordered, $release, [string]$arch, [string]$gpuText) {
    Write-Host ''
    Write-Host "Newest llama.cpp release with Windows binaries: $($release.tag_name)  (published $($release.published_at))" -ForegroundColor Cyan
    Write-Host "Detected: Windows $arch | GPU: $gpuText"
    Write-Host 'Tip: NVIDIA -> cuda-<version> (matching cudart runtime is added automatically);'
    Write-Host '     AMD/Intel -> vulkan; CPU only or unsure -> cpu.'
    Write-Host ''

    $i = 1
    foreach ($a in $ordered) {
        $kind = Get-AssetCategory $a.name
        $label = switch ($kind) {
            'windows-main'    { 'WIN-BIN' }
            'windows-runtime' { 'WIN-RT ' }
            'windows-other'   { 'WIN-OTH' }
            default           { 'other  ' }
        }
        Write-Host ('{0,3}) [{1}] {2,9}  {3}' -f $i, $label, (Format-Size ([double]$a.size)), $a.name)
        $i++
    }
    Write-Host ''
}

function Find-Asset($assets, [string]$name) {
    $hit = @($assets | Where-Object { $_.name -ieq $name }) | Select-Object -First 1
    if (-not $hit) {
        throw "Asset not found in this release: $name"
    }
    return $hit
}

function Read-YesNo([string]$question, [bool]$defaultYes = $false) {
    $hint = if ($defaultYes) { '[Y/n]' } else { '[y/N]' }
    $answer = Read-Host "$question $hint"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $defaultYes }
    return $answer.Trim().ToLowerInvariant().StartsWith('y')
}

function Get-WritableLocationProblem([string]$path) {
    $probeDir = $path
    while (-not (Test-Path -LiteralPath $probeDir)) {
        $parent = Split-Path -Parent $probeDir
        if ([string]::IsNullOrWhiteSpace($parent) -or $parent -eq $probeDir) { break }
        $probeDir = $parent
    }
    if (-not (Test-Path -LiteralPath $probeDir)) {
        return "Could not find an existing parent directory for: $path"
    }
    $item = Get-Item -LiteralPath $probeDir -ErrorAction Stop
    if (-not $item.PSIsContainer) {
        return "Path is not a directory: $probeDir"
    }

    $probeFile = Join-Path $probeDir ('.llama-manager-write-test-' + [Guid]::NewGuid().ToString('N'))
    try {
        [IO.File]::WriteAllText($probeFile, '')
        return $null
    } catch {
        return "Cannot write to '$path'. This folder needs administrator permission."
    } finally {
        if (Test-Path -LiteralPath $probeFile) {
            Remove-Item -LiteralPath $probeFile -Force -ErrorAction SilentlyContinue
        }
    }
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-ElevatedInstall {
    param(
        [string[]]$AssetNames,
        [string]$InstallDir,
        [bool]$Force,
        [bool]$AddPath
    )

    $id = [Guid]::NewGuid().ToString('N')
    $tempDir = [IO.Path]::GetTempPath()
    $payloadPath = Join-Path $tempDir "llama-install-payload-$id.json"
    $logPath = Join-Path $tempDir "llama-install-log-$id.txt"

    $payload = @{
        Assets     = @($AssetNames)
        InstallDir = $InstallDir
        Force      = $Force
        NoPath     = $true
    } | ConvertTo-Json
    Set-Content -LiteralPath $payloadPath -Value $payload -Encoding UTF8

    $scriptEsc = $PSCommandPath.Replace("'", "''")
    $payloadEsc = $payloadPath.Replace("'", "''")
    $logEsc = $logPath.Replace("'", "''")
    $command = "& '$scriptEsc' -ElevatedPayload '$payloadEsc' *> '$logEsc'; exit `$LASTEXITCODE"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))

    Write-Host ''
    Write-Host 'Administrator permission is required for this folder. Waiting for the Windows elevation prompt...' -ForegroundColor Yellow

    $proc = $null
    try {
        $proc = Start-Process -FilePath 'powershell.exe' -Verb RunAs -WindowStyle Hidden `
            -ArgumentList "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $encoded" -Wait -PassThru
    } catch {
        throw 'Elevation was cancelled or failed. Choose a folder you can write to, or run PowerShell as Administrator.'
    } finally {
        if (Test-Path -LiteralPath $payloadPath) {
            Remove-Item -LiteralPath $payloadPath -Force -ErrorAction SilentlyContinue
        }
    }

    if (Test-Path -LiteralPath $logPath) {
        $logText = Get-Content -LiteralPath $logPath -Raw -ErrorAction SilentlyContinue
        if (-not [string]::IsNullOrWhiteSpace($logText)) {
            Write-Host $logText.TrimEnd()
        }
        Remove-Item -LiteralPath $logPath -Force -ErrorAction SilentlyContinue
    }

    if ($null -eq $proc -or $proc.ExitCode -ne 0) {
        $code = if ($null -eq $proc) { 'unknown' } else { $proc.ExitCode }
        throw "Installation failed in the elevated process (exit code $code)."
    }

    if ($AddPath) {
        $installedExe = Get-ChildItem -LiteralPath $InstallDir -Filter 'llama-server.exe' -Recurse -File | Select-Object -First 1
        if ($null -eq $installedExe) {
            throw 'llama-server.exe was not found after installation.'
        }
        Add-ToUserPath $installedExe.Directory.FullName
        Write-Host 'Open a new terminal (or sign out/in) before using llama-server from PATH.'
    }
}

function Save-Asset($asset, [string]$destDir) {
    $dest = Join-Path $destDir $asset.name
    Write-Host "Downloading $($asset.name) ($(Format-Size ([double]$asset.size)))..."

    $client = New-Object System.Net.WebClient
    try {
        $client.Headers.Add('User-Agent', $UserAgent)
        if ($env:GITHUB_TOKEN) {
            $client.Headers.Add('Authorization', "Bearer $($env:GITHUB_TOKEN)")
        }
        $client.DownloadFile([string]$asset.browser_download_url, $dest)
    } finally {
        $client.Dispose()
    }

    $actual = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash
    $digestProp = $asset.PSObject.Properties['digest']
    if ($null -ne $digestProp -and $digestProp.Value -and ([string]$digestProp.Value).StartsWith('sha256:')) {
        $expected = ([string]$digestProp.Value).Substring(7)
        if ($actual -ine $expected) {
            throw "SHA-256 mismatch for $($asset.name): expected $expected, got $actual"
        }
        Write-Host '  SHA-256 verified.'
    } else {
        Write-Host "  SHA-256: $actual (no digest published in release metadata)"
    }
    return $dest
}

function Expand-ZipInto([string]$zipPath, [string]$destDir) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $root = [IO.Path]::GetFullPath($destDir).TrimEnd('\') + '\'
    $zip = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
    try {
        foreach ($entry in $zip.Entries) {
            $target = [IO.Path]::GetFullPath((Join-Path $destDir $entry.FullName))
            if (-not $target.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) {
                throw "Unsafe path in archive $zipPath : $($entry.FullName)"
            }
            if ([string]::IsNullOrEmpty($entry.Name)) {
                [void][IO.Directory]::CreateDirectory($target)
                continue
            }
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $target))
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
        }
    } finally {
        $zip.Dispose()
    }
}

function Add-ToUserPath([string]$dir) {
    $dir = [IO.Path]::GetFullPath($dir).TrimEnd('\')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ($null -eq $userPath) { $userPath = '' }

    $llamaRoot = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'llama.cpp')).TrimEnd('\') + '\'
    $kept = New-Object System.Collections.Generic.List[string]

    foreach ($raw in ($userPath -split ';')) {
        $entry = $raw.Trim()
        if (-not $entry) { continue }
        $expanded = [Environment]::ExpandEnvironmentVariables($entry).Trim('"')
        $norm = $expanded.TrimEnd('\')
        if ($norm.Equals($dir, [StringComparison]::OrdinalIgnoreCase)) { continue }
        if ($expanded.StartsWith($llamaRoot, [StringComparison]::OrdinalIgnoreCase)) { continue }
        $kept.Add($entry)
    }
    $kept.Add($dir)

    $newPath = ($kept.ToArray()) -join ';'
    [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')

    $currentEntries = @($env:Path -split ';')
    $alreadyInCurrent = @($currentEntries | Where-Object { $_.Trim().Trim('"').TrimEnd('\') -ieq $dir }).Count -gt 0
    if (-not $alreadyInCurrent) {
        $env:Path = "$dir;$env:Path"
    }

    # Tell Explorer/other apps that the environment changed (best effort).
    try {
        if (-not ('LlamaInstallEnvBroadcast' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LlamaInstallEnvBroadcast {
    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
    public static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
}
'@
        }
        $result = [UIntPtr]::Zero
        [void][LlamaInstallEnvBroadcast]::SendMessageTimeout([IntPtr]0xffff, 0x001A, [UIntPtr]::Zero, 'Environment', 2, 5000, [ref]$result)
    } catch {
        # Non-critical: new terminals after signing out/in will still get the updated PATH.
    }

    Write-Host "Added to User PATH: $dir"
}

function Invoke-Installer {
    param(
        [string]$Asset,
        [string[]]$ExtraAssets,
        [string]$InstallDir,
        [bool]$ListOnly,
        [bool]$NoPath,
        [bool]$Force,
        [bool]$Interactive
    )

    if (-not $script:IsElevatedChild) {
        Write-Host 'Fetching the latest llama.cpp release assets from GitHub...' -ForegroundColor Cyan
    }
    $release = Get-ReleaseAssets
    $ordered = @(Get-OrderedAssets $release)

    $arch = 'x64'
    if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') {
        $arch = 'arm64'
    }
    $gpuNames = @()
    try {
        $gpuNames = @(Get-CimInstance Win32_VideoController -ErrorAction Stop | ForEach-Object { $_.Name })
    } catch {
        $gpuNames = @()
    }
    $gpuText = if ($gpuNames.Count -gt 0) { $gpuNames -join ', ' } else { 'unknown' }

    if (-not $script:IsElevatedChild) {
        Show-Assets $ordered $release $arch $gpuText
    }
    if ($ListOnly) { return }

    $allAssets = @($release.assets)

    if ($Interactive) {
        $mainName = ''
        while ($true) {
            $choice = Read-Host 'Choose the main Windows binary (number)'
            $n = 0
            if (-not [int]::TryParse($choice.Trim(), [ref]$n) -or $n -lt 1 -or $n -gt $ordered.Count) {
                Write-Host "Invalid number. Enter a value between 1 and $($ordered.Count)." -ForegroundColor Yellow
                continue
            }
            $pick = $ordered[$n - 1]
            if ((Get-AssetCategory $pick.name) -ne 'windows-main') {
                Write-Host 'Please choose a WIN-BIN asset.' -ForegroundColor Yellow
                continue
            }
            $mainName = $pick.name
            break
        }
    } else {
        $mainAsset = Find-Asset $allAssets $Asset
        if ((Get-AssetCategory $mainAsset.name) -ne 'windows-main') {
            throw "Not a Windows llama.cpp binary asset: $($mainAsset.name)"
        }
        $mainName = $mainAsset.name
    }

    $selectedNames = @($mainName)

    # CUDA builds need the matching cudart zip extracted next to the binaries.
    if ($mainName -match '^llama-b\d+-bin-win-cuda-(\d+\.\d+)-(x64|arm64)\.zip$') {
        $cudaVersion = $Matches[1]
        $cudaArch = $Matches[2]
        $cudartName = "cudart-llama-bin-win-cuda-$cudaVersion-$cudaArch.zip"
        $cudartAsset = @($allAssets | Where-Object { $_.name -ieq $cudartName }) | Select-Object -First 1
        if ($cudartAsset) {
            $selectedNames += $cudartAsset.name
            Write-Host "Matched CUDA runtime: $($cudartAsset.name)"
        } else {
            Write-Warning "No matching runtime asset '$cudartName' was found in $($release.tag_name)."
        }
    }

    if ($Interactive) {
        Write-Host ''
        Write-Host 'Selected so far:' -ForegroundColor Cyan
        foreach ($name in $selectedNames) { Write-Host "  - $name" }

        $extraInput = Read-Host 'Optional: extra asset numbers to extract into the same folder (comma-separated, Enter for none)'
        if (-not [string]::IsNullOrWhiteSpace($extraInput)) {
            foreach ($token in ($extraInput -split ',')) {
                $n = 0
                if (-not [int]::TryParse($token.Trim(), [ref]$n) -or $n -lt 1 -or $n -gt $ordered.Count) {
                    Write-Warning "Ignoring invalid selection '$token'"
                    continue
                }
                $extraName = $ordered[$n - 1].name
                if ($extraName -notmatch '\.zip$') {
                    Write-Warning "Ignoring non-zip asset '$extraName'"
                    continue
                }
                if ($selectedNames -notcontains $extraName) {
                    $selectedNames += $extraName
                }
            }
        }
    }

    foreach ($extra in @($ExtraAssets)) {
        if ([string]::IsNullOrWhiteSpace($extra)) { continue }
        $extraAsset = Find-Asset $allAssets $extra
        if ($extraAsset.name -notmatch '\.zip$') {
            throw "Extra asset is not a zip file: $($extraAsset.name)"
        }
        if ($selectedNames -notcontains $extraAsset.name) {
            $selectedNames += $extraAsset.name
        }
    }

    $selectedAssets = @()
    foreach ($name in $selectedNames) {
        $selectedAssets += Find-Asset $allAssets $name
    }

    if (-not [string]::IsNullOrWhiteSpace($InstallDir)) {
        $defaultInstallDir = $InstallDir.Trim().Trim('"')
    } else {
        $defaultInstallDir = Join-Path (Join-Path $env:LOCALAPPDATA 'llama.cpp') $release.tag_name
    }

    if ($Interactive) {
        Write-Host ''
        $entered = Read-Host "Install directory (Enter for default: $defaultInstallDir)"
        if (-not [string]::IsNullOrWhiteSpace($entered)) {
            $InstallDir = $entered.Trim().Trim('"')
        } else {
            $InstallDir = $defaultInstallDir
        }
    } else {
        $InstallDir = $defaultInstallDir
    }

    $InstallDir = [Environment]::ExpandEnvironmentVariables($InstallDir)
    $InstallDir = [IO.Path]::GetFullPath($InstallDir).TrimEnd('\')
    $driveRoot = [IO.Path]::GetPathRoot($InstallDir).TrimEnd('\')
    if ($InstallDir -ieq $driveRoot) {
        throw "Refusing to use a drive root as install directory: $InstallDir"
    }

    $protectedDirs = @(
        $env:SystemRoot,
        $env:ProgramFiles,
        ${env:ProgramFiles(x86)},
        $env:ProgramData,
        $env:LOCALAPPDATA,
        $env:APPDATA,
        $env:USERPROFILE
    )
    foreach ($protected in $protectedDirs) {
        if (-not [string]::IsNullOrWhiteSpace($protected)) {
            $protectedNorm = [IO.Path]::GetFullPath($protected).TrimEnd('\')
            if ($InstallDir -ieq $protectedNorm) {
                throw "Refusing to install directly into '$InstallDir'. Choose a subfolder, for example: $(Join-Path $InstallDir 'llama.cpp')"
            }
        }
    }

    Write-Host ''
    Write-Host "Release : $($release.tag_name)"
    Write-Host "Assets  : $($selectedNames -join ', ')"
    Write-Host "Target  : $InstallDir"
    if (-not $NoPath) {
        Write-Host 'PATH    : add the folder containing llama-server.exe to your User PATH'
    }
    if ($Interactive) {
        if (-not (Read-YesNo 'Continue?' $true)) {
            Write-Host 'Cancelled.'
            return
        }
    }

    $replaceExisting = $false
    if (Test-Path -LiteralPath $InstallDir) {
        $existing = @(Get-ChildItem -LiteralPath $InstallDir -Force -ErrorAction SilentlyContinue)
        if ($existing.Count -gt 0) {
            if ($Force) {
                $replaceExisting = $true
            } elseif ($Interactive) {
                if (Read-YesNo "Directory $InstallDir is not empty. Replace it?" $false) {
                    $replaceExisting = $true
                } else {
                    Write-Host 'Cancelled.'
                    return
                }
            } else {
                throw "Install directory already exists and is not empty: $InstallDir (use -Force to replace it)"
            }
        }
    }

    $writeProblem = Get-WritableLocationProblem $InstallDir
    if ($writeProblem) {
        if ($script:IsElevatedChild -or (Test-IsAdministrator)) {
            throw $writeProblem
        }
        Invoke-ElevatedInstall -AssetNames $selectedNames -InstallDir $InstallDir -Force $replaceExisting -AddPath (-not $NoPath)
        return
    }

    if ($replaceExisting) {
        Remove-Item -LiteralPath $InstallDir -Recurse -Force
    }

    $tempRoot = Join-Path ([IO.Path]::GetTempPath()) ('llama-install-' + [Guid]::NewGuid().ToString('N'))
    $downloadDir = Join-Path $tempRoot 'downloads'
    $stagingDir = Join-Path $tempRoot 'staging'
    New-Item -ItemType Directory -Force -Path $downloadDir, $stagingDir | Out-Null

    try {
        foreach ($selectedAsset in $selectedAssets) {
            $zipPath = Save-Asset $selectedAsset $downloadDir
            Write-Host "Extracting $($selectedAsset.name)..."
            Expand-ZipInto $zipPath $stagingDir
        }

        $stagedExe = Get-ChildItem -LiteralPath $stagingDir -Filter 'llama-server.exe' -Recurse -File | Select-Object -First 1
        if ($null -eq $stagedExe) {
            throw 'llama-server.exe was not found in the selected archives.'
        }

        New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
        Copy-Item -Path (Join-Path $stagingDir '*') -Destination $InstallDir -Recurse -Force
    } finally {
        if (Test-Path -LiteralPath $tempRoot) {
            Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    $installedExe = Get-ChildItem -LiteralPath $InstallDir -Filter 'llama-server.exe' -Recurse -File | Select-Object -First 1
    if ($null -eq $installedExe) {
        throw 'llama-server.exe was not found after installation.'
    }
    $binDir = $installedExe.Directory.FullName

    Write-Host ''
    Write-Host 'Installation complete.' -ForegroundColor Green
    Write-Host "llama-server.exe: $($installedExe.FullName)"

    if (-not $NoPath) {
        Add-ToUserPath $binDir
        Write-Host 'Open a new terminal (or sign out/in) before using llama-server from PATH.'
    }
}

try {
    if (-not [string]::IsNullOrWhiteSpace($ElevatedPayload)) {
        $script:IsElevatedChild = $true
        $payload = Get-Content -LiteralPath $ElevatedPayload -Raw -Encoding UTF8 | ConvertFrom-Json
        $assetNames = @($payload.Assets)
        if ($assetNames.Count -eq 0) {
            throw 'Elevated payload has no assets.'
        }
        $Asset = [string]$assetNames[0]
        $ExtraAssets = @($assetNames | Select-Object -Skip 1)
        $InstallDir = [string]$payload.InstallDir
        $Force = [bool]$payload.Force
        $NoPath = [bool]$payload.NoPath
        $List = $false
        $interactiveMode = $false
    } else {
        $interactiveMode = [string]::IsNullOrWhiteSpace($Asset)
    }

    Invoke-Installer -Asset $Asset -ExtraAssets $ExtraAssets -InstallDir $InstallDir `
        -ListOnly:$List -NoPath:$NoPath -Force:$Force -Interactive:$interactiveMode
    exit 0
} catch {
    Write-Host ''
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
