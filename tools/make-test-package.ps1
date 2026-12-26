<#
.SYNOPSIS
  Builds the package for installing the bridge on another PC: the release
  zip ac-dlssg-<Version>.zip (standalone mode, no ReShade needed).

.DESCRIPTION
  Writes <OutDir>\ac-dlssg-<Version>\ and a zip of that folder next to it.
  The package root holds only install.bat; everything else is in subfolders:
    install.bat          double-click to install: runs scripts\install.ps1
    files\ac-dlssg.dll   the bridge build (-Dll)
    files\apps\lua\AcDlssg\
                         the CSP Lua app that publishes the camera (from the
                         repository's apps\lua\AcDlssg); dev-install.ps1 puts it
                         into <game>\apps\lua\AcDlssg
    files\ac-dlssg\      what dev-install.ps1 -Tools puts into <game>\ac-dlssg,
                         so that the unpacked package can be deleted after the
                         install: uninstall.bat and collect-logs.bat (from
                         tools\package\installed; they work on the game folder
                         they are in), the driver-profile helper
                         ac-dlssg-drs.exe (-DrsHelper; install.ps1 turns NVIDIA
                         Smooth Motion off with it on RTX 40 and 50, and the
                         uninstaller restores it) and scripts\ with
                         uninstall.ps1, dev-uninstall.ps1, dev-common.ps1,
                         collect-logs.ps1, collect-sysinfo.ps1 and tools.json
                         (the list of these files with their SHA-256, written
                         here)
    scripts\install.ps1  tools\package\install.ps1: finds the game through
                         Steam, starts itself again with administrator rights
                         when the game folder needs them, gets Streamline with
                         fetch-deps.ps1 into files\deps unless -StreamlineDir is
                         given, on an RTX 30 also dlssg_for_sm86 0.3.5 (unless
                         -NoSpoof), on RTX 40 GPUs only MFG-Unlocker 1.5.0-hotfix.1
                         (unless -NoMfgUnlocker), runs dev-install.ps1 -AutoUpgrade (default
                         -Mode Auto); it asks only for the game folder, in a
                         folder window (not with -GameDir or -NoFolderDialog)
    scripts\uninstall.ps1
                         tools\package\uninstall.ps1: runs dev-uninstall.ps1
    scripts\collect-logs.ps1
                         read-only: zips the bridge's logs, config, manifest,
                         a game folder listing, CSP's log with the Lua app's
                         lines, the dlssg_for_sm86 logs and a system report
    scripts\            also dev-common.ps1, dev-install.ps1, dev-uninstall.ps1,
                         fetch-deps.ps1, collect-sysinfo.ps1
    tools\uninstall.bat, tools\collect-logs.bat
                         double-click to uninstall, or to collect the logs
                         into a zip next to collect-logs.bat
    docs\               README.md, README.ru.md, LICENSE, EXCEPTIONS.md and
                         THIRD_PARTY_NOTICES.txt from the repository root, and
                         README-test.txt: steps for the tester, in Russian
                         (UTF-8 with BOM), with the version, the git commit
                         and the DLL's SHA-256
  The package works without the repository or any build tool. The script
  fails when the root would hold anything but install.bat and the folders
  docs, files, scripts and tools, or when docs\ lacks one of its files.

  It never contains an NVIDIA DLL, a dlssg_for_sm86 file or an MFG-Unlocker
  file (spec 13): the tester's install.ps1 downloads Streamline from NVIDIA's
  GitHub release and checks its SHA-256 and NVIDIA's signatures, on an RTX 30
  downloads dlssg_for_sm86 from its author's repository and checks its pinned
  hashes, and on a PC with RTX 40 GPUs only downloads MFG-Unlocker's release
  asset from its author's GitHub and checks its pinned hashes. The script
  fails when the package would hold any DLL other than files\ac-dlssg.dll,
  any program other than files\ac-dlssg\ac-dlssg-drs.exe, an .asi file, or a
  file named like one of those projects' (Test-RehostedFile in
  dev-common.ps1). The helper must be an x64 program that imports only
  KERNEL32.dll (Test-DrsHelperExe).

  An existing package folder and zip of the same version are replaced.

.PARAMETER Dll
  The bridge DLL. Default: build\Release\ac-dlssg.dll.

.PARAMETER DrsHelper
  The driver-profile helper. Default: build\Release\ac-dlssg-drs.exe.

.PARAMETER OutDir
  Default: build\package.

.PARAMETER Version
  Default: the bridge's version, the project VERSION in CMakeLists.txt.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\make-test-package.ps1
#>
param(
    [string]$Dll,
    [string]$DrsHelper,
    [string]$OutDir,
    [string]$Version
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
. (Join-Path $PSScriptRoot 'dev-common.ps1')

$repo = Split-Path -Parent $PSScriptRoot
# Removes links to Patreon from a document and keeps the words: a badge (an
# image that links there) goes with the space before it, a Markdown link
# [text](https://www.patreon.com/...) becomes its text, and a bare Patreon URL,
# with the ": " before it, is dropped.
function Remove-PatreonLinks([string]$Text) {
    $Text = [regex]::Replace($Text, ' ?\[!\[[^\]]*\]\([^)\s]*\)\]\(https?://(?:www\.)?patreon\.com/[^)\s]*\)', '')
    $Text = [regex]::Replace($Text, '\[([^\]]+)\]\(https?://(?:www\.)?patreon\.com/[^)\s]*\)', '$1')
    return [regex]::Replace($Text, ':?[ \t]*https?://(?:www\.)?patreon\.com/[^\s)]*', '')
}

# Copied from the repository root into docs\ of the package.
# Repository paths; each lands in the package's docs\ under its file name.
$script:PackageDocs = @('README.md', 'README.ru.md', 'LICENSE', 'EXCEPTIONS.md', 'THIRD_PARTY_NOTICES.txt',
    'docs\INSTALL.md', 'docs\INSTALL.ru.md')
if (-not $Dll) { $Dll = Join-Path $repo 'build\Release\ac-dlssg.dll' }
if (-not $DrsHelper) { $DrsHelper = Join-Path $repo "build\Release\$($script:AcdbDrsHelperName)" }
if (-not $OutDir) { $OutDir = Join-Path $repo 'build\package' }

try {
    if (-not (Test-Path -LiteralPath $Dll -PathType Leaf)) {
        throw "bridge DLL not found: $Dll. Build it first: cmake --build build --config Release"
    }
    $Dll = Get-NormalizedPath (Resolve-Path -LiteralPath $Dll).ProviderPath
    $problems = @(Test-BridgeDll $Dll)
    if ($problems.Count -gt 0) { throw "$Dll cannot be packaged: $($problems -join '; ')" }
    if (-not (Test-Path -LiteralPath $DrsHelper -PathType Leaf)) {
        throw "driver-profile helper not found: $DrsHelper. Build it first: cmake --build build --config Release"
    }
    $DrsHelper = Get-NormalizedPath (Resolve-Path -LiteralPath $DrsHelper).ProviderPath
    $problems = @(Test-DrsHelperExe $DrsHelper)
    if ($problems.Count -gt 0) { throw "$DrsHelper cannot be packaged: $($problems -join '; ')" }

    if (-not $Version) {
        $cmake = [System.IO.File]::ReadAllText((Join-Path $repo 'CMakeLists.txt'))
        $m = [regex]::Match($cmake, 'project\s*\(\s*\S+\s+VERSION\s+([0-9][0-9.]*)')
        if (-not $m.Success) { throw 'no project VERSION in CMakeLists.txt; pass -Version' }
        $Version = $m.Groups[1].Value
    }
    if ($Version -notmatch '^[0-9A-Za-z.\-]+$') { throw "unusable -Version '$Version'" }

    $commit = 'unknown'
    $git = Get-Command git -ErrorAction SilentlyContinue
    if ($git) {
        $eap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $head = & git -C $repo rev-parse --short HEAD 2>$null
            if ($LASTEXITCODE -eq 0 -and $head) {
                $commit = "$head".Trim()
                $dirty = @(& git -C $repo status --porcelain --untracked-files=no 2>$null)
                if ($dirty.Count -gt 0) { $commit += ' (with uncommitted changes)' }
            }
        } finally {
            $ErrorActionPreference = $eap
        }
    }

    $OutDir = [System.IO.Path]::GetFullPath($OutDir)
    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
    $name = "ac-dlssg-$Version"
    $pkg = Join-Path $OutDir $name
    $zip = "$pkg.zip"
    if (Test-Path -LiteralPath $pkg) { Remove-Item -LiteralPath $pkg -Recurse -Force }
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
    $filesDir = Join-Path $pkg 'files'
    $scripts = Join-Path $pkg 'scripts'
    $toolsDir = Join-Path $pkg 'tools'
    $docsDir = Join-Path $pkg 'docs'
    foreach ($d in @($filesDir, $scripts, $toolsDir, $docsDir)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }

    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'package\install.bat') -Destination (Join-Path $pkg 'install.bat')
    Copy-Item -LiteralPath $Dll -Destination (Join-Path $filesDir 'ac-dlssg.dll')
    foreach ($f in @('install.ps1', 'uninstall.ps1')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot "package\$f") -Destination (Join-Path $scripts $f)
    }
    foreach ($f in @('collect-logs.ps1', 'dev-common.ps1', 'dev-install.ps1', 'dev-uninstall.ps1', 'fetch-deps.ps1', 'collect-sysinfo.ps1')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $f) -Destination (Join-Path $scripts $f)
    }
    foreach ($f in @('uninstall.bat', 'collect-logs.bat')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot "package\$f") -Destination (Join-Path $toolsDir $f)
    }
    # The uninstaller and the log collector for <game>\ac-dlssg; scripts\install.ps1
    # passes files\ac-dlssg to dev-install.ps1 as -Tools.
    $gameTools = Join-Path $filesDir $script:AcdbDataDirName
    $gameScripts = Join-Path $gameTools $script:AcdbToolsScriptsDirName
    New-Item -ItemType Directory -Force -Path $gameScripts | Out-Null
    foreach ($f in @('uninstall.bat', 'collect-logs.bat')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot "package\installed\$f") -Destination (Join-Path $gameTools $f)
    }
    Copy-Item -LiteralPath $DrsHelper -Destination (Join-Path $gameTools $script:AcdbDrsHelperName)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'package\uninstall.ps1') -Destination (Join-Path $gameScripts 'uninstall.ps1')
    foreach ($f in @('dev-uninstall.ps1', 'dev-common.ps1', 'collect-logs.ps1', 'collect-sysinfo.ps1')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $f) -Destination (Join-Path $gameScripts $f)
    }
    # The list of those files with their SHA-256, paths relative to the game
    # folder, as the manifest names them: the uninstaller in the game folder
    # removes its own files by it when the manifest records none.
    $toolList = @(Get-ChildItem -LiteralPath $gameTools -File -Recurse | Sort-Object FullName | ForEach-Object {
            [ordered]@{ path = "$($script:AcdbDataDirName)\$($_.FullName.Substring($gameTools.Length + 1))"; sha256 = (Get-Sha256OfFile $_.FullName) }
        })
    Write-Utf8NoBom (Join-Path $gameScripts $script:AcdbToolsListName) ([ordered]@{ files = $toolList } | ConvertTo-Json -Depth 4)
    # The CSP Lua app; scripts\install.ps1 passes files\apps\lua\AcDlssg to dev-install.ps1.
    $luaSource = Join-Path $repo 'apps\lua\AcDlssg'
    if (-not (Test-Path -LiteralPath (Join-Path $luaSource 'manifest.ini') -PathType Leaf)) { throw "the CSP Lua app is missing: $luaSource" }
    $luaTarget = Join-Path $filesDir 'apps\lua\AcDlssg'
    New-Item -ItemType Directory -Force -Path $luaTarget | Out-Null
    Copy-Item -Path (Join-Path $luaSource '*') -Destination $luaTarget -Recurse

    $dllHash = Get-Sha256OfFile $Dll
    $drsHash = Get-Sha256OfFile $DrsHelper
    $readme = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'package\README-test.txt'), $script:Utf8NoBom)
    $readme = $readme.Replace('{VERSION}', $Version).Replace('{COMMIT}', $commit).Replace('{DLL_SHA256}', $dllHash).
        Replace('{DRS_SHA256}', $drsHash).
        Replace('{DATE}', [DateTime]::UtcNow.ToString('yyyy-MM-dd HH:mm') + ' UTC')
    $readme = ($readme -replace "`r?`n", "`r`n")
    [System.IO.File]::WriteAllText((Join-Path $docsDir 'README-test.txt'), (Remove-PatreonLinks $readme), (New-Object System.Text.UTF8Encoding($true)))
    # The license, its exceptions, the third-party notices and both READMEs.
    # The Markdown files lose their Patreon links (the text stays), since the
    # zip is also uploaded to Nexus Mods, which does not allow links to paid
    # early-access builds such as the CSP previews.
    foreach ($f in $script:PackageDocs) {
        $from = Join-Path $repo $f
        if (-not (Test-Path -LiteralPath $from -PathType Leaf)) { throw "$from is missing; the package must carry it" }
        $to = Join-Path $docsDir (Split-Path -Leaf $f)
        if ($f -like '*.md') {
            $text = [System.IO.File]::ReadAllText($from, $script:Utf8NoBom)
            [System.IO.File]::WriteAllText($to, (Remove-PatreonLinks $text), $script:Utf8NoBom)
        } else {
            Copy-Item -LiteralPath $from -Destination $to
        }
    }
    $withPatreon = @(Get-ChildItem -LiteralPath $docsDir -File | Where-Object { [System.IO.File]::ReadAllText($_.FullName) -match '(?i)patreon\.com' } | ForEach-Object { $_.Name })
    if ($withPatreon.Count -gt 0) { throw "docs\ still links to Patreon: $($withPatreon -join ', ')" }

    # The root holds only install.bat and the four folders; docs\ holds its files.
    $rootFiles = @(Get-ChildItem -LiteralPath $pkg -File -Force | ForEach-Object { $_.Name })
    if (($rootFiles -join '|') -ne 'install.bat') { throw "the package root would hold more than install.bat: $($rootFiles -join ', ')" }
    $rootDirs = @(Get-ChildItem -LiteralPath $pkg -Directory -Force | ForEach-Object { $_.Name } | Sort-Object)
    if (($rootDirs -join '|') -ne 'docs|files|scripts|tools') { throw "the package root would hold other folders than docs, files, scripts, tools: $($rootDirs -join ', ')" }
    $missingDocs = @(@($script:PackageDocs) + 'README-test.txt' | Where-Object { -not (Test-Path -LiteralPath (Join-Path $docsDir (Split-Path -Leaf $_)) -PathType Leaf) })
    if ($missingDocs.Count -gt 0) { throw "docs\ lacks $($missingDocs -join ', ')" }

    # Project rule: no NVIDIA, dlssg_for_sm86 or MFG-Unlocker file is ever
    # re-hosted (Test-RehostedFile in dev-common.ps1).
    $files = @(Get-ChildItem -LiteralPath $pkg -Recurse -File)
    $bad = @($files | Where-Object { Test-RehostedFile $_.FullName.Substring($pkg.Length + 1) })
    if ($bad.Count -gt 0) { throw "the package would hold files it must not: $(($bad | ForEach-Object { $_.FullName }) -join ', ')" }

    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory($pkg, $zip, [System.IO.Compression.CompressionLevel]::Optimal, $true)

    Write-Host "make-test-package: $pkg"
    foreach ($f in $files | Sort-Object FullName) {
        Write-Host ('  {0,-40} {1,10:N0} bytes' -f $f.FullName.Substring($pkg.Length + 1), $f.Length)
    }
    Write-Host "  ac-dlssg.dll SHA-256 $dllHash, version $Version, commit $commit"
    Write-Host "  $($script:AcdbDrsHelperName) SHA-256 $drsHash"
    Write-Host "make-test-package: $zip ($('{0:N0}' -f (Get-Item -LiteralPath $zip).Length) bytes)"
    exit 0
} catch {
    Write-Host "make-test-package: FAILED: $($_.Exception.Message)"
    exit 1
}
