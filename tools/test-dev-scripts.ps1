<#
.SYNOPSIS
  Tests dev-install.ps1 and dev-uninstall.ps1 against throw-away fake game folders.

.DESCRIPTION
  Every case builds its own fake Assetto Corsa folder under -FakeRoot (a dummy
  acs.exe, a fake ReShade dxgi.dll, ReShade.ini fixtures and a hand-made x64 PE
  file that stands in for ac-dlssg.dll), runs the scripts in a child Windows
  PowerShell and checks the resulting bytes. The standalone cases (SA*) use
  fake game folders without a dxgi.dll, or with a foreign one, and one of
  them denies the current user writing into the fake game folder to check
  the elevated-PowerShell hint.

  The scripts are never pointed at a real game folder: every run passes
  -GameDir, and the runner refuses any -GameDir outside -FakeRoot.

  The Streamline runtime installed by every case is the real, NVIDIA-signed
  one from -StreamlineDir (default: deps\streamline-2.14.1\bin\x64, staged by
  fetch-deps.ps1). Copies of it under -FakeRoot stand in for a newer build
  (another signed DLL under one of the names), a tampered DLL (one byte
  changed) and an unsigned one (certificate table removed).

  The fake dxgi.dll is a resource-only DLL whose version resource ProductName
  is "ReShade". It is built once with the Windows SDK's rc.exe and MSVC's
  link.exe, which the project's build needs anyway.

  TEMP and TMP point into -FakeRoot for this process and its children, so
  PowerShell, rc.exe and link.exe leave nothing in the user's temp folder.

  -FakeRoot (default: build\dev-scripts-test) is deleted and re-created on
  every run, and deleted again after a passing run unless -Keep is given. It is
  only deleted when it holds the marker file this script writes, so a folder
  that was not created by this script is never removed.

  One case reads collect-sysinfo.ps1 without running it: the wording of its
  HAGS section, and that it contains no command that changes the system.

  The SP cases run the test package's install.ps1 and uninstall.ps1 with the
  dlssg_for_sm86 step (spec 10). They never download: the spoof files are
  local fixtures under -FakeRoot (-SpoofSourceDir) with their own pins
  (-SpoofPins), and the GPU is injected with -GpuDeviceIds, because the PC
  that runs the tests may well have an RTX 30. The runner refuses to start
  the package install.ps1 without -NoSpoof or -SpoofSourceDir.
  LOCALAPPDATA also points into -FakeRoot, so that the uninstaller's
  %LOCALAPPDATA%\DlssgSm86 is a fake one too.

  The MP cases do the same for MFG-Unlocker on RTX 40: the release zip is a
  local stand-in under -FakeRoot (-MfgSourceDir) that holds a fake
  MFGUnlocker.dll exporting MfgUnlockSingleModuleQuery, with its own pins
  (-MfgPins); nothing of the real MFG-Unlocker is downloaded or run. The
  runner refuses to start the package install.ps1 without -NoMfgUnlocker or
  -MfgSourceDir. MFG-Unlocker's logs go to %TEMP%, which is the fake one.

  The DR cases cover NVIDIA Smooth Motion: the package install turns it off
  for Assetto Corsa on RTX 40 and 50 with the driver-profile helper, and the
  uninstall restores it. The helper is always a stand-in there, a .ps1 that
  is never elevated and never touches NVAPI (-DrsHelper; its driver settings
  are a JSON file next to it). Every other package install gets
  -KeepSmoothMotion, so that it never runs a helper, and the runner refuses
  an uninstall whose manifest records a driver profile change without
  -DrsHelper.

  -Case runs only the named cases (their ids, such as SA1 or LA2; wildcards
  allowed); the fixtures are built as always.

  Exits 0 when every check passes, 1 otherwise.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-dev-scripts.ps1
#>
param(
    [string]$FakeRoot,
    [string]$StreamlineDir,
    [string[]]$Case = @(),
    [switch]$Keep
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
# "powershell -File" passes "-Case A,B" as one string.
$Case = @($Case | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })

$tools = $PSScriptRoot
$installScript = Join-Path $tools 'dev-install.ps1'
$uninstallScript = Join-Path $tools 'dev-uninstall.ps1'
$commonScript = Join-Path $tools 'dev-common.ps1'
$packageScript = Join-Path $tools 'make-test-package.ps1'

foreach ($f in @($installScript, $uninstallScript, $commonScript)) {
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) {
        Write-Host "test-dev-scripts: missing $f"
        exit 1
    }
}
. $commonScript

if (-not $FakeRoot) { $FakeRoot = Join-Path $tools '..\build\dev-scripts-test' }
$FakeRoot = [IO.Path]::GetFullPath($FakeRoot).TrimEnd('\')
$markerName = '.acdb-dev-scripts-test-root'

function Remove-FakeRoot {
    if (-not (Test-Path -LiteralPath $FakeRoot)) { return $true }
    if (-not (Test-Path -LiteralPath (Join-Path $FakeRoot $markerName) -PathType Leaf)) {
        Write-Host "test-dev-scripts: $FakeRoot exists but has no $markerName marker; refusing to delete it"
        return $false
    }
    Remove-Item -LiteralPath $FakeRoot -Recurse -Force
    return $true
}

# All test cases would fail against a running game, and the runner never
# stops a process it did not start.
$realGame = @(Get-Process -Name acs -ErrorAction SilentlyContinue)
if ($realGame.Count -gt 0) {
    Write-Host "test-dev-scripts: acs.exe is running (pid $(($realGame | ForEach-Object { $_.Id }) -join ', ')); close it first"
    exit 1
}

if (-not (Remove-FakeRoot)) { exit 1 }
New-Item -ItemType Directory -Path $FakeRoot | Out-Null
[IO.File]::WriteAllText((Join-Path $FakeRoot $markerName), 'created by tools\test-dev-scripts.ps1')

$tempDir = Join-Path $FakeRoot 'tmp'
New-Item -ItemType Directory -Path $tempDir | Out-Null
$env:TEMP = $tempDir
$env:TMP = $tempDir
# uninstall.ps1 -RemoveData deletes %LOCALAPPDATA%\DlssgSm86; the children
# get a fake LOCALAPPDATA so that the real one is never touched.
$fakeLocalAppData = Join-Path $FakeRoot 'localappdata'
New-Item -ItemType Directory -Path $fakeLocalAppData | Out-Null
$env:LOCALAPPDATA = $fakeLocalAppData

# The child processes inherit this; only the env-override cases set it.
Remove-Item Env:\RESHADE_BASE_PATH_OVERRIDE -ErrorAction SilentlyContinue

$script:passed = 0
$script:failed = 0
$script:failedNames = New-Object System.Collections.Generic.List[string]
$script:currentCase = ''
$utf8 = New-Object System.Text.UTF8Encoding($false)
$ourDll = 'ac-dlssg.dll'

function Check([bool]$Condition, [string]$Name) {
    if ($Condition) {
        $script:passed++
        Write-Host "    ok    $Name"
    } else {
        $script:failed++
        $script:failedNames.Add("$($script:currentCase): $Name")
        Write-Host "    FAIL  $Name"
    }
}

# Runs one case; an unexpected error fails that case and the run goes on.
function Invoke-Case([string]$Name, [scriptblock]$Body) {
    # -Case: only the cases whose id (the text before the colon) is listed.
    if ($Case.Count -and -not ($Case | Where-Object { $Name -like "$($_):*" })) { return }
    $script:currentCase = $Name
    Write-Host ''
    Write-Host "== $Name"
    try {
        & $Body
    } catch {
        Check $false "no unexpected error ($($_.Exception.Message) at line $($_.InvocationInfo.ScriptLineNumber))"
    } finally {
        Remove-Item Env:\RESHADE_BASE_PATH_OVERRIDE -ErrorAction SilentlyContinue
    }
}

# A drive letter that no drive and no PowerShell drive uses, from Z: down
# to D:, or $null: a path on it stands for a drive that no longer exists.
function Get-FreeDriveLetter {
    $used = @([IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() }) +
        @(Get-PSDrive | ForEach-Object { $_.Name.ToUpperInvariant() })
    foreach ($c in [char[]]'ZYXWVUTSRQPONMLKJIHGFED') {
        if ($used -notcontains [string]$c) { return [string]$c }
    }
    return $null
}

function Test-UnderFakeRoot([string]$Path) {
    if (-not $Path) { return $false }
    $full = [IO.Path]::GetFullPath($Path)
    return $full.StartsWith($FakeRoot + '\', [StringComparison]::OrdinalIgnoreCase)
}

# Safety net for the package scripts: install.ps1 (and install.bat) download
# dlssg_for_sm86 on an RTX 30, and install and uninstall start again with
# administrator rights (a UAC prompt) when the game folder is not writable.
function Assert-PackageArguments([string]$Script, [string[]]$Arguments) {
    $leaf = Split-Path -Leaf $Script
    # -FailDownloads makes every download fail at once, as without a network.
    $noDownload = $Arguments -contains '-FailDownloads'
    if (@('install.ps1', 'install.bat') -contains $leaf -and $Arguments -notcontains '-NoSpoof' -and $Arguments -notcontains '-SpoofSourceDir' -and
        -not $noDownload) {
        throw "refusing to run $Script without -NoSpoof or -SpoofSourceDir; it could download dlssg_for_sm86"
    }
    if (@('install.ps1', 'install.bat') -contains $leaf -and $Arguments -notcontains '-NoMfgUnlocker' -and $Arguments -notcontains '-MfgSourceDir' -and
        -not $noDownload) {
        throw "refusing to run $Script without -NoMfgUnlocker or -MfgSourceDir; it could download MFG-Unlocker"
    }
    # Without -StreamlineDir the install gets Streamline with fetch-deps.ps1:
    # only with the stand-in for the download staged in <package>\files\deps.
    if (@('install.ps1', 'install.bat') -contains $leaf -and $Arguments -notcontains '-StreamlineDir' -and -not $noDownload) {
        $pkgRoot = Split-Path -Parent $Script
        if ($leaf -eq 'install.ps1') { $pkgRoot = Split-Path -Parent $pkgRoot }
        if (-not (Test-Path -LiteralPath (Join-Path $pkgRoot 'files\deps\streamline-2.14.1.sha256') -PathType Leaf)) {
            throw "refusing to run $Script without -StreamlineDir or a staged files\deps\streamline-2.14.1; it could download Streamline"
        }
    }
    # -FakeElevation (uninstall.ps1 only) starts the second run without UAC.
    if (@('install.ps1', 'install.bat', 'uninstall.ps1', 'uninstall.bat') -contains $leaf -and $Arguments -notcontains '-NoElevate' -and
        $Arguments -notcontains '-FakeElevation') {
        throw "refusing to run $Script without -NoElevate; it could ask Windows for administrator rights"
    }
    # On an RTX 40 or 50 the install changes the NVIDIA driver profile with
    # the driver-profile helper: only with its stand-in, or not at all.
    if (@('install.ps1', 'install.bat') -contains $leaf -and $Arguments -notcontains '-KeepSmoothMotion' -and
        $Arguments -notcontains '-DrsHelper') {
        throw "refusing to run $Script without -KeepSmoothMotion or -DrsHelper; it could change the NVIDIA driver profile"
    }
    # The uninstall of an install that changed it restores it with the helper:
    # only with the stand-in.
    if (@('uninstall.ps1', 'uninstall.bat', 'dev-uninstall.ps1') -contains $leaf -and $Arguments -notcontains '-DrsHelper') {
        $i = [array]::IndexOf($Arguments, '-GameDir')
        $game = if ($i -ge 0 -and $i + 1 -lt $Arguments.Count) { $Arguments[$i + 1] } else { Split-Path -Parent (Split-Path -Parent $Script) }
        $manifest = Join-Path $game 'ac-dlssg\install\dev-manifest.json'
        if ((Test-Path -LiteralPath $manifest -PathType Leaf) -and (Get-ManifestDriverProfile (Read-Manifest $manifest))) {
            throw "refusing to run $Script without -DrsHelper; the manifest records a driver profile change, which the real helper would restore"
        }
    }
}

# The package installs that do not test the Smooth Motion step skip it.
function Add-KeepSmoothMotion([string]$Script, [string[]]$Arguments) {
    if (@('install.ps1', 'install.bat') -contains (Split-Path -Leaf $Script) -and $Arguments -notcontains '-KeepSmoothMotion' -and
        $Arguments -notcontains '-DrsHelper') {
        return @($Arguments) + '-KeepSmoothMotion'
    }
    return @($Arguments)
}

function Invoke-Tool([string]$Script, [string[]]$Arguments) {
    # Safety net: without -GameDir the scripts would find the real game. The
    # folder picker's runs (install.ps1 only) have none: their -SteamPath
    # points into the fake root instead, so that no Steam library outside it
    # is searched, and their stand-in picker answers fake folders.
    $i = [array]::IndexOf($Arguments, '-GameDir')
    $s = [array]::IndexOf($Arguments, '-SteamPath')
    $pickerRun = (Split-Path -Leaf $Script) -eq 'install.ps1' -and $i -lt 0 -and $s -ge 0 -and $s + 1 -lt $Arguments.Count -and
        (Test-UnderFakeRoot $Arguments[$s + 1])
    if (-not $pickerRun -and ($i -lt 0 -or $i + 1 -ge $Arguments.Count -or -not (Test-UnderFakeRoot $Arguments[$i + 1]))) {
        throw "refusing to run $Script without a -GameDir under $FakeRoot"
    }
    $Arguments = Add-KeepSmoothMotion $Script $Arguments
    Assert-PackageArguments $Script $Arguments
    $eap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = @(& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Script @Arguments 2>&1 |
                ForEach-Object { "$_" })
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $eap
    }
    foreach ($line in $output) { Write-Host "      | $line" }
    return [pscustomobject]@{ Code = $code; Text = ($output -join "`n") }
}

# -Sl '' leaves -StreamlineDir to the script's default; -Mode '' leaves -Mode
# to the script's default (Auto); -Lua '' leaves -LuaApp to the script's
# default (the repository's apps\lua\AcDlssg).
function Install([string]$Game, [string]$Dll, [switch]$Force, [string]$Sl = $slReal, [string]$Mode = '',
    [string]$Lua = '') {
    $a = @('-GameDir', $Game)
    if ($Dll) { $a += @('-Dll', $Dll) }
    if ($Sl) { $a += @('-StreamlineDir', $Sl) }
    if ($Mode) { $a += @('-Mode', $Mode) }
    if ($Lua) { $a += @('-LuaApp', $Lua) }
    if ($Force) { $a += '-Force' }
    return Invoke-Tool $installScript $a
}

function Uninstall([string]$Game, [switch]$RemoveData, [switch]$Force) {
    $a = @('-GameDir', $Game)
    if ($RemoveData) { $a += '-RemoveData' }
    if ($Force) { $a += '-Force' }
    return Invoke-Tool $uninstallScript $a
}

function Get-Utf8Bytes([string]$Text) { return , $utf8.GetBytes($Text) }

function Join-Bytes([object[]]$Parts) {
    $list = New-Object System.Collections.Generic.List[byte]
    foreach ($p in $Parts) { $list.AddRange([byte[]]$p) }
    return , $list.ToArray()
}

function Write-Bytes([string]$Path, [byte[]]$Bytes) {
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllBytes($Path, $Bytes)
}

function Write-Text([string]$Path, [string]$Text) { Write-Bytes $Path (Get-Utf8Bytes $Text) }

function Read-Bytes([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return , [byte[]]@() }
    return , [IO.File]::ReadAllBytes($Path)
}

function Test-SameBytes([byte[]]$A, [byte[]]$B) {
    return [Convert]::ToBase64String($A) -eq [Convert]::ToBase64String($B)
}

function Get-Sha([string]$Path) {
    return (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash.ToLowerInvariant()
}

function Test-Refused($Result) { return $Result.Code -ne 0 -and $Result.Text -match 'REFUSED:' }

# A structurally valid PE32+ DLL header with an export table, and optionally
# import and delay-import directories that name DLLs. It is never loaded; it
# only has to satisfy the install script's header, export and import checks.
function New-FakePeDll([string]$Path, [string[]]$Exports, [uint16]$Machine = 0x8664, [string]$Salt = '',
    [string[]]$Imports = @(), [string[]]$DelayImports = @(), [switch]$Exe) {
    $names = @($Exports | Sort-Object)
    $n = $names.Count
    $secRva = 0x1000
    $dirSize = 40
    $funcOff = $dirSize
    $namePtrOff = $funcOff + 4 * $n
    $ordOff = $namePtrOff + 4 * $n
    $strOff = $ordOff + 2 * $n
    $strings = New-Object System.Collections.Generic.List[byte]
    $dllNameRva = $secRva + $strOff
    $strings.AddRange([Text.Encoding]::ASCII.GetBytes("ac-dlssg.dll$Salt")); $strings.Add(0)
    $nameRvas = @()
    foreach ($name in $names) {
        $nameRvas += $secRva + $strOff + $strings.Count
        $strings.AddRange([Text.Encoding]::ASCII.GetBytes($name)); $strings.Add(0)
    }
    $importNameRvas = @()
    foreach ($name in @($Imports) + @($DelayImports)) {
        $importNameRvas += $secRva + $strOff + $strings.Count
        $strings.AddRange([Text.Encoding]::ASCII.GetBytes($name)); $strings.Add(0)
    }
    # Import descriptors (20 bytes) and delay-import descriptors (32 bytes),
    # each list ended by a zero entry, after the strings.
    $impOff = [int]([Math]::Ceiling(($strOff + $strings.Count) / 8.0) * 8)
    $delayOff = $impOff + 20 * (@($Imports).Count + 1)
    $secSize = $delayOff + 32 * (@($DelayImports).Count + 1)
    $rawSize = [int]([Math]::Ceiling($secSize / 512.0) * 512)
    if ($rawSize -eq 0) { $rawSize = 512 }
    $b = New-Object byte[] (0x200 + $rawSize)
    $put16 = { param($o, $v) [BitConverter]::GetBytes([uint16]$v).CopyTo($b, $o) }
    $put32 = { param($o, $v) [BitConverter]::GetBytes([uint32]$v).CopyTo($b, $o) }
    $put64 = { param($o, $v) [BitConverter]::GetBytes([uint64]$v).CopyTo($b, $o) }
    $b[0] = 0x4D; $b[1] = 0x5A
    & $put32 0x3C 0x80
    $b[0x80] = 0x50; $b[0x81] = 0x45
    $coff = 0x84
    & $put16 ($coff + 0) $Machine
    & $put16 ($coff + 2) 1
    & $put16 ($coff + 16) 0xF0
    # Characteristics: an executable image, large-address aware, and with
    # -Exe not a DLL.
    & $put16 ($coff + 18) $(if ($Exe) { 0x0022 } else { 0x2022 })
    $opt = $coff + 20
    & $put16 ($opt + 0) 0x20B
    & $put64 ($opt + 24) 0x180000000
    & $put32 ($opt + 32) 0x1000
    & $put32 ($opt + 36) 0x200
    & $put32 ($opt + 56) (0x1000 + [int]([Math]::Ceiling($secSize / 4096.0) * 4096))
    & $put32 ($opt + 60) 0x200
    & $put16 ($opt + 68) 2
    & $put32 ($opt + 108) 16
    & $put32 ($opt + 112) $secRva
    & $put32 ($opt + 116) $secSize
    $sec = $opt + 0xF0
    [Text.Encoding]::ASCII.GetBytes('.edata').CopyTo($b, $sec)
    & $put32 ($sec + 8) $secSize
    & $put32 ($sec + 12) $secRva
    & $put32 ($sec + 16) $rawSize
    & $put32 ($sec + 20) 0x200
    & $put32 ($sec + 36) 0x40000040
    $d = 0x200
    & $put32 ($d + 12) $dllNameRva
    & $put32 ($d + 16) 1
    & $put32 ($d + 20) $n
    & $put32 ($d + 24) $n
    & $put32 ($d + 28) ($secRva + $funcOff)
    & $put32 ($d + 32) ($secRva + $namePtrOff)
    & $put32 ($d + 36) ($secRva + $ordOff)
    for ($i = 0; $i -lt $n; $i++) {
        & $put32 ($d + $funcOff + 4 * $i) $secRva
        & $put32 ($d + $namePtrOff + 4 * $i) $nameRvas[$i]
        & $put16 ($d + $ordOff + 2 * $i) $i
    }
    $strings.ToArray().CopyTo($b, $d + $strOff)
    $k = 0
    if (@($Imports).Count -gt 0) {
        & $put32 ($opt + 120) ($secRva + $impOff)
        & $put32 ($opt + 124) (20 * (@($Imports).Count + 1))
        for ($i = 0; $i -lt @($Imports).Count; $i++) {
            & $put32 ($d + $impOff + 20 * $i + 12) $importNameRvas[$k]
            $k++
        }
    }
    if (@($DelayImports).Count -gt 0) {
        & $put32 ($opt + 112 + 8 * 13) ($secRva + $delayOff)
        & $put32 ($opt + 116 + 8 * 13) (32 * (@($DelayImports).Count + 1))
        for ($i = 0; $i -lt @($DelayImports).Count; $i++) {
            & $put32 ($d + $delayOff + 32 * $i) 1  # Attributes: RVA-based
            & $put32 ($d + $delayOff + 32 * $i + 4) $importNameRvas[$k]
            $k++
        }
    }
    Write-Bytes $Path $b
}

# The Windows SDK's x64 rc.exe and MSVC's x64 link.exe, or $null.
function Find-ResourceTools {
    $kits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
    $rc = Get-ChildItem -Path $kits -Filter rc.exe -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match '\\x64\\rc\.exe$' } | Sort-Object FullName -Descending | Select-Object -First 1
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    $link = $null
    if (Test-Path -LiteralPath $vswhere) {
        $link = & $vswhere -latest -products * -find 'VC\Tools\MSVC\**\bin\Hostx64\x64\link.exe' | Select-Object -First 1
    }
    Write-Host "    rc.exe: $(if ($rc) { $rc.FullName } else { 'not found' })"
    Write-Host "    link.exe: $(if ($link) { $link } else { 'not found' })"
    if (-not $rc -or -not $link) { return $null }
    return [pscustomobject]@{ Rc = $rc.FullName; Link = $link }
}

# Resource-only DLL with the given ProductName. Returns the path, or $null
# when rc.exe or link.exe fails.
function New-VersionResourceDll($ToolPaths, [string]$OutPath, [string]$ProductName) {
    $rc = $ToolPaths.Rc
    $link = $ToolPaths.Link
    $work = Join-Path (Split-Path -Parent $OutPath) 'obj'
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    $rcFile = Join-Path $work 'version.rc'
    $resFile = Join-Path $work 'version.res'
    Write-Text $rcFile ((@'
1 VERSIONINFO
FILEVERSION 6,8,0,2155
PRODUCTVERSION 6,8,0,2155
FILEOS 0x40004
FILETYPE 0x2
BEGIN
  BLOCK "StringFileInfo"
  BEGIN
    BLOCK "040904b0"
    BEGIN
      VALUE "ProductName", "@PRODUCT@"
      VALUE "ProductVersion", "6.8.0.2155"
      VALUE "FileVersion", "6.8.0.2155"
      VALUE "FileDescription", "Fake dxgi.dll for the ac-dlssg dev script tests"
    END
  END
  BLOCK "VarFileInfo"
  BEGIN
    VALUE "Translation", 0x409, 1200
  END
END
'@ -replace "`r?`n", "`r`n") -replace '@PRODUCT@', $ProductName)
    $eap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $rc /nologo /fo $resFile $rcFile 2>&1
        if ($LASTEXITCODE -ne 0) { Write-Host "    rc.exe failed: $out"; return $null }
        $out = & $link /NOLOGO /DLL /NOENTRY /NODEFAULTLIB /MACHINE:X64 "/OUT:$OutPath" $resFile 2>&1
        if ($LASTEXITCODE -ne 0) { Write-Host "    link.exe failed: $out"; return $null }
    } finally {
        $ErrorActionPreference = $eap
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ((Get-Item -LiteralPath $OutPath).VersionInfo.ProductName -ne $ProductName) { return $null }
    return $OutPath
}

$goodExports = @('CreateDXGIFactory', 'CreateDXGIFactory1', 'CreateDXGIFactory2', 'DXGIGetDebugInterface1',
    'DXGIDeclareAdapterRemovalSupport')

$fakeBuild = Join-Path $FakeRoot 'fake build'
$dllV1 = Join-Path $fakeBuild 'Release\ac-dlssg.dll'
$dllV2 = Join-Path $fakeBuild 'v2\ac-dlssg.dll'
New-FakePeDll $dllV1 $goodExports
New-FakePeDll $dllV2 $goodExports -Salt '-v2'
# The driver-profile helper the package ships: an x64 program that imports
# only KERNEL32.dll. It is never run; the DR cases run a .ps1 stand-in.
$drsFakeExe = Join-Path $fakeBuild 'Release\ac-dlssg-drs.exe'
New-FakePeDll $drsFakeExe @() -Salt '-drs' -Imports @('KERNEL32.dll') -Exe

if (-not $StreamlineDir) { $StreamlineDir = Join-Path $tools '..\deps\streamline-2.14.1\bin\x64' }
$slReal = Get-NormalizedPath $StreamlineDir
$slProblems = @(foreach ($n in $script:AcdbSlDlls) {
        $p = Join-Path $slReal $n
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { "$n is missing" } else { $x = Get-NvidiaSignatureProblem $p; if ($x) { "$n`: $x" } }
    })
if ($slProblems.Count -gt 0) {
    Write-Host "test-dev-scripts: FAILED, $slReal does not hold the signed Streamline runtime ($($slProblems -join '; ')). Stage it with tools\fetch-deps.ps1."
    exit 1
}
$slRealFiles = @(Get-ChildItem -LiteralPath $slReal -File | Where-Object { $script:AcdbSlDlls -contains $_.Name -or $_.Name -like '*license*' } |
        ForEach-Object { $_.Name } | Sort-Object)
$slLicense = @($slRealFiles | Where-Object { $_ -like '*license*' })[0]

function New-SlVariant([string]$Name) {
    $dir = Join-Path $FakeRoot "streamline\$Name"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    foreach ($f in $slRealFiles) { Copy-Item -LiteralPath (Join-Path $slReal $f) -Destination $dir }
    return $dir
}

# Drops the Authenticode certificate table of a PE32+ file: its data
# directory entry (index 4) holds a file offset, and the table ends the file.
function Remove-PeSignature([string]$Path) {
    $b = [IO.File]::ReadAllBytes($Path)
    $opt = [BitConverter]::ToInt32($b, 0x3C) + 24
    if ([BitConverter]::ToUInt16($b, $opt) -ne 0x20B) { throw "$Path is not PE32+" }
    $entry = $opt + 112 + 8 * 4
    $offset = [BitConverter]::ToInt32($b, $entry)
    if ($offset -le 0) { throw "$Path has no certificate table" }
    for ($i = 0; $i -lt 8; $i++) { $b[$entry + $i] = 0 }
    $out = New-Object byte[] $offset
    [Array]::Copy($b, $out, $offset)
    [IO.File]::WriteAllBytes($Path, $out)
}

Write-Host 'test-dev-scripts: building the Streamline variants'
# A newer build: another NVIDIA-signed DLL under one name, a changed license.
$slV2 = New-SlVariant 'v2'
Copy-Item -LiteralPath (Join-Path $slReal 'sl.reflex.dll') -Destination (Join-Path $slV2 'sl.pcl.dll') -Force
[IO.File]::AppendAllText((Join-Path $slV2 $slLicense), "changed for the upgrade test`r`n")
$slTampered = New-SlVariant 'tampered'
$tamperedDll = Join-Path $slTampered 'sl.common.dll'
$tb = [IO.File]::ReadAllBytes($tamperedDll)
$tb[0x1000] = $tb[0x1000] -bxor 0xFF
[IO.File]::WriteAllBytes($tamperedDll, $tb)
$slUnsigned = New-SlVariant 'unsigned'
Remove-PeSignature (Join-Path $slUnsigned 'sl.pcl.dll')
$slMissing = New-SlVariant 'missing'
Remove-Item -LiteralPath (Join-Path $slMissing 'sl.interposer.dll')

Write-Host 'test-dev-scripts: building the fake dxgi.dll files'
$resourceTools = Find-ResourceTools
$fakeReShade = $null
$fakeOther = $null
if ($resourceTools) {
    $fakeReShade = New-VersionResourceDll $resourceTools (Join-Path $FakeRoot 'fake reshade\dxgi.dll') 'ReShade'
    $fakeOther = New-VersionResourceDll $resourceTools (Join-Path $FakeRoot 'fake other\dxgi.dll') 'Not ReShade'
}
if (-not $fakeReShade -or -not $fakeOther) {
    Write-Host 'test-dev-scripts: FAILED, cannot build the fake dxgi.dll files (needs the Windows SDK rc.exe and MSVC link.exe)'
    exit 1
}

# A fake game folder with a fake ReShade dxgi.dll, or with no dxgi.dll at all
# (-NoDxgi, a game without ReShade). The space in the name exercises quoting.
function New-FakeGame([string]$Case, [switch]$NoDxgi) {
    $game = Join-Path $FakeRoot "games\$Case\assetto corsa"
    New-Item -ItemType Directory -Path $game -Force | Out-Null
    Write-Text (Join-Path $game 'acs.exe') 'not a real executable'
    if (-not $NoDxgi) { Copy-Item -LiteralPath $fakeReShade -Destination (Join-Path $game 'dxgi.dll') }
    return $game
}

function Get-ManifestPath([string]$Game) { return Join-Path $Game 'ac-dlssg\install\dev-manifest.json' }
function Get-Manifest([string]$Game) { return Read-Manifest (Get-ManifestPath $Game) }

function Test-NoLeftovers([string[]]$Dirs) {
    foreach ($d in $Dirs) {
        if (@(Get-ChildItem -LiteralPath $d -Filter '*.new' -File -ErrorAction SilentlyContinue).Count -gt 0) { return $false }
    }
    return $true
}

function Test-HasBom([byte[]]$B) { return $B.Length -ge 3 -and $B[0] -eq 0xEF -and $B[1] -eq 0xBB -and $B[2] -eq 0xBF }

# A realistic ReShade.ini (CRLF, no BOM, UTF-8 and one raw non-UTF-8 byte)
# with the given [PROXY] lines and look-alike keys in another section.
function Get-RealisticIni([string]$EnableLine, [string]$ProxyLine) {
    $nonAscii = [string][char]0x00FC + [char]0x0436
    $head = "[ADDON]`r`nDisabledAddons=DLSS 5 Bridge 1.4.12@dlss5-bridge.addon64`r`n`r`n" +
    "[GENERAL]`r`n; comment $nonAscii`r`nEffectSearchPaths=.\reshade-shaders\Shaders\**`r`nNoReloadOnInit=0`r`nRaw="
    $tail = "`r`n`r`n[OTHER]`r`nProxyLibrary=must-not-change.dll`r`nEnableProxyLibrary=0`r`n`r`n" +
    "[PROXY]`r`n$EnableLine`r`n$ProxyLine`r`n`r`n[SCREENSHOT]`r`nSavePath=.\`r`n"
    return , (Join-Bytes @((Get-Utf8Bytes $head), [byte[]]@(0xE9), (Get-Utf8Bytes $tail)))
}

$simpleIni = "[PROXY]`r`nEnableProxyLibrary=0`r`nProxyLibrary=`r`n"

# ---------------------------------------------------------------------------
Invoke-Case 'A: realistic ReShade.ini, EnableProxyLibrary=0, CRLF, upgrade, full round trip' {
    $game = New-FakeGame 'A'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-RealisticIni 'EnableProxyLibrary=0' 'ProxyLibrary='
    Write-Bytes $ini $original
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    Check ($r.Text -match 'ReShade: .*dxgi\.dll, version 6\.8\.0\.2155') 'install reports the ReShade version it checked'
    Check ($r.Text -match 'mode: reshade \(auto') 'the default -Mode Auto picks ReShade mode for a ReShade dxgi.dll'
    Check ((Get-Manifest $game).mode -eq 'reshade') 'manifest records mode reshade'
    $expected = Get-RealisticIni 'EnableProxyLibrary=1' "ProxyLibrary=$ourDll"
    Check (Test-SameBytes (Read-Bytes $ini) $expected) 'only the two [PROXY] lines changed, CRLF kept, other bytes identical'
    Check (-not (Test-HasBom (Read-Bytes $ini))) 'no BOM added'
    Check ((Test-Path -LiteralPath (Join-Path $game $ourDll)) -and ((Get-Sha (Join-Path $game $ourDll)) -eq (Get-Sha $dllV1))) 'DLL copied with the same hash'
    Check (Test-NoLeftovers @($game)) 'no .new files left'
    $manifestBytes = Read-Bytes (Get-ManifestPath $game)
    Check ($manifestBytes.Length -gt 0 -and -not (Test-HasBom $manifestBytes)) 'manifest written as UTF-8 without BOM'
    $m = Get-Manifest $game
    Check ($m.state -eq 'installed') 'manifest state is installed'
    Check ($m.reshade.keys.EnableProxyLibrary.present -eq $true -and $m.reshade.keys.EnableProxyLibrary.value -eq '0') 'manifest records EnableProxyLibrary=0'
    Check ($m.reshade.keys.ProxyLibrary.present -eq $true -and $m.reshade.keys.ProxyLibrary.value -eq '') 'manifest records empty ProxyLibrary'
    Check ($m.reshade.iniSha256Before -eq (Get-Sha256OfBytes $original)) 'manifest records the ReShade.ini hash before'
    Check ($m.reshade.iniSha256After -eq (Get-Sha $ini)) 'manifest records the ReShade.ini hash after'
    Check ($m.dll.sha256 -eq (Get-Sha $dllV1)) 'manifest records the DLL hash'
    Check ([IO.Path]::GetFullPath($m.reshade.ini) -eq [IO.Path]::GetFullPath($ini)) 'manifest records which ReShade.ini was edited'
    $cfg = Join-Path $game 'ac-dlssg\ac-dlssg.ini'
    Check ((Test-Path -LiteralPath $cfg) -and -not (Test-HasBom (Read-Bytes $cfg))) 'config written without BOM'
    $cfgText = [IO.File]::ReadAllText($cfg)
    Check ($cfgText -match '(?m)^\[bridge\]\r?$' -and $cfgText -match '(?m)^log_level=debug\r?$' -and $cfgText -match '(?m)^enabled=1\r?$' -and
        $cfgText -match '(?m)^start_with_fg=1\r?$' -and $cfgText -match '(?m)^hotkey=ctrl\+f10\r?$') 'config has [bridge] defaults and log_level=debug'
    Check ($cfgText -notmatch '(?m)^max_frame_latency=') 'config leaves max_frame_latency unset'

    $afterFirst = Read-Bytes $ini
    $r = Install $game $dllV2
    Check ($r.Code -eq 0) 're-install (upgrade) exits 0'
    Check (Test-SameBytes (Read-Bytes $ini) $afterFirst) 're-install leaves ReShade.ini unchanged'
    Check ((Get-Sha (Join-Path $game $ourDll)) -eq (Get-Sha $dllV2)) 're-install replaces the DLL'
    Check (Test-NoLeftovers @($game)) 'no .new files left after the upgrade'
    $m = Get-Manifest $game
    Check ($m.reshade.keys.EnableProxyLibrary.value -eq '0' -and $m.reshade.keys.ProxyLibrary.value -eq '') 're-install keeps the recorded original values'
    Check ($m.reshade.iniSha256Before -eq (Get-Sha256OfBytes $original)) 're-install keeps the recorded original hash'
    Check ($m.dll.sha256 -eq (Get-Sha $dllV2)) 're-install updates the recorded DLL hash'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\install\backup'))) 'the rollback copy of the old build is gone after the upgrade'

    $log = Join-Path $game 'ac-dlssg\logs\bridge.log'
    Write-Text $log "fake log`r`n"
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check ($r.Text -match 'verified: .* does not load ac-dlssg\.dll') 'uninstall reports the re-read check'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'round trip restores a byte-identical ReShade.ini'
    Check (-not (Test-Path -LiteralPath (Join-Path $game $ourDll))) 'uninstall deletes the DLL'
    Check (Test-Path -LiteralPath $log) 'uninstall keeps logs'
    Check (Test-Path -LiteralPath $cfg) 'uninstall keeps the config'
    Check (-not (Test-Path -LiteralPath (Get-ManifestPath $game))) 'uninstall removes the manifest'
}

Invoke-Case 'CY: ReShade mode in a game folder with Cyrillic letters: the upgrade and the uninstall read the manifest back' {
    # The manifest is UTF-8 and records the ReShade.ini path; Windows
    # PowerShell's Get-Content would read it in the ANSI code page.
    $game = New-FakeGame ('CY ' + (-join [char[]](0x0418, 0x0433, 0x0440, 0x0430)))
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-RealisticIni 'EnableProxyLibrary=0' 'ProxyLibrary='
    Write-Bytes $ini $original
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    Check ([IO.Path]::GetFullPath((Get-Manifest $game).reshade.ini) -eq [IO.Path]::GetFullPath($ini)) 'the manifest records the Cyrillic ReShade.ini path'
    $r = Install $game $dllV2
    Check ($r.Code -eq 0 -and $r.Text -match 'this run is an upgrade') 'the upgrade exits 0'
    $r = Uninstall $game
    Check ($r.Code -eq 0 -and (Test-SameBytes (Read-Bytes $ini) $original)) 'the uninstall exits 0 and restores a byte-identical ReShade.ini'
    Check (-not (Test-Path -LiteralPath (Join-Path $game $ourDll))) 'the uninstall deletes the DLL'
}

# ---------------------------------------------------------------------------
function Get-SlDir([string]$Game) { return Join-Path $Game 'ac-dlssg\sl' }

# True when <game>\ac-dlssg\sl holds exactly the Streamline files of $Source.
function Test-SlMatches([string]$Game, [string]$Source) {
    $sl = Get-SlDir $Game
    if (-not (Test-Path -LiteralPath $sl -PathType Container)) { return $false }
    $names = @(Get-ChildItem -LiteralPath $sl -Force | ForEach-Object { $_.Name } | Sort-Object)
    if (($names -join '|') -ne ($slRealFiles -join '|')) { return $false }
    foreach ($n in $names) {
        if ((Get-Sha (Join-Path $sl $n)) -ne (Get-Sha (Join-Path $Source $n))) { return $false }
    }
    return $true
}

# The hash the manifest records for ac-dlssg\sl\<Name>; $null unless there is exactly one record.
function Get-SlRecordedHash($Manifest, [string]$Name) {
    $rec = @($Manifest.streamline.files | Where-Object { $_.path -eq "ac-dlssg\sl\$Name" })
    if ($rec.Count -ne 1) { return $null }
    return [string]$rec[0].sha256
}

Invoke-Case 'SL1: Streamline runtime: fresh install, upgrade, re-run, uninstall' {
    $game = New-FakeGame 'SL1'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-RealisticIni 'EnableProxyLibrary=0' 'ProxyLibrary='
    Write-Bytes $ini $original
    $sl = Get-SlDir $game
    $r = Install $game $dllV1 -Sl ''
    Check ($r.Code -eq 0) 'install with the default -StreamlineDir exits 0'
    Check ($r.Text -match '6 DLLs signed by NVIDIA Corporation') 'install reports the signature check'
    Check (Test-SlMatches $game $slReal) 'ac-dlssg\sl holds the six DLLs and the license files with the same hashes, nothing else'
    $m = Get-Manifest $game
    Check (Test-SamePath $m.streamline.source $slReal) 'manifest records deps\streamline-2.14.1\bin\x64 as the source'
    $bad = @($slRealFiles | Where-Object { (Get-SlRecordedHash $m $_) -ne (Get-Sha (Join-Path $slReal $_)) })
    Check (@($m.streamline.files).Count -eq $slRealFiles.Count -and $bad.Count -eq 0) 'manifest records every Streamline file with its hash'
    $firstSl = $r.Text.IndexOf('copied ac-dlssg\sl\')
    Check ($firstSl -ge 0 -and $firstSl -lt $r.Text.IndexOf("copied $ourDll")) 'Streamline is copied before the bridge DLL'

    $afterFirst = Read-Bytes $ini
    $r = Install $game $dllV2 -Sl $slV2
    Check ($r.Code -eq 0) 'upgrade to a newer Streamline exits 0'
    Check (Test-SlMatches $game $slV2) 'the changed Streamline files are replaced'
    Check ($r.Text -match 'sl\.common\.dll is already this version' -and $r.Text -match 'copied ac-dlssg\\sl\\sl\.pcl\.dll') 'only the changed files are copied'
    Check (Test-SameBytes (Read-Bytes $ini) $afterFirst) 'ReShade.ini unchanged by the upgrade'
    $m = Get-Manifest $game
    Check ((Get-SlRecordedHash $m 'sl.pcl.dll') -eq (Get-Sha (Join-Path $slV2 'sl.pcl.dll')) -and
        (Get-SlRecordedHash $m $slLicense) -eq (Get-Sha (Join-Path $slV2 $slLicense))) 'manifest records the new hashes'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\install\backup'))) 'no backups left after the upgrade'
    Check (Test-NoLeftovers @($game, $sl)) 'no .new files left'
    $r = Install $game $dllV2 -Sl $slV2
    Check ($r.Code -eq 0 -and (Test-SlMatches $game $slV2) -and $r.Text -notmatch 'copied ') 'a re-run copies nothing'

    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    $verified = $r.Text.IndexOf('verified:')
    Check ($verified -ge 0 -and $r.Text.IndexOf("deleted $sl\") -gt $verified) 'the Streamline files are deleted after ReShade.ini is reverted and verified'
    Check (-not (Test-Path -LiteralPath $sl)) 'uninstall removes ac-dlssg\sl'
    Check (-not (Test-Path -LiteralPath (Join-Path $game $ourDll))) 'uninstall deletes the bridge DLL'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'round trip restores a byte-identical ReShade.ini'
}

Invoke-Case 'SL2: Streamline refusals and files changed outside the script' {
    $game = New-FakeGame 'SL2'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes $simpleIni
    Write-Bytes $ini $original
    Check ((Get-AuthenticodeSignature -LiteralPath $tamperedDll).Status -eq 'HashMismatch') 'the tampered fixture fails its signature check'
    Check ((Get-AuthenticodeSignature -LiteralPath (Join-Path $slUnsigned 'sl.pcl.dll')).Status -eq 'NotSigned') 'the unsigned fixture has no signature'
    $r = Install $game $dllV1 -Sl $slTampered
    Check ((Test-Refused $r) -and $r.Text -match 'sl\.common\.dll: signature status HashMismatch') 'install refuses a tampered Streamline DLL'
    $r = Install $game $dllV1 -Sl $slUnsigned
    Check ((Test-Refused $r) -and $r.Text -match 'sl\.pcl\.dll: signature status NotSigned') 'install refuses an unsigned Streamline DLL'
    $r = Install $game $dllV1 -Sl $slMissing
    Check ((Test-Refused $r) -and $r.Text -match 'sl\.interposer\.dll is missing') 'install refuses a missing Streamline DLL'
    $r = Install $game $dllV1 -Sl (Join-Path $FakeRoot 'streamline\none')
    Check ((Test-Refused $r) -and $r.Text -match 'fetch-deps') 'install refuses a missing -StreamlineDir'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'ReShade.ini unchanged'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg'))) 'no data folder created'
    Check (-not (Test-Path -LiteralPath (Join-Path $game $ourDll))) 'no DLL copied'

    Write-Bytes (Join-Path $game 'ac-dlssg\sl\sl.common.dll') (Read-Bytes (Join-Path $slReal 'sl.common.dll'))
    $r = Install $game $dllV1
    Check ((Test-Refused $r) -and $r.Text -match 'sl\.common\.dll exists but there is no') 'install refuses Streamline files without a manifest'
    Remove-Item -LiteralPath (Join-Path $game 'ac-dlssg') -Recurse -Force

    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $common = Join-Path $game 'ac-dlssg\sl\sl.common.dll'
    Copy-Item -LiteralPath $tamperedDll -Destination $common -Force
    $manifestBefore = Read-Bytes (Get-ManifestPath $game)
    $r = Install $game $dllV2 -Sl $slV2
    Check ((Test-Refused $r) -and $r.Text -match 'sl\.common\.dll was changed outside this script' -and
        $r.Text -match (Get-Sha (Join-Path $slReal 'sl.common.dll'))) 'the upgrade refuses a tampered installed DLL and names the recorded hash'
    Check ((Get-Sha $common) -eq (Get-Sha $tamperedDll)) 'the tampered file is untouched'
    Check ((Get-Sha (Join-Path $game 'ac-dlssg\sl\sl.pcl.dll')) -eq (Get-Sha (Join-Path $slReal 'sl.pcl.dll'))) 'no other Streamline file is replaced'
    Check ((Get-Sha (Join-Path $game $ourDll)) -eq (Get-Sha $dllV1)) 'the bridge DLL is not replaced'
    Check (Test-SameBytes (Read-Bytes (Get-ManifestPath $game)) $manifestBefore) 'the manifest is untouched'
    $r = Install $game $dllV2 -Sl $slV2 -Force
    Check ($r.Code -eq 0 -and (Test-SlMatches $game $slV2)) 'with -Force the upgrade replaces it'
    $backups = @(Get-ChildItem -LiteralPath (Join-Path $game 'ac-dlssg\install\backup') -File -ErrorAction SilentlyContinue)
    Check ($backups.Count -eq 1 -and (Get-Sha $backups[0].FullName) -eq (Get-Sha $tamperedDll)) 'only the tampered DLL is kept in install\backup'

    $license = Join-Path (Get-SlDir $game) $slLicense
    [IO.File]::AppendAllText($license, "edited`r`n")
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check ((Test-Path -LiteralPath $license) -and $r.Text -match "WARNING: .*$([regex]::Escape($slLicense)) is not the file") 'a Streamline file changed after the install is kept with a warning'
    Check (@(Get-ChildItem -LiteralPath (Get-SlDir $game) -Force).Count -eq 1) 'the other Streamline files are deleted'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'round trip restores a byte-identical ReShade.ini'
}

Invoke-Case 'SL3: upgrade of an M1 install (manifest without Streamline)' {
    $game = New-FakeGame 'SL3'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes $simpleIni
    Write-Bytes $ini $original
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $m = Get-Manifest $game
    $m.PSObject.Properties.Remove('streamline')
    [IO.File]::WriteAllText((Get-ManifestPath $game), ($m | ConvertTo-Json -Depth 8), $utf8)
    Remove-Item -LiteralPath (Get-SlDir $game) -Recurse -Force
    $r = Install $game $dllV2
    Check ($r.Code -eq 0 -and (Test-SlMatches $game $slReal)) 'the upgrade installs Streamline'
    Check (@((Get-Manifest $game).streamline.files).Count -eq $slRealFiles.Count) 'the manifest now records the Streamline files'
    $r = Uninstall $game
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Get-SlDir $game)) -and (Test-SameBytes (Read-Bytes $ini) $original)) 'uninstall removes them and restores ReShade.ini'
}

# ---------------------------------------------------------------------------
Invoke-Case 'B: no [PROXY] section, CRLF with a final newline' {
    $game = New-FakeGame 'B'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes "[GENERAL]`r`nNoReloadOnInit=0`r`n`r`n[SCREENSHOT]`r`nSavePath=.\`r`n"
    Write-Bytes $ini $original
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $expected = Get-Utf8Bytes ("[GENERAL]`r`nNoReloadOnInit=0`r`n`r`n[SCREENSHOT]`r`nSavePath=.\`r`n" +
        "`r`n[PROXY]`r`nEnableProxyLibrary=1`r`nProxyLibrary=$ourDll`r`n")
    Check (Test-SameBytes (Read-Bytes $ini) $expected) '[PROXY] appended with CRLF after a blank line'
    $m = Get-Manifest $game
    Check ($m.reshade.keys.EnableProxyLibrary.present -eq $false -and $m.reshade.keys.ProxyLibrary.present -eq $false) 'manifest records both keys as missing'
    $r = Install $game $dllV1
    Check ($r.Code -eq 0 -and (Test-SameBytes (Read-Bytes $ini) $expected)) 're-install adds no second [PROXY] section or key'
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'round trip restores a byte-identical ReShade.ini'
}

# ---------------------------------------------------------------------------
Invoke-Case 'C: no [PROXY] section, LF line endings, no final newline' {
    $game = New-FakeGame 'C'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes "[GENERAL]`nNoReloadOnInit=0"
    Write-Bytes $ini $original
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $expected = Get-Utf8Bytes "[GENERAL]`nNoReloadOnInit=0`n`n[PROXY]`nEnableProxyLibrary=1`nProxyLibrary=$ourDll"
    Check (Test-SameBytes (Read-Bytes $ini) $expected) 'LF kept, no CR added, still no final newline'
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'round trip restores a byte-identical ReShade.ini'
}

# ---------------------------------------------------------------------------
Invoke-Case 'D: [PROXY] with only "EnableProxyLibrary = 0", next section follows' {
    $game = New-FakeGame 'D'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes "[INPUT]`r`nKeyOverlay=36,0,0,0`r`n`r`n[PROXY]`r`nEnableProxyLibrary = 0`r`n`r`n[SCREENSHOT]`r`nSavePath=.\`r`n"
    Write-Bytes $ini $original
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $expected = Get-Utf8Bytes ("[INPUT]`r`nKeyOverlay=36,0,0,0`r`n`r`n[PROXY]`r`nEnableProxyLibrary=1`r`nProxyLibrary=$ourDll`r`n" +
        "`r`n[SCREENSHOT]`r`nSavePath=.\`r`n")
    Check (Test-SameBytes (Read-Bytes $ini) $expected) 'EnableProxyLibrary replaced in place, ProxyLibrary added inside [PROXY]'
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'round trip restores the original spacing byte for byte'
}

# ---------------------------------------------------------------------------
Invoke-Case 'E: another ProxyLibrary is chained' {
    $game = New-FakeGame 'E'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes "[PROXY]`r`nEnableProxyLibrary=1`r`nProxyLibrary=other-proxy.dll`r`n"
    Write-Bytes $ini $original
    $r = Install $game $dllV1
    Check (Test-Refused $r) 'install refuses with a non-zero exit code'
    Check ($r.Text -match 'other-proxy\.dll') 'the refusal names the other DLL'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'ReShade.ini unchanged'
    Check (-not (Test-Path -LiteralPath (Join-Path $game $ourDll))) 'no DLL copied'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg'))) 'no data folder created'

    $original = Get-Utf8Bytes "[PROXY]`r`nEnableProxyLibrary=0`r`nProxyLibrary=old.dll`r`n"
    Write-Bytes $ini $original
    $r = Install $game $dllV1
    Check (Test-Refused $r) 'install refuses a non-empty foreign ProxyLibrary even when disabled'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'ReShade.ini unchanged'
}

# ---------------------------------------------------------------------------
Invoke-Case 'F1: relative [INSTALL] BasePath (wins over RESHADE_BASE_PATH_OVERRIDE)' {
    $game = New-FakeGame 'F1'
    $gameIni = Join-Path $game 'ReShade.ini'
    $gameIniBytes = Get-Utf8Bytes "[INSTALL]`r`nBasePath=reshade data`r`n`r`n[PROXY]`r`nEnableProxyLibrary=0`r`nProxyLibrary=`r`n"
    Write-Bytes $gameIni $gameIniBytes
    $baseIni = Join-Path $game 'reshade data\ReShade.ini'
    $original = Get-Utf8Bytes "[GENERAL]`r`nNoReloadOnInit=0`r`n`r`n[PROXY]`r`nEnableProxyLibrary=0`r`nProxyLibrary=`r`n"
    Write-Bytes $baseIni $original
    $decoyDir = Join-Path $FakeRoot 'games\F1\env base'
    $decoyIni = Join-Path $decoyDir 'ReShade.ini'
    $decoyBytes = Get-Utf8Bytes $simpleIni
    Write-Bytes $decoyIni $decoyBytes
    $env:RESHADE_BASE_PATH_OVERRIDE = $decoyDir
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $absDll = Join-Path $game $ourDll
    $expected = Get-Utf8Bytes "[GENERAL]`r`nNoReloadOnInit=0`r`n`r`n[PROXY]`r`nEnableProxyLibrary=1`r`nProxyLibrary=$absDll`r`n"
    Check (Test-SameBytes (Read-Bytes $baseIni) $expected) 'the BasePath ReShade.ini gets the absolute DLL path'
    Check (Test-SameBytes (Read-Bytes $gameIni) $gameIniBytes) 'the game folder ReShade.ini is unchanged'
    Check (Test-SameBytes (Read-Bytes $decoyIni) $decoyBytes) 'the RESHADE_BASE_PATH_OVERRIDE ReShade.ini is unchanged'
    Check (Test-Path -LiteralPath $absDll) 'the DLL goes into the game folder'
    Check (Test-NoLeftovers @($game, (Split-Path -Parent $baseIni))) 'no .new files left'
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check (Test-SameBytes (Read-Bytes $baseIni) $original) 'round trip restores the BasePath ReShade.ini byte for byte'
    Check (-not (Test-Path -LiteralPath $absDll)) 'uninstall deletes the DLL'
}

# ---------------------------------------------------------------------------
Invoke-Case 'F2: absolute [INSTALL] BasePath' {
    $game = New-FakeGame 'F2'
    $baseDir = Join-Path $FakeRoot 'games\F2\absolute base'
    $gameIni = Join-Path $game 'ReShade.ini'
    $gameIniBytes = Get-Utf8Bytes "[INSTALL]`r`nBasePath=$baseDir`r`n"
    Write-Bytes $gameIni $gameIniBytes
    $baseIni = Join-Path $baseDir 'ReShade.ini'
    $original = Get-Utf8Bytes $simpleIni
    Write-Bytes $baseIni $original
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $expected = Get-Utf8Bytes "[PROXY]`r`nEnableProxyLibrary=1`r`nProxyLibrary=$(Join-Path $game $ourDll)`r`n"
    Check (Test-SameBytes (Read-Bytes $baseIni) $expected) 'the BasePath ReShade.ini gets the absolute DLL path'
    Check (Test-SameBytes (Read-Bytes $gameIni) $gameIniBytes) 'the game folder ReShade.ini (no [PROXY]) is unchanged'
    $r = Uninstall $game
    Check ($r.Code -eq 0 -and (Test-SameBytes (Read-Bytes $baseIni) $original)) 'round trip restores the BasePath ReShade.ini byte for byte'
}

# ---------------------------------------------------------------------------
Invoke-Case 'F3: [INSTALL] BasePath=. is the game folder' {
    $game = New-FakeGame 'F3'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes "[INSTALL]`r`nBasePath=.`r`n`r`n$simpleIni"
    Write-Bytes $ini $original
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $expected = Get-Utf8Bytes "[INSTALL]`r`nBasePath=.`r`n`r`n[PROXY]`r`nEnableProxyLibrary=1`r`nProxyLibrary=$ourDll`r`n"
    Check (Test-SameBytes (Read-Bytes $ini) $expected) 'ProxyLibrary is the bare DLL name'
    $r = Uninstall $game
    Check ($r.Code -eq 0 -and (Test-SameBytes (Read-Bytes $ini) $original)) 'round trip restores a byte-identical ReShade.ini'
}

# ---------------------------------------------------------------------------
Invoke-Case 'G: RESHADE_BASE_PATH_OVERRIDE without BasePath' {
    $game = New-FakeGame 'G'
    $gameIni = Join-Path $game 'ReShade.ini'
    $gameIniBytes = Get-Utf8Bytes $simpleIni
    Write-Bytes $gameIni $gameIniBytes
    $envDir = Join-Path $FakeRoot 'games\G\env base'
    $envIni = Join-Path $envDir 'ReShade.ini'
    $original = Get-Utf8Bytes $simpleIni
    Write-Bytes $envIni $original
    $env:RESHADE_BASE_PATH_OVERRIDE = $envDir
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $expected = Get-Utf8Bytes "[PROXY]`r`nEnableProxyLibrary=1`r`nProxyLibrary=$(Join-Path $game $ourDll)`r`n"
    Check (Test-SameBytes (Read-Bytes $envIni) $expected) 'the override ReShade.ini is edited with the absolute DLL path'
    Check (Test-SameBytes (Read-Bytes $gameIni) $gameIniBytes) 'the game folder ReShade.ini is unchanged'
    # The uninstaller re-resolves the base path, so it runs with the same environment.
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check (Test-SameBytes (Read-Bytes $envIni) $original) 'round trip restores the override ReShade.ini byte for byte'
}

# ---------------------------------------------------------------------------
Invoke-Case 'H: acs.exe running (a renamed copy of timeout.exe)' {
    $game = New-FakeGame 'H'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes $simpleIni
    Write-Bytes $ini $original
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0 while acs.exe is not running'
    $installed = Read-Bytes $ini
    $fakeAcs = Join-Path $game 'acs.exe'
    Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\timeout.exe') -Destination $fakeAcs -Force
    $proc = Start-Process -FilePath $fakeAcs -ArgumentList '/t', '120', '/nobreak' -WindowStyle Hidden -PassThru
    try {
        $running = $null
        for ($i = 0; $i -lt 30 -and -not $running; $i++) {
            Start-Sleep -Milliseconds 100
            $running = Get-Process -Name acs -ErrorAction SilentlyContinue | Where-Object { $_.Id -eq $proc.Id }
        }
        Check ($null -ne $running -and -not $proc.HasExited) 'the fake acs.exe is running'
        $r = Install $game $dllV2
        Check (Test-Refused $r) 'install refuses while acs.exe runs'
        Check ($r.Text -match 'acs\.exe is running') 'the refusal says why'
        Check ((Get-Sha (Join-Path $game $ourDll)) -eq (Get-Sha $dllV1)) 'the DLL is not replaced'
        $r = Uninstall $game
        Check (Test-Refused $r) 'uninstall refuses while acs.exe runs'
        Check (Test-SameBytes (Read-Bytes $ini) $installed) 'ReShade.ini unchanged'
        Check (Test-Path -LiteralPath (Join-Path $game $ourDll)) 'the DLL is still there'
        Check (Test-Path -LiteralPath (Get-ManifestPath $game)) 'the manifest is still there'
    } finally {
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        [void]$proc.WaitForExit(5000)
    }
    Check ($proc.HasExited) 'the fake acs.exe was stopped'
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0 once acs.exe has exited'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'round trip restores a byte-identical ReShade.ini'
}

# ---------------------------------------------------------------------------
Invoke-Case 'I: ReShade checks' {
    $game = New-FakeGame 'I1'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes $simpleIni
    Write-Bytes $ini $original
    $dxgi = Join-Path $game 'dxgi.dll'
    Copy-Item -LiteralPath $fakeOther -Destination $dxgi -Force
    $r = Install $game $dllV1
    Check ((Test-Refused $r) -and $r.Text -match 'Not ReShade') 'install refuses a dxgi.dll whose ProductName is not ReShade'
    Write-Text $dxgi 'not a PE file'
    $r = Install $game $dllV1
    Check (Test-Refused $r) 'install refuses a dxgi.dll without a version resource'
    Remove-Item -LiteralPath $dxgi
    $r = Install $game $dllV1 -Mode ReShade
    Check (Test-Refused $r) 'install -Mode ReShade refuses when dxgi.dll is missing'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'ReShade.ini unchanged'
    Check (-not (Test-Path -LiteralPath (Join-Path $game $ourDll))) 'no DLL copied'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg'))) 'no data folder created'

    $game = New-FakeGame 'I2'
    $r = Install $game $dllV1
    Check ((Test-Refused $r) -and $r.Text -match 'ReShade\.ini not found') 'install refuses when ReShade.ini is missing'
    Check (-not (Test-Path -LiteralPath (Join-Path $game $ourDll))) 'no DLL copied'
}

# ---------------------------------------------------------------------------
Invoke-Case 'J: keys changed by the user after install' {
    $game = New-FakeGame 'J1'
    $ini = Join-Path $game 'ReShade.ini'
    Write-Bytes $ini (Get-Utf8Bytes $simpleIni)
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $changed = Get-Utf8Bytes "[PROXY]`r`nEnableProxyLibrary=1`r`nProxyLibrary=someone-else.dll`r`n"
    Write-Bytes $ini $changed
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0 when ReShade no longer loads our DLL'
    Check (Test-SameBytes (Read-Bytes $ini) $changed) 'keys that are no longer ours are left alone'
    Check ($r.Text -match 'someone-else\.dll') 'uninstall reports the foreign value'
    Check (-not (Test-Path -LiteralPath (Join-Path $game $ourDll))) 'the DLL is deleted'

    $game = New-FakeGame 'J2'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes $simpleIni
    Write-Bytes $ini $original
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    Write-Bytes $ini (Get-Utf8Bytes "[PROXY]`r`nEnableProxyLibrary=0`r`nProxyLibrary=$ourDll`r`n")
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'ProxyLibrary restored, the user''s EnableProxyLibrary=0 kept'
}

# ---------------------------------------------------------------------------
Invoke-Case 'K: the original values already name our DLL' {
    $game = New-FakeGame 'K'
    $ini = Join-Path $game 'ReShade.ini'
    Write-Bytes $ini (Get-Utf8Bytes "[PROXY]`r`nEnableProxyLibrary=1`r`nProxyLibrary=$ourDll`r`n")
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $r = Uninstall $game
    Check (Test-Refused $r) 'uninstall stops because ReShade would still load our DLL'
    Check (Test-Path -LiteralPath (Join-Path $game $ourDll)) 'the DLL is kept'
    Check (Test-Path -LiteralPath (Get-ManifestPath $game)) 'the manifest is kept'
}

# ---------------------------------------------------------------------------
Invoke-Case 'L: -RemoveData' {
    $game = New-FakeGame 'L'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes $simpleIni
    Write-Bytes $ini $original
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    Write-Text (Join-Path $game 'ac-dlssg\logs\bridge.log') "fake log`r`n"
    $r = Uninstall $game -RemoveData
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg'))) 'the data folder is deleted'
    Check (-not (Test-Path -LiteralPath (Join-Path $game $ourDll))) 'the DLL is deleted'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'round trip restores a byte-identical ReShade.ini'
}

# ---------------------------------------------------------------------------
Invoke-Case 'M: uninstall without a manifest' {
    $game = New-FakeGame 'M'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes "[PROXY]`r`nEnableProxyLibrary=1`r`nProxyLibrary=$ourDll`r`n"
    Write-Bytes $ini $original
    Write-Bytes (Join-Path $game $ourDll) (Read-Bytes $dllV1)
    $r = Uninstall $game
    Check (Test-Refused $r) 'uninstall refuses'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'ReShade.ini unchanged'
    Check (Test-Path -LiteralPath (Join-Path $game $ourDll)) 'the DLL is left alone'
}

# ---------------------------------------------------------------------------
Invoke-Case 'N: duplicates' {
    $game = New-FakeGame 'N1'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes "[PROXY]`r`nEnableProxyLibrary=0`r`nProxyLibrary=`r`nProxyLibrary=`r`n"
    Write-Bytes $ini $original
    $r = Install $game $dllV1
    Check (Test-Refused $r) 'install refuses a duplicated key'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'ReShade.ini unchanged'
    $game = New-FakeGame 'N2'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes "[PROXY]`r`nEnableProxyLibrary=0`r`n`r`n[GENERAL]`r`nA=1`r`n`r`n[proxy]`r`nProxyLibrary=`r`n"
    Write-Bytes $ini $original
    $r = Install $game $dllV1
    Check (Test-Refused $r) 'install refuses a duplicated [PROXY] section'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'ReShade.ini unchanged'
}

# ---------------------------------------------------------------------------
Invoke-Case 'O: an existing UTF-8 BOM and LF are kept' {
    $game = New-FakeGame 'O'
    $ini = Join-Path $game 'ReShade.ini'
    $bom = [byte[]]@(0xEF, 0xBB, 0xBF)
    $original = Join-Bytes @($bom, (Get-Utf8Bytes "[PROXY]`nEnableProxyLibrary=0`nProxyLibrary=`n"))
    Write-Bytes $ini $original
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $expected = Join-Bytes @($bom, (Get-Utf8Bytes "[PROXY]`nEnableProxyLibrary=1`nProxyLibrary=$ourDll`n"))
    Check (Test-SameBytes (Read-Bytes $ini) $expected) 'existing BOM and LF kept'
    $r = Uninstall $game
    Check ($r.Code -eq 0 -and (Test-SameBytes (Read-Bytes $ini) $original)) 'round trip restores a byte-identical ReShade.ini'
}

# ---------------------------------------------------------------------------
Invoke-Case 'P: an existing ac-dlssg.ini is kept' {
    $game = New-FakeGame 'P'
    Write-Bytes (Join-Path $game 'ReShade.ini') (Get-Utf8Bytes $simpleIni)
    $cfg = Join-Path $game 'ac-dlssg\ac-dlssg.ini'
    $cfgBytes = Get-Utf8Bytes "[bridge]`r`nenabled=0`r`nlog_level=info`r`n"
    Write-Bytes $cfg $cfgBytes
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    Check (Test-SameBytes (Read-Bytes $cfg) $cfgBytes) 'config not overwritten'
    $m = Get-Manifest $game
    Check ($m.config.created -eq $false) 'manifest says the config was not created by the install'
    $r = Uninstall $game -RemoveData
    Check ($r.Code -eq 0) 'uninstall exits 0'
}

# ---------------------------------------------------------------------------
Invoke-Case 'R: bad bridge DLLs' {
    $game = New-FakeGame 'R'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes $simpleIni
    Write-Bytes $ini $original
    $bad = Join-Path $FakeRoot 'games\R\text.dll'
    Write-Text $bad 'not a PE file'
    $r = Install $game $bad
    Check (Test-Refused $r) 'install refuses a file that is not a PE'
    $bad = Join-Path $FakeRoot 'games\R\noexport.dll'
    New-FakePeDll $bad @('CreateDXGIFactory', 'CreateDXGIFactory2')
    $r = Install $game $bad
    Check ((Test-Refused $r) -and $r.Text -match 'CreateDXGIFactory1') 'install refuses a DLL without CreateDXGIFactory1'
    $bad = Join-Path $FakeRoot 'games\R\reshade-export.dll'
    New-FakePeDll $bad ($goodExports + 'ReShadeRegisterAddon')
    $r = Install $game $bad
    Check ((Test-Refused $r) -and $r.Text -match 'ReShadeRegisterAddon') 'install refuses a DLL that exports ReShadeRegisterAddon'
    $bad = Join-Path $FakeRoot 'games\R\x86.dll'
    New-FakePeDll $bad $goodExports -Machine 0x14C
    $r = Install $game $bad
    Check (Test-Refused $r) 'install refuses a 32-bit DLL'
    $r = Install $game (Join-Path $FakeRoot 'games\R\missing.dll')
    Check (Test-Refused $r) 'install refuses a missing DLL'
    $bad = Join-Path $FakeRoot 'games\R\imports-version.dll'
    New-FakePeDll $bad $goodExports -Imports @('KERNEL32.dll', 'VERSION.dll')
    $r = Install $game $bad
    Check ((Test-Refused $r) -and $r.Text -match 'imports VERSION\.dll' -and $r.Text -notmatch 'imports KERNEL32') 'install refuses a DLL that imports VERSION.dll (and only names that one)'
    $bad = Join-Path $FakeRoot 'games\R\delay-d3d11.dll'
    New-FakePeDll $bad $goodExports -Imports @('kernel32.dll', 'User32.DLL') -DelayImports @('d3d11.dll')
    $r = Install $game $bad
    Check ((Test-Refused $r) -and $r.Text -match 'delay-imports d3d11\.dll' -and $r.Text -notmatch ' imports ') 'install refuses a DLL that delay-imports d3d11.dll; allowed names match case-insensitively'
    $ok = Join-Path $FakeRoot 'games\R\allowed-imports.dll'
    New-FakePeDll $ok $goodExports -Imports @('KERNEL32.dll', 'USER32.dll', 'ADVAPI32.dll', 'SHELL32.dll', 'ole32.dll')
    Check (@(Test-BridgeDll $ok).Count -eq 0) 'a DLL that imports only the allow-list passes the DLL check'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'ReShade.ini unchanged'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg'))) 'no data folder created'
}

# ---------------------------------------------------------------------------
Invoke-Case 'S: bridge DLL present without a manifest' {
    $game = New-FakeGame 'S'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes $simpleIni
    Write-Bytes $ini $original
    Write-Bytes (Join-Path $game $ourDll) (Read-Bytes $dllV2)
    $r = Install $game $dllV1
    Check (Test-Refused $r) 'install refuses'
    Check ((Get-Sha (Join-Path $game $ourDll)) -eq (Get-Sha $dllV2)) 'the existing DLL is untouched'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'ReShade.ini unchanged'
}

# ---------------------------------------------------------------------------
Invoke-Case 'V: an upgrade whose ReShade.ini write fails changes nothing' {
    $game = New-FakeGame 'V'
    $ini = Join-Path $game 'ReShade.ini'
    Write-Bytes $ini (Get-Utf8Bytes $simpleIni)
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'first install exits 0'
    # The user switched the proxy off, so the upgrade has to write ReShade.ini.
    $switchedOff = Get-Utf8Bytes "[PROXY]`r`nEnableProxyLibrary=0`r`nProxyLibrary=$ourDll`r`n"
    Write-Bytes $ini $switchedOff
    $manifestBefore = Read-Bytes (Get-ManifestPath $game)
    # Readable but not replaceable while this handle is open.
    $lock = [IO.File]::Open($ini, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $r = Install $game $dllV2 -Sl $slV2
    } finally {
        $lock.Dispose()
    }
    Check ($r.Code -ne 0 -and $r.Text -match 'FAILED:') 'the upgrade fails'
    Check ($r.Text -match 'rolled back: restored .*ac-dlssg\.dll from its backup') 'the rollback reports the restored DLL'
    Check ((Get-Sha (Join-Path $game $ourDll)) -eq (Get-Sha $dllV1)) 'the old DLL is back'
    Check (Test-SlMatches $game $slReal) 'the old Streamline files are back'
    Check (Test-SameBytes (Read-Bytes (Get-ManifestPath $game)) $manifestBefore) 'the manifest is byte-identical to before'
    Check ((Get-Manifest $game).dll.sha256 -eq (Get-Sha $dllV1)) 'the manifest still records the old DLL'
    Check (Test-SameBytes (Read-Bytes $ini) $switchedOff) 'ReShade.ini unchanged'
    Check (Test-NoLeftovers @($game, (Get-SlDir $game))) 'no .new files left'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\install\backup'))) 'no backup folder left'
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check (-not (Test-Path -LiteralPath (Join-Path $game $ourDll))) 'uninstall deletes the DLL (it is the recorded build)'
}

# ---------------------------------------------------------------------------
Invoke-Case 'W: a DLL changed outside the script is replaced only with -Force' {
    $game = New-FakeGame 'W'
    $ini = Join-Path $game 'ReShade.ini'
    Write-Bytes $ini (Get-Utf8Bytes $simpleIni)
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'first install exits 0'
    $target = Join-Path $game $ourDll
    Write-Bytes $target (Read-Bytes $dllV2)
    $manifestBefore = Read-Bytes (Get-ManifestPath $game)
    $r = Install $game $dllV1
    Check (Test-Refused $r) 'the upgrade refuses without -Force'
    Check ($r.Text -match (Get-Sha $dllV2) -and $r.Text -match (Get-Sha $dllV1)) 'the refusal names both hashes'
    Check ((Get-Sha $target) -eq (Get-Sha $dllV2)) 'the changed DLL is untouched'
    Check (Test-SameBytes (Read-Bytes (Get-ManifestPath $game)) $manifestBefore) 'the manifest is untouched'
    $r = Install $game $dllV1 -Force
    Check ($r.Code -eq 0) 'the upgrade with -Force exits 0'
    Check ((Get-Sha $target) -eq (Get-Sha $dllV1)) 'the DLL is replaced'
    $backups = @(Get-ChildItem -LiteralPath (Join-Path $game 'ac-dlssg\install\backup') -File -ErrorAction SilentlyContinue)
    Check ($backups.Count -eq 1 -and (Get-Sha $backups[0].FullName) -eq (Get-Sha $dllV2)) 'the replaced DLL is kept in install\backup'
    $r = Uninstall $game -RemoveData
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg'))) 'uninstall -RemoveData removes the backup too'
}

# ---------------------------------------------------------------------------
Invoke-Case 'T: game folder checks' {
    $game = Join-Path $FakeRoot 'games\T\not a game'
    New-Item -ItemType Directory -Path $game -Force | Out-Null
    $r = Install $game $dllV1
    Check (Test-Refused $r) 'install refuses a folder without acs.exe'
    $r = Uninstall $game
    Check (Test-Refused $r) 'uninstall refuses a folder without acs.exe'
    $r = Install (Join-Path $FakeRoot 'games\T\missing') $dllV1
    Check (Test-Refused $r) 'install refuses a folder that does not exist'
}

# ---------------------------------------------------------------------------
Invoke-Case 'U: default -Dll is build\Release\ac-dlssg.dll' {
    $game = New-FakeGame 'U'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes $simpleIni
    Write-Bytes $ini $original
    $release = Get-NormalizedPath (Join-Path $tools "..\build\Release\$ourDll")
    $r = Install $game ''
    if (Test-Path -LiteralPath $release -PathType Leaf) {
        Check ($r.Code -eq 0) 'install without -Dll exits 0'
        $m = Get-Manifest $game
        Check ((Test-SamePath $m.dll.source $release)) 'the source is build\Release\ac-dlssg.dll'
        Check ((Get-Sha (Join-Path $game $ourDll)) -eq $m.dll.sha256) 'the copied DLL matches the recorded hash'
        $r = Uninstall $game -RemoveData
        Check ($r.Code -eq 0 -and (Test-SameBytes (Read-Bytes $ini) $original)) 'round trip restores a byte-identical ReShade.ini'
    } else {
        Check ((Test-Refused $r) -and $r.Text -match [regex]::Escape($ourDll)) 'install without -Dll refuses when there is no Release build'
    }
}

# ---------------------------------------------------------------------------
# Standalone mode: the bridge installed as <game>\dxgi.dll, without ReShade.

function Get-GameDxgi([string]$Game) { return Join-Path $Game 'dxgi.dll' }

Invoke-Case 'SA1: standalone (auto, no dxgi.dll): install, re-run, upgrade, uninstall' {
    $game = New-FakeGame 'SA1' -NoDxgi
    $dxgi = Get-GameDxgi $game
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    Check ($r.Text -match 'mode: standalone \(auto: no dxgi\.dll in the game folder\)') 'Auto picks standalone mode and says why'
    Check ((Test-Path -LiteralPath $dxgi) -and (Get-Sha $dxgi) -eq (Get-Sha $dllV1)) 'the bridge is copied to <game>\dxgi.dll with the same hash'
    Check (-not (Test-Path -LiteralPath (Join-Path $game $ourDll))) 'no ac-dlssg.dll in the game folder'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ReShade.ini'))) 'no ReShade.ini written'
    Check (Test-SlMatches $game $slReal) 'ac-dlssg\sl holds the Streamline files'
    Check (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\ac-dlssg.ini')) 'ac-dlssg.ini written'
    Check (Test-NoLeftovers @($game, (Get-SlDir $game))) 'no .new files left'
    $m = Get-Manifest $game
    Check ($m.mode -eq 'standalone' -and $m.state -eq 'installed') 'manifest records mode standalone, state installed'
    Check ($m.dll.path -eq 'dxgi.dll' -and $m.dll.sha256 -eq (Get-Sha $dllV1)) 'manifest records dxgi.dll with its hash'
    Check ($null -eq $m.reshade) 'manifest has no ReShade record'
    $slAt = $r.Text.IndexOf('copied ac-dlssg\sl\')
    Check ($slAt -ge 0 -and $slAt -lt $r.Text.IndexOf('copied dxgi.dll')) 'Streamline is copied before dxgi.dll'

    $r = Install $game $dllV1
    Check ($r.Code -eq 0 -and $r.Text -match 'dxgi\.dll is already this version') 're-run exits 0 and keeps dxgi.dll'
    $r = Install $game $dllV2 -Sl $slV2 -Mode Standalone
    Check ($r.Code -eq 0) 'upgrade with -Mode Standalone exits 0'
    Check ((Get-Sha $dxgi) -eq (Get-Sha $dllV2)) 'upgrade replaces dxgi.dll'
    Check (Test-SlMatches $game $slV2) 'upgrade replaces the Streamline files'
    Check ((Get-Manifest $game).dll.sha256 -eq (Get-Sha $dllV2)) 'manifest records the new hash'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\install\backup'))) 'no backup left after the upgrade'
    Check (Test-NoLeftovers @($game, (Get-SlDir $game))) 'no .new files left after the upgrade'

    $fakeAcs = Join-Path $game 'acs.exe'
    Copy-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\timeout.exe') -Destination $fakeAcs -Force
    $proc = Start-Process -FilePath $fakeAcs -ArgumentList '/t', '120', '/nobreak' -WindowStyle Hidden -PassThru
    try {
        for ($i = 0; $i -lt 30 -and -not (Get-Process -Name acs -ErrorAction SilentlyContinue | Where-Object { $_.Id -eq $proc.Id }); $i++) {
            Start-Sleep -Milliseconds 100
        }
        $r = Install $game $dllV1
        Check ((Test-Refused $r) -and $r.Text -match 'acs\.exe is running') 'install refuses while acs.exe runs'
        $r = Uninstall $game
        Check ((Test-Refused $r) -and $r.Text -match 'acs\.exe is running') 'uninstall refuses while acs.exe runs'
        Check ((Get-Sha $dxgi) -eq (Get-Sha $dllV2)) 'dxgi.dll untouched while acs.exe runs'
    } finally {
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        [void]$proc.WaitForExit(5000)
    }

    $log = Join-Path $game 'ac-dlssg\logs\bridge.log'
    Write-Text $log "fake log`r`n"
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check (-not (Test-Path -LiteralPath $dxgi)) 'uninstall deletes dxgi.dll'
    Check (-not (Test-Path -LiteralPath (Get-SlDir $game))) 'uninstall deletes ac-dlssg\sl'
    Check (-not (Test-Path -LiteralPath (Get-ManifestPath $game))) 'uninstall removes the manifest'
    Check ((Test-Path -LiteralPath $log) -and (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\ac-dlssg.ini'))) 'uninstall keeps logs and the config'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ReShade.ini'))) 'no ReShade.ini appeared'
}

Invoke-Case 'SA2: -Mode against what the game folder holds' {
    $game = New-FakeGame 'SA2a'
    $ini = Join-Path $game 'ReShade.ini'
    Write-Bytes $ini (Get-Utf8Bytes $simpleIni)
    $r = Install $game $dllV1 -Mode Standalone
    Check ((Test-Refused $r) -and $r.Text -match 'is ReShade') 'install -Mode Standalone refuses to replace ReShade''s dxgi.dll'
    Check ((Get-Sha (Get-GameDxgi $game)) -eq (Get-Sha $fakeReShade)) 'ReShade''s dxgi.dll untouched'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg'))) 'no data folder created'
    Check (Test-SameBytes (Read-Bytes $ini) (Get-Utf8Bytes $simpleIni)) 'ReShade.ini unchanged'

    $game = New-FakeGame 'SA2b' -NoDxgi
    $r = Install $game $dllV1 -Mode ReShade
    Check ((Test-Refused $r) -and $r.Text -match 'ReShade is not installed') 'install -Mode ReShade refuses without ReShade'
    Check (-not (Test-Path -LiteralPath (Get-GameDxgi $game))) 'no dxgi.dll created'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg'))) 'no data folder created'
}

Invoke-Case 'SA3: a foreign dxgi.dll is refused' {
    $game = New-FakeGame 'SA3' -NoDxgi
    $dxgi = Get-GameDxgi $game
    Copy-Item -LiteralPath $fakeOther -Destination $dxgi
    foreach ($mode in @('', 'Standalone')) {
        $r = Install $game $dllV1 -Mode $mode
        Check ((Test-Refused $r) -and $r.Text -match 'Not ReShade' -and $r.Text -match 'not installed by') "install$(if ($mode) { " -Mode $mode" }) refuses a foreign dxgi.dll and names it"
    }
    $r = Install $game $dllV1 -Force
    Check (Test-Refused $r) '-Force does not replace a foreign dxgi.dll'
    Check ((Get-Sha $dxgi) -eq (Get-Sha $fakeOther)) 'the foreign dxgi.dll is untouched'
    # A bridge copied by hand, without a manifest, is foreign too.
    Copy-Item -LiteralPath $dllV1 -Destination $dxgi -Force
    $r = Install $game $dllV1
    Check (Test-Refused $r) 'install refuses a dxgi.dll that no manifest records'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg'))) 'no data folder created'
}

Invoke-Case 'SA4: a standalone dxgi.dll changed outside the script' {
    $game = New-FakeGame 'SA4' -NoDxgi
    $dxgi = Get-GameDxgi $game
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    Write-Bytes $dxgi (Read-Bytes $dllV2)
    $manifestBefore = Read-Bytes (Get-ManifestPath $game)
    $r = Install $game $dllV1
    Check ((Test-Refused $r) -and $r.Text -match (Get-Sha $dllV2) -and $r.Text -match (Get-Sha $dllV1)) 'upgrade refuses and names both hashes'
    Check ((Get-Sha $dxgi) -eq (Get-Sha $dllV2)) 'the changed dxgi.dll is untouched'
    Check (Test-SameBytes (Read-Bytes (Get-ManifestPath $game)) $manifestBefore) 'the manifest is untouched'
    $r = Uninstall $game
    Check ((Test-Refused $r) -and $r.Text -match (Get-Sha $dllV2)) 'uninstall refuses and names the hash'
    Check ((Get-Sha $dxgi) -eq (Get-Sha $dllV2)) 'dxgi.dll is still there'
    Check ((Test-Path -LiteralPath (Get-ManifestPath $game)) -and (Test-SlMatches $game $slReal)) 'the manifest and the Streamline files are still there'
    $r = Uninstall $game -Force
    Check ($r.Code -eq 0) 'uninstall -Force exits 0'
    Check ((Get-Sha $dxgi) -eq (Get-Sha $dllV2)) 'uninstall -Force leaves the foreign dxgi.dll in place'
    Check ($r.Text -match 'left in place') 'uninstall -Force says so'
    Check (-not (Test-Path -LiteralPath (Get-SlDir $game)) -and -not (Test-Path -LiteralPath (Get-ManifestPath $game))) 'uninstall -Force removes the rest'

    # ReShade installed over the standalone bridge: the mode no longer fits.
    $game = New-FakeGame 'SA4b' -NoDxgi
    $dxgi = Get-GameDxgi $game
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'second install exits 0'
    Copy-Item -LiteralPath $fakeReShade -Destination $dxgi -Force
    Write-Bytes (Join-Path $game 'ReShade.ini') (Get-Utf8Bytes $simpleIni)
    $r = Install $game $dllV1
    Check ((Test-Refused $r) -and $r.Text -match 'dev-uninstall\.ps1') 'install refuses to switch from standalone to ReShade mode'
    Check ((Get-Sha $dxgi) -eq (Get-Sha $fakeReShade)) 'ReShade''s dxgi.dll untouched'
    $r = Uninstall $game
    Check ((Test-Refused $r) -and $r.Text -match 'ReShade') 'uninstall refuses to delete ReShade''s dxgi.dll'
    $r = Uninstall $game -Force -RemoveData
    Check ($r.Code -eq 0 -and (Get-Sha $dxgi) -eq (Get-Sha $fakeReShade)) 'uninstall -Force keeps ReShade''s dxgi.dll'
}

Invoke-Case 'SA5: a ReShade-mode install must be undone before a standalone one' {
    $game = New-FakeGame 'SA5'
    $ini = Join-Path $game 'ReShade.ini'
    Write-Bytes $ini (Get-Utf8Bytes $simpleIni)
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'ReShade-mode install exits 0'
    Remove-Item -LiteralPath (Get-GameDxgi $game)
    $r = Install $game $dllV1
    Check ((Test-Refused $r) -and $r.Text -match 'reshade mode' -and $r.Text -match 'dev-uninstall\.ps1') 'install refuses to switch from ReShade to standalone mode'
    Check (-not (Test-Path -LiteralPath (Get-GameDxgi $game))) 'no dxgi.dll created'
    $r = Uninstall $game
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $game $ourDll))) 'the ReShade-mode uninstall still works'
    $r = Install $game $dllV1
    Check ($r.Code -eq 0 -and (Get-Sha (Get-GameDxgi $game)) -eq (Get-Sha $dllV1)) 'then a standalone install works'
    $r = Uninstall $game -RemoveData
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Get-GameDxgi $game))) 'and its uninstall'
}

Invoke-Case 'SA6: access denied in the game folder asks for an elevated PowerShell' {
    $game = New-FakeGame 'SA6' -NoDxgi
    $sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
    $rights = [System.Security.AccessControl.FileSystemRights]'CreateFiles, CreateDirectories'
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule($sid, $rights, 'None', 'None', 'Deny')
    $acl = Get-Acl -LiteralPath $game
    $acl.AddAccessRule($rule)
    Set-Acl -LiteralPath $game -AclObject $acl
    try {
        $r = Install $game $dllV1
        Check ($r.Code -ne 0 -and $r.Text -match 'elevated PowerShell') 'install fails and asks for an elevated PowerShell'
        Check (-not (Test-Path -LiteralPath (Get-GameDxgi $game))) 'no dxgi.dll created'
        Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg'))) 'no data folder created'
    } finally {
        $acl = Get-Acl -LiteralPath $game
        [void]$acl.RemoveAccessRule($rule)
        Set-Acl -LiteralPath $game -AclObject $acl
    }
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0 once the folder is writable'
    $r = Uninstall $game -RemoveData
    Check ($r.Code -eq 0) 'uninstall exits 0'
}

# ---------------------------------------------------------------------------
# M3: the CSP Lua app that publishes the camera, installed as
# <game>\apps\lua\AcDlssg (spec 6.6, 12), and the M3 keys of ac-dlssg.ini.

$luaReal = Get-NormalizedPath (Join-Path $tools '..\apps\lua\AcDlssg')
$luaRealFiles = @(Get-ChildItem -LiteralPath $luaReal -File -Recurse | ForEach-Object { $_.FullName.Substring($luaReal.Length + 1) } |
        Sort-Object)

# A copy of the app under -FakeRoot, optionally with a changed AcDlssg.lua (a newer build).
function New-LuaVariant([string]$Name, [switch]$Changed) {
    $dir = Join-Path $FakeRoot "lua\$Name\AcDlssg"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Copy-Item -Path (Join-Path $luaReal '*') -Destination $dir -Recurse -Force
    if ($Changed) { [IO.File]::AppendAllText((Join-Path $dir 'AcDlssg.lua'), "-- changed for the upgrade test`r`n") }
    return $dir
}

function Get-LuaDir([string]$Game) { return Join-Path $Game 'apps\lua\AcDlssg' }

# True when <game>\apps\lua\AcDlssg holds exactly the files of $Source with the same hashes.
function Test-LuaMatches([string]$Game, [string]$Source) {
    $dir = Get-LuaDir $Game
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return $false }
    $names = @(Get-ChildItem -LiteralPath $dir -File -Recurse -Force | ForEach-Object { $_.FullName.Substring($dir.Length + 1) } | Sort-Object)
    if (($names -join '|') -ne ($luaRealFiles -join '|')) { return $false }
    foreach ($n in $names) {
        if ((Get-Sha (Join-Path $dir $n)) -ne (Get-Sha (Join-Path $Source $n))) { return $false }
    }
    return $true
}

function Get-LuaRecordedHash($Manifest, [string]$Name) {
    $rec = @($Manifest.luaApp.files | Where-Object { $_.path -eq "apps\lua\AcDlssg\$Name" })
    if ($rec.Count -ne 1) { return $null }
    return [string]$rec[0].sha256
}

$luaV2 = New-LuaVariant 'v2' -Changed

Invoke-Case 'LA1: Lua app: fresh install, re-run, upgrade, uninstall' {
    $game = New-FakeGame 'LA1' -NoDxgi
    $lua = Get-LuaDir $game
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install with the default -LuaApp exits 0'
    Check (Test-LuaMatches $game $luaReal) 'apps\lua\AcDlssg holds the repository app''s files with the same hashes'
    $m = Get-Manifest $game
    Check (Test-SamePath $m.luaApp.source $luaReal) 'manifest records apps\lua\AcDlssg of the repository as the source'
    $bad = @($luaRealFiles | Where-Object { (Get-LuaRecordedHash $m $_) -ne (Get-Sha (Join-Path $luaReal $_)) })
    Check (@($m.luaApp.files).Count -eq $luaRealFiles.Count -and $bad.Count -eq 0) 'manifest records every app file with its hash'
    Check ((@($m.luaApp.createdDirs) -join '|') -eq 'apps\lua\AcDlssg|apps\lua|apps') 'manifest records the folders the install created, deepest first'
    $slAt = $r.Text.LastIndexOf('copied ac-dlssg\sl\')
    $luaAt = $r.Text.IndexOf('copied apps\lua\AcDlssg\')
    Check ($slAt -ge 0 -and $luaAt -gt $slAt -and $luaAt -lt $r.Text.IndexOf('copied dxgi.dll')) 'the app is copied after Streamline and before the bridge (spec 12 order)'
    Check (Test-NoLeftovers @($lua)) 'no .new files left in the app folder'

    $r = Install $game $dllV1
    Check ($r.Code -eq 0 -and $r.Text -notmatch 'copied apps' -and $r.Text -match 'AcDlssg\.lua is already this version') 'a re-run copies no app file'
    $r = Install $game $dllV2 -Lua $luaV2
    Check ($r.Code -eq 0) 'upgrade to a changed app exits 0'
    Check (Test-LuaMatches $game $luaV2) 'the changed app file is replaced'
    Check ($r.Text -match 'copied apps\\lua\\AcDlssg\\AcDlssg\.lua' -and $r.Text -match 'manifest\.ini is already this version') 'only the changed app file is copied'
    Check ((Get-LuaRecordedHash (Get-Manifest $game) 'AcDlssg.lua') -eq (Get-Sha (Join-Path $luaV2 'AcDlssg.lua'))) 'manifest records the new hash'
    Check ((@((Get-Manifest $game).luaApp.createdDirs) -join '|') -eq 'apps\lua\AcDlssg|apps\lua|apps') 'the upgrade keeps the first install''s folder record'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\install\backup'))) 'no backup left after the upgrade'

    Write-Text (Join-Path $game 'ac-dlssg\logs\bridge.log') "fake log`r`n"
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'apps'))) 'uninstall removes apps\lua\AcDlssg and the folders the install created'
    Check ($r.Text -match "deleted $([regex]::Escape($lua))") 'uninstall reports the app files it deleted'
    Check (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\logs\bridge.log')) 'uninstall keeps the logs'
}

Invoke-Case 'LA2: a CSP apps\lua folder that exists stays, and another app is untouched' {
    $game = New-FakeGame 'LA2'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-Utf8Bytes $simpleIni
    Write-Bytes $ini $original
    $other = Join-Path $game 'apps\lua\OtherApp\manifest.ini'
    Write-Text $other "[ABOUT]`r`nNAME = Other`r`n"
    $r = Install $game $dllV1
    Check ($r.Code -eq 0 -and (Test-LuaMatches $game $luaReal)) 'install exits 0 and installs the app next to another one'
    Check ((@((Get-Manifest $game).luaApp.createdDirs) -join '|') -eq 'apps\lua\AcDlssg') 'only apps\lua\AcDlssg is recorded as created'
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check (-not (Test-Path -LiteralPath (Get-LuaDir $game))) 'uninstall removes apps\lua\AcDlssg'
    Check ((Test-Path -LiteralPath $other) -and (Test-Path -LiteralPath (Join-Path $game 'apps\lua'))) 'the other app and apps\lua stay'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'round trip restores a byte-identical ReShade.ini'
}

Invoke-Case 'LA3: a foreign apps\lua\AcDlssg folder is refused' {
    $game = New-FakeGame 'LA3' -NoDxgi
    $foreign = Join-Path (Get-LuaDir $game) 'AcDlssg.lua'
    Write-Text $foreign "-- someone else's app`r`n"
    foreach ($force in @($false, $true)) {
        $r = if ($force) { Install $game $dllV1 -Force } else { Install $game $dllV1 }
        Check ((Test-Refused $r) -and $r.Text -match 'apps\\lua\\AcDlssg' -and $r.Text -match 'not installed by') "install$(if ($force) { ' -Force' }) refuses a foreign apps\lua\AcDlssg and names it"
    }
    Check ((Get-Sha $foreign) -eq (Get-Sha256OfBytes (Get-Utf8Bytes "-- someone else's app`r`n"))) 'the foreign app is untouched'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg')) -and -not (Test-Path -LiteralPath (Get-GameDxgi $game))) 'nothing else was installed'

    # An M2 install (no luaApp in the manifest) is upgraded: the app is added,
    # unless a foreign folder is in the way.
    $game = New-FakeGame 'LA3b' -NoDxgi
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $m = Get-Manifest $game
    $m.PSObject.Properties.Remove('luaApp')
    [IO.File]::WriteAllText((Get-ManifestPath $game), ($m | ConvertTo-Json -Depth 8), $utf8)
    Remove-Item -LiteralPath (Join-Path $game 'apps') -Recurse -Force
    Write-Text (Join-Path (Get-LuaDir $game) 'manifest.ini') "foreign`r`n"
    $manifestBefore = Read-Bytes (Get-ManifestPath $game)
    $r = Install $game $dllV2
    Check ((Test-Refused $r) -and $r.Text -match 'apps\\lua\\AcDlssg') 'an upgrade of an M2 install refuses a foreign app folder'
    Check (Test-SameBytes (Read-Bytes (Get-ManifestPath $game)) $manifestBefore) 'the manifest is untouched'
    Remove-Item -LiteralPath (Join-Path $game 'apps') -Recurse -Force
    $r = Install $game $dllV2
    Check ($r.Code -eq 0 -and (Test-LuaMatches $game $luaReal)) 'without it the upgrade of an M2 install adds the app'
    $r = Uninstall $game -RemoveData
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $game 'apps'))) 'and its uninstall removes it'
}

Invoke-Case 'LA4: an app file changed outside the script' {
    $game = New-FakeGame 'LA4' -NoDxgi
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $file = Join-Path (Get-LuaDir $game) 'AcDlssg.lua'
    [IO.File]::AppendAllText($file, "-- edited by hand`r`n")
    $edited = Get-Sha $file
    $r = Install $game $dllV1
    Check ((Test-Refused $r) -and $r.Text -match 'AcDlssg\.lua was changed outside this script' -and $r.Text -match $edited) 'the upgrade refuses and names the hash'
    Check ((Get-Sha $file) -eq $edited) 'the edited file is untouched'
    $r = Install $game $dllV1 -Force
    Check ($r.Code -eq 0 -and (Test-LuaMatches $game $luaReal)) 'with -Force the upgrade replaces it'
    $backups = @(Get-ChildItem -LiteralPath (Join-Path $game 'ac-dlssg\install\backup') -File -ErrorAction SilentlyContinue)
    Check ($backups.Count -eq 1 -and (Get-Sha $backups[0].FullName) -eq $edited) 'the edited file is kept in install\backup'
    [IO.File]::AppendAllText($file, "-- edited again`r`n")
    $r = Uninstall $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check ((Test-Path -LiteralPath $file) -and $r.Text -match 'WARNING: .*AcDlssg\.lua is not the file') 'a changed app file is kept with a warning'
    Check (-not (Test-Path -LiteralPath (Join-Path (Get-LuaDir $game) 'manifest.ini'))) 'the unchanged app file is deleted'
}

Invoke-Case 'LA5: -LuaApp checks and the rollback of a failed install' {
    $game = New-FakeGame 'LA5' -NoDxgi
    $r = Install $game $dllV1 -Lua (Join-Path $FakeRoot 'lua\none\AcDlssg')
    Check ((Test-Refused $r) -and $r.Text -match 'Lua app') 'install refuses a missing -LuaApp'
    $partial = New-LuaVariant 'partial'
    Remove-Item -LiteralPath (Join-Path $partial 'manifest.ini')
    $r = Install $game $dllV1 -Lua $partial
    Check ((Test-Refused $r) -and $r.Text -match 'manifest\.ini') 'install refuses an app folder without manifest.ini'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg')) -and -not (Test-Path -LiteralPath (Join-Path $game 'apps'))) 'nothing was installed'

    # A fresh ReShade-mode install whose ReShade.ini write fails: everything,
    # the app and the folders it created included, is rolled back.
    $game = New-FakeGame 'LA5b'
    $ini = Join-Path $game 'ReShade.ini'
    Write-Bytes $ini (Get-Utf8Bytes $simpleIni)
    $lock = [IO.File]::Open($ini, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $r = Install $game $dllV1
    } finally {
        $lock.Dispose()
    }
    Check ($r.Code -ne 0 -and $r.Text -match 'FAILED:') 'the install fails'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'apps'))) 'the app and the folders the install created are rolled back'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg')) -and -not (Test-Path -LiteralPath (Join-Path $game $ourDll))) 'nothing else is left'
}

$newHeadroomComment = '; Video memory kept free on top of the DLSS-G estimate: auto adapts to the GPU, or a number of MiB.'

Invoke-Case 'CF: the ac-dlssg.ini the install writes has the M3 keys with their defaults' {
    $game = New-FakeGame 'CF' -NoDxgi
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $cfg = Join-Path $game 'ac-dlssg\ac-dlssg.ini'
    $lines = @([IO.File]::ReadAllLines($cfg))
    foreach ($kv in @('proxy_without_fg=0', 'tag_without_fg=0', 'fg_vram_headroom_mib=auto', 'fg_multiplier=2',
            'camera_flip_handedness=0', 'camera_negate_side=0', 'mfg_unlocker=1')) {
        $i = [array]::IndexOf($lines, $kv)
        Check ($i -gt 0 -and $lines[$i - 1].StartsWith(';')) "config has $kv under a comment"
    }
    $i = [array]::IndexOf($lines, 'fg_vram_headroom_mib=auto')
    Check ($i -gt 0 -and $lines[$i - 1] -ceq $newHeadroomComment) 'the headroom comment says what auto and a number do'
    $bridge = [array]::IndexOf($lines, '[bridge]')
    Check ($bridge -ge 0 -and [array]::IndexOf($lines, 'camera_negate_side=0') -gt $bridge) 'the keys are in [bridge]'
    Check (@($lines | Where-Object { $_ -match '^[a-z_]+=' } | ForEach-Object { ($_ -split '=')[0] } | Group-Object | Where-Object { $_.Count -gt 1 }).Count -eq 0) 'no key twice'

    # An existing ini is kept; the install names the M3 keys it lacks.
    $game = New-FakeGame 'CF2' -NoDxgi
    $old = Join-Path $game 'ac-dlssg\ac-dlssg.ini'
    $oldBytes = Get-Utf8Bytes "[bridge]`r`nenabled=1`r`nproxy_without_fg=1`r`n"
    Write-Bytes $old $oldBytes
    $r = Install $game $dllV1
    Check ($r.Code -eq 0 -and (Test-SameBytes (Read-Bytes $old) $oldBytes)) 'an existing ini is kept byte for byte'
    Check ($r.Text -match 'tag_without_fg' -and $r.Text -match 'camera_negate_side' -and $r.Text -notmatch 'lacks [^\r\n]*proxy_without_fg') 'the install names the M3 keys the existing ini lacks'
    $r = Uninstall $game -RemoveData
    Check ($r.Code -eq 0) 'uninstall exits 0'
}

# The default headroom blocks earlier installs wrote. The first installs
# wrote 512 (it kept DLSS-G off on the 4 GB laptop); from 2026-09-29 0.
$oldHeadroomBlock512 = "; Video memory (MiB) that must stay free in the budget before DLSS-G is turned on.`r`nfg_vram_headroom_mib=512"
$oldHeadroomComment0 = '; Extra video memory (MiB) that must stay free on top of the DLSS-G estimate before it is turned on (0 = only the estimate).'
$newHeadroomBlock = "$newHeadroomComment`r`nfg_vram_headroom_mib=auto"

# The ac-dlssg.ini of the first installs (tools\dev-install.ps1 at 9c60af4),
# with $Top right under [bridge].
function Get-OldDefaultIni([string]$Top = '') {
    $lines = @('; ac-dlssg settings. Written by tools\dev-install.ps1; edit freely.', '[bridge]')
    if ($Top) { $lines += $Top }
    $lines += @('enabled=1', 'start_with_fg=1', 'hotkey=ctrl+f10',
        '; max_frame_latency=1..16 overrides the value CSP sets; unset by default.', 'log_level=debug',
        '; Frame generation (M3). When Streamline says this GPU cannot run DLSS-G (an RTX 30',
        '; without the dlssg_for_sm86 files), 0 lets the game run without the bridge;',
        '; 1 keeps the bridge presenting without frame generation.', 'proxy_without_fg=0',
        '; 1 sets the DLSS-G tags and constants every frame even while DLSS-G is',
        '; unsupported or off (a test switch).', 'tag_without_fg=0',
        '; Video memory (MiB) that must stay free in the budget before DLSS-G is turned on.',
        'fg_vram_headroom_mib=512',
        '; Camera checks for frame generation: 1 takes the other side of the CSP camera',
        '; as the screen''s right (mirrors the reprojection).', 'camera_flip_handedness=0',
        '; 1 negates only the right vector DLSS-G receives; the matrices stay.', 'camera_negate_side=0')
    return ($lines -join "`r`n") + "`r`n"
}

Invoke-Case 'CF3: an upgrade turns the old default headroom block into auto and keeps a user''s value' {
    # The friend's laptop: fg_vram_headroom_mib=0 added by hand under
    # [bridge], above the first installs' default block with 512.
    $game = New-FakeGame 'CF3' -NoDxgi
    $cfg = Join-Path $game 'ac-dlssg\ac-dlssg.ini'
    $old = Get-OldDefaultIni 'fg_vram_headroom_mib=0'
    Write-Text $cfg $old
    $r = Install $game $dllV1
    Check ($r.Code -eq 0) 'install exits 0'
    $expected = $old.Replace($oldHeadroomBlock512, $newHeadroomBlock)
    Check ($expected -cne $old) 'the test ini has the old block'
    Check (Test-SameBytes (Read-Bytes $cfg) (Get-Utf8Bytes $expected)) 'only the old block changed, every other byte kept'
    Check ($r.Text -match 'updated the old default fg_vram_headroom_mib=512 to auto') 'the install says it updated the block'
    Check ($r.Text -match 'kept the existing') 'the ini is still the kept one'
    # Once updated, a re-run has nothing to update.
    $r = Install $game $dllV1
    Check ($r.Code -eq 0 -and $r.Text -notmatch 'updated the old default' -and
        (Test-SameBytes (Read-Bytes $cfg) (Get-Utf8Bytes $expected))) 'a re-run changes nothing'
    $r = Uninstall $game -RemoveData
    Check ($r.Code -eq 0) 'uninstall exits 0'

    # A 512 without the old comment is the user's choice: kept byte for byte.
    $game = New-FakeGame 'CF3b' -NoDxgi
    $cfg = Join-Path $game 'ac-dlssg\ac-dlssg.ini'
    $mine = Get-Utf8Bytes "[bridge]`r`nenabled=1`r`n; mine`r`nfg_vram_headroom_mib=512`r`n"
    Write-Bytes $cfg $mine
    $r = Install $game $dllV1
    Check ($r.Code -eq 0 -and (Test-SameBytes (Read-Bytes $cfg) $mine)) 'a user''s 512 is kept byte for byte'
    Check ($r.Text -notmatch 'updated the old default') 'nothing is reported as updated'
    # The old comment above another value is the user's value too.
    $edited = Get-Utf8Bytes ((Get-OldDefaultIni).Replace('fg_vram_headroom_mib=512', 'fg_vram_headroom_mib=1024'))
    Write-Bytes $cfg $edited
    $r = Install $game $dllV1
    Check ($r.Code -eq 0 -and (Test-SameBytes (Read-Bytes $cfg) $edited)) 'the old comment above 1024 is kept byte for byte'

    # The 0 default of 2026-09-29, LF line endings and no final newline: the
    # line endings stay as they are.
    $lf = "[bridge]`nenabled=1`n$oldHeadroomComment0`nfg_vram_headroom_mib=0`ncamera_negate_side=0"
    Write-Text $cfg $lf
    $r = Install $game $dllV1
    $expected = "[bridge]`nenabled=1`n$newHeadroomComment`nfg_vram_headroom_mib=auto`ncamera_negate_side=0"
    Check ($r.Code -eq 0 -and (Test-SameBytes (Read-Bytes $cfg) (Get-Utf8Bytes $expected))) 'the 0 default block becomes auto with LF kept'
    Check ($r.Text -match 'updated the old default fg_vram_headroom_mib=0 to auto') 'the install says it updated the 0 block'
    $r = Uninstall $game -RemoveData
    Check ($r.Code -eq 0) 'uninstall exits 0'

    # An install that fails after the update puts the old ini back.
    $game = New-FakeGame 'CF3c'
    $ini = Join-Path $game 'ReShade.ini'
    Write-Bytes $ini (Get-Utf8Bytes $simpleIni)
    $cfg = Join-Path $game 'ac-dlssg\ac-dlssg.ini'
    $old = Get-OldDefaultIni
    Write-Text $cfg $old
    $lock = [IO.File]::Open($ini, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $r = Install $game $dllV1
    } finally {
        $lock.Dispose()
    }
    Check ($r.Code -ne 0 -and $r.Text -match 'FAILED:') 'the install fails at ReShade.ini'
    Check (Test-SameBytes (Read-Bytes $cfg) (Get-Utf8Bytes $old)) 'the old ini is back byte for byte'
}

# ---------------------------------------------------------------------------
# The friend test package (tools\make-test-package.ps1): built from the fake
# bridge DLL into -FakeRoot, then used from its own layout, with no repo.

function Get-ZipEntryNames([string]$Zip) {
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::OpenRead($Zip)
    try { return @($archive.Entries | ForEach-Object { $_.FullName.Replace('\', '/') }) } finally { $archive.Dispose() }
}

# The text of one zip entry (forward slashes), or $null when there is none.
function Get-ZipEntryText([string]$Zip, [string]$Name) {
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        $entry = @($archive.Entries | Where-Object { $_.FullName.Replace('\', '/') -eq $Name }) | Select-Object -First 1
        if (-not $entry) { return $null }
        $reader = New-Object System.IO.StreamReader($entry.Open(), $utf8)
        try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
    } finally {
        $archive.Dispose()
    }
}

# The package is built once, from the fake bridge DLL; PK checks the build,
# and the SP cases each use their own copy of it (their own deps\ folder).
$script:testPackage = $null
function Get-TestPackage {
    if ($script:testPackage) { return $script:testPackage }
    $out = Join-Path $FakeRoot 'package'
    $eap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $text = @(& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $packageScript -Dll $dllV1 `
                -DrsHelper $drsFakeExe -OutDir $out -Version '9.8.7' 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $eap
    }
    $script:testPackage = [pscustomobject]@{ Code = $code; Text = $text; Dir = (Join-Path $out 'ac-dlssg-9.8.7') }
    return $script:testPackage
}

function New-PackageCopy([string]$Name) {
    $p = Get-TestPackage
    if ($p.Code -ne 0) { throw 'make-test-package failed; see the PK case' }
    $dest = Join-Path $FakeRoot "packages\$Name\$(Split-Path -Leaf $p.Dir)"
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    # As built: without files\deps and the log zips that the PK case adds.
    foreach ($item in @(Get-ChildItem -LiteralPath $p.Dir -Force)) {
        if ($item.PSIsContainer -and @('files', 'tools') -contains $item.Name) {
            $sub = Join-Path $dest $item.Name
            New-Item -ItemType Directory -Path $sub -Force | Out-Null
            foreach ($child in @(Get-ChildItem -LiteralPath $item.FullName -Force | Where-Object { $_.Name -ne 'deps' -and $_.Name -notlike 'ac-dlssg-logs-*' })) {
                Copy-Item -LiteralPath $child.FullName -Destination $sub -Recurse
            }
        } else {
            Copy-Item -LiteralPath $item.FullName -Destination $dest -Recurse
        }
    }
    return $dest
}

# Runs a package .bat through cmd.exe, with -FakeRoot as the current folder
# and an empty stdin; the same safety net as Invoke-Tool. The launchers the
# install puts into <game>\ac-dlssg work on the game folder they are in, so
# one of those under -FakeRoot needs no -GameDir. StdErr is what cmd.exe and
# the scripts wrote to stderr ("The batch file cannot be found" lands there).
function Invoke-Bat([string]$Bat, [string[]]$Arguments) {
    $batDir = Split-Path -Parent $Bat
    $installed = (Test-UnderFakeRoot $Bat) -and (Split-Path -Leaf $batDir) -eq 'ac-dlssg' -and
        (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $batDir) 'acs.exe') -PathType Leaf)
    $i = [array]::IndexOf($Arguments, '-GameDir')
    if (($i -ge 0 -or -not $installed) -and ($i -lt 0 -or $i + 1 -ge $Arguments.Count -or -not (Test-UnderFakeRoot $Arguments[$i + 1]))) {
        throw "refusing to run $Bat without a -GameDir under $FakeRoot"
    }
    $Arguments = Add-KeepSmoothMotion $Bat $Arguments
    Assert-PackageArguments $Bat $Arguments
    $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $stdin = Join-Path $tempDir "bat-$id-in.txt"
    $stdout = Join-Path $tempDir "bat-$id-out.txt"
    $stderr = Join-Path $tempDir "bat-$id-err.txt"
    [IO.File]::WriteAllText($stdin, '')
    $argText = (@($Arguments | ForEach-Object { ConvertTo-CommandLineArg $_ })) -join ' '
    $proc = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\cmd.exe') -ArgumentList ('/d /c ""' + $Bat + '" ' + $argText + '"') `
        -WorkingDirectory $FakeRoot -RedirectStandardInput $stdin -RedirectStandardOutput $stdout -RedirectStandardError $stderr -NoNewWindow -PassThru
    # Opened now, so that the exit code is still there after the wait.
    [void]$proc.Handle
    if (-not $proc.WaitForExit(600000)) {
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        throw "$Bat did not end within 10 minutes"
    }
    $oem = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
    $errText = [IO.File]::ReadAllText($stderr, $oem)
    $text = [IO.File]::ReadAllText($stdout, $oem) + $errText
    foreach ($line in ($text -split "`r?`n")) { if ($line) { Write-Host "      | $line" } }
    return [pscustomobject]@{ Code = $proc.ExitCode; Text = $text; StdErr = $errText }
}

# dlssg_for_sm86 fixtures: a fake version.dll and dlssg_sm86.ini, and pins
# files for them, correct ones and ones that each get one value wrong.
$spoofNames = @('version.dll', 'dlssg_sm86.ini')
$spoofSrc = Join-Path $FakeRoot 'spoof\src'
New-FakePeDll (Join-Path $spoofSrc 'version.dll') @('GetFileVersionInfoW', 'VerQueryValueW') -Salt '-spoof'
Write-Text (Join-Path $spoofSrc 'dlssg_sm86.ini') "; fake dlssg_for_sm86 settings for the tests`r`n[general]`r`nlog=1`r`n"

function New-SpoofPinsFile([string]$Name, [hashtable]$Wrong = @{}) {
    $pins = [ordered]@{}
    foreach ($n in $spoofNames) {
        $f = Join-Path $spoofSrc $n
        $pins[$n] = [ordered]@{ gitSha1 = (Get-GitBlobSha1 $f); sha256 = (Get-Sha $f); size = (Get-Item -LiteralPath $f).Length }
    }
    foreach ($n in $Wrong.Keys) { foreach ($k in $Wrong[$n].Keys) { $pins[$n][$k] = $Wrong[$n][$k] } }
    $path = Join-Path $FakeRoot "spoof\pins-$Name.json"
    Write-Text $path ($pins | ConvertTo-Json -Depth 4)
    return $path
}
$spoofPins = New-SpoofPinsFile 'good'

# MFG-Unlocker fixtures: a stand-in for the release asset (a zip that holds
# a fake MFGUnlocker.dll exporting MfgUnlockSingleModuleQuery, never the
# real one) and pins files for it, correct ones and ones that each get one
# value wrong. The package install takes the zip from -MfgSourceDir.
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$mfgDll = Join-Path $FakeRoot 'mfg\dll\MFGUnlocker.dll'
New-FakePeDll $mfgDll @('MfgUnlockSingleModuleQuery', 'GetFileVersionInfoW', 'VerQueryValueW') -Salt '-mfg'
$mfgAsset = Get-MfgAsset

# A zip with these entries: name in the zip -> file to store.
function New-MfgZip([string]$Zip, [hashtable]$Entries) {
    New-Item -ItemType Directory -Path (Split-Path -Parent $Zip) -Force | Out-Null
    if (Test-Path -LiteralPath $Zip) { Remove-Item -LiteralPath $Zip -Force }
    $archive = [System.IO.Compression.ZipFile]::Open($Zip, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($name in $Entries.Keys) {
            [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $Entries[$name], $name)
        }
    } finally {
        $archive.Dispose()
    }
    return $Zip
}

$mfgSrc = Join-Path $FakeRoot 'mfg\src'
$mfgZip = New-MfgZip (Join-Path $mfgSrc $mfgAsset) @{ 'MFGUnlocker.dll' = $mfgDll }

function New-MfgPinsFile([string]$Name, [string]$Zip = $mfgZip, [hashtable]$Wrong = @{}) {
    $pins = [ordered]@{ zipSize = (Get-Item -LiteralPath $Zip).Length; zipSha256 = (Get-Sha $Zip); dllSha256 = (Get-Sha $mfgDll) }
    foreach ($k in $Wrong.Keys) { $pins[$k] = $Wrong[$k] }
    $path = Join-Path $FakeRoot "mfg\pins-$Name.json"
    Write-Text $path ($pins | ConvertTo-Json -Depth 3)
    return $path
}
$mfgPins = New-MfgPinsFile 'good'

function Get-MfgArgs([string]$Gpu, [string]$Pins = $mfgPins, [string]$Source = $mfgSrc) {
    return @('-GpuDeviceIds', $Gpu, '-SpoofSourceDir', $spoofSrc, '-SpoofPins', $spoofPins, '-MfgSourceDir', $Source, '-MfgPins', $Pins)
}

function Get-MfgTarget([string]$Game) { return Join-Path $Game 'ac-dlssg\mfg\version.dll' }
function Get-StagedMfgDir([string]$Pkg) { return Join-Path $Pkg "files\deps\$(Get-MfgStageDirName)" }

function Get-MfgRecord($Manifest) {
    if (-not $Manifest.PSObject.Properties['mfgUnlocker'] -or -not $Manifest.mfgUnlocker) { return $null }
    return $Manifest.mfgUnlocker
}

function Test-MfgInstalled([string]$Game) {
    $t = Get-MfgTarget $Game
    return (Test-Path -LiteralPath $t -PathType Leaf) -and (Get-Sha $t) -eq (Get-Sha $mfgDll)
}

# What MFG-Unlocker itself writes while the game runs (from its source,
# tag v1.5.0): its settings next to acs.exe, its log in %TEMP% (here the
# fake TEMP under -FakeRoot), named after acs.exe's path.
function Add-MfgOwnFiles([string]$Game) {
    $own = @()
    foreach ($n in @('RTXMFG-Universal.json', 'RTXMFG-Universal.status.json', 'RTX40MFG-UI.ini', 'RTX40MFG-UI-layout.ini')) {
        $own += Join-Path $Game $n
    }
    $stem = Get-MfgLogStem (Join-Path $Game 'acs.exe')
    foreach ($suffix in @('.log', '.previous.log', '-intervals.csv')) { $own += Join-Path $env:TEMP "$stem$suffix" }
    foreach ($f in $own) { Write-Text $f "written by the MFG-Unlocker stand-in`r`n" }
    return $own
}

$mfgNoticePatterns = @('dashdogy', 'MIT', 'Intel XeSS', 'not an NVIDIA project', 'section 4\.d', 'NVIDIA RTX SDKs License',
    'in memory', 'no file on disk', 'Backspace', 'Follow game', 'longer to load', 'install\.bat -NoMfgUnlocker',
    'github\.com/dashdogy/MFG-Unlocker')

function Get-SpoofArgs([string]$Gpu, [string]$Pins = $spoofPins) {
    return @('-GpuDeviceIds', $Gpu, '-SpoofSourceDir', $spoofSrc, '-SpoofPins', $Pins, '-MfgSourceDir', $mfgSrc, '-MfgPins', $mfgPins)
}

function Invoke-PackageInstall([string]$Pkg, [string]$Game, [string[]]$Extra) {
    return Invoke-Tool (Join-Path $Pkg 'scripts\install.ps1') (@('-GameDir', $Game, '-StreamlineDir', $slReal, '-NoPause', '-NoElevate') + @($Extra))
}

function Invoke-PackageUninstall([string]$Pkg, [string]$Game, [switch]$RemoveData, [string[]]$Extra = @()) {
    $a = @('-GameDir', $Game, '-NoPause', '-NoElevate')
    if ($RemoveData) { $a += '-RemoveData' }
    return Invoke-Tool (Join-Path $Pkg 'scripts\uninstall.ps1') (@($a) + @($Extra))
}

function Get-SpoofRecord($Manifest, [string]$Name) {
    if (-not $Manifest.PSObject.Properties['spoof'] -or -not $Manifest.spoof) { return $null }
    $rec = @($Manifest.spoof.files | Where-Object { $_.path -eq $Name })
    if ($rec.Count -ne 1) { return $null }
    return $rec[0]
}

function Test-SpoofInstalled([string]$Game) {
    foreach ($n in $spoofNames) {
        $p = Join-Path $Game $n
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $false }
        if ((Get-Sha $p) -ne (Get-Sha (Join-Path $spoofSrc $n))) { return $false }
    }
    return $true
}

function Test-NoSpoofFiles([string]$Game) {
    return @($spoofNames | Where-Object { Test-Path -LiteralPath (Join-Path $Game $_) }).Count -eq 0
}

function Get-StagedSpoofDir([string]$Pkg) { return Join-Path $Pkg 'files\deps\dlssg_for_sm86-0.3.5' }

# Every file below $Dir with its hash, for "nothing changed" checks.
function Get-TreeState([string]$Dir) {
    return (@(Get-ChildItem -LiteralPath $Dir -Recurse -Force | Sort-Object FullName | ForEach-Object {
                if ($_.PSIsContainer) { "$($_.FullName)|dir" } else { "$($_.FullName)|$(Get-Sha $_.FullName)" }
            }) -join "`n")
}

# The uninstaller and log collector that the package install puts into
# <game>\ac-dlssg, each with the repository file it is a copy of (the
# driver-profile helper: the fake build's); the package carries them in
# files\ac-dlssg. scripts\tools.json has no source: make-test-package.ps1
# writes it, the list of the others with their hashes.
$toolSources = [ordered]@{
    'ac-dlssg\uninstall.bat'               = 'package\installed\uninstall.bat'
    'ac-dlssg\collect-logs.bat'            = 'package\installed\collect-logs.bat'
    'ac-dlssg\ac-dlssg-drs.exe'            = $drsFakeExe
    'ac-dlssg\scripts\uninstall.ps1'       = 'package\uninstall.ps1'
    'ac-dlssg\scripts\dev-uninstall.ps1'   = 'dev-uninstall.ps1'
    'ac-dlssg\scripts\dev-common.ps1'      = 'dev-common.ps1'
    'ac-dlssg\scripts\collect-logs.ps1'    = 'collect-logs.ps1'
    'ac-dlssg\scripts\collect-sysinfo.ps1' = 'collect-sysinfo.ps1'
    'ac-dlssg\scripts\tools.json'          = $null
}
$toolRels = @($toolSources.Keys | Sort-Object)

# The file a tool is a copy of: a repository file under tools\, or the fake build's helper.
function Get-ToolSource([string]$Rel) {
    $source = $toolSources[$Rel]
    if ([IO.Path]::IsPathRooted($source)) { return $source }
    return Join-Path $tools $source
}

# The tool files in <game>\ac-dlssg: the .bat files at its top and everything in scripts\.
function Get-ToolFiles([string]$Game) {
    $data = Join-Path $Game 'ac-dlssg'
    if (-not (Test-Path -LiteralPath $data -PathType Container)) { return @() }
    $found = @(Get-ChildItem -LiteralPath $data -File -Force -Filter '*.bat' | ForEach-Object { "ac-dlssg\$($_.Name)" })
    if (Test-Path -LiteralPath (Join-Path $data 'ac-dlssg-drs.exe')) { $found += 'ac-dlssg\ac-dlssg-drs.exe' }
    $scripts = Join-Path $data 'scripts'
    if (Test-Path -LiteralPath $scripts) {
        $found += @(Get-ChildItem -LiteralPath $scripts -Recurse -Force | ForEach-Object { 'ac-dlssg\scripts\' + $_.FullName.Substring($scripts.Length + 1) })
    }
    return @($found | Sort-Object)
}

# True when <game>\ac-dlssg holds exactly the tool files, each a copy of its
# repository file, and scripts\tools.json lists each of those with its hash.
function Test-ToolsInstalled([string]$Game) {
    if ((@(Get-ToolFiles $Game) -join '|') -ne ($toolRels -join '|')) { return $false }
    foreach ($rel in $toolRels) {
        if ($toolSources[$rel]) {
            if ((Get-Sha (Join-Path $Game $rel)) -ne (Get-Sha (Get-ToolSource $rel))) { return $false }
            continue
        }
        $list = Read-Manifest (Join-Path $Game $rel)
        $want = @($toolRels | Where-Object { $toolSources[$_] } | ForEach-Object { "$_|$(Get-Sha (Get-ToolSource $_))" } | Sort-Object)
        $got = @($list.files | ForEach-Object { "$($_.path)|$($_.sha256)" } | Sort-Object)
        if (($got -join "`n") -ne ($want -join "`n")) { return $false }
    }
    return $true
}

function Test-NoTools([string]$Game) { return @(Get-ToolFiles $Game).Count -eq 0 }

# True when the manifest records exactly the tool files, with their hashes in the game folder.
function Test-ToolsRecorded($Manifest, [string]$Game) {
    if (-not $Manifest.PSObject.Properties['tools'] -or -not $Manifest.tools) { return $false }
    $records = @($Manifest.tools.files)
    if ((@($records | ForEach-Object { [string]$_.path } | Sort-Object) -join '|') -ne ($toolRels -join '|')) { return $false }
    foreach ($rec in $records) {
        $path = Join-Path $Game ([string]$rec.path)
        if (-not (Test-Path -LiteralPath $path -PathType Leaf) -or [string]$rec.sha256 -ne (Get-Sha $path)) { return $false }
    }
    return $true
}

$spoofNoticePatterns = @('sdli1995', 'Coldwood1026', 'no LICENSE file', 'nvngx_dlssg\.dll', 'section 4\.d', 'NVIDIA RTX SDKs License',
    'github\.com/sdli1995/dlssg_for_sm86')

Invoke-Case 'PK: the friend test package' {
    $p = Get-TestPackage
    $p.Text | ForEach-Object { Write-Host "      | $_" }
    Check ($p.Code -eq 0) 'make-test-package exits 0'
    $pkg = $p.Dir
    $zip = "$pkg.zip"
    Check ((Test-Path -LiteralPath $pkg -PathType Container) -and (Test-Path -LiteralPath $zip -PathType Leaf)) 'the package folder and the zip next to it exist'
    $expected = @('install.bat', 'files/ac-dlssg.dll', 'scripts/install.ps1', 'scripts/uninstall.ps1', 'scripts/collect-logs.ps1',
        'scripts/collect-sysinfo.ps1', 'scripts/dev-common.ps1', 'scripts/dev-install.ps1', 'scripts/dev-uninstall.ps1',
        'scripts/fetch-deps.ps1', 'tools/uninstall.bat', 'tools/collect-logs.bat', 'docs/README-test.txt', 'docs/README.md',
        'docs/README.ru.md', 'docs/LICENSE', 'docs/EXCEPTIONS.md', 'docs/THIRD_PARTY_NOTICES.txt', 'docs/INSTALL.md',
        'docs/INSTALL.ru.md') +
        @($toolSources.Keys | ForEach-Object { 'files/' + $_.Replace('\', '/') }) +
        @($luaRealFiles | ForEach-Object { 'files/apps/lua/AcDlssg/' + $_.Replace('\', '/') })
    $files = @(Get-ChildItem -LiteralPath $pkg -Recurse -File | ForEach-Object { $_.FullName.Substring($pkg.Length + 1).Replace('\', '/') } | Sort-Object)
    Check (($files -join '|') -eq (($expected | Sort-Object) -join '|')) "the package holds exactly the expected files ($($files -join ', '))"
    $dlls = @($files | Where-Object { $_ -like '*.dll' })
    Check ($dlls.Count -eq 1 -and $dlls[0] -eq 'files/ac-dlssg.dll') 'the package holds no DLL other than files\ac-dlssg.dll'
    $exes = @($files | Where-Object { $_ -like '*.exe' })
    Check ($exes.Count -eq 1 -and $exes[0] -eq 'files/ac-dlssg/ac-dlssg-drs.exe') 'the only program in the package is the driver-profile helper files\ac-dlssg\ac-dlssg-drs.exe'
    Check ((Get-Sha (Join-Path $pkg 'files\ac-dlssg\ac-dlssg-drs.exe')) -eq (Get-Sha $drsFakeExe)) 'the package helper is the given build'
    $rootFiles = @(Get-ChildItem -LiteralPath $pkg -File -Force | ForEach-Object { $_.Name })
    $rootDirs = @(Get-ChildItem -LiteralPath $pkg -Directory -Force | ForEach-Object { $_.Name } | Sort-Object)
    Check (($rootFiles -join '|') -eq 'install.bat' -and ($rootDirs -join '|') -eq 'docs|files|scripts|tools') "the package root holds only install.bat and the folders docs, files, scripts, tools ($(@($rootFiles + $rootDirs) -join ', '))"
    foreach ($f in @('README.md', 'README.ru.md', 'LICENSE', 'EXCEPTIONS.md', 'THIRD_PARTY_NOTICES.txt', 'docs\INSTALL.md',
            'docs\INSTALL.ru.md')) {
        $leaf = Split-Path -Leaf $f
        if ($f -like '*.md') {
            # The Markdown docs are the repository's, without Patreon badges and with each Patreon link reduced to its text.
            $repoText = [System.IO.File]::ReadAllText((Join-Path $tools "..\$f"))
            $repoText = [regex]::Replace($repoText, ' ?\[!\[[^\]]*\]\([^)\s]*\)\]\(https?://(?:www\.)?patreon\.com/[^)\s]*\)', '')
            $want = [regex]::Replace($repoText, '\[([^\]]+)\]\(https?://(?:www\.)?patreon\.com/[^)\s]*\)', '$1')
            Check ([System.IO.File]::ReadAllText((Join-Path $pkg "docs\$leaf")) -ceq $want) "docs\$leaf is the repository's $f without its Patreon links"
        } else {
            Check ((Get-Sha (Join-Path $pkg "docs\$leaf")) -eq (Get-Sha (Join-Path $tools "..\$f"))) "docs\$leaf is the repository's $f"
        }
    }
    $patreonDocs = @(Get-ChildItem -LiteralPath (Join-Path $pkg 'docs') -File | Where-Object { [System.IO.File]::ReadAllText($_.FullName) -match '(?i)patreon\.com' } | ForEach-Object { $_.Name })
    Check ($patreonDocs.Count -eq 0) "no document in the package links to Patreon ($($patreonDocs -join ', '))"
    Check ([System.IO.File]::ReadAllText((Join-Path $pkg 'docs\README.md')) -match 'Patreon') 'README.md in the package still says where CSP preview builds come from'
    Check ((Test-Path -LiteralPath $zip -PathType Leaf) -and (Split-Path -Leaf $zip) -eq 'ac-dlssg-9.8.7.zip') 'the zip is ac-dlssg-<version>.zip, without -test'
    $bats = @(Get-ChildItem -LiteralPath $pkg -Recurse -File -Filter '*.bat')
    Check (@($bats | Where-Object { $b = Read-Bytes $_.FullName; @($b | Where-Object { $_ -gt 0x7E }).Count -gt 0 -or $utf8.GetString($b) -match '[^\r]\n' }).Count -eq 0) 'the .bat files are ASCII with CRLF line ends'
    $entries = @(Get-ZipEntryNames $zip | Where-Object { -not $_.EndsWith('/') })
    $zipDlls = @($entries | Where-Object { $_ -like '*.dll' })
    Check ($zipDlls.Count -eq 1 -and $zipDlls[0] -eq 'ac-dlssg-9.8.7/files/ac-dlssg.dll') 'the zip holds no DLL other than files\ac-dlssg.dll'
    Check (@($entries | Where-Object { $_ -match '(?i)nvngx|dlssg_sm86|sl\.[a-z_]+\.dll|version\.dll|mfgunlocker|rtxmfg|rtx[34]0mfg|\.asi$' }).Count -eq 0) 'no NVIDIA, dlssg_for_sm86 or MFG-Unlocker file in the zip'
    Check ($entries.Count -eq $expected.Count) 'the zip holds the same files as the folder'
    Check ((Get-Sha (Join-Path $pkg 'files\ac-dlssg.dll')) -eq (Get-Sha $dllV1)) 'the package DLL is the given build'
    $readme = Read-Bytes (Join-Path $pkg 'docs\README-test.txt')
    $readmeText = $utf8.GetString($readme)
    Check ((Test-HasBom $readme) -and $readmeText -match '[Ѐ-ӿ]') 'README-test.txt is UTF-8 with a BOM, in Russian'
    Check ($readmeText -match 'install\.bat' -and $readmeText -match 'tools\\collect-logs\.bat' -and $readmeText -match 'tools\\uninstall\.bat' -and
        $readmeText -notmatch '\.ps1' -and $readmeText -match '9\.8\.7' -and
        $readmeText -match (Get-Sha $dllV1)) 'README-test.txt names install.bat and the two tools\ files (no .ps1), the version and the DLL hash'
    Check ($readmeText -match 'ac-dlssg\\uninstall\.bat' -and $readmeText -match 'ac-dlssg\\collect-logs\.bat') 'README-test.txt names uninstall.bat and collect-logs.bat in the game folder''s ac-dlssg'
    Check ($readmeText -match (Get-Sha $drsFakeExe) -and $readmeText -match 'ac-dlssg-drs\.exe' -and $readmeText -match 'KeepSmoothMotion') 'README-test.txt names the driver-profile helper with its hash, and -KeepSmoothMotion'
    # Russian patterns as \u escapes: Windows PowerShell reads this BOM-less file in the ANSI code page.
    Check ($readmeText -match '\u0433\u0435\u043d\u0435\u0440\u0430\u0446\u0438[\u044f\u044e] \u043a\u0430\u0434\u0440\u043e\u0432' -and
        $readmeText -notmatch '\u0435\u0449\u0451\s+\u0432\u044b\u043a\u043b\u044e\u0447\u0435\u043d\u0430') 'README-test.txt says the build contains frame generation'
    Check ($readmeText -match 'RTX 30' -and $readmeText -match 'dlssg_for_sm86' -and $readmeText -match '(?i)ctrl\s*\+\s*f10' -and
        $readmeText -match 'apps\\lua\\AcDlssg') 'README-test.txt covers RTX 30, dlssg_for_sm86, Ctrl+F10 and the Lua app'
    $urls = @([regex]::Matches($readmeText, 'https?://[^\s)\u00bb"]+') | ForEach-Object { $_.Value.TrimEnd('.', ',') } | Sort-Object -Unique)
    # The RTX 20 testers report through the project's own issues page.
    Check (($urls -join ' ') -eq 'https://github.com/dashdogy/MFG-Unlocker https://github.com/flopsy2iqq/ac-dlssg/issues https://github.com/sdli1995/dlssg_for_sm86') "the only links are the dlssg_for_sm86 and MFG-Unlocker repositories and this project's issues, no binary and no Patreon ($($urls -join ', '))"
    Check ($readmeText -match 'RTX 40' -and $readmeText -match 'MFG-Unlocker' -and $readmeText -match 'NoMfgUnlocker' -and
        $readmeText -match 'ac-dlssg\\mfg') 'README-test.txt covers RTX 40, MFG-Unlocker, -NoMfgUnlocker and ac-dlssg\mfg'
    Check ($readmeText -notmatch '(?i)defender|\u0430\u043d\u0442\u0438\u0432\u0438\u0440\u0443\u0441|\u0438\u0441\u043a\u043b\u044e\u0447\u0435\u043d\u0438|\u043e\u0442\u043a\u043b\u044e\u0447|smartscreen|smart app control') 'README-test.txt asks for no security feature to be turned off'

    # install.ps1 from the package layout, standalone, Streamline from
    # -StreamlineDir and dlssg_for_sm86 from the fixtures (no download), on a
    # laptop with an Intel GPU and an RTX 3050 Ti Laptop GPU.
    $game = New-FakeGame 'PK' -NoDxgi
    $r = Invoke-Bat (Join-Path $pkg 'install.bat') (@('-GameDir', $game, '-StreamlineDir', $slReal, '-NoPause', '-NoElevate') +
        (Get-SpoofArgs '8086:9A49,10DE:25A0'))
    Check ($r.Code -eq 0) 'install.bat, started from another folder, exits 0'
    Check ($r.Text -match 'mode: standalone') 'it installs in standalone mode (Auto, no dxgi.dll)'
    Check ((Get-Sha (Get-GameDxgi $game)) -eq (Get-Sha $dllV1)) 'the package DLL is <game>\dxgi.dll'
    Check (Test-SlMatches $game $slReal) 'the Streamline files are installed'
    Check ((Get-Manifest $game).mode -eq 'standalone') 'the manifest records standalone mode'
    Check (Test-LuaMatches $game $luaReal) 'the package installs the Lua app into apps\lua\AcDlssg'
    Check (Test-SpoofInstalled $game) 'the RTX 3050 Ti Laptop GPU gets dlssg_for_sm86 next to acs.exe'
    Check ($r.Text -match '10DE:25A0' -and $r.Text -notmatch '8086:9A49') 'it lists the NVIDIA adapter only'
    Check ($r.Text -match '(?i)license' -and $r.Text -match '(?i)means you accept') 'it says that installing means accepting the licenses'
    Check ($r.Text -notmatch '(?i)type y|\(y/n\)|press enter to accept') 'it asks nothing'

    # collect-logs.ps1: read-only, one zip next to the script. The Assetto
    # Corsa documents folder is a fake one (-AcDocsDir) with CSP's log, in
    # which CSP writes the Lua app's lines.
    Write-Text (Join-Path $game 'ac-dlssg\logs\bridge.log') "fake bridge log`r`n"
    Write-Text (Join-Path $game 'ac-dlssg\logs\sl.log') "fake Streamline log`r`n"
    Write-Text (Join-Path $game 'dlssg_sm86\logs\loader_4242.jsonl') "{`"event`":`"fake`"}`r`n"
    Write-Text (Join-Path $game 'dlssg_sm86\logs\backend_4242.jsonl') "{`"event`":`"fake backend`"}`r`n"
    $acDocs = Join-Path $FakeRoot 'documents\Assetto Corsa'
    $cspLog = @(
        ('  98172  4350 Loading app: `' + (Get-LuaDir $game) + '`'),
        '  98200     M [Lua: App: AC DLSS-G Camera] AcDlssg: writing the camera from render.onSceneReady',
        '  98201     M [Lua: App: Other] something else',
        '  98300     M Unrelated CSP line',
        '  98400     M [Lua: App: AC DLSS-G Camera] AcDlssg: at scene ready ac.getSim().cameraPosition differs',
        '  98500     M [Lua: App: AC DLSS-G] Script error in windowMain')
    Write-Text (Join-Path $acDocs 'logs\custom_shaders_patch.log') (($cspLog -join "`r`n") + "`r`n")
    Write-Text (Join-Path $acDocs 'logs\log.txt') "fake AC log`r`n"
    $before = @(Get-ChildItem -LiteralPath $game, $acDocs -Recurse -Force -File | ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" })
    $r = Invoke-Bat (Join-Path $pkg 'tools\collect-logs.bat') @('-GameDir', $game, '-AcDocsDir', $acDocs, '-SkipSysinfo', '-NoPause')
    Check ($r.Code -eq 0) 'tools\collect-logs.bat exits 0'
    $after = @(Get-ChildItem -LiteralPath $game, $acDocs -Recurse -Force -File | ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" })
    Check (($before -join "`n") -eq ($after -join "`n")) 'collect-logs.ps1 changes nothing in the game or documents folder'
    $logZips = @(Get-ChildItem -LiteralPath (Join-Path $pkg 'tools') -Filter 'ac-dlssg-logs-*.zip' -File)
    Check ($logZips.Count -eq 1) 'collect-logs.bat writes one zip next to itself, in tools\'
    Check (@(Get-ChildItem -LiteralPath $pkg -Filter 'ac-dlssg-logs-*' -Recurse | Where-Object { $_.DirectoryName -ne (Join-Path $pkg 'tools') }).Count -eq 0) 'and nothing anywhere else'
    if ($logZips.Count -eq 1) {
        $names = @(Get-ZipEntryNames $logZips[0].FullName)
        foreach ($n in @('ac-dlssg/logs/bridge.log', 'ac-dlssg/logs/sl.log', 'ac-dlssg/ac-dlssg.ini',
                'ac-dlssg/install/dev-manifest.json', 'game-files.txt', 'collect-logs.txt', 'documents/log.txt',
                'documents/custom_shaders_patch.log', 'documents/acdlssg-lua-app.txt',
                'dlssg_sm86/logs/loader_4242.jsonl', 'dlssg_sm86/logs/backend_4242.jsonl')) {
            Check (@($names | Where-Object { $_ -like "*/$n" -or $_ -eq $n }).Count -eq 1) "the log zip holds $n"
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [System.IO.Compression.ZipFile]::OpenRead($logZips[0].FullName)
        try {
            $entry = $archive.Entries | Where-Object { $_.FullName.Replace('\', '/') -eq 'documents/acdlssg-lua-app.txt' } | Select-Object -First 1
            $luaLines = @()
            if ($entry) {
                $reader = New-Object System.IO.StreamReader($entry.Open(), $utf8)
                try { $luaLines = @($reader.ReadToEnd() -split "`r?`n" | Where-Object { $_ -and -not $_.StartsWith('#') }) } finally { $reader.Dispose() }
            }
        } finally {
            $archive.Dispose()
        }
        Check ($luaLines.Count -eq 4 -and @($luaLines | Where-Object { $_ -match 'Other|Unrelated' }).Count -eq 0) "acdlssg-lua-app.txt holds the app's four CSP log lines (both app names) and nothing else ($($luaLines.Count) lines)"
        Remove-Item -LiteralPath $logZips[0].FullName
    }
    Check (@(Get-ChildItem -LiteralPath (Join-Path $pkg 'tools') -Directory | Where-Object { $_.Name -like 'ac-dlssg-logs-*' }).Count -eq 0) 'no staging folder left'

    $r = Invoke-Bat (Join-Path $pkg 'tools\uninstall.bat') @('-GameDir', $game, '-NoPause', '-NoElevate')
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Get-GameDxgi $game))) 'tools\uninstall.bat removes dxgi.dll'
    Check (Test-NoSpoofFiles $game) 'and the dlssg_for_sm86 files it installed'
    Check (Test-NoTools $game) 'and the uninstaller and the log collector in <game>\ac-dlssg'

    # Without -StreamlineDir the package uses <package>\files\deps as
    # fetch-deps.ps1 stages it; already staged, nothing is downloaded.
    $deps = Join-Path $pkg 'files\deps'
    New-Item -ItemType Directory -Path $deps -Force | Out-Null
    $staged = Join-Path $tools '..\deps\streamline-2.14.1'
    Copy-Item -LiteralPath $staged -Destination (Join-Path $deps 'streamline-2.14.1') -Recurse
    Copy-Item -LiteralPath "$staged.sha256" -Destination (Join-Path $deps 'streamline-2.14.1.sha256')
    $r = Invoke-Tool (Join-Path $pkg 'scripts\install.ps1') @('-GameDir', $game, '-NoSpoof', '-NoMfgUnlocker', '-NoPause', '-NoElevate')
    Check ($r.Code -eq 0) 'install.ps1 without -StreamlineDir exits 0 with <package>\files\deps staged'
    Check ($r.Text -match 'present and verified' -and $r.Text -notmatch 'downloading') 'it verifies the staged Streamline and downloads nothing'
    Check ($r.Text -match 'nvngx_dlss\.license\.txt') 'it names the NVIDIA license files'
    Check ($r.Text -match '(?i)means you accept' -and $r.Text -notmatch '(?i)type y|\(y/n\)') 'it says that installing means accepting them, and asks nothing'
    Check ($r.Text -match 'skipped \(-NoSpoof\)' -and (Test-NoSpoofFiles $game)) '-NoSpoof skips dlssg_for_sm86'
    Check (Test-SlMatches $game (Join-Path $deps 'streamline-2.14.1\bin\x64')) 'the staged Streamline files are installed'
    $r = Invoke-Tool (Join-Path $pkg 'scripts\uninstall.ps1') @('-GameDir', $game, '-RemoveData', '-NoPause', '-NoElevate')
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg'))) 'uninstall.ps1 -RemoveData removes everything'
}

# ---------------------------------------------------------------------------
# dlssg_for_sm86 (spec 10): the package install.ps1 installs it on RTX 30.

Invoke-Case 'SP0: GPU table, dlssg_for_sm86 pins, and install.ps1 asks nothing (static)' {
    # The installer's device-ID table is a port of kRanges in src/gpu_info.cpp.
    $cpp = [IO.File]::ReadAllText((Join-Path $tools '..\src\gpu_info.cpp'))
    $consts = @{}
    foreach ($m in [regex]::Matches($cpp, 'constexpr uint32_t (\w+) = (0x[0-9A-Fa-f]+);')) {
        $consts[$m.Groups[1].Value] = [Convert]::ToInt32($m.Groups[2].Value, 16)
    }
    $toId = { param($t) if ($consts.ContainsKey($t)) { $consts[$t] } else { [Convert]::ToInt32($t, 16) } }
    $cppRanges = @(foreach ($m in [regex]::Matches($cpp, '\{\s*(\w+),\s*(\w+),\s*GpuArch::(\w+)\s*\}')) {
            '{0:X4}-{1:X4} {2}' -f (& $toId $m.Groups[1].Value), (& $toId $m.Groups[2].Value), $m.Groups[3].Value
        })
    $psRanges = @($script:AcdbGpuRanges | ForEach-Object { '{0:X4}-{1:X4} {2}' -f $_.First, $_.Last, $_.Arch })
    Check ($cppRanges.Count -ge 8 -and ($cppRanges -join '|') -eq ($psRanges -join '|')) "the installer's GPU table is kRanges of src/gpu_info.cpp ($($psRanges -join ', '))"
    Check ($script:AcdbFirstTuringId -eq $consts['kFirstTuringId'] -and $script:AcdbGa100First -eq $consts['kGa100First'] -and
        $script:AcdbGa100Last -eq $consts['kGa100Last']) 'the first Turing ID and the GA100 range match src/gpu_info.cpp'
    foreach ($t in @(
            @('10DE:2206', 'Ampere', $true, 'GA102, RTX 3080'),
            @('10DE:2520', 'Ampere', $true, 'GA106, RTX 3060 Laptop'),
            @('10DE:25A0', 'Ampere', $true, 'GA107, RTX 3050 Ti Laptop'),
            @('10DE:20B0', 'Ampere', $false, 'GA100, A100, SM80'),
            @('10DE:2684', 'Ada', $false, 'AD102, RTX 4090'),
            @('10DE:2B85', 'Blackwell', $false, 'GB202, RTX 5090'),
            @('10DE:1E84', 'Turing', $false, 'TU104, RTX 2070 SUPER'),
            @('10DE:2182', 'Turing', $false, 'TU116, GTX 1660 Ti'),
            @('10DE:1B80', 'OlderNvidia', $false, 'GP104, GTX 1080'),
            @('10DE:3000', 'Unknown', $false, 'not in the table'),
            @('8086:2206', 'NonNvidia', $false, 'Intel'))) {
        $a = @(Get-GpuAdapters @($t[0]))
        Check ($a.Count -eq 1 -and $a[0].Arch -eq $t[1] -and $a[0].Sm86 -eq $t[2]) "$($t[0]) ($($t[3])) is $($t[1])$(if ($t[2]) { ', SM86' })"
    }
    $two = @(Get-GpuAdapters @('8086:9A49,10DE:25A0'))
    Check ($two.Count -eq 2 -and $two[1].Id -eq '10DE:25A0' -and $two[1].Sm86) '-GpuDeviceIds "a,b" is two adapters'
    $named = @(Get-GpuAdapters @('8086:9A49=Intel(R) UHD Graphics,10DE:1F12=NVIDIA GeForce RTX 2060 with Max-Q Design'))
    Check ($named.Count -eq 2 -and $named[0].Name -eq 'Intel(R) UHD Graphics' -and $named[1].Name -eq 'NVIDIA GeForce RTX 2060 with Max-Q Design' -and
        $named[1].SpoofGpu -eq 'TuringRtx') '-GpuDeviceIds "VVVV:DDDD=name" gives the adapter that name'

    # RTX 20 (experimental) next to RTX 30 and the RTX 2050 for
    # dlssg_for_sm86: the same rule as IsTuringRtx and SpoofGpuOf in
    # src/gpu_info.cpp (a TU102..TU106 ID and "RTX" in the name), and the
    # same answers for every adapter of tests/gpu_cases.txt, which
    # tests/test_gpu_info.cpp checks against the bridge.
    Check ($script:AcdbTensorTuringFirst -eq $consts['kTensorTuringFirst'] -and $script:AcdbTensorTuringLast -eq $consts['kTensorTuringLast'] -and
        $script:AcdbTensorTuringFirst -eq 0x1E02 -and $script:AcdbTensorTuringLast -eq 0x1F76) 'the Turing range with tensor cores (TU102..TU106, 1E02-1F76) matches src/gpu_info.cpp'
    $token = [regex]::Match($cpp, 'constexpr char kRtxNameToken\[\] = "([^"]+)";')
    Check ($token.Success -and $token.Groups[1].Value -eq $script:AcdbRtxNameToken -and $script:AcdbRtxNameToken -eq 'RTX') 'the name rule is "RTX" on both sides'
    $caseLines = @([IO.File]::ReadAllLines((Join-Path $tools '..\tests\gpu_cases.txt')) | Where-Object { $_ -and -not $_.StartsWith('#') })
    $bad = @()
    foreach ($line in $caseLines) {
        $f = $line.Split('|')
        $a = @(Get-GpuAdapters @("$($f[0])=$($f[1])"))
        if ($a.Count -ne 1 -or $a[0].Name -ne $f[1] -or $a[0].Arch -ne $f[2] -or $a[0].SpoofGpu -ne $f[3] -or $a[0].Sm86 -ne ($f[3] -eq 'AmpereSm86')) {
            $bad += "$line (got $($a[0].Arch) $($a[0].SpoofGpu))"
        }
    }
    Check ($caseLines.Count -ge 45 -and $bad.Count -eq 0) "the $($caseLines.Count) adapters of tests/gpu_cases.txt get the bridge's classes ($($bad -join '; '))"
    Check ((@(Get-GpuAdapters @('10DE:1E84'))[0].SpoofGpu) -eq 'None') 'an RTX 20 ID without a name is not taken for RTX 20'
    foreach ($t in @(
            @('10DE:2206=NVIDIA GeForce RTX 3080', 'RTX 30 or RTX 2050 \(Ampere SM86\)'),
            @('10DE:25A9=NVIDIA GeForce RTX 2050 Laptop GPU', 'RTX 30 or RTX 2050 \(Ampere SM86\)'),
            @('10DE:1E84=NVIDIA GeForce RTX 2070 SUPER', 'RTX 20, Turing'),
            @('10DE:1F09=NVIDIA GeForce GTX 1660 SUPER', 'GTX 16, MX or T-series'),
            @('10DE:1F97=NVIDIA GeForce MX450', 'GTX 16, MX or T-series'),
            @('10DE:1F0B=NVIDIA CMP 40HX', 'GTX 16, MX or T-series'))) {
        $text = Get-GpuArchText @(Get-GpuAdapters @($t[0]))[0]
        Check ($text -match $t[1]) "$($t[0]) is named as $text"
    }
    # A TU102..TU106 ID whose name says neither RTX nor GTX or CMP: an RTX 20
    # before the NVIDIA driver is installed, or a Tesla T4 (which has tensor
    # cores). Still no spoof, but the text does not claim it has no tensor cores.
    foreach ($id in @('10DE:1E84=Microsoft Basic Display Adapter', '10DE:1EB8=NVIDIA Tesla T4')) {
        $a = @(Get-GpuAdapters @($id))[0]
        $text = Get-GpuArchText $a
        Check ($a.SpoofGpu -eq 'None' -and $text -match 'TU102, TU104 or TU106' -and $text -match 'name does not say RTX' -and
            $text -notmatch 'tensor cores' -and $text -notmatch 'GTX 16') "$id is named as $text"
    }
    $pnp = ConvertFrom-PnpDeviceId 'PCI\VEN_10DE&DEV_2206&SUBSYS_38971462&REV_A1\4&2B5B5B5B&0&0008'
    Check ($pnp -and $pnp.VendorId -eq 0x10DE -and $pnp.DeviceId -eq 0x2206) 'a Win32_VideoController PNPDeviceID gives vendor 10DE, device 2206'
    Check ($null -eq (ConvertFrom-PnpDeviceId 'ROOT\BASICDISPLAY\0000')) 'a PNPDeviceID without VEN_ and DEV_ gives nothing'
    $threw = $false
    try { [void](Get-GpuAdapters @('RTX 3080')) } catch { $threw = $true }
    Check $threw 'a -GpuDeviceIds value that is not VVVV:DDDD is refused'

    # The pins of spec 10, and the URL form the GitHub contents API gives.
    $pins = Get-SpoofPins ''
    Check ((@($pins.Keys) -join '|') -eq 'version.dll|dlssg_sm86.ini') 'exactly the two files version.dll and dlssg_sm86.ini'
    Check ($pins['version.dll'].gitSha1 -eq 'efd92261f2b74e0a0fb927d74bce7a1c0c2413f7' -and
        $pins['version.dll'].sha256 -eq 'c3934a09399f022504227c72df0bf8c0de55f9a08880dddde898c5262cefa838' -and
        $pins['version.dll'].size -eq 30021920) 'version.dll: git blob SHA-1, SHA-256 and size of 0.3.5'
    Check ($pins['dlssg_sm86.ini'].gitSha1 -eq '2c97d64f2239b7d511f7d0a36c16e149dd3329f6') 'dlssg_sm86.ini: git blob SHA-1 of 0.3.5'
    $loader = [regex]::Match([IO.File]::ReadAllText((Join-Path $tools '..\src\spoof_loader.h')), 'kPinnedSpoofSha256\[\]\s*=\s*"([0-9a-f]{64})"')
    Check ($loader.Success -and $loader.Groups[1].Value -eq $pins['version.dll'].sha256) 'the installer pins the version.dll the bridge loads (kPinnedSpoofSha256 in src/spoof_loader.h)'
    $urls = @($pins.Keys | ForEach-Object { Get-SpoofUrl $_ })
    Check ($urls[0] -eq 'https://raw.githubusercontent.com/sdli1995/dlssg_for_sm86/9621db573e07ed54f50c15bbb585ed9a7bdfac28/version.dll' -and
        $urls[1] -eq 'https://raw.githubusercontent.com/sdli1995/dlssg_for_sm86/9621db573e07ed54f50c15bbb585ed9a7bdfac28/dlssg_sm86.ini') "the download URLs are raw files of commit 9621db5 ($($urls -join ', '))"
    Check (@($urls | Where-Object { $_ -match '(?i)archive|alternatives|zipball|tarball' }).Count -eq 0) 'never the repository archive or alternatives/'
    $hello = Join-Path $FakeRoot 'spoof\hello.txt'
    Write-Text $hello "hello`n"
    Check ((Get-GitBlobSha1 $hello) -eq 'ce013625030ba8dba906f756967f9e9ca394464a') 'Get-GitBlobSha1 gives git''s blob id'

    # No prompt: the package scripts and the scripts they run ask nothing;
    # the only Read-Host is the last line, "Press Enter to exit".
    $entry = @((Join-Path $tools 'package\install.ps1'), (Join-Path $tools 'package\uninstall.ps1'), (Join-Path $tools 'collect-logs.ps1'))
    $helpers = @((Join-Path $tools 'dev-install.ps1'), (Join-Path $tools 'dev-uninstall.ps1'), (Join-Path $tools 'dev-common.ps1'),
        (Join-Path $tools 'fetch-deps.ps1'), (Join-Path $tools 'collect-sysinfo.ps1'))
    $prompts = @('Read-Host', 'Get-Credential', 'Out-GridView', 'pause', 'choice', 'choice.exe')
    $promptMembers = @('PromptForChoice', 'PromptForCredential', 'Prompt', 'ReadLine', 'ReadKey')
    foreach ($f in @($entry + $helpers)) {
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$tokens, [ref]$errors)
        $leaf = Split-Path -Leaf $f
        Check (@($errors).Count -eq 0) "$leaf parses"
        $commandAsts = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true))
        $readHosts = @($commandAsts | Where-Object { $_.GetCommandName() -eq 'Read-Host' })
        $bad = @($commandAsts | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ -and $_ -ne 'Read-Host' -and $prompts -contains $_ } | Sort-Object -Unique)
        $members = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true))
        $bad += @($members | Where-Object { $promptMembers -contains $_.Member.Value } | ForEach-Object { $_.Member.Value })
        Check ($bad.Count -eq 0) "$leaf has no prompt ($($bad -join ', '))"
        if ($helpers -contains $f) {
            Check ($readHosts.Count -eq 0) "$leaf has no Read-Host"
        } else {
            $text = [IO.File]::ReadAllText($f)
            Check ($readHosts.Count -eq 1 -and $readHosts[0].Extent.Text -match "Read-Host 'Press Enter to exit'") "$leaf has one Read-Host, 'Press Enter to exit'"
            Check ($text -match '(?s)IsInputRedirected.{0,200}Read-Host|NoPause.{0,300}Read-Host') "$leaf skips it with -NoPause or redirected input"
            $tail = ($text.TrimEnd() -split "`r?`n") | Select-Object -Last 2
            Check (($tail[1].Trim() -eq 'exit $code') -and ($tail[0].Trim() -eq 'Wait-BeforeClose' -or $tail[0].Trim() -eq '}')) "$leaf waits for Enter only at its very end"
            Check ($text -notmatch '(?i)type y|AcceptNvidiaLicenses') "$leaf has no license question"
        }
    }
    foreach ($f in @('package\install.ps1', 'package\uninstall.ps1', 'dev-common.ps1', 'dev-install.ps1', 'dev-uninstall.ps1', 'fetch-deps.ps1',
            'make-test-package.ps1', 'collect-logs.ps1', 'collect-sysinfo.ps1', 'package\install.bat', 'package\uninstall.bat',
            'package\collect-logs.bat', 'package\installed\uninstall.bat', 'package\installed\collect-logs.bat')) {
        $bytes = Read-Bytes (Join-Path $tools $f)
        Check ($bytes.Length -gt 0 -and @($bytes | Where-Object { $_ -gt 0x7E -or ($_ -lt 0x20 -and $_ -ne 9 -and $_ -ne 10 -and $_ -ne 13) }).Count -eq 0) "$f is ASCII"
    }
}

Invoke-Case 'SP1: RTX 30: dlssg_for_sm86 is fetched, verified, installed, recorded, and removed again' {
    $pkg = New-PackageCopy 'SP1'
    $game = New-FakeGame 'SP1' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0) 'install exits 0'
    Check ($r.Text -match '10DE:2206' -and $r.Text -match 'SM86') 'it names the RTX 30 (SM86) adapter'
    $missing = @($spoofNoticePatterns | Where-Object { $r.Text -notmatch $_ })
    Check ($missing.Count -eq 0) "it prints the dlssg_for_sm86 notice (missing: $($missing -join ', '))"
    $noticeAt = $r.Text.IndexOf('Coldwood1026')
    $fetchAt = $r.Text.IndexOf('fetch-deps:')
    Check ($noticeAt -ge 0 -and $fetchAt -gt $noticeAt) 'the notice comes before the download'
    Check ($r.Text -match 'copying .*-SpoofSourceDir' -and $r.Text -notmatch 'downloading https') 'the fixtures stand in for the download'
    Check ($r.Text -notmatch '(?i)type y|\(y/n\)') 'it asks nothing'
    Check (Test-SpoofInstalled $game) 'version.dll and dlssg_sm86.ini are next to acs.exe with the fixture hashes'
    $staged = Get-StagedSpoofDir $pkg
    Check (@($spoofNames | Where-Object { (Get-Sha (Join-Path $staged $_)) -eq (Get-Sha (Join-Path $spoofSrc $_)) }).Count -eq 2) 'both files are staged in <package>\files\deps\dlssg_for_sm86-0.3.5'
    Check (-not (Test-Path -LiteralPath (Join-Path $pkg 'files\deps\download'))) 'no download left in <package>\files\deps\download'
    $m = Get-Manifest $game
    foreach ($n in $spoofNames) {
        $rec = Get-SpoofRecord $m $n
        Check ($rec -and $rec.origin -eq 'installed' -and $rec.sha256 -eq (Get-Sha (Join-Path $spoofSrc $n))) "the manifest records $n as installed, with its hash"
    }
    Check ($m.spoof.version -eq '0.3.5' -and $m.spoof.repository -eq 'sdli1995/dlssg_for_sm86' -and
        $m.spoof.commit -eq '9621db573e07ed54f50c15bbb585ed9a7bdfac28') 'the manifest records the version, repository and commit'
    $slAt = $r.Text.LastIndexOf('copied ac-dlssg\sl\')
    $spoofAt = $r.Text.IndexOf('copied version.dll')
    $luaAt = $r.Text.IndexOf('copied apps\lua\AcDlssg\')
    Check ($slAt -ge 0 -and $spoofAt -gt $slAt -and $luaAt -gt $spoofAt -and $r.Text.IndexOf('copied dxgi.dll') -gt $luaAt) 'spec 12 order: Streamline, the spoof files, the Lua app, the bridge'
    Check (Test-NoLeftovers @($game)) 'no .new files left'

    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0) 're-run exits 0'
    Check ($r.Text -notmatch 'fetch-deps:' -and $r.Text -notmatch 'Coldwood1026') 'the re-run downloads nothing and prints no notice'
    $m = Get-Manifest $game
    Check (@($spoofNames | Where-Object { (Get-SpoofRecord $m $_).origin -eq 'installed' }).Count -eq 2) 'the re-run keeps both files recorded as installed (not as found)'

    Write-Text (Join-Path $game 'dlssg_sm86\logs\loader_1.jsonl') "{}`r`n"
    Write-Text (Join-Path $env:LOCALAPPDATA 'DlssgSm86\cache\kernels.bin') 'fake cache'
    $r = Invoke-PackageUninstall $pkg $game -RemoveData
    Check ($r.Code -eq 0) 'uninstall -RemoveData exits 0'
    Check (Test-NoSpoofFiles $game) 'uninstall removes version.dll and dlssg_sm86.ini'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'dlssg_sm86'))) '-RemoveData deletes <game>\dlssg_sm86'
    Check (-not (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'DlssgSm86'))) '-RemoveData deletes %LOCALAPPDATA%\DlssgSm86 (a fake one)'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg')) -and -not (Test-Path -LiteralPath (Get-GameDxgi $game)) -and
        (Test-Path -LiteralPath (Join-Path $game 'acs.exe'))) 'the rest is gone too, acs.exe stays'
}

Invoke-Case 'SP2: RTX 50 and a PC with an RTX 40 next to an RTX 30 need no spoof' {
    $pkg = New-PackageCopy 'SP2'
    foreach ($gpu in @('8086:46A6,10DE:2B85', '10DE:2206,10DE:2684', '10DE:1E84=NVIDIA GeForce RTX 2070 SUPER,10DE:2684')) {
        $game = New-FakeGame "SP2-$(($gpu -replace '=[^,]*', '').Replace(':', '').Replace(',', '-'))" -NoDxgi
        $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs $gpu)
        Check ($r.Code -eq 0) "$gpu`: install exits 0"
        Check ($r.Text -match 'RTX 40 or newer' -and $r.Text -match 'not needed') "$gpu`: it says dlssg_for_sm86 is not needed"
        Check (Test-NoSpoofFiles $game) "$gpu`: no spoof file installed"
        Check ($r.Text -notmatch 'fetch-deps:' -and $r.Text -notmatch 'Coldwood1026') "$gpu`: no notice and no download"
        Check ($null -eq (Get-SpoofRecord (Get-Manifest $game) 'version.dll')) "$gpu`: the manifest has no spoof record"
        Check (-not (Test-Path -LiteralPath (Get-MfgTarget $game))) "$gpu`: no MFG-Unlocker either"
    }
    Check (-not (Test-Path -LiteralPath (Get-StagedSpoofDir $pkg))) 'nothing is staged'
    # -RemoveData leaves dlssg_for_sm86 data that the install did not put there.
    Write-Text (Join-Path $game 'dlssg_sm86\logs\loader_2.jsonl') "{}`r`n"
    Write-Text (Join-Path $env:LOCALAPPDATA 'DlssgSm86\cache\kernels.bin') 'fake cache'
    $r = Invoke-PackageUninstall $pkg $game -RemoveData
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg'))) 'uninstall -RemoveData exits 0'
    Check ((Test-Path -LiteralPath (Join-Path $game 'dlssg_sm86\logs\loader_2.jsonl')) -and
        (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'DlssgSm86\cache\kernels.bin'))) 'the spoof data it did not install stays'
    Remove-Item -LiteralPath (Join-Path $env:LOCALAPPDATA 'DlssgSm86') -Recurse -Force
}

Invoke-Case 'SP3: RTX 20 gets dlssg_for_sm86 (experimental); GTX 16, MX and T-series get none' {
    $pkg = New-PackageCopy 'SP3'
    # dlssg_for_sm86 0.3.1 and newer run on RTX 20 with the same two files.
    foreach ($gpu in @('10DE:1E84=NVIDIA GeForce RTX 2070 SUPER', '8086:9A49=Intel(R) UHD Graphics,10DE:1F12=NVIDIA GeForce RTX 2060 with Max-Q Design',
            '10DE:1E07=NVIDIA GeForce RTX 2080 Ti', '10DE:1E02=NVIDIA TITAN RTX')) {
        $id = ($gpu -split ',')[-1].Substring(5, 4)
        $game = New-FakeGame "SP3-$id" -NoDxgi
        $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs $gpu)
        Check ($r.Code -eq 0) "$gpu`: install exits 0"
        Check ($r.Text -match 'RTX 20 via dlssg_for_sm86 \(experimental\)') "$gpu`: it says RTX 20 via dlssg_for_sm86 (experimental)"
        $missing = @($spoofNoticePatterns | Where-Object { $r.Text -notmatch $_ })
        Check ($missing.Count -eq 0 -and $r.Text -match 'This PC has an RTX 20 GPU') "$gpu`: it prints the dlssg_for_sm86 notice for RTX 20 (missing: $($missing -join ', '))"
        Check ($r.Text -match 'github\.com/flopsy2iqq/ac-dlssg/issues') "$gpu`: it asks for a report"
        Check (Test-SpoofInstalled $game) "$gpu`: version.dll and dlssg_sm86.ini are installed"
        Check ((Get-SpoofRecord (Get-Manifest $game) 'version.dll').origin -eq 'installed') "$gpu`: and recorded"
        Check (-not (Test-Path -LiteralPath (Get-MfgTarget $game))) "$gpu`: no MFG-Unlocker"
    }
    # No tensor cores, no DLSS: GTX 16 (also on TU106, where the name
    # decides), MX and T-series; and an RTX 20 ID whose name Windows did not
    # give (the name rule needs it).
    foreach ($gpu in @('10DE:1F09=NVIDIA GeForce GTX 1660 SUPER', '10DE:1F0A=NVIDIA GeForce GTX 1650', '10DE:1F82=NVIDIA GeForce GTX 1650',
            '10DE:21C4=NVIDIA GeForce GTX 1660 SUPER', '10DE:1F97=NVIDIA GeForce MX450', '10DE:1FF0=NVIDIA T1000 8GB')) {
        $id = $gpu.Substring(5, 4)
        $game = New-FakeGame "SP3-gtx-$id" -NoDxgi
        $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs $gpu)
        Check ($r.Code -eq 0) "$gpu`: install exits 0 (the bridge is installed)"
        Check ($r.Text -match 'GTX 16, MX and T-series' -and $r.Text -match 'no tensor cores' -and $r.Text -match 'not supported') "$gpu`: it says that GPU has no DLSS and is not supported"
        Check (Test-NoSpoofFiles $game) "$gpu`: no spoof file installed"
        Check ($r.Text -notmatch 'fetch-deps:' -and $r.Text -notmatch 'Coldwood1026') "$gpu`: no notice and no download"
    }
    $game = New-FakeGame 'SP3-noname' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:1E84')
    Check ($r.Code -eq 0 -and (Test-NoSpoofFiles $game) -and $r.Text -notmatch 'fetch-deps:') 'an RTX 20 ID without RTX in its name gets no spoof'
    # Before the NVIDIA driver is installed (after DDU, for example), Windows
    # names an RTX 2070 SUPER "Microsoft Basic Display Adapter": no spoof, but
    # no "not supported" either; it says to install the driver and run
    # install.bat again.
    $game = New-FakeGame 'SP3-nodriver' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:1E84=Microsoft Basic Display Adapter')
    Check ($r.Code -eq 0 -and (Test-NoSpoofFiles $game) -and $r.Text -notmatch 'fetch-deps:') 'an RTX 20 ID named Microsoft Basic Display Adapter gets no spoof'
    Check ($r.Text -match 'name does not say RTX' -and $r.Text -match 'install the NVIDIA driver' -and $r.Text -match 'run install\.bat again') 'it says to install the NVIDIA driver and run install.bat again'
    Check ($r.Text -notmatch 'no tensor cores' -and $r.Text -notmatch 'not supported') 'it does not call that GPU unsupported or without tensor cores'
    # The RTX 2050 is Ampere (GA107, SM86) despite its name.
    $game = New-FakeGame 'SP3-2050' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '8086:46A6=Intel(R) Iris(R) Xe Graphics,10DE:25A9=NVIDIA GeForce RTX 2050 Laptop GPU')
    Check ($r.Code -eq 0 -and (Test-SpoofInstalled $game)) 'an RTX 2050 laptop gets dlssg_for_sm86'
    Check ($r.Text -match 'RTX 30 or RTX 2050 \(Ampere SM86\)' -and $r.Text -notmatch 'RTX 20 via') 'as Ampere SM86, not as an experimental RTX 20'
    $game = New-FakeGame 'SP3b' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '8086:9A49')
    Check ($r.Code -eq 0 -and $r.Text -match 'no NVIDIA GPU' -and (Test-NoSpoofFiles $game)) 'no NVIDIA GPU: install exits 0 without the spoof'
}

Invoke-Case 'SP4: a download that fails its pins stops the install with nothing changed' {
    $pkg = New-PackageCopy 'SP4'
    $staged = Get-StagedSpoofDir $pkg
    $cases = @(
        @('bad-sha1', @{ 'version.dll' = @{ gitSha1 = ('0' * 40) } }, 'version\.dll has git blob SHA-1'),
        @('bad-sha256', @{ 'version.dll' = @{ sha256 = ('0' * 64) } }, 'version\.dll has SHA-256'),
        @('bad-size', @{ 'version.dll' = @{ size = 30021920 } }, 'version\.dll is \d+ bytes'),
        @('bad-ini', @{ 'dlssg_sm86.ini' = @{ gitSha1 = ('1' * 40) } }, 'dlssg_sm86\.ini has git blob SHA-1'))
    foreach ($c in $cases) {
        $game = New-FakeGame "SP4-$($c[0])" -NoDxgi
        $before = Get-TreeState $game
        $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206' (New-SpoofPinsFile $c[0] $c[1]))
        Check ((Test-Refused $r) -and $r.Text -match $c[2]) "$($c[0]): the install refuses and names the mismatch"
        Check ($r.Text -match 'Nothing was installed') "$($c[0]): it says nothing was installed"
        Check ((Get-TreeState $game) -eq $before) "$($c[0]): the game folder is unchanged"
        Check (@(Get-ChildItem -LiteralPath (Join-Path $pkg 'files\deps') -Recurse -File -ErrorAction SilentlyContinue).Count -eq 0) "$($c[0]): the download is deleted"
    }
    Check (-not (Test-Path -LiteralPath (Join-Path $staged 'version.dll'))) 'no spoof file is staged'
}

Invoke-Case 'SP5: a pinned version.dll already in the game folder is recorded as found and survives the uninstall' {
    $pkg = New-PackageCopy 'SP5'
    $game = New-FakeGame 'SP5' -NoDxgi
    $vd = Join-Path $game 'version.dll'
    Copy-Item -LiteralPath (Join-Path $spoofSrc 'version.dll') -Destination $vd
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0) 'install exits 0'
    Check ($r.Text -match 'version\.dll' -and $r.Text -match 'already in the game folder') 'it says the pinned version.dll is already there'
    Check (-not (Test-Path -LiteralPath (Join-Path (Get-StagedSpoofDir $pkg) 'version.dll'))) 'version.dll is not downloaded'
    Check (Test-SpoofInstalled $game) 'the missing dlssg_sm86.ini is fetched and installed next to it'
    $m = Get-Manifest $game
    Check ((Get-SpoofRecord $m 'version.dll').origin -eq 'found' -and (Get-SpoofRecord $m 'version.dll').sha256 -eq (Get-Sha $vd)) 'the manifest records version.dll as found, with its hash'
    Check ((Get-SpoofRecord $m 'dlssg_sm86.ini').origin -eq 'installed') 'and dlssg_sm86.ini as installed'
    Write-Text (Join-Path $game 'dlssg_sm86\logs\loader_3.jsonl') "{}`r`n"
    $r = Invoke-PackageUninstall $pkg $game -RemoveData
    Check ($r.Code -eq 0) 'uninstall -RemoveData exits 0'
    Check ((Test-Path -LiteralPath $vd) -and (Get-Sha $vd) -eq (Get-Sha (Join-Path $spoofSrc 'version.dll'))) 'the found version.dll survives the uninstall'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'dlssg_sm86.ini'))) 'the dlssg_sm86.ini it installed is removed'
    Check (Test-Path -LiteralPath (Join-Path $game 'dlssg_sm86\logs\loader_3.jsonl')) 'the data of a spoof that is still there stays'

    # Both files already there: nothing is fetched, both are found.
    $game = New-FakeGame 'SP5b' -NoDxgi
    foreach ($n in $spoofNames) { Copy-Item -LiteralPath (Join-Path $spoofSrc $n) -Destination (Join-Path $game $n) }
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0 -and $r.Text -notmatch 'fetch-deps:' -and $r.Text -notmatch 'Coldwood1026') 'both there: no download, no notice'
    $m = Get-Manifest $game
    Check (@($spoofNames | Where-Object { (Get-SpoofRecord $m $_).origin -eq 'found' }).Count -eq 2) 'both are recorded as found'
    $r = Invoke-PackageUninstall $pkg $game
    Check ($r.Code -eq 0 -and (Test-SpoofInstalled $game)) 'the uninstall leaves both'
}

Invoke-Case 'SP6: a foreign version.dll is left alone, with a warning' {
    $pkg = New-PackageCopy 'SP6'
    $game = New-FakeGame 'SP6' -NoDxgi
    $vd = Join-Path $game 'version.dll'
    Write-Text $vd 'the version.dll of another mod'
    $foreignSha = Get-Sha $vd
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0) 'install exits 0'
    Check ($r.Text -match 'WARNING: .*version\.dll' -and $r.Text -match 'left untouched' -and $r.Text -match $foreignSha) 'it warns clearly and names the hash'
    Check ((Get-Sha $vd) -eq $foreignSha) 'the foreign version.dll is untouched'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'dlssg_sm86.ini'))) 'no dlssg_sm86.ini is installed next to it'
    Check ($r.Text -notmatch 'fetch-deps:') 'nothing is downloaded'
    Check ($null -eq (Get-SpoofRecord (Get-Manifest $game) 'version.dll')) 'the manifest has no spoof record'
    $r = Invoke-PackageUninstall $pkg $game -RemoveData
    Check ($r.Code -eq 0 -and (Get-Sha $vd) -eq $foreignSha) 'the uninstall leaves it too'
}

Invoke-Case 'SP7: -NoSpoof, and the uninstall removes only what the install put there' {
    $pkg = New-PackageCopy 'SP7'
    $game = New-FakeGame 'SP7' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game @('-GpuDeviceIds', '10DE:2206', '-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and $r.Text -match 'skipped \(-NoSpoof\)') '-NoSpoof: install exits 0 and says so'
    Check ((Test-NoSpoofFiles $game) -and $r.Text -notmatch 'fetch-deps:' -and $r.Text -notmatch 'Coldwood1026') '-NoSpoof: no spoof, no notice, no download'

    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0 -and (Test-SpoofInstalled $game)) 'a later run without -NoSpoof installs it'
    $r = Invoke-PackageInstall $pkg $game @('-GpuDeviceIds', '10DE:2206', '-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and (Test-SpoofInstalled $game)) 'a -NoSpoof re-run leaves the installed spoof alone'
    Check ((Get-SpoofRecord (Get-Manifest $game) 'version.dll').origin -eq 'installed') 'and keeps its record'
    $ini = Join-Path $game 'dlssg_sm86.ini'
    [IO.File]::AppendAllText($ini, "; tuned by the user`r`n")
    $tuned = Get-Sha $ini
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0 -and (Get-Sha $ini) -eq $tuned -and $r.Text -match 'dlssg_sm86\.ini differs') 'a re-run keeps a dlssg_sm86.ini the user changed'
    $r = Invoke-PackageUninstall $pkg $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'version.dll'))) 'the installed version.dll is removed'
    Check ((Get-Sha $ini) -eq $tuned -and $r.Text -match 'WARNING: .*dlssg_sm86\.ini is not the file') 'the changed dlssg_sm86.ini is kept with a warning'
}

Invoke-Case 'SP8: ReShade mode with the spoof: a byte-identical round trip' {
    $pkg = New-PackageCopy 'SP8'
    $game = New-FakeGame 'SP8'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-RealisticIni 'EnableProxyLibrary=0' 'ProxyLibrary='
    Write-Bytes $ini $original
    $before = Get-TreeState $game
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0 -and $r.Text -match 'mode: reshade') 'install exits 0 in ReShade mode'
    Check ((Test-SpoofInstalled $game) -and (Test-Path -LiteralPath (Join-Path $game $ourDll))) 'the spoof and the bridge are installed'
    $r = Invoke-PackageUninstall $pkg $game -RemoveData
    Check ($r.Code -eq 0) 'uninstall -RemoveData exits 0'
    Check ((Get-TreeState $game) -eq $before) 'the game folder is exactly as before, ReShade.ini byte for byte'
}

Invoke-Case 'SP9: without -NoPause, install.ps1 with redirected input ends without waiting' {
    $pkg = New-PackageCopy 'SP9'
    $notGame = Join-Path $FakeRoot 'games\SP9\not a game'
    New-Item -ItemType Directory -Path $notGame -Force | Out-Null
    $stdin = Join-Path $FakeRoot 'games\SP9\stdin.txt'
    $stdout = Join-Path $FakeRoot 'games\SP9\stdout.txt'
    $stderr = Join-Path $FakeRoot 'games\SP9\stderr.txt'
    Write-Text $stdin "`r`n"
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $pkg 'scripts\install.ps1')`"", '-GameDir', "`"$notGame`"", '-NoSpoof',
        '-NoMfgUnlocker', '-NoElevate')
    $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -RedirectStandardInput $stdin -RedirectStandardOutput $stdout `
        -RedirectStandardError $stderr -NoNewWindow -PassThru
    $ended = $proc.WaitForExit(60000)
    if (-not $ended) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    $out = [IO.File]::ReadAllText($stdout)
    foreach ($line in ($out -split "`r?`n")) { if ($line) { Write-Host "      | $line" } }
    Check $ended 'install.ps1 ends by itself'
    Check ($out -match 'REFUSED:' -and $out -notmatch '(?i)press enter') 'it refuses the folder and does not wait for Enter'
}

# ---------------------------------------------------------------------------
# Upgrades through the package: over any earlier install they need nothing
# from the user (dev-install.ps1 -AutoUpgrade).

function Set-Manifest([string]$Game, $Manifest) {
    [IO.File]::WriteAllText((Get-ManifestPath $Game), ($Manifest | ConvertTo-Json -Depth 8), $utf8)
}

Invoke-Case 'UP1: upgrade of an older package install: changed files are replaced, obsolete ones removed' {
    $pkg = New-PackageCopy 'UP1'
    $game = New-FakeGame 'UP1' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0) 'the first install exits 0'
    # What an older package leaves: a schema 3 manifest without spoof, an
    # older bridge build it recorded, an app file that build changed after
    # recording it, and files the new build no longer ships.
    $m = Get-Manifest $game
    $m.schema = 3
    [void]$m.PSObject.Properties.Remove('spoof')
    Copy-Item -LiteralPath $dllV2 -Destination (Get-GameDxgi $game) -Force
    $m.dll.sha256 = Get-Sha $dllV2
    $oldSl = Join-Path (Get-SlDir $game) 'sl.old.dll'
    Write-Text $oldSl 'an obsolete Streamline file'
    $m.streamline.files = @($m.streamline.files) + @([pscustomobject]@{ path = 'ac-dlssg\sl\sl.old.dll'; sha256 = (Get-Sha $oldSl) })
    $oldLua = Join-Path (Get-LuaDir $game) 'lib\old.lua'
    Write-Text $oldLua "-- obsolete`r`n"
    $m.luaApp.files = @($m.luaApp.files) + @([pscustomobject]@{ path = 'apps\lua\AcDlssg\lib\old.lua'; sha256 = (Get-Sha $oldLua) })
    [IO.File]::AppendAllText($oldLua, "-- changed after it was recorded`r`n")
    $changedOld = Get-Sha $oldLua
    $appFile = Join-Path (Get-LuaDir $game) 'AcDlssg.lua'
    [IO.File]::AppendAllText($appFile, "-- changed by an older build`r`n")
    $changedApp = Get-Sha $appFile
    Set-Manifest $game $m

    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and $r.Text -notmatch 'REFUSED') 'the upgrade exits 0 without refusing or asking'
    Check ((Get-Sha (Get-GameDxgi $game)) -eq (Get-Sha $dllV1)) 'the older bridge build is replaced'
    Check (Test-LuaMatches $game $luaReal) 'the Lua app is exactly the new one (the changed file replaced, the obsolete one and its folder gone)'
    Check (Test-SlMatches $game $slReal) 'ac-dlssg\sl is exactly the new Streamline (the obsolete file removed)'
    $m = Get-Manifest $game
    Check ($m.schema -eq 7 -and $m.dll.sha256 -eq (Get-Sha $dllV1)) 'the manifest is schema 7 and records the new bridge'
    Check (@($m.streamline.files | Where-Object { $_.path -like '*sl.old.dll' }).Count -eq 0 -and
        @($m.luaApp.files | Where-Object { $_.path -like '*old.lua' }).Count -eq 0) 'the manifest no longer records the obsolete files'
    $backups = @(Get-ChildItem -LiteralPath (Join-Path $game 'ac-dlssg\install\backup') -File -ErrorAction SilentlyContinue | ForEach-Object { Get-Sha $_.FullName } | Sort-Object)
    Check (($backups -join '|') -eq ((@($changedApp, $changedOld) | Sort-Object) -join '|')) 'install\backup keeps exactly the two changed files'
    $r = Invoke-PackageUninstall $pkg $game -RemoveData
    Check ($r.Code -eq 0 -and @(Get-ChildItem -LiteralPath $game -Force).Count -eq 1) 'uninstall -RemoveData leaves only acs.exe'
}

Invoke-Case 'UP2: upgrade of a schema 1 ReShade-mode install (no Streamline, no Lua app)' {
    $pkg = New-PackageCopy 'UP2'
    $game = New-FakeGame 'UP2'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-RealisticIni 'EnableProxyLibrary=0' 'ProxyLibrary='
    Write-Bytes $ini $original
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and $r.Text -match 'mode: reshade') 'the first install exits 0 in ReShade mode'
    $afterFirst = Read-Bytes $ini
    $m = Get-Manifest $game
    $m.schema = 1
    foreach ($name in @('mode', 'streamline', 'luaApp', 'spoof')) { [void]$m.PSObject.Properties.Remove($name) }
    Set-Manifest $game $m
    Remove-Item -LiteralPath (Get-SlDir $game) -Recurse -Force
    Remove-Item -LiteralPath (Join-Path $game 'apps') -Recurse -Force
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0) 'the upgrade exits 0'
    Check ((Test-SlMatches $game $slReal) -and (Test-LuaMatches $game $luaReal)) 'it adds Streamline and the Lua app'
    Check (Test-SameBytes (Read-Bytes $ini) $afterFirst) 'ReShade.ini is unchanged'
    $m = Get-Manifest $game
    Check ($m.mode -eq 'reshade' -and $m.schema -eq 7) 'the manifest records ReShade mode, schema 7'
    $r = Invoke-PackageUninstall $pkg $game
    Check ($r.Code -eq 0 -and (Test-SameBytes (Read-Bytes $ini) $original)) 'the uninstall restores a byte-identical ReShade.ini'
}

Invoke-Case 'UP3: ReShade removed since: the upgrade switches to standalone mode in one run' {
    $pkg = New-PackageCopy 'UP3'
    $game = New-FakeGame 'UP3'
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-RealisticIni 'EnableProxyLibrary=0' 'ProxyLibrary='
    Write-Bytes $ini $original
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0 -and $r.Text -match 'mode: reshade' -and (Test-SpoofInstalled $game)) 'the first install exits 0 in ReShade mode, with the spoof'
    Remove-Item -LiteralPath (Get-GameDxgi $game)
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0 -and $r.Text -match 'switches to standalone mode') 'the upgrade exits 0 and says it switches to standalone mode'
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'the [PROXY] keys go back: ReShade.ini is byte-identical to before the first install'
    Check (-not (Test-Path -LiteralPath (Join-Path $game $ourDll))) 'the ReShade-mode ac-dlssg.dll is removed'
    Check ((Get-Sha (Get-GameDxgi $game)) -eq (Get-Sha $dllV1)) 'the bridge is now <game>\dxgi.dll'
    $m = Get-Manifest $game
    Check ($m.mode -eq 'standalone' -and $null -eq $m.reshade -and $m.dll.path -eq 'dxgi.dll') 'the manifest records standalone mode'
    Check ((Test-SpoofInstalled $game) -and (Get-SpoofRecord $m 'version.dll').origin -eq 'installed') 'the spoof stays, recorded as installed'
    Check ((Test-SlMatches $game $slReal) -and (Test-LuaMatches $game $luaReal)) 'Streamline and the Lua app stay'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\install\backup'))) 'no backup left'
    $r = Invoke-PackageUninstall $pkg $game -RemoveData
    $left = @(Get-ChildItem -LiteralPath $game -Force | ForEach-Object { $_.Name } | Sort-Object)
    Check ($r.Code -eq 0 -and ($left -join '|') -eq 'acs.exe|ReShade.ini' -and (Test-SameBytes (Read-Bytes $ini) $original)) "the uninstall leaves acs.exe and the original ReShade.ini ($($left -join ', '))"
}

Invoke-Case 'UP4: ReShade installed over the standalone bridge: the upgrade switches to ReShade mode' {
    $pkg = New-PackageCopy 'UP4'
    $game = New-FakeGame 'UP4' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0 -and $r.Text -match 'mode: standalone') 'the first install exits 0 in standalone mode'
    Copy-Item -LiteralPath $fakeReShade -Destination (Get-GameDxgi $game) -Force
    $ini = Join-Path $game 'ReShade.ini'
    Write-Bytes $ini (Get-Utf8Bytes $simpleIni)
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0 -and $r.Text -match 'switches to reshade mode') 'the upgrade exits 0 and says it switches to ReShade mode'
    Check ((Get-Sha (Get-GameDxgi $game)) -eq (Get-Sha $fakeReShade)) 'ReShade''s dxgi.dll is untouched'
    Check ((Get-Sha (Join-Path $game $ourDll)) -eq (Get-Sha $dllV1)) 'the bridge is <game>\ac-dlssg.dll'
    Check (Test-SameBytes (Read-Bytes $ini) (Get-Utf8Bytes "[PROXY]`r`nEnableProxyLibrary=1`r`nProxyLibrary=$ourDll`r`n")) 'ReShade.ini loads it'
    $m = Get-Manifest $game
    Check ($m.mode -eq 'reshade' -and $m.reshade -and $m.dll.path -eq $ourDll) 'the manifest records ReShade mode'
    Check (Test-SpoofInstalled $game) 'the spoof stays'
    $r = Invoke-PackageUninstall $pkg $game
    Check ($r.Code -eq 0 -and (Test-SameBytes (Read-Bytes $ini) (Get-Utf8Bytes $simpleIni))) 'the uninstall restores ReShade.ini'
    Check ((Get-Sha (Get-GameDxgi $game)) -eq (Get-Sha $fakeReShade) -and -not (Test-Path -LiteralPath (Join-Path $game $ourDll)) -and
        (Test-NoSpoofFiles $game)) 'ReShade stays; the bridge and the spoof are gone'
}

Invoke-Case 'UP5: files that are clearly not ours still stop the package install' {
    $pkg = New-PackageCopy 'UP5'
    $game = New-FakeGame 'UP5' -NoDxgi
    Copy-Item -LiteralPath $fakeOther -Destination (Get-GameDxgi $game)
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ((Test-Refused $r) -and $r.Text -match 'Not ReShade') 'a foreign dxgi.dll is refused'
    Check ((Get-Sha (Get-GameDxgi $game)) -eq (Get-Sha $fakeOther) -and -not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg'))) 'and nothing changed'
    $game = New-FakeGame 'UP5b' -NoDxgi
    Write-Text (Join-Path (Get-LuaDir $game) 'AcDlssg.lua') "-- someone else's app`r`n"
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ((Test-Refused $r) -and $r.Text -match 'apps\\lua\\AcDlssg') 'a foreign apps\lua\AcDlssg is refused'
}

# ---------------------------------------------------------------------------
# 1.1.0: after the install the unpacked package can be deleted. The
# uninstaller and the log collector live in <game>\ac-dlssg, and an upgrade
# downloads neither Streamline nor dlssg_for_sm86 again while the installed
# copies are intact.

# The unpacked folder the tester deletes after the install (New-PackageCopy
# puts each copy into a folder of its own).
function Remove-PackageFolder([string]$Pkg) {
    $unpacked = Split-Path -Parent $Pkg
    Remove-Item -LiteralPath $unpacked -Recurse -Force
    return -not (Test-Path -LiteralPath $unpacked)
}

# The stand-in for the Streamline download: the SDK as fetch-deps.ps1 stages
# it, copied into <package>\files\deps, where fetch-deps.ps1 finds it
# "present and verified" instead of downloading.
$slSdkRoot = Split-Path -Parent (Split-Path -Parent $slReal)
function Add-PackageDeps([string]$Pkg) {
    if (-not (Test-Path -LiteralPath "$slSdkRoot.sha256" -PathType Leaf)) { throw "$slSdkRoot.sha256 is missing; stage deps with tools\fetch-deps.ps1" }
    $deps = Join-Path $Pkg 'files\deps'
    New-Item -ItemType Directory -Path $deps -Force | Out-Null
    Copy-Item -LiteralPath $slSdkRoot -Destination (Join-Path $deps 'streamline-2.14.1') -Recurse
    Copy-Item -LiteralPath "$slSdkRoot.sha256" -Destination (Join-Path $deps 'streamline-2.14.1.sha256')
    return $deps
}

# The package install without -StreamlineDir (Assert-PackageArguments makes
# sure that files\deps holds the stand-in).
function Invoke-PackageInstallFromDeps([string]$Pkg, [string]$Game, [string[]]$Extra) {
    return Invoke-Tool (Join-Path $Pkg 'scripts\install.ps1') (@('-GameDir', $Game, '-NoPause', '-NoElevate') + @($Extra))
}

function Invoke-InstalledUninstall([string]$Game, [string[]]$Arguments) {
    return Invoke-Bat (Join-Path $Game 'ac-dlssg\uninstall.bat') $Arguments
}

$cyrName = -join [char[]](0x0418, 0x0433, 0x0440, 0x0430)

Invoke-Case 'IT0: the installed launchers and the system report (static)' {
    $bat = [IO.File]::ReadAllText((Join-Path $tools 'package\installed\uninstall.bat'))
    Check ($bat -match '(?m)^[^\r\n]*scripts\\uninstall\.ps1" -InstalledCopy %\*[^\r\n]*\(goto\) 2>nul') 'uninstall.bat ends itself with (goto) on the line that runs PowerShell, so that cmd.exe never reads the deleted file again'
    $sysinfo = [IO.File]::ReadAllText((Join-Path $tools 'collect-sysinfo.ps1'))
    $collect = [IO.File]::ReadAllText((Join-Path $tools 'collect-logs.ps1'))
    Check ($sysinfo -match '(?s)^.*?param\([^)]*\$OutDir' -and $collect -match '-File \$sysinfo -OutDir') 'collect-logs.ps1 has collect-sysinfo.ps1 write its report into the staging folder (nothing next to the installed scripts)'
}

# The uninstall removes collect-logs.bat, and the unpacked folder may be
# gone: the guides must say to collect the logs first.
Invoke-Case 'DOC: the guides say to run collect-logs.bat before uninstall.bat when the game does not start (static)' {
    $repoRoot = Split-Path -Parent $tools
    # Russian as \u escapes: Windows PowerShell reads this BOM-less file in the ANSI code page.
    $notStart = 'does not start|\u043d\u0435 \u0437\u0430\u043f\u0443\u0441\u043a\u0430\u0435\u0442\u0441\u044f'
    $uninstall = '(?i)uninstall|\u0443\u0434\u0430\u043b'
    foreach ($doc in @('docs\INSTALL.md', 'docs\INSTALL.ru.md', 'README.md', 'README.ru.md')) {
        $lines = @([IO.File]::ReadAllLines((Join-Path $repoRoot $doc), $utf8) | Where-Object { $_ -match '^\s*- ' -and $_ -match $notStart })
        $ok = $lines.Count -gt 0
        foreach ($line in $lines) {
            $logs = $line.IndexOf('collect-logs.bat')
            $un = [regex]::Match($line, $uninstall)
            if ($logs -lt 0 -or -not $un.Success -or $logs -gt $un.Index) { $ok = $false }
        }
        Check $ok "$doc`: the item for a game that does not start says collect-logs.bat, then uninstall ($($lines -join ' / '))"
    }
    # The Steam guide is kept only on the maintainer's PC (git-ignored), so a
    # clone without it skips this check.
    $guidePath = Join-Path $repoRoot 'docs\steam-guide\steam-guide.en.txt'
    if (Test-Path -LiteralPath $guidePath) {
        $guide = @([IO.File]::ReadAllLines($guidePath, $utf8))
        $i = [array]::IndexOf($guide, '[b]How do I uninstall it?[/b]')
        $answer = ''
        if ($i -ge 0 -and $i + 1 -lt $guide.Count) { $answer = $guide[$i + 1] }
        $logs = $answer.IndexOf('collect-logs.bat')
        Check ($logs -ge 0 -and $logs -lt $answer.IndexOf('uninstall.bat')) "steam-guide.en.txt: the uninstall answer says to collect the logs first ($answer)"
    }
}

Invoke-Case 'IT1: the uninstaller in the game folder works after the package is deleted' {
    $pkg = New-PackageCopy 'IT1'
    $game = New-FakeGame "IT1 $cyrName & co"
    $ini = Join-Path $game 'ReShade.ini'
    $original = Get-RealisticIni 'EnableProxyLibrary=0' 'ProxyLibrary='
    Write-Bytes $ini $original
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and $r.Text -match 'mode: reshade') 'install exits 0 in ReShade mode'
    Check (Test-ToolsInstalled $game) '<game>\ac-dlssg holds uninstall.bat, collect-logs.bat and the scripts they run in scripts\'
    $m = Get-Manifest $game
    Check ($m.schema -eq 7 -and (Test-ToolsRecorded $m $game)) 'the manifest (schema 7) records each of them with its hash'
    Check ($r.Text -match '(?i)can be deleted' -and $r.Text -match 'ac-dlssg\\uninstall\.bat' -and $r.Text -match 'ac-dlssg\\collect-logs\.bat' -and
        $r.Text -notmatch 'tools\\(uninstall|collect-logs)\.bat') 'the install says the unpacked folder can be deleted and names the uninstall.bat and collect-logs.bat in the game folder'
    $pkgRoot = Split-Path -Parent $pkg
    $mentions = @(Get-ChildItem -LiteralPath $game -Recurse -File -Force | Where-Object { $_.Name -ne 'dev-manifest.json' } |
            Where-Object { $utf8.GetString((Read-Bytes $_.FullName)).IndexOf($pkgRoot, [StringComparison]::OrdinalIgnoreCase) -ge 0 } |
            ForEach-Object { $_.Name })
    Check ($mentions.Count -eq 0) "no installed file names the package folder ($($mentions -join ', '))"
    # The manifest names this Cyrillic folder; an upgrade must read it back.
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and $r.Text -match 'this run is an upgrade' -and (Test-ToolsInstalled $game)) 'an upgrade in this folder exits 0'
    Check (Remove-PackageFolder $pkg) 'the unpacked package folder is deleted'
    Write-Text (Join-Path $game 'ac-dlssg\logs\bridge.log') "fake log`r`n"
    $r = Invoke-InstalledUninstall $game @('-NoPause', '-NoElevate')
    Check ($r.Code -eq 0) 'the installed uninstall.bat exits 0'
    Check ($r.StdErr.Trim().Length -eq 0) "nothing on stderr, no 'The batch file cannot be found' ($($r.StdErr.Trim()))"
    # The tools remove themselves after this line, so it names only what stays.
    $keptLine = [regex]::Match($r.Text, '\\ac-dlssg \((?<names>[^)\r\n]*)\); pass -RemoveData to delete it')
    $keptNames = @($keptLine.Groups['names'].Value -split ', ' | Sort-Object)
    Check ($keptLine.Success -and ($keptNames -join '|') -eq ((@('ac-dlssg.ini', 'logs') | Sort-Object) -join '|')) "the uninstall names as kept only the settings and the logs, not the tools that remove themselves at its end ($($keptLine.Value))"
    Check (Test-SameBytes (Read-Bytes $ini) $original) 'ReShade.ini is byte-identical to before the install'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\uninstall.bat')) -and (Test-NoTools $game)) 'uninstall.bat, collect-logs.bat and scripts\ are gone'
    $left = @(Get-ChildItem -LiteralPath (Join-Path $game 'ac-dlssg') -Recurse -Force | ForEach-Object { $_.FullName.Substring($game.Length + 1) } | Sort-Object)
    $keep = @('ac-dlssg\ac-dlssg.ini', 'ac-dlssg\logs', 'ac-dlssg\logs\bridge.log') | Sort-Object
    Check (($left -join '|') -eq ($keep -join '|')) "only the settings and the logs stay in <game>\ac-dlssg ($($left -join ', '))"
    $rest = @(Get-ChildItem -LiteralPath $game -Force | ForEach-Object { $_.Name } | Sort-Object)
    Check (($rest -join '|') -eq ((@('ac-dlssg', 'acs.exe', 'dxgi.dll', 'ReShade.ini') | Sort-Object) -join '|')) "the rest of the game folder is as before ($($rest -join ', '))"
}

Invoke-Case 'IT2: uninstall.bat -RemoveData in the game folder: a byte-identical round trip with the spoof' {
    $pkg = New-PackageCopy 'IT2'
    $game = New-FakeGame "IT2 $cyrName"
    Write-Bytes (Join-Path $game 'ReShade.ini') (Get-RealisticIni 'EnableProxyLibrary=0' 'ProxyLibrary=')
    $before = Get-TreeState $game
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0 -and (Test-SpoofInstalled $game) -and (Test-ToolsInstalled $game)) 'install exits 0 with the spoof and the tools'
    Check (Remove-PackageFolder $pkg) 'the unpacked package folder is deleted'
    Write-Text (Join-Path $game 'ac-dlssg\logs\bridge.log') "fake log`r`n"
    Write-Text (Join-Path $game 'dlssg_sm86\logs\loader_7.jsonl') "{}`r`n"
    $r = Invoke-InstalledUninstall $game @('-RemoveData', '-NoPause', '-NoElevate')
    Check ($r.Code -eq 0 -and $r.StdErr.Trim().Length -eq 0) "uninstall.bat -RemoveData exits 0, nothing on stderr ($($r.StdErr.Trim()))"
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg'))) '-RemoveData removes <game>\ac-dlssg, the uninstaller included'
    Check ((Get-TreeState $game) -eq $before) 'the game folder is byte-identical to before the install'
}

Invoke-Case 'IT3: the installed collect-logs.bat works after the package is deleted and writes its zip into <game>\ac-dlssg' {
    $pkg = New-PackageCopy 'IT3'
    $game = New-FakeGame "IT3 $cyrName & co" -NoDxgi
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0) 'install exits 0'
    Check (Remove-PackageFolder $pkg) 'the unpacked package folder is deleted'
    Write-Text (Join-Path $game 'ac-dlssg\logs\bridge.log') "fake bridge log`r`n"
    $acDocs = Join-Path $FakeRoot 'documents\IT3\Assetto Corsa'
    Write-Text (Join-Path $acDocs 'logs\log.txt') "fake AC log`r`n"
    $listing = { @(Get-ChildItem -LiteralPath $game, $acDocs -Recurse -Force -File | Where-Object { $_.Name -notlike 'ac-dlssg-logs-*.zip' } |
                ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" }) -join "`n" }
    $before = & $listing
    $r = Invoke-Bat (Join-Path $game 'ac-dlssg\collect-logs.bat') @('-AcDocsDir', $acDocs, '-SkipSysinfo', '-NoPause')
    Check ($r.Code -eq 0) 'the installed collect-logs.bat exits 0'
    $zips = @(Get-ChildItem -LiteralPath (Join-Path $game 'ac-dlssg') -Filter 'ac-dlssg-logs-*.zip' -File)
    Check ($zips.Count -eq 1) 'it writes one zip into <game>\ac-dlssg'
    Check ($r.Text -match '(?m)Send this file: [A-Za-z]:\\.*\\ac-dlssg\\ac-dlssg-logs-\d{8}-\d{6}\.zip\s*$' -and $r.Text -notmatch 'Send this file: .*\\\.\\') 'it prints the zip''s full path'
    Check ((& $listing) -eq $before) 'it changes nothing else in the game or documents folder'
    Check (@(Get-ChildItem -LiteralPath (Join-Path $game 'ac-dlssg') -Directory -Recurse | Where-Object { $_.Name -like 'ac-dlssg-logs-*' -or $_.Name -eq 'ac-dlssg-sysinfo' }).Count -eq 0) 'no staging or report folder is left'
    if ($zips.Count -eq 1) {
        $names = @(Get-ZipEntryNames $zips[0].FullName)
        foreach ($n in @('ac-dlssg/logs/bridge.log', 'ac-dlssg/install/dev-manifest.json', 'game-files.txt', 'documents/log.txt')) {
            Check ($names -contains $n) "the zip holds $n"
        }
    }
    $r = Invoke-InstalledUninstall $game @('-NoPause', '-NoElevate')
    Check ($r.Code -eq 0 -and (Test-NoTools $game) -and $zips.Count -eq 1 -and (Test-Path -LiteralPath $zips[0].FullName)) 'the uninstall removes the tools and keeps the log zip with the logs'
}

Invoke-Case 'IT4: an upgrade over a 1.0.0 install adds the tools, a later one replaces them; schema 4 manifests still work' {
    $pkg = New-PackageCopy 'IT4'
    $game = New-FakeGame 'IT4' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0) 'the first install exits 0'
    # What 1.0.0 leaves: a schema 4 manifest without tools, and no tool files.
    $toOneZero = {
        $m = Get-Manifest $game
        $m.schema = 4
        [void]$m.PSObject.Properties.Remove('tools')
        Set-Manifest $game $m
        foreach ($rel in $toolRels) { Remove-Item -LiteralPath (Join-Path $game $rel) -Force -ErrorAction SilentlyContinue }
        Remove-Item -LiteralPath (Join-Path $game 'ac-dlssg\scripts') -Recurse -Force -ErrorAction SilentlyContinue
    }
    & $toOneZero
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and $r.Text -notmatch 'REFUSED') 'the upgrade over a 1.0.0 install exits 0'
    Check (Test-ToolsInstalled $game) 'it adds the tools'
    $m = Get-Manifest $game
    Check ($m.schema -eq 7 -and (Test-ToolsRecorded $m $game)) 'the manifest becomes schema 7 and records them'

    # An older build's tools: two files it recorded that differ from this
    # build's, and one that this build no longer ships.
    [IO.File]::AppendAllText((Join-Path $game 'ac-dlssg\uninstall.bat'), "rem an older build`r`n")
    [IO.File]::AppendAllText((Join-Path $game 'ac-dlssg\scripts\dev-common.ps1'), "# an older build`r`n")
    $old = Join-Path $game 'ac-dlssg\scripts\old-helper.ps1'
    Write-Text $old "# a helper an older build shipped`r`n"
    $m = Get-Manifest $game
    foreach ($rec in @($m.tools.files)) { $rec.sha256 = Get-Sha (Join-Path $game ([string]$rec.path)) }
    $m.tools.files = @($m.tools.files) + @([pscustomobject]@{ path = 'ac-dlssg\scripts\old-helper.ps1'; sha256 = (Get-Sha $old) })
    Set-Manifest $game $m
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0) 'the next upgrade exits 0'
    Check (Test-ToolsInstalled $game) 'it replaces the older tools and removes the one this build no longer ships'
    Check (Test-ToolsRecorded (Get-Manifest $game) $game) 'the manifest records this build''s tools only'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\install\backup'))) 'no backup is kept of tools the manifest recorded'

    # The new package uninstaller undoes a 1.0.0 install.
    & $toOneZero
    $r = Invoke-PackageUninstall $pkg $game -RemoveData
    Check ($r.Code -eq 0 -and @(Get-ChildItem -LiteralPath $game -Force).Count -eq 1) 'tools\uninstall.bat undoes a schema 4 install without tools: only acs.exe is left'
}

Invoke-Case 'IT5: a failed install rolls the tools back with everything else' {
    $pkg = New-PackageCopy 'IT5'
    $game = New-FakeGame 'IT5'
    $ini = Join-Path $game 'ReShade.ini'
    Write-Bytes $ini (Get-Utf8Bytes $simpleIni)
    $lock = [IO.File]::Open($ini, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    } finally {
        $lock.Dispose()
    }
    Check ($r.Code -ne 0 -and $r.Text -match 'FAILED:') 'a first install whose ReShade.ini write fails fails'
    Check ($r.Text -match 'rolled back: removed .*ac-dlssg\\uninstall\.bat') 'the rollback reports the removed uninstall.bat'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg'))) 'the tools are rolled back with the rest: no <game>\ac-dlssg'

    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0) 'the install exits 0 once ReShade.ini is writable'
    $bat = Join-Path $game 'ac-dlssg\uninstall.bat'
    [IO.File]::AppendAllText($bat, "rem an older build`r`n")
    $olderBat = Get-Sha $bat
    $m = Get-Manifest $game
    foreach ($rec in @($m.tools.files)) { $rec.sha256 = Get-Sha (Join-Path $game ([string]$rec.path)) }
    Set-Manifest $game $m
    # The user switched the proxy off, so the upgrade has to write ReShade.ini.
    Write-Bytes $ini (Get-Utf8Bytes "[PROXY]`r`nEnableProxyLibrary=0`r`nProxyLibrary=$ourDll`r`n")
    $manifestBefore = Read-Bytes (Get-ManifestPath $game)
    $lock = [IO.File]::Open($ini, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    } finally {
        $lock.Dispose()
    }
    Check ($r.Code -ne 0 -and $r.Text -match 'FAILED:') 'an upgrade whose ReShade.ini write fails fails'
    Check ((Get-Sha $bat) -eq $olderBat) 'the older uninstall.bat is back'
    Check (Test-SameBytes (Read-Bytes (Get-ManifestPath $game)) $manifestBefore) 'the manifest is byte-identical to before'
    Check (Test-NoLeftovers @((Join-Path $game 'ac-dlssg'), (Join-Path $game 'ac-dlssg\scripts'))) 'no .new files left'
}

Invoke-Case 'IT6: the installed uninstall.bat: a refusal keeps it, another -GameDir is refused, the elevated run removes it' {
    $pkg = New-PackageCopy 'IT6'
    $game = New-FakeGame "IT6 $cyrName" -NoDxgi
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0) 'install exits 0'
    Check (Remove-PackageFolder $pkg) 'the unpacked package folder is deleted'
    $manifest = Get-ManifestPath $game
    $saved = Join-Path $FakeRoot 'games\IT6-manifest.json'
    Move-Item -LiteralPath $manifest -Destination $saved
    $r = Invoke-InstalledUninstall $game @('-NoPause', '-NoElevate')
    Check ((Test-Refused $r) -and (Test-ToolsInstalled $game)) 'a refused uninstall exits non-zero and keeps uninstall.bat and its scripts'
    Check ($r.StdErr.Trim().Length -eq 0) "nothing on stderr ($($r.StdErr.Trim()))"
    Move-Item -LiteralPath $saved -Destination $manifest
    $other = New-FakeGame 'IT6-other' -NoDxgi
    $r = Invoke-InstalledUninstall $game @('-GameDir', $other, '-NoPause', '-NoElevate')
    Check ((Test-Refused $r) -and $r.Text -match 'belongs to' -and (Test-ToolsInstalled $game) -and (Test-Path -LiteralPath $manifest)) 'the -GameDir of another game is refused, and nothing changes'
    # -FakeElevation: the "elevated" second run is another PowerShell in this
    # console, started without UAC; the first one waits for it.
    $r = Invoke-InstalledUninstall $game @('-RemoveData', '-NoPause', '-FakeElevation')
    Check ($r.Code -eq 0 -and $r.Text -match 'starts again with administrator rights' -and $r.Text -match 'ended with exit code 0') 'the second run does the uninstall, and the first reports its exit code 0'
    Check ($r.StdErr.Trim().Length -eq 0) "nothing on stderr: the first uninstall.bat ends without reading its deleted file ($($r.StdErr.Trim()))"
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg')) -and @(Get-ChildItem -LiteralPath $game -Force).Count -eq 1) 'the second run removes everything, <game>\ac-dlssg with uninstall.bat included'
}

Invoke-Case 'SLP: the pinned Streamline runtime hashes are those of the pinned SDK zip (static)' {
    $lines = @(Get-Content -LiteralPath "$slSdkRoot.sha256")
    Check ($lines[0] -eq "# zip $($script:AcdbSlZipSha256)") 'deps\streamline-2.14.1.sha256 was written from the pinned zip ($script:AcdbSlZipSha256 in dev-common.ps1)'
    $inSdk = @{}
    foreach ($line in @($lines | Select-Object -Skip 1)) {
        if ($line -match '^([0-9a-f]{64})  bin\\x64\\([^\\]+)$') { $inSdk[$Matches[2].ToLowerInvariant()] = $Matches[1] }
    }
    $pins = $script:AcdbSlRuntimeSha256
    Check ((@($pins.Keys | Sort-Object) -join '|') -eq ($slRealFiles -join '|')) "a pin for each file the install copies into ac-dlssg\sl ($(@($pins.Keys) -join ', '))"
    $wrong = @($pins.Keys | Where-Object { $inSdk[$_.ToLowerInvariant()] -ne $pins[$_] })
    Check ($wrong.Count -eq 0) "each pin is the SHA-256 of that file in the SDK zip, as deps\streamline-2.14.1.sha256 lists it (wrong: $($wrong -join ', '))"
    Check ((Get-StreamlineRuntimeProblem $slReal) -eq '') 'the staged SDK''s bin\x64 passes the check an installed copy must pass'
    Check ((Get-StreamlineRuntimeProblem $slTampered) -match 'sl\.common\.dll has SHA-256') 'a changed DLL fails it'
    Check ((Get-StreamlineRuntimeProblem $slMissing) -match 'sl\.interposer\.dll is missing') 'a missing DLL fails it'
}

Invoke-Case 'IT7: an upgrade from a new package uses the installed Streamline and downloads nothing' {
    $pkg = New-PackageCopy 'IT7'
    [void](Add-PackageDeps $pkg)
    $game = New-FakeGame 'IT7' -NoDxgi
    $r = Invoke-PackageInstallFromDeps $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and $r.Text -match 'fetch-deps:' -and (Test-SlMatches $game $slReal)) 'the first install gets Streamline with fetch-deps.ps1 (the stand-in in files\deps)'
    Check (Remove-PackageFolder $pkg) 'the unpacked package folder is deleted'
    $pkg = New-PackageCopy 'IT7b'
    $deps = Add-PackageDeps $pkg
    $depsBefore = Get-TreeState $deps
    $slBefore = Get-TreeState (Get-SlDir $game)
    $r = Invoke-PackageInstallFromDeps $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0) 'the upgrade exits 0'
    Check ($r.Text -match 'Streamline 2\.14\.1 is already installed and verified; not downloaded again') 'it says Streamline 2.14.1 is already installed and verified, not downloaded again'
    Check ($r.Text -notmatch 'fetch-deps:') 'fetch-deps.ps1 does not run: nothing is downloaded, and the stand-in is not used'
    Check ((Get-TreeState $deps) -eq $depsBefore) 'files\deps is as before: no staging copy is left'
    Check ((Get-TreeState (Get-SlDir $game)) -eq $slBefore -and (Test-SlMatches $game $slReal)) 'ac-dlssg\sl is unchanged'
    foreach ($lic in @('nvngx_dlss.license.txt', 'reflex.license.txt')) {
        # The notice lists each license file on a line of its own.
        Check ($r.Text -match ('(?m)^\s+' + [regex]::Escape((Join-Path (Get-SlDir $game) $lic)) + '\r?$')) "the license notice names <game>\ac-dlssg\sl\$lic"
    }
    Check ($r.Text -match '(?i)means you accept') 'and says that installing means accepting them'
    $m = Get-Manifest $game
    Check (@($slRealFiles | Where-Object { (Get-SlRecordedHash $m $_) -eq (Get-Sha (Join-Path $slReal $_)) }).Count -eq $slRealFiles.Count) 'the manifest records the Streamline files as before'
    $r = Invoke-PackageInstallFromDeps $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and $r.Text -match 'not downloaded again' -and $r.Text -notmatch 'fetch-deps:') 'a re-run from the same package folder does the same'
}

Invoke-Case 'IT8: a changed or missing installed Streamline file means a download as before' {
    $pkg = New-PackageCopy 'IT8'
    [void](Add-PackageDeps $pkg)
    $game = New-FakeGame 'IT8' -NoDxgi
    $r = Invoke-PackageInstallFromDeps $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and (Test-SlMatches $game $slReal)) 'the first install exits 0'
    $changes = @(
        @('changed', { $f = Join-Path (Get-SlDir $game) 'sl.common.dll'; $b = [IO.File]::ReadAllBytes($f); $b[0x1000] = $b[0x1000] -bxor 0xFF; [IO.File]::WriteAllBytes($f, $b) }),
        @('missing', { Remove-Item -LiteralPath (Join-Path (Get-SlDir $game) 'reflex.license.txt') }))
    foreach ($c in $changes) {
        & $c[1]
        $r = Invoke-PackageInstallFromDeps $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
        Check ($r.Code -eq 0) "$($c[0]): the install exits 0"
        Check ($r.Text -match 'cannot be used again' -and $r.Text -notmatch 'not downloaded again') "$($c[0]): it says the installed copy cannot be used again"
        Check ($r.Text -match 'fetch-deps:') "$($c[0]): fetch-deps.ps1 gets Streamline as before (the stand-in for the download)"
        Check (Test-SlMatches $game $slReal) "$($c[0]): ac-dlssg\sl holds the right files again"
    }
}

Invoke-Case 'IT9: dlssg_for_sm86 already installed: no download; a missing file is downloaded again, a version.dll put over ours stays' {
    $pkg = New-PackageCopy 'IT9'
    $game = New-FakeGame 'IT9' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0 -and (Test-SpoofInstalled $game)) 'the first install puts dlssg_for_sm86 next to acs.exe'
    Check (Remove-PackageFolder $pkg) 'the unpacked package folder is deleted'
    $pkg = New-PackageCopy 'IT9b'
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0 -and $r.Text -match 'already in the game folder as the pinned version; not downloaded' -and $r.Text -notmatch 'fetch-deps:') 'an upgrade from a new package downloads neither file again, and says so'
    $m = Get-Manifest $game
    Check ((Test-SpoofInstalled $game) -and @($spoofNames | Where-Object { (Get-SpoofRecord $m $_).origin -eq 'installed' }).Count -eq 2) 'both stay recorded as installed'

    Remove-Item -LiteralPath (Join-Path $game 'dlssg_sm86.ini')
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0 -and $r.Text -match 'copying .*dlssg_sm86\.ini \(-SpoofSourceDir' -and $r.Text -notmatch 'copying .*version\.dll') 'a missing dlssg_sm86.ini is fetched again, version.dll is not'
    Check (Test-SpoofInstalled $game) 'both are in place again'

    # Another version.dll put over ours since (another mod's proxy, another
    # dlssg_for_sm86 build) is not ours to replace, as in 1.0.0 (spec 10).
    $vd = Join-Path $game 'version.dll'
    $otherMod = Join-Path $FakeRoot 'spoof\IT9-other\version.dll'
    New-FakePeDll $otherMod @('GetFileVersionInfoW', 'VerQueryValueW') -Salt '-another-mod'
    Copy-Item -LiteralPath $otherMod -Destination $vd -Force
    $r = Invoke-PackageInstall $pkg $game (Get-SpoofArgs '10DE:2206')
    Check ($r.Code -eq 0 -and $r.Text -match 'WARNING: .*version\.dll is not' -and $r.Text -notmatch 'copying .*version\.dll' -and
        $r.Text -notmatch 'fetch-deps:') 'an upgrade leaves a version.dll put over ours untouched, with a warning, and downloads nothing'
    Check ((Get-Sha $vd) -eq (Get-Sha $otherMod)) 'it is still the other version.dll'
    Check ((Get-SpoofRecord (Get-Manifest $game) 'version.dll').sha256 -eq (Get-Sha (Join-Path $spoofSrc 'version.dll'))) 'the manifest still records the version.dll the install put there'
    $r = Invoke-PackageUninstall $pkg $game -RemoveData
    Check ($r.Code -eq 0 -and (Test-Path -LiteralPath $vd) -and (Get-Sha $vd) -eq (Get-Sha $otherMod)) 'the uninstall -RemoveData leaves the other version.dll in place'
}

# The state the installed uninstall.bat leaves when its window is closed at
# "Press Enter to exit" (or when an older package's uninstaller undid the
# install): the uninstall is done and the manifest gone, but uninstall.bat,
# collect-logs.bat and scripts\ are still there.
Invoke-Case 'IT10: an uninstall.bat whose window was closed at the Enter prompt, or whose install was undone otherwise, still removes itself' {
    $pkg = New-PackageCopy 'IT10'
    $game = New-FakeGame "IT10 $cyrName" -NoDxgi
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and (Test-ToolsInstalled $game)) 'install exits 0 with the tools'
    Check (Remove-PackageFolder $pkg) 'the unpacked package folder is deleted'
    Write-Text (Join-Path $game 'ac-dlssg\logs\bridge.log') "fake log`r`n"
    # The installed uninstall.bat in a hidden console window of its own, with
    # console input, so that it waits at "Press Enter to exit"; once the
    # uninstall is done, the window's processes are killed, as closing the
    # window does.
    $bat = Join-Path $game 'ac-dlssg\uninstall.bat'
    $manifest = Get-ManifestPath $game
    $window = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\cmd.exe') -ArgumentList ('/d /c ""' + $bat + '" -NoElevate"') `
        -WorkingDirectory $FakeRoot -WindowStyle Hidden -PassThru
    $deadline = (Get-Date).AddSeconds(300)
    while ((Test-Path -LiteralPath $manifest) -and -not $window.HasExited -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 250 }
    Start-Sleep -Seconds 3
    Check (-not $window.HasExited -and -not (Test-Path -LiteralPath $manifest)) 'the uninstall is done and waits at "Press Enter to exit"'
    & taskkill.exe /PID $window.Id /T /F | Out-Null
    [void]$window.WaitForExit(30000)
    Check (Test-ToolsInstalled $game) 'the window is closed there: uninstall.bat, collect-logs.bat and scripts\ are still in <game>\ac-dlssg'
    $r = Invoke-InstalledUninstall $game @('-NoPause', '-NoElevate')
    Check ($r.Code -eq 0 -and $r.Text -match 'already uninstalled') "uninstall.bat again exits 0 and says that ac-dlssg is already uninstalled (exit code $($r.Code))"
    Check ($r.StdErr.Trim().Length -eq 0) "nothing on stderr ($($r.StdErr.Trim()))"
    Check ((Test-NoTools $game) -and $r.Text -match 'removed the uninstaller') 'it removes uninstall.bat, collect-logs.bat and scripts\, and says so'
    $left = @(Get-ChildItem -LiteralPath (Join-Path $game 'ac-dlssg') -Recurse -Force | ForEach-Object { $_.FullName.Substring($game.Length + 1) } | Sort-Object)
    $keep = @('ac-dlssg\ac-dlssg.ini', 'ac-dlssg\logs', 'ac-dlssg\logs\bridge.log') | Sort-Object
    Check (($left -join '|') -eq ($keep -join '|')) "the settings and the logs stay ($($left -join ', '))"

    # The same state, with -RemoveData: the whole <game>\ac-dlssg goes. The
    # installed dev-uninstall.ps1 -KeepTools is what the uninstall does
    # before its Enter prompt.
    $pkg = New-PackageCopy 'IT10b'
    $game = New-FakeGame "IT10b $cyrName" -NoDxgi
    $before = Get-TreeState $game
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0) 'the second install exits 0'
    Check (Remove-PackageFolder $pkg) 'its unpacked package folder is deleted'
    $r = Invoke-Tool (Join-Path $game 'ac-dlssg\scripts\dev-uninstall.ps1') @('-GameDir', $game, '-Force', '-KeepTools', '-RemoveData')
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath $manifest) -and (Test-ToolsInstalled $game)) 'the uninstall up to the Enter prompt leaves only the tools'
    $r = Invoke-InstalledUninstall $game @('-RemoveData', '-NoPause', '-NoElevate')
    Check ($r.Code -eq 0 -and $r.StdErr.Trim().Length -eq 0) "uninstall.bat -RemoveData then exits 0, nothing on stderr ($($r.StdErr.Trim()))"
    Check ((Get-TreeState $game) -eq $before) 'the game folder is byte-identical to before the install, <game>\ac-dlssg is gone'

    # An older package installed over this one: its manifest (schema 4)
    # records no tools, but they are still there. The installed uninstall.bat
    # undoes the install and removes them by the list next to its scripts.
    $pkg = New-PackageCopy 'IT10c'
    $game = New-FakeGame "IT10c $cyrName" -NoDxgi
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0) 'the third install exits 0'
    $m = Get-Manifest $game
    $m.schema = 4
    [void]$m.PSObject.Properties.Remove('tools')
    Set-Manifest $game $m
    Check (Remove-PackageFolder $pkg) 'its unpacked package folder is deleted'
    $r = Invoke-InstalledUninstall $game @('-NoPause', '-NoElevate')
    Check ($r.Code -eq 0 -and $r.StdErr.Trim().Length -eq 0) "uninstall.bat exits 0 over a manifest without tools, nothing on stderr ($($r.StdErr.Trim()))"
    Check (-not (Test-Path -LiteralPath (Get-GameDxgi $game)) -and -not (Test-Path -LiteralPath (Get-SlDir $game)) -and -not (Test-Path -LiteralPath $manifest)) 'the install is undone'
    Check ((Test-NoTools $game) -and $r.Text -match 'removed the uninstaller') 'and the tools are gone, too'

    # Without any record of the tools nothing is removed, and the uninstaller
    # does not claim otherwise.
    $pkg = New-PackageCopy 'IT10d'
    $game = New-FakeGame 'IT10d' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0) 'the fourth install exits 0'
    $m = Get-Manifest $game
    [void]$m.PSObject.Properties.Remove('tools')
    Set-Manifest $game $m
    Remove-Item -LiteralPath (Join-Path $game 'ac-dlssg\scripts\tools.json')
    $r = Invoke-InstalledUninstall $game @('-NoPause', '-NoElevate')
    Check ($r.Code -eq 0 -and $r.Text -notmatch 'removed the uninstaller' -and $r.Text -match 'by hand') 'without a record of its files it removes none of them, and says to delete them by hand'
    Check (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\uninstall.bat')) 'uninstall.bat stays'
}

# ---------------------------------------------------------------------------
# MFG-Unlocker (issue 2): on a PC whose NVIDIA GPUs are all RTX 40, the
# package install downloads the pinned release from its author's GitHub and
# puts its DLL into <game>\ac-dlssg\mfg\version.dll. The fixtures stand in
# for the download; nothing here is the real MFG-Unlocker.

Invoke-Case 'MP0: MFG-Unlocker pins, its file names and the package guard (static)' {
    $pin = $script:AcdbMfgPin
    # v1.5.0-hotfix.1: release 1.5.0 plus only the fix for the video memory
    # leak (upstream PR #80); zip size and SHA-256 from the release, the DLL's
    # SHA-256 from its SHA256SUMS.txt.
    Check ($pin.Version -eq '1.5.0-hotfix.1' -and $pin.ZipSize -eq 3093604 -and
        $pin.ZipSha256 -eq '7498a5363bc6f3dca9ad9bdb22fe3c9948831ca213a483deb78ee18015c5f2f8' -and
        $pin.DllSha256 -eq '4ac118f5cbb13a556c84979c2a2d2210a756dce172a9425ff62d870694747a2e') 'the pin is release v1.5.0-hotfix.1: zip size and SHA-256, and the SHA-256 of MFGUnlocker.dll from its SHA256SUMS.txt'
    Check ((Get-MfgUrl) -eq 'https://github.com/dashdogy/MFG-Unlocker/releases/download/v1.5.0-hotfix.1/MFGUnlocker-v1.5.0-hotfix.1.zip') "the download is that release's asset ($(Get-MfgUrl))"
    Check ((Get-MfgStageDirName) -eq 'mfg-unlocker-1.5.0-hotfix.1') "fetch-deps stages it in deps\$(Get-MfgStageDirName)"
    $cpp = [regex]::Match([IO.File]::ReadAllText((Join-Path $tools '..\src\mfg_loader.h')),
        'constexpr MfgPin kMfgPin = \{"([0-9A-Za-z.-]+)", "([0-9a-f]{64})"\};')
    Check ($cpp.Success -and $cpp.Groups[1].Value -eq $pin.Version -and $cpp.Groups[2].Value -eq $pin.DllSha256) 'the bridge loads the DLL the installer pins (kMfgPin in src/mfg_loader.h: same version and SHA-256)'
    Check ($script:AcdbMfgRel -eq 'ac-dlssg\mfg\version.dll') 'it is installed as ac-dlssg\mfg\version.dll'
    Check ($script:AcdbMfgProxyNames -contains 'version.dll' -and $script:AcdbMfgProxyNames -contains 'winmm.dll' -and
        $script:AcdbMfgProxyNames -contains 'xinputuap.dll' -and $script:AcdbMfgProxyNames.Count -eq 19) 'the 19 proxy names of MFG-Unlocker 1.5.0 (proxy_exports.txt)'
    # MFG-Unlocker names its log after the exe: FNV-1a 64 of the path (A-Z
    # lowered, / as \), values computed by hand from its diagnostic_paths.h.
    Check ((Get-MfgLogStem 'C:\Games\Assetto Corsa\acs.exe') -eq 'RTXMFG-acs-9876EF71A766D7E9') "the log of C:\Games\Assetto Corsa\acs.exe is RTXMFG-acs-9876EF71A766D7E9.log ($(Get-MfgLogStem 'C:\Games\Assetto Corsa\acs.exe'))"
    Check ((Get-MfgLogStem 'C:/GAMES/assetto corsa/ACS.exe') -eq 'RTXMFG-acs-9876EF71A766D7E9') 'case and slashes do not change it'
    Check ((Get-MfgLogStem 'D:\x\My Game (v2).exe') -eq 'RTXMFG-my_game__v2_-8C9AA99EDB368510') 'other characters of the name become _'
    # The package never re-hosts a third-party or NVIDIA file.
    foreach ($bad in @('files\MFGUnlocker.dll', 'files\deps\MFGUnlocker-v1.5.0.zip', 'docs\RTXMFG-Universal.json', 'files\RTX40MFG.asi',
            'files\RTXMFG.dll', 'files\ac-dlssg\mfg\version.dll', 'files\version.dll', 'files\nvngx_dlssg.dll', 'files\sl.interposer.dll',
            'files\dlssg_sm86.ini', 'scripts\x.asi', 'files\ac-dlssg-drs.exe', 'files\deps\x.exe', 'scripts\ac-dlssg-drs.exe')) {
        Check (Test-RehostedFile $bad) "the package guard refuses $bad"
    }
    foreach ($good in @('files\ac-dlssg.dll', 'files\apps\lua\AcDlssg\AcDlssg.lua', 'docs\README.md', 'scripts\fetch-deps.ps1',
            'files\ac-dlssg\ac-dlssg-drs.exe')) {
        Check (-not (Test-RehostedFile $good)) "the package guard lets $good through"
    }
}

Invoke-Case 'MP1: RTX 40: MFG-Unlocker is fetched, verified, installed into ac-dlssg\mfg, recorded, and removed again' {
    $pkg = New-PackageCopy 'MP1'
    $game = New-FakeGame 'MP1' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    Check ($r.Code -eq 0) 'install exits 0'
    $missing = @($mfgNoticePatterns | Where-Object { $r.Text -notmatch $_ })
    Check ($missing.Count -eq 0) "it prints the MFG-Unlocker notice (missing: $($missing -join ', '))"
    $noticeAt = $r.Text.IndexOf('dashdogy')
    $fetchAt = $r.Text.IndexOf('fetch-deps:')
    Check ($noticeAt -ge 0 -and $fetchAt -gt $noticeAt) 'the notice comes before the download'
    Check ($r.Text -match 'copying .*-MfgSourceDir' -and $r.Text -notmatch 'downloading https') 'the fixture stands in for the download'
    Check ($r.Text -notmatch '(?i)type y|\(y/n\)') 'it asks nothing'
    Check (Test-MfgInstalled $game) 'MFGUnlocker.dll is <game>\ac-dlssg\mfg\version.dll'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'version.dll'))) 'nothing is put next to acs.exe'
    Check (Test-NoSpoofFiles $game) 'and no dlssg_for_sm86'
    $staged = Get-StagedMfgDir $pkg
    Check ((Get-Sha (Join-Path $staged 'MFGUnlocker.dll')) -eq (Get-Sha $mfgDll)) 'the DLL is staged in <package>\files\deps\mfg-unlocker-1.5.0-hotfix.1'
    Check (@(Get-ChildItem -LiteralPath (Join-Path $pkg 'files\deps') -Recurse -File -Filter '*.zip').Count -eq 0 -and
        -not (Test-Path -LiteralPath (Join-Path $pkg 'files\deps\download'))) 'the zip is not kept'
    $m = Get-Manifest $game
    $rec = Get-MfgRecord $m
    Check ($m.schema -eq 7 -and $rec) 'the manifest (schema 7) has an mfgUnlocker record'
    if ($rec) {
        Check ($rec.project -eq 'MFG-Unlocker' -and $rec.version -eq '1.5.0-hotfix.1' -and $rec.repository -eq 'dashdogy/MFG-Unlocker' -and
            $rec.tag -eq 'v1.5.0-hotfix.1' -and $rec.asset -eq 'MFGUnlocker-v1.5.0-hotfix.1.zip' -and
            $rec.assetSha256 -eq '7498a5363bc6f3dca9ad9bdb22fe3c9948831ca213a483deb78ee18015c5f2f8') 'it names the project, version, repository, tag, asset and its SHA-256'
        $files = @($rec.files)
        Check ($files.Count -eq 1 -and $files[0].path -eq 'ac-dlssg\mfg\version.dll' -and $files[0].origin -eq 'installed' -and
            $files[0].sha256 -eq (Get-Sha $mfgDll)) 'and records the file as installed, with its hash'
    }
    $cfg = [IO.File]::ReadAllText((Join-Path $game 'ac-dlssg\ac-dlssg.ini'))
    Check ($cfg -match '(?m)^mfg_unlocker=1\r?$') 'ac-dlssg.ini has mfg_unlocker=1'
    $mfgAt = $r.Text.IndexOf('copied ac-dlssg\mfg\version.dll')
    Check ($mfgAt -gt $r.Text.LastIndexOf('copied ac-dlssg\sl\') -and $mfgAt -lt $r.Text.IndexOf('copied dxgi.dll')) 'spec 12 order: Streamline, MFG-Unlocker, ..., the bridge'

    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    Check ($r.Code -eq 0 -and $r.Text -match 'already installed and verified') 're-run exits 0 and says MFG-Unlocker is already installed'
    Check ($r.Text -notmatch 'fetch-deps:' -and $r.Text -notmatch 'dashdogy') 'the re-run downloads nothing and prints no notice'
    Check ((Test-MfgInstalled $game) -and (@((Get-MfgRecord (Get-Manifest $game)).files)[0].origin -eq 'installed')) 'it stays installed and recorded as installed'

    $r = Invoke-PackageUninstall $pkg $game
    Check ($r.Code -eq 0) 'uninstall exits 0'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\mfg'))) 'the uninstall removes ac-dlssg\mfg'
}

Invoke-Case 'MP2: only a PC whose NVIDIA GPUs are all RTX 40 gets MFG-Unlocker' {
    $pkg = New-PackageCopy 'MP2'
    foreach ($t in @(
            @('8086:A7A0,10DE:2860', $true, 'an Intel iGPU and an RTX 4070 Laptop GPU'),
            @('10DE:2684,10DE:2704', $true, 'two RTX 40'),
            @('10DE:2B85', $false, 'an RTX 50'),
            @('10DE:2684,10DE:2B85', $false, 'an RTX 40 next to an RTX 50'),
            @('10DE:2206,10DE:2684', $false, 'an RTX 40 next to an RTX 30'),
            @('10DE:2206', $false, 'an RTX 30'),
            @('10DE:1E84=NVIDIA GeForce RTX 2070 SUPER', $false, 'an RTX 20'),
            @('10DE:1F09=NVIDIA GeForce GTX 1660 SUPER', $false, 'a GTX 16'),
            @('1002:73BF', $false, 'no NVIDIA GPU'))) {
        $gpu = $t[0]
        $game = New-FakeGame "MP2-$(($gpu -replace '=[^,]*', '').Replace(':', '').Replace(',', '-'))" -NoDxgi
        $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs $gpu)
        Check ($r.Code -eq 0) "$($t[2]): install exits 0"
        if ($t[1]) {
            Check ((Test-MfgInstalled $game) -and (Get-MfgRecord (Get-Manifest $game))) "$($t[2]): MFG-Unlocker is installed and recorded"
        } else {
            Check (-not (Test-Path -LiteralPath (Get-MfgTarget $game)) -and -not (Get-MfgRecord (Get-Manifest $game))) "$($t[2]): no MFG-Unlocker"
            Check ($r.Text -notmatch 'dashdogy') "$($t[2]): and no notice"
            Check ($r.Text -match 'MFG-Unlocker') "$($t[2]): it says why ($(@($r.Text -split "`n" | Where-Object { $_ -match 'MFG-Unlocker' })[0]))"
        }
        $spoof = Test-SpoofInstalled $game
        Check ($spoof -eq ($gpu -eq '10DE:2206' -or $gpu -like '10DE:1E84=*')) "$($t[2]): dlssg_for_sm86 only on the RTX 30 or the RTX 20 alone"
        Check (-not ($spoof -and (Test-Path -LiteralPath (Get-MfgTarget $game)))) "$($t[2]): never both"
    }
    $r = Invoke-PackageInstall $pkg (New-FakeGame 'MP2-rtx50' -NoDxgi) (Get-MfgArgs '10DE:2B85')
    Check ($r.Text -match 'RTX 50' -and $r.Text -match 'not needed') 'on an RTX 50 it says MFG-Unlocker is not needed'
}

Invoke-Case 'MP3: a download that fails or does not match its pins skips MFG-Unlocker; everything else is installed' {
    $pkg = New-PackageCopy 'MP3'
    $emptySrc = Join-Path $FakeRoot 'mfg\src-none'
    New-Item -ItemType Directory -Path $emptySrc -Force | Out-Null
    $noDllZip = New-MfgZip (Join-Path $FakeRoot "mfg\src-nodll\$mfgAsset") @{ 'readme.txt' = (Join-Path $spoofSrc 'dlssg_sm86.ini') }
    $twoDllZip = New-MfgZip (Join-Path $FakeRoot "mfg\src-two\$mfgAsset") @{ 'MFGUnlocker.dll' = $mfgDll; 'x\MFGUnlocker.dll' = $mfgDll }
    $cases = @(
        @('zip-sha256', (New-MfgPinsFile 'bad-zip' $mfgZip @{ zipSha256 = ('0' * 64) }), $mfgSrc, 'SHA-256'),
        @('zip-size', (New-MfgPinsFile 'bad-size' $mfgZip @{ zipSize = 3093588 }), $mfgSrc, '\d+ bytes'),
        @('dll-sha256', (New-MfgPinsFile 'bad-dll' $mfgZip @{ dllSha256 = ('1' * 64) }), $mfgSrc, 'MFGUnlocker\.dll has SHA-256'),
        @('missing', $mfgPins, $emptySrc, "has no $([regex]::Escape($mfgAsset))"),
        @('no-dll', (New-MfgPinsFile 'no-dll' $noDllZip), (Split-Path -Parent $noDllZip), 'no MFGUnlocker\.dll'),
        @('two-dlls', (New-MfgPinsFile 'two-dlls' $twoDllZip), (Split-Path -Parent $twoDllZip), '2 entries named MFGUnlocker\.dll'))
    foreach ($c in $cases) {
        $game = New-FakeGame "MP3-$($c[0])" -NoDxgi
        $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684' $c[1] $c[2])
        Check ($r.Code -eq 0) "$($c[0]): install exits 0"
        Check ($r.Text -match 'WARNING: getting MFG-Unlocker' -and $r.Text -match $c[3]) "$($c[0]): it warns and names the problem"
        Check ($r.Text -match '2X') "$($c[0]): it says frame generation stays at 2X"
        Check ((Get-Sha (Get-GameDxgi $game)) -eq (Get-Sha $dllV1) -and (Test-SlMatches $game $slReal)) "$($c[0]): the bridge and Streamline are installed"
        Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\mfg')) -and -not (Get-MfgRecord (Get-Manifest $game))) "$($c[0]): no MFG-Unlocker file and no record"
        Check (@(Get-ChildItem -LiteralPath (Join-Path $pkg 'files\deps') -Recurse -File -ErrorAction SilentlyContinue).Count -eq 0) "$($c[0]): the download is deleted"
    }
}

Invoke-Case 'MP4: an MFG-Unlocker the user installed is left alone, and ours is not installed next to it' {
    $pkg = New-PackageCopy 'MP4'
    $userCopy = Join-Path $FakeRoot 'mfg\user\MFGUnlocker.dll'
    New-FakePeDll $userCopy @('MfgUnlockSingleModuleQuery', 'mciSendStringW') -Salt '-user'
    foreach ($t in @(@('winmm.dll', 'MP4a'), @('version.dll', 'MP4b'), @('plugins\RTX40MFG.asi', 'MP4c'), @('RTXMFG.dll', 'MP4d'))) {
        $game = New-FakeGame $t[1] -NoDxgi
        $path = Join-Path $game $t[0]
        New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
        Copy-Item -LiteralPath $userCopy -Destination $path
        $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
        Check ($r.Code -eq 0) "$($t[0]): install exits 0"
        Check ($r.Text -match 'WARNING: .*MFG-Unlocker' -and $r.Text -match [regex]::Escape($path)) "$($t[0]): it warns and names $path"
        Check ((Get-Sha $path) -eq (Get-Sha $userCopy)) "$($t[0]): the user's copy is untouched"
        Check (-not (Test-Path -LiteralPath (Get-MfgTarget $game)) -and $r.Text -notmatch 'fetch-deps:') "$($t[0]): ours is not downloaded or installed"
    }
    # A copy the user adds after ours was installed: ours goes.
    $game = New-FakeGame 'MP4e' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    Check ($r.Code -eq 0 -and (Test-MfgInstalled $game)) 'first install: ours is installed'
    Copy-Item -LiteralPath $userCopy -Destination (Join-Path $game 'dinput8.dll')
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Get-MfgTarget $game)) -and -not (Get-MfgRecord (Get-Manifest $game))) 'with the user''s dinput8.dll next to acs.exe, the next install removes ours'
    Check ((Get-Sha (Join-Path $game 'dinput8.dll')) -eq (Get-Sha $userCopy)) 'and leaves the user''s copy alone'
    # A version.dll next to acs.exe that is not MFG-Unlocker is not one.
    $game = New-FakeGame 'MP4f' -NoDxgi
    Write-Text (Join-Path $game 'winmm.dll') 'another mod'
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    Check ($r.Code -eq 0 -and (Test-MfgInstalled $game)) 'a winmm.dll that is not MFG-Unlocker does not stop it'
    # Another mod's version.dll next to acs.exe: Windows 10 loads it, and the
    # bridge then takes it for a spoof and keeps MFG-Unlocker out. Ours is
    # installed (Windows 11 25H2 does not load that file), with a warning.
    $game = New-FakeGame 'MP4g' -NoDxgi
    $foreign = Join-Path $game 'version.dll'
    Write-Text $foreign 'another mod'
    $sha = Get-Sha $foreign
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    Check ($r.Code -eq 0 -and (Test-MfgInstalled $game)) 'another mod''s version.dll next to acs.exe: ours is installed'
    Check ((Get-Sha $foreign) -eq $sha) 'and that version.dll is untouched'
    Check ($r.Text -match "WARNING: $([regex]::Escape($foreign)) is another mod's version\.dll" -and $r.Text -match 'does not load MFG-Unlocker next to it') "it warns that the bridge does not load MFG-Unlocker next to it ($(@($r.Text -split "`n" | Where-Object { $_ -match 'another mod' })[0]))"
    Check ($r.Text -notmatch 'WARNING: .*version\.dll is dlssg_for_sm86') 'it is not called dlssg_for_sm86'
}

Invoke-Case 'MP5: -NoMfgUnlocker installs without it and removes the copy an earlier install put there' {
    $pkg = New-PackageCopy 'MP5'
    $game = New-FakeGame 'MP5' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game @('-GpuDeviceIds', '10DE:2684', '-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and $r.Text -match 'MFG-Unlocker: skipped \(-NoMfgUnlocker\)') '-NoMfgUnlocker: install exits 0 and says so'
    Check (-not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\mfg')) -and $r.Text -notmatch 'fetch-deps:' -and $r.Text -notmatch 'dashdogy') 'no MFG-Unlocker, no notice, no download'
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    Check ($r.Code -eq 0 -and (Test-MfgInstalled $game)) 'a later run without it installs MFG-Unlocker'
    $r = Invoke-PackageInstall $pkg $game @('-GpuDeviceIds', '10DE:2684', '-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\mfg'))) 'a -NoMfgUnlocker run removes it, and ac-dlssg\mfg'
    Check (-not (Get-MfgRecord (Get-Manifest $game))) 'and its record'
    # A copy that was changed since the install stays.
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    [IO.File]::AppendAllText((Get-MfgTarget $game), 'changed')
    $changed = Get-Sha (Get-MfgTarget $game)
    $r = Invoke-PackageInstall $pkg $game @('-GpuDeviceIds', '10DE:2684', '-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and (Get-Sha (Get-MfgTarget $game)) -eq $changed -and $r.Text -match 'WARNING: .*ac-dlssg\\mfg\\version\.dll') 'a changed copy stays, with a warning'
}

Invoke-Case 'MP6: a file in ac-dlssg\mfg that no install put there is left alone' {
    $pkg = New-PackageCopy 'MP6'
    $game = New-FakeGame 'MP6' -NoDxgi
    Write-Text (Get-MfgTarget $game) 'put there by hand'
    $sha = Get-Sha (Get-MfgTarget $game)
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    Check ($r.Code -eq 0) 'install exits 0'
    Check ((Get-Sha (Get-MfgTarget $game)) -eq $sha -and $r.Text -match 'WARNING: .*ac-dlssg\\mfg\\version\.dll') 'it stays as it is, with a warning'
    Check (-not (Get-MfgRecord (Get-Manifest $game)) -and $r.Text -notmatch 'fetch-deps:') 'nothing is downloaded or recorded'
    $r = Invoke-PackageUninstall $pkg $game
    Check ($r.Code -eq 0 -and (Get-Sha (Get-MfgTarget $game)) -eq $sha) 'the uninstall leaves it too'
}

Invoke-Case 'MP7: ReShade mode with MFG-Unlocker: uninstall -RemoveData is a byte-identical round trip, its own files included' {
    $pkg = New-PackageCopy 'MP7'
    $game = New-FakeGame 'MP7'
    Write-Bytes (Join-Path $game 'ReShade.ini') (Get-RealisticIni 'EnableProxyLibrary=0' 'ProxyLibrary=')
    $before = Get-TreeState $game
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    Check ($r.Code -eq 0 -and $r.Text -match 'mode: reshade' -and (Test-MfgInstalled $game)) 'install exits 0 in ReShade mode with MFG-Unlocker'
    $own = @(Add-MfgOwnFiles $game)
    $r = Invoke-PackageUninstall $pkg $game
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $game 'ac-dlssg\mfg'))) 'uninstall without -RemoveData removes MFG-Unlocker'
    Check (@($own | Where-Object { Test-Path -LiteralPath $_ }).Count -eq $own.Count) 'and keeps its settings and logs'
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    $r = Invoke-PackageUninstall $pkg $game -RemoveData
    Check ($r.Code -eq 0) 'uninstall -RemoveData exits 0'
    Check (@($own | Where-Object { Test-Path -LiteralPath $_ }).Count -eq 0) "-RemoveData removes MFG-Unlocker's settings next to acs.exe and its logs in %TEMP%"
    Check ((Get-TreeState $game) -eq $before) 'the game folder is exactly as before, ReShade.ini byte for byte'
}

Invoke-Case 'MP8: -RemoveData keeps the settings of an MFG-Unlocker the install did not put there' {
    $pkg = New-PackageCopy 'MP8'
    $game = New-FakeGame 'MP8' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    $own = @(Add-MfgOwnFiles $game)
    $r = Invoke-PackageUninstall $pkg $game -RemoveData
    Check ($r.Code -eq 0 -and @($own | Where-Object { Test-Path -LiteralPath $_ }).Count -eq $own.Count) 'without our MFG-Unlocker, its files stay'
    foreach ($f in $own) { Remove-Item -LiteralPath $f -Force }
}

Invoke-Case 'MP15: -RemoveData deletes the files of an MFG-Unlocker of ours that a later install removed' {
    $pkg = New-PackageCopy 'MP15'
    # Our copy ran, then install.bat -NoMfgUnlocker or a GPU change (here to
    # an RTX 30) removed it: what it wrote is still MFG-Unlocker's own files.
    foreach ($how in @('nomfg', 'gpu')) {
        $game = New-FakeGame "MP15-$how" -NoDxgi
        $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
        Check ($r.Code -eq 0 -and (Test-MfgInstalled $game)) "$how`: MFG-Unlocker is installed first"
        $m = Get-Manifest $game
        Check ($m.PSObject.Properties['mfgUnlockerUsed'] -and $m.mfgUnlockerUsed -eq $true) "$how`: the manifest says that an MFG-Unlocker of ours is here"
        $own = @(Add-MfgOwnFiles $game)
        $again = if ($how -eq 'nomfg') { @('-NoMfgUnlocker') + (Get-MfgArgs '10DE:2684') } else { Get-MfgArgs '10DE:2206' }
        $r = Invoke-PackageInstall $pkg $game $again
        $m = Get-Manifest $game
        Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Get-MfgTarget $game)) -and -not (Get-MfgRecord $m)) "$how`: the second install removes our copy"
        Check ($m.PSObject.Properties['mfgUnlockerUsed'] -and $m.mfgUnlockerUsed -eq $true) "$how`: and the manifest still says that one of ours ran here"
        # Only the names MFG-Unlocker itself uses: another game's log and other
        # files next to acs.exe stay.
        $otherLog = Join-Path $env:TEMP 'RTXMFG-othergame-0123456789ABCDEF.log'
        $otherFile = Join-Path $game 'RTXMFG-Universal.json.bak'
        Write-Text $otherLog 'the log of another game'
        Write-Text $otherFile 'not a name MFG-Unlocker writes'
        $r = Invoke-PackageUninstall $pkg $game -RemoveData
        Check ($r.Code -eq 0 -and @($own | Where-Object { Test-Path -LiteralPath $_ }).Count -eq 0) "$how`: uninstall -RemoveData deletes MFG-Unlocker's settings and logs"
        Check ((Test-Path -LiteralPath $otherLog) -and (Test-Path -LiteralPath $otherFile)) "$how`: and nothing else"
        Remove-Item -LiteralPath $otherLog, $otherFile -Force
    }
    # A copy the user installed next to acs.exe since: its files stay.
    $game = New-FakeGame 'MP15-user' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    $r = Invoke-PackageInstall $pkg $game (@('-NoMfgUnlocker') + (Get-MfgArgs '10DE:2684'))
    $own = @(Add-MfgOwnFiles $game)
    Copy-Item -LiteralPath $mfgDll -Destination (Join-Path $game 'winmm.dll')
    $r = Invoke-PackageUninstall $pkg $game -RemoveData
    Check ($r.Code -eq 0 -and @($own | Where-Object { Test-Path -LiteralPath $_ }).Count -eq $own.Count) 'next to a copy the user installed, its files stay'
    Check ($r.Text -match 'another copy of it is still in the game folder') 'and the uninstaller says why'
    foreach ($f in $own) { Remove-Item -LiteralPath $f -Force }
}

Invoke-Case 'MP9: upgrades: a schema 5 install gets MFG-Unlocker; a pin bump replaces only an unchanged copy' {
    $pkg = New-PackageCopy 'MP9'
    $game = New-FakeGame 'MP9' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    $m = Get-Manifest $game
    $m.schema = 5
    [void]$m.PSObject.Properties.Remove('mfgUnlocker')
    Set-Manifest $game $m
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    Check ($r.Code -eq 0 -and (Test-MfgInstalled $game) -and (Get-Manifest $game).schema -eq 7) 'over a schema 5 manifest: MFG-Unlocker is installed, the manifest becomes schema 7'
    # The earlier pin, v1.5.0, as the 1.2.0 test build installed it: the
    # recorded hash is the file's, so the new pin (v1.5.0-hotfix.1) replaces it.
    $old = Join-Path $FakeRoot 'mfg\old\MFGUnlocker.dll'
    New-FakePeDll $old @('MfgUnlockSingleModuleQuery') -Salt '-old'
    Copy-Item -LiteralPath $old -Destination (Get-MfgTarget $game) -Force
    $m = Get-Manifest $game
    @($m.mfgUnlocker.files)[0].sha256 = Get-Sha $old
    $m.mfgUnlocker.version = '1.5.0'
    $m.mfgUnlocker.tag = 'v1.5.0'
    $m.mfgUnlocker.asset = 'MFGUnlocker-v1.5.0.zip'
    $m.mfgUnlocker.assetSha256 = 'ce10401cea5d1d6b023b43188d9482114f12881011681be17c8f583382ac7f4e'
    Set-Manifest $game $m
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    $rec = Get-MfgRecord (Get-Manifest $game)
    Check ($r.Code -eq 0 -and (Test-MfgInstalled $game) -and $rec.version -eq '1.5.0-hotfix.1' -and $rec.tag -eq 'v1.5.0-hotfix.1' -and
        @($rec.files)[0].sha256 -eq (Get-Sha $mfgDll)) 'an installed v1.5.0 copy of ours is replaced by the new pin, v1.5.0-hotfix.1'
    Check ($r.Text -match 'fetch-deps:' -and $r.Text -notmatch 'WARNING: .*ac-dlssg\\mfg\\version\.dll') 'it gets the new pin, without a warning'
    # Changed since: it stays, and is no longer recorded as ours.
    [IO.File]::AppendAllText((Get-MfgTarget $game), 'changed')
    $changed = Get-Sha (Get-MfgTarget $game)
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    Check ($r.Code -eq 0 -and (Get-Sha (Get-MfgTarget $game)) -eq $changed -and $r.Text -match 'WARNING: .*ac-dlssg\\mfg\\version\.dll') 'a changed copy is not replaced, with a warning'
    Check ($r.Text -notmatch 'fetch-deps:') 'and nothing is downloaded'
    $r = Invoke-PackageUninstall $pkg $game
    Check ($r.Code -eq 0 -and (Get-Sha (Get-MfgTarget $game)) -eq $changed) 'the uninstall leaves the changed copy'
}

Invoke-Case 'MP10: the uninstaller in the game folder removes MFG-Unlocker; collect-logs.bat collects its logs' {
    $pkg = New-PackageCopy 'MP10'
    $game = New-FakeGame "MP10 $cyrName" -NoDxgi
    $before = Get-TreeState $game
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    Check ($r.Code -eq 0 -and (Test-MfgInstalled $game)) 'install exits 0 with MFG-Unlocker'
    Check (Remove-PackageFolder $pkg) 'the unpacked package folder is deleted'
    $own = @(Add-MfgOwnFiles $game)
    $r = Invoke-Bat (Join-Path $game 'ac-dlssg\collect-logs.bat') @('-AcDocsDir', (Join-Path $FakeRoot 'documents\none'), '-SkipSysinfo', '-NoPause')
    $zips = @(Get-ChildItem -LiteralPath (Join-Path $game 'ac-dlssg') -Filter 'ac-dlssg-logs-*.zip' -File)
    Check ($r.Code -eq 0 -and $zips.Count -eq 1) 'collect-logs.bat exits 0 and writes one zip'
    if ($zips.Count -eq 1) {
        $names = @(Get-ZipEntryNames $zips[0].FullName)
        $stem = Get-MfgLogStem (Join-Path $game 'acs.exe')
        foreach ($n in @("mfg-unlocker/$stem.log", "mfg-unlocker/$stem.previous.log", 'mfg-unlocker/RTXMFG-Universal.json',
                'mfg-unlocker/RTXMFG-Universal.status.json', 'mfg-unlocker/RTX40MFG-UI.ini')) {
            Check ($names -contains $n) "the log zip holds $n"
        }
        $listing = ''
        $archive = [System.IO.Compression.ZipFile]::OpenRead($zips[0].FullName)
        try {
            $entry = $archive.Entries | Where-Object { $_.FullName -eq 'game-files.txt' } | Select-Object -First 1
            if ($entry) { $reader = New-Object System.IO.StreamReader($entry.Open()); try { $listing = $reader.ReadToEnd() } finally { $reader.Dispose() } }
        } finally {
            $archive.Dispose()
        }
        Check ($listing -match '(?m)^ac-dlssg\\mfg\\' -and $listing -match (Get-Sha $mfgDll)) 'game-files.txt lists ac-dlssg\mfg with the SHA-256 of version.dll'
        Remove-Item -LiteralPath $zips[0].FullName
    }
    $r = Invoke-InstalledUninstall $game @('-RemoveData', '-NoPause', '-NoElevate')
    Check ($r.Code -eq 0 -and $r.StdErr.Trim().Length -eq 0) "the installed uninstall.bat -RemoveData exits 0 ($($r.StdErr.Trim()))"
    Check (@($own | Where-Object { Test-Path -LiteralPath $_ }).Count -eq 0) "MFG-Unlocker's settings and logs are gone"
    Check ((Get-TreeState $game) -eq $before) 'the game folder is byte-identical to before the install'
}

Invoke-Case 'MP12: an existing ac-dlssg.ini gets mfg_unlocker=1 when MFG-Unlocker is installed; a value there stays' {
    $pkg = New-PackageCopy 'MP12'
    $game = New-FakeGame 'MP12' -NoDxgi
    $cfg = Join-Path $game 'ac-dlssg\ac-dlssg.ini'
    $original = "[bridge]`r`nenabled=1`r`n`r`n[other]`r`nx=1`r`n"
    Write-Text $cfg $original
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0 -and [IO.File]::ReadAllText($cfg) -eq $original) 'without MFG-Unlocker the ini stays byte for byte'
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    $text = [IO.File]::ReadAllText($cfg)
    $lines = @($text -split "`r`n")
    $key = [array]::IndexOf($lines, 'mfg_unlocker=1')
    $other = [array]::IndexOf($lines, '[other]')
    Check ($r.Code -eq 0 -and $key -gt 1 -and $key -lt $other -and $lines[$key - 1].StartsWith(';') -and $lines[1] -eq 'enabled=1') "with it, mfg_unlocker=1 goes into [bridge] under a comment ($($text -replace "`r`n", '|'))"
    Check ($text.EndsWith("`r`n`r`n[other]`r`nx=1`r`n") -and $text.Replace("`r`n", '').IndexOf("`n") -lt 0) 'the rest stays, with CRLF line ends'
    Check ($r.Text -match 'added mfg_unlocker=1') 'the install says so'
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    Check ($r.Code -eq 0 -and [IO.File]::ReadAllText($cfg) -eq $text) 'a re-run adds nothing'
    $game = New-FakeGame 'MP12b' -NoDxgi
    $cfg = Join-Path $game 'ac-dlssg\ac-dlssg.ini'
    Write-Text $cfg "[bridge]`nmfg_unlocker=0"
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    Check ($r.Code -eq 0 -and [IO.File]::ReadAllText($cfg) -eq "[bridge]`nmfg_unlocker=0" -and (Test-MfgInstalled $game)) 'the user''s mfg_unlocker=0 stays (MFG-Unlocker is installed but not loaded)'
}

Invoke-Case 'MP11: dlssg_for_sm86 next to acs.exe on a PC that now has an RTX 40 keeps MFG-Unlocker out' {
    $pkg = New-PackageCopy 'MP11'
    $game = New-FakeGame 'MP11' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2206')
    Check ($r.Code -eq 0 -and (Test-SpoofInstalled $game)) 'RTX 30: the spoof is installed'
    $r = Invoke-PackageInstall $pkg $game (Get-MfgArgs '10DE:2684')
    Check ($r.Code -eq 0 -and -not (Test-Path -LiteralPath (Get-MfgTarget $game))) 'after a GPU change to RTX 40, MFG-Unlocker is not installed next to it'
    Check ($r.Text -match 'WARNING: .*dlssg_for_sm86' -and $r.Text -match 'only one of the two') 'it says why and what to do'
}

# The documents that list what changes in the game folder name every file
# MFG-Unlocker writes next to acs.exe, and collect-logs.ps1's help names what
# it collects of MFG-Unlocker.
Invoke-Case 'MP13: the documents name every file MFG-Unlocker writes (static)' {
    $repoRoot = Split-Path -Parent $tools
    foreach ($doc in @('README.md', 'README.ru.md', 'tools\package\README-test.txt')) {
        $text = [IO.File]::ReadAllText((Join-Path $repoRoot $doc), $utf8)
        $missing = @($script:AcdbMfgGameFiles | Where-Object { -not $text.Contains($_) })
        Check ($missing.Count -eq 0) "$doc names $($script:AcdbMfgGameFiles -join ', ') (missing: $($missing -join ', '))"
    }
    $help = [regex]::Match([IO.File]::ReadAllText((Join-Path $tools 'collect-logs.ps1'), $utf8), '(?s)^<#.*?#>').Value
    $missing = @(@($script:AcdbMfgGameFiles) + @($script:AcdbMfgTempSuffixes) | Where-Object { -not $help.Contains($_) })
    Check ($missing.Count -eq 0) "collect-logs.ps1's help names the MFG-Unlocker files it collects (missing: $($missing -join ', '))"
}

# The Nexus page texts are kept only on the maintainer's PC (git-ignored), so a
# clone without them skips this case. The installer downloads MFG-Unlocker on
# RTX 40: the File credits name its author, and the permissions text names it
# among the files the zip does not contain and the downloads, and links the
# license and source of this version.
Invoke-Case 'MP14: the Nexus page credits MFG-Unlocker and names its download in the permissions (static, where the file exists)' {
    $repoRoot = Split-Path -Parent $tools
    $page = Join-Path $repoRoot 'docs\nexus\nexus-page.txt'
    if (-not (Test-Path -LiteralPath $page -PathType Leaf)) {
        Write-Host '    skip  no docs\nexus\nexus-page.txt in this clone'
        return
    }
    $text = [IO.File]::ReadAllText($page, $utf8)
    $credits = [regex]::Match($text, '(?s)=== BEGIN: Credits ===(.*?)=== END: Credits ===').Groups[1].Value
    $perm = [regex]::Match($text, '(?s)=== BEGIN: Permissions ===(.*?)=== END: Permissions ===').Groups[1].Value
    Check ($credits -match '(?m)^dashdogy: MFG-Unlocker') 'the Credits block names dashdogy for MFG-Unlocker'
    Check ($perm -match 'no [^.]*MFG-Unlocker files' -and $perm -match 'installer downloads [^\r\n]*MFG-Unlocker')'the Permissions block names MFG-Unlocker among the files not in the zip and among the downloads'
    $version = [regex]::Match([IO.File]::ReadAllText((Join-Path $repoRoot 'CMakeLists.txt')), 'project\s*\(\s*\S+\s+VERSION\s+([0-9][0-9.]*)').Groups[1].Value
    $links = @([regex]::Matches($perm, 'github\.com/flopsy2iqq/ac-dlssg/(?:blob|tree)/v([0-9][0-9.]*[0-9])') | ForEach-Object { $_.Groups[1].Value })
    Check ($links.Count -eq 3 -and @($links | Where-Object { $_ -ne $version }).Count -eq 0) "its license, exceptions and source links name v$version ($($links -join ', '))"
    $missing = @($script:AcdbMfgGameFiles | Where-Object { -not $text.Contains($_) })
    Check ($missing.Count -eq 0) "the page names $($script:AcdbMfgGameFiles -join ', ') (missing: $($missing -join ', '))"
}

# ---------------------------------------------------------------------------
# NVIDIA Smooth Motion (GitHub issue 10): on RTX 40 and 50 the package
# install turns it off for Assetto Corsa with the driver-profile helper, and
# the uninstall restores it. The helper is a stand-in here, never the real
# ac-dlssg-drs.exe: a .ps1 that install.ps1 and dev-uninstall.ps1 run
# without elevation (-DrsHelper), whose driver settings are state.json next
# to it and which logs each call in calls.txt.

$fakeDrsScript = @'
# A stand-in for ac-dlssg-drs.exe (tools\test-dev-scripts.ps1): the driver
# settings are state.json next to it (profile: the profile that holds
# acs.exe, empty for none; app and global: their values of 0xB0CC0875, null
# for not set; saveFails: admin, error or empty; noDriver; foreign: the
# profile is another game's predefined one; offFails: readback or json, a
# failure of off after the change was saved; appPredefined: the app value
# is NVIDIA's; predefinedNow: NVIDIA's value that a restore brings back,
# null for the recorded one), and each call is
# a line of calls.txt. Its JSON results and exit codes are those of
# src/drs_tool.h.
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$statePath = Join-Path $PSScriptRoot 'state.json'
$state = [IO.File]::ReadAllText($statePath, $utf8) | ConvertFrom-Json
[IO.File]::AppendAllText((Join-Path $PSScriptRoot 'calls.txt'), (($args -join ' ') + "`r`n"), $utf8)
$cmd = if ($args.Count -ge 2) { [string]$args[1] } else { '' }
$opt = @{}
for ($i = 2; $i + 1 -lt $args.Count; $i += 2) { $opt[[string]$args[$i]] = [string]$args[$i + 1] }
$lines = New-Object System.Collections.Generic.List[string]
$lines.Add("fake ac-dlssg-drs: smooth-motion $cmd")
function Val($v, [bool]$Predefined = $false) {
    if ($null -eq $v) { return [ordered]@{ present = $false; value = $null; predefined = $false } }
    return [ordered]@{ present = $true; value = [long]$v; predefined = $Predefined }
}
function Done([int]$Code, $Json) {
    if ($Json -and $opt['--json'] -and $cmd -ne 'restore') { [IO.File]::WriteAllText($opt['--json'], ($Json | ConvertTo-Json -Depth 5), $utf8) }
    if ($opt['--log']) { [IO.File]::WriteAllText($opt['--log'], (($lines -join "`r`n") + "`r`n"), $utf8) }
    exit $Code
}
function Save { [IO.File]::WriteAllText($statePath, ($state | ConvertTo-Json), $utf8) }
if ($state.noDriver) {
    $lines.Add('the NVIDIA driver settings could not be read: the fake has no driver')
    Done 2 ([ordered]@{ command = $cmd; result = 'no-driver'; exitCode = 2 })
}
if ($cmd -eq 'restore') {
    try { $rec = [IO.File]::ReadAllText($opt['--json'], $utf8) | ConvertFrom-Json } catch { $lines.Add('no record'); Done 7 $null }
    if (-not $state.profile -or [string]$rec.profile -ne [string]$state.profile) { $lines.Add('nothing to restore: the profile is gone'); Done 3 $null }
    if ($null -eq $state.app -or [long]$state.app -ne [long]$rec.written) { $lines.Add("left as it is: $($state.app)"); Done 6 $null }
    if ($state.saveFails -eq 'admin') { $lines.Add('not restored: needs administrator rights'); Done 4 $null }
    # Deleting the install's value over NVIDIA's predefined one brings back
    # NVIDIA's value of now (predefinedNow, when a newer driver changed it).
    $state.app = if ($rec.before.present) { [long]$rec.before.value } else { $null }
    $state.appPredefined = [bool]($rec.before.present -and $rec.before.predefined)
    if ($state.appPredefined -and $null -ne $state.predefinedNow) { $state.app = [long]$state.predefinedNow }
    Save
    $lines.Add("restored: $($state.app)")
    Done 0 $null
}
if (-not $state.profile) {
    $lines.Add('no NVIDIA driver profile holds acs.exe')
    Done 3 ([ordered]@{ command = $cmd; result = 'no-profile'; exitCode = 3; profile = $null })
}
$effective = 7
$source = 'default'
if ($null -ne $state.app) { $effective = [long]$state.app; $source = 'app' } elseif ($null -ne $state.global) { $effective = [long]$state.global; $source = 'global' }
$write = ($effective -band 2) -ne 0
$value = $effective -band (-bnot [long]2)
$json = [ordered]@{ tool = 'ac-dlssg-drs fake'; command = $cmd; result = 'read'; exitCode = 0; exe = $opt['--exe']; profile = [string]$state.profile;
    profilePredefined = [bool]$state.foreign; settingId = '0xB0CC0875' }
$json[$(if ($cmd -eq 'off') { 'before' } else { 'app' })] = Val $state.app ([bool]$state.appPredefined)
$json.global = Val $state.global
$json.effective = $effective
$json.source = $source
$json.plan = [ordered]@{ action = $(if ($write) { 'write' } else { 'none' }); value = $(if ($write) { $value } else { $null }) }
if ($cmd -eq 'off') { $json.written = $null; $json.after = $null }
if ($write -and $state.foreign) {
    $json.result = 'foreign-profile'
    $json.exitCode = 8
    $lines.Add("not changed: the driver gives acs.exe NVIDIA's predefined profile `"$($state.profile)`", which belongs to another game. " +
        "NVIDIA's own `"Assetto Corsa`" profile only matches an acs.exe in a folder named assettocorsa. To turn Smooth Motion off by hand: " +
        "in NVIDIA Profile Inspector, open the profile `"$($state.profile)`", set `"Smooth Motion - Enabled APIs`" to $value")
    Done 8 $json
}
if ($cmd -eq 'status') { Done 0 $json }
if (-not $write) { $json.result = 'unchanged'; $lines.Add('nothing to change'); Done 0 $json }
if ($state.saveFails) {
    $code = if ($state.saveFails -eq 'admin') { 4 } else { 5 }
    $json.result = if ($code -eq 4) { 'needs-admin' } else { 'failed' }
    $json.exitCode = $code
    $lines.Add("not changed: $($state.saveFails)")
    Done $code $json
}
$state.app = $value
$state.appPredefined = $false
Save
# Saved, then failed (review finding A-3): the read-back (exit 5), or the
# final record file, which keeps the record written before the change (7).
if ($state.offFails -eq 'readback') {
    $json.result = 'failed'
    $json.exitCode = 5
    $json.written = $value
    $lines.Add("failed: wrote $value, but the driver settings could not be read back")
    Done 5 $json
}
if ($state.offFails -eq 'json') {
    $json.result = 'planned'
    $json.exitCode = 5
    $lines.Add("wrote $value; the result could not be written")
    Done 7 $json
}
$json.result = 'written'
$json.written = $value
$json.after = Val $value
$lines.Add("wrote $value")
Done 0 $json
'@

# A stand-in helper of its own for one case, with its driver settings.
function New-FakeDrs([string]$Name, $App = $null, $GlobalApis = $null, [string]$Profile = 'Assetto Corsa', [string]$SaveFails = '',
    [switch]$NoDriver, [switch]$Foreign, [string]$OffFails = '', [switch]$AppPredefined) {
    $dir = Join-Path $FakeRoot "drs\$Name"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $path = Join-Path $dir 'ac-dlssg-drs.ps1'
    Write-Text $path $fakeDrsScript
    Set-FakeDrsState $path ([ordered]@{ profile = $Profile; app = $App; global = $GlobalApis; saveFails = $SaveFails; noDriver = [bool]$NoDriver;
        foreign = [bool]$Foreign; offFails = $OffFails; appPredefined = [bool]$AppPredefined; predefinedNow = $null })
    return $path
}
function Get-FakeDrsState([string]$Fake) { return Read-Manifest (Join-Path (Split-Path -Parent $Fake) 'state.json') }
function Set-FakeDrsState([string]$Fake, $State) { Write-Text (Join-Path (Split-Path -Parent $Fake) 'state.json') ($State | ConvertTo-Json) }
# The commands the helper ran, in order: "status,off".
function Get-FakeDrsCalls([string]$Fake) {
    $p = Join-Path (Split-Path -Parent $Fake) 'calls.txt'
    if (-not (Test-Path -LiteralPath $p)) { return '' }
    return (@([IO.File]::ReadAllLines($p) | Where-Object { $_ } | ForEach-Object { ($_ -split ' ')[1] }) -join ',')
}
function Get-DrsArgs([string]$Gpu, [string]$Fake) { return @('-GpuDeviceIds', $Gpu, '-NoSpoof', '-NoMfgUnlocker', '-DrsHelper', $Fake) }
function Get-DrsRecord([string]$Game) {
    if (-not (Test-Path -LiteralPath (Get-ManifestPath $Game))) { return $null }
    return Get-ManifestDriverProfile (Get-Manifest $Game)
}

$smNoticePatterns = @('driver''s own frame generation', 'takes over the game''s window', 'even when the NVIDIA App shows it off',
    'turns it off for Assetto Corsa only', '0xB0CC0875', 'DX11 bit', 'restores it on uninstall', 'install\.bat -KeepSmoothMotion')

Invoke-Case 'DR0: the helper as a tool, the package guard, the RTX 40/50 test and the texts (static)' {
    Check (Test-ToolRelPath 'ac-dlssg\ac-dlssg-drs.exe') 'ac-dlssg\ac-dlssg-drs.exe is a tool'
    Check (-not (Test-ToolRelPath 'ac-dlssg\other.exe') -and -not (Test-ToolRelPath 'ac-dlssg\mfg\ac-dlssg-drs.exe')) 'no other program is'
    Check (@(Test-DrsHelperExe $drsFakeExe).Count -eq 0) 'an x64 program that imports only KERNEL32.dll passes the helper check'
    Check ((@(Test-DrsHelperExe $dllV1) -match 'a DLL').Count -eq 1) 'a DLL is refused as the helper'
    $user32 = Join-Path $fakeBuild 'user32\ac-dlssg-drs.exe'
    New-FakePeDll $user32 @() -Salt '-u32' -Imports @('KERNEL32.dll', 'USER32.dll') -Exe
    Check ((@(Test-DrsHelperExe $user32) -match 'USER32').Count -eq 1) 'a helper that imports USER32.dll is refused'
    foreach ($c in @(@('10DE:2684', $true), @('10DE:2B85', $true), @('8086:9A49,10DE:2684', $true), @('10DE:2206,10DE:2B85', $true),
            @('10DE:2206', $false), @('8086:9A49', $false), @('10DE:1E84=NVIDIA GeForce RTX 2070 SUPER', $false))) {
        Check ((Test-SmoothMotionGpu (Get-GpuAdapters $c[0])) -eq $c[1]) "Smooth Motion GPU for $($c[0]): $($c[1])"
    }
    Check ((Format-SmoothMotionValue ([pscustomobject]@{ present = $false; value = $null })) -eq 'not set') 'an absent value is "not set"'
    Check ((Format-SmoothMotionValue ([pscustomobject]@{ present = $true; value = 7 })) -eq '7 (DX12, DX11, Vulkan)') '7 is DX12, DX11, Vulkan'
    Check ((Format-SmoothMotionValue ([pscustomobject]@{ present = $true; value = 5 })) -eq '5 (DX12, Vulkan)') '5 is DX12, Vulkan'
    $byHand = Get-SmoothMotionManualRestore ([pscustomobject]@{ profile = 'Assetto Corsa'; before = [pscustomobject]@{ present = $false } })
    Check ($byHand -match 'NVIDIA Profile Inspector' -and $byHand -match '"Assetto Corsa"' -and $byHand -match '0xB0CC0875' -and $byHand -match 'Delete user-defined value') "the steps by hand for a setting the install created ($byHand)"
    $byHand = Get-SmoothMotionManualRestore ([pscustomobject]@{ profile = 'Assetto Corsa'; before = [pscustomobject]@{ present = $true; value = 7 } })
    Check ($byHand -match 'set it back to 7') "and for one it changed ($byHand)"
    # Review finding A-4: a declined prompt as [Diagnostics.Process]::Start
    # throws it in Windows PowerShell 5.1, which DR3 and DR8 get the same way.
    $declined = $null
    try { [void](Start-DrsElevatedProcess (Join-Path $FakeRoot 'no-such-helper.exe') '' -DeclineUac) } catch { $declined = $_ }
    Check ($declined -and $declined.Exception -is [System.Management.Automation.MethodInvocationException] -and
        $declined.Exception.InnerException -is [System.ComponentModel.Win32Exception] -and
        $declined.Exception.InnerException.NativeErrorCode -eq 1223) "a declined prompt is a MethodInvocationException around Windows error 1223 ($(if ($declined) { $declined.Exception.GetType().FullName }))"
    Check ($declined -and (Get-DrsStartFailure $declined) -eq 'the Windows prompt for administrator rights was declined') 'Get-DrsStartFailure names a declined prompt'
    $other = $null
    try { throw (New-Object System.InvalidOperationException 'This command cannot be run due to the error: The operation was canceled by the user.') } catch { $other = $_ }
    Check ((Get-DrsStartFailure $other) -match '^the helper could not run \(This command cannot be run') 'an error without Windows error 1223 is named as it is'
    # Review finding A-5: the Windows prompt is announced only without
    # administrator rights.
    Check ((Get-UacNote $false 'Windows asks') -eq 'Windows asks' -and (Get-UacNote $true 'Windows asks') -eq '') 'the prompt is announced only without administrator rights'
    $out = Join-Path $FakeRoot 'package-badhelper'
    $eap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $text = @(& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $packageScript -Dll $dllV1 -DrsHelper $dllV1 `
                -OutDir $out -Version '9.8.7' 2>&1 | ForEach-Object { "$_" }) -join "`n"
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $eap
    }
    Check ($code -ne 0 -and $text -match 'cannot be packaged') 'make-test-package refuses a DLL as the driver-profile helper'
    $install = [IO.File]::ReadAllText((Join-Path $tools 'package\install.ps1'))
    Check ($install -match '\.PARAMETER KeepSmoothMotion' -and $install -notmatch '\.PARAMETER SmoothMotionAnyGpu') 'install.ps1 documents -KeepSmoothMotion; -SmoothMotionAnyGpu is only in a developer note'
}

Invoke-Case 'DR1: RTX 40: the notice, the change and its record; a re-run keeps them; the uninstall restores it' {
    $pkg = New-PackageCopy 'DR1'
    $game = New-FakeGame 'DR1' -NoDxgi
    $fake = New-FakeDrs 'DR1'
    $r = Invoke-PackageInstall $pkg $game (Get-DrsArgs '10DE:2684' $fake)
    Check ($r.Code -eq 0) 'install.ps1 exits 0'
    foreach ($p in $smNoticePatterns) { Check ($r.Text -match $p) "the notice says $p" }
    Check ((Get-FakeDrsCalls $fake) -eq 'status,off') "the helper reads, then changes ($(Get-FakeDrsCalls $fake))"
    Check ((Get-FakeDrsState $fake).app -eq 5) 'the "Assetto Corsa" profile gets 5 (DX12, Vulkan)'
    $m = Get-Manifest $game
    $rec = Get-ManifestDriverProfile $m
    Check ($m.schema -eq 7 -and $rec) 'the manifest (schema 7) records the change'
    Check ($rec -and $rec.profile -eq 'Assetto Corsa' -and $rec.settingId -eq '0xB0CC0875' -and -not $rec.before.present -and
        [long]$rec.written -eq 5 -and $rec.writtenUtc) 'driverProfile: the profile, the setting, before (not set), written 5, when'
    Check ($r.Text -match 'NVIDIA Smooth Motion: turned off for Assetto Corsa' -and $r.Text -match 'uninstall\.bat restores it') 'it says what it did, and that the uninstall restores it'
    # Review finding A-5: the prompt is announced only without administrator rights.
    if (Test-IsAdministrator) {
        Check ($r.Text -notmatch 'Windows now asks for administrator rights') 'as administrator it announces no Windows prompt'
    } else {
        Check ($r.Text -match 'Windows now asks for administrator rights') 'it says that Windows asks for administrator rights'
    }
    $r = Invoke-PackageInstall $pkg $game (Get-DrsArgs '10DE:2684' $fake)
    Check ($r.Code -eq 0 -and $r.Text -match 'off for Assetto Corsa since an earlier install') 'a re-run finds it off since the earlier install'
    Check ((Get-FakeDrsCalls $fake) -eq 'status,off,status') 'and only reads'
    $rec = Get-DrsRecord $game
    Check ($rec -and -not $rec.before.present -and [long]$rec.written -eq 5) 'the first record stays, with its "before"'
    $r = Invoke-PackageUninstall $pkg $game -Extra @('-DrsHelper', $fake)
    Check ($r.Code -eq 0 -and $r.Text -match 'NVIDIA Smooth Motion: restored') 'the uninstall restores it'
    Check ($null -eq (Get-FakeDrsState $fake).app) 'the setting the install created is gone again'
    Check ((Get-FakeDrsCalls $fake) -eq 'status,off,status,status,restore,status') 'the uninstall reads, restores, and reads again'
    Check ($r.Text -match 'restored: Smooth Motion - Enabled APIs in "Assetto Corsa" now reads not set \(before the install: not set\)') 'it says what it read back'
    Check (-not (Test-Path -LiteralPath (Get-ManifestPath $game))) 'the manifest is gone'
}

Invoke-Case 'DR2: an app value of its own over a global one: written over, and written back' {
    $pkg = New-PackageCopy 'DR2'
    $game = New-FakeGame 'DR2' -NoDxgi
    $fake = New-FakeDrs 'DR2' -App 7 -GlobalApis 5
    $r = Invoke-PackageInstall $pkg $game (Get-DrsArgs '10DE:2B85' $fake)
    Check ($r.Code -eq 0 -and (Get-FakeDrsState $fake).app -eq 5) 'RTX 50: the app profile''s 7 becomes 5'
    $rec = Get-DrsRecord $game
    Check ($rec -and $rec.before.present -and [long]$rec.before.value -eq 7 -and [long]$rec.written -eq 5) 'the record has the old 7'
    $r = Invoke-PackageUninstall $pkg $game -Extra @('-DrsHelper', $fake)
    Check ($r.Code -eq 0 -and (Get-FakeDrsState $fake).app -eq 7 -and $r.Text -match 'Enabled APIs in "Assetto Corsa" now reads 7 \(DX12, DX11, Vulkan\)') 'the uninstall writes 7 back'
}

Invoke-Case 'DR3: a declined Windows prompt is a warning; the install goes on and records nothing' {
    $pkg = New-PackageCopy 'DR3'
    $game = New-FakeGame 'DR3' -NoDxgi
    $fake = New-FakeDrs 'DR3'
    $r = Invoke-PackageInstall $pkg $game ((Get-DrsArgs '10DE:2684' $fake) + '-DrsDeclineUac')
    Check ($r.Code -eq 0) 'install.ps1 exits 0'
    Check ($r.Text -match 'WARNING: NVIDIA Smooth Motion was not turned off: the Windows prompt for administrator rights was declined') 'it warns that the prompt was declined'
    Check ($r.Text -match 'mode: standalone' -and (Test-SlMatches $game $slReal) -and (Test-ToolsInstalled $game)) 'everything else is installed'
    Check ($r.Text -match 'installed\. Nothing in the game folder needs this unpacked folder') 'and the install ends as usual'
    Check (-not (Get-DrsRecord $game)) 'no driver profile change is recorded'
    Check ($null -eq (Get-FakeDrsState $fake).app -and (Get-FakeDrsCalls $fake) -eq 'status') 'the helper only read'
    $r = Invoke-PackageUninstall $pkg $game
    Check ($r.Code -eq 0 -and (Get-FakeDrsCalls $fake) -eq 'status') 'the uninstall has nothing to restore'
}

Invoke-Case 'DR4: -KeepSmoothMotion skips the step and keeps an earlier record, which the uninstall still restores' {
    $pkg = New-PackageCopy 'DR4'
    $game = New-FakeGame 'DR4' -NoDxgi
    $fake = New-FakeDrs 'DR4'
    $r = Invoke-PackageInstall $pkg $game ((Get-DrsArgs '10DE:2684' $fake) + '-KeepSmoothMotion')
    Check ($r.Code -eq 0 -and $r.Text -match 'NVIDIA Smooth Motion: skipped \(-KeepSmoothMotion\)') '-KeepSmoothMotion: skipped'
    Check ((Get-FakeDrsCalls $fake) -eq '' -and -not (Get-DrsRecord $game)) 'the helper is not run, nothing recorded'
    $r = Invoke-PackageInstall $pkg $game (Get-DrsArgs '10DE:2684' $fake)
    Check ($r.Code -eq 0 -and (Get-DrsRecord $game)) 'without it the next install turns Smooth Motion off'
    $r = Invoke-PackageInstall $pkg $game ((Get-DrsArgs '10DE:2684' $fake) + '-KeepSmoothMotion')
    Check ($r.Code -eq 0 -and $r.Text -match 'stays recorded; uninstall\.bat restores it' -and (Get-DrsRecord $game)) 'then -KeepSmoothMotion keeps the record (dev-install.ps1 carries it over)'
    Check ((Get-FakeDrsState $fake).app -eq 5 -and (Get-FakeDrsCalls $fake) -eq 'status,off') 'and does not touch the driver profile'
    $r = Invoke-PackageUninstall $pkg $game -Extra @('-DrsHelper', $fake)
    Check ($r.Code -eq 0 -and $null -eq (Get-FakeDrsState $fake).app) 'the uninstall restores it'
}

Invoke-Case 'DR5: no RTX 40 or 50: nothing is read or changed; -SmoothMotionAnyGpu (a developer switch) runs the step anyway' {
    $pkg = New-PackageCopy 'DR5'
    $i = 0
    foreach ($gpu in @('10DE:2206', '8086:9A49', '10DE:1E84=NVIDIA GeForce RTX 2070 SUPER', '10DE:1F82')) {
        $i++
        $game = New-FakeGame "DR5-$i" -NoDxgi
        $fake = New-FakeDrs "DR5-$i"
        $r = Invoke-PackageInstall $pkg $game (Get-DrsArgs $gpu $fake)
        Check ($r.Code -eq 0 -and $r.Text -match 'NVIDIA Smooth Motion: not checked; it runs only on RTX 40 and RTX 50') "$gpu`: not checked"
        Check ((Get-FakeDrsCalls $fake) -eq '' -and -not (Get-DrsRecord $game)) "$gpu`: the helper is not run, nothing recorded"
    }
    $game = New-FakeGame 'DR5-dev' -NoDxgi
    $fake = New-FakeDrs 'DR5-dev'
    $r = Invoke-PackageInstall $pkg $game ((Get-DrsArgs '10DE:2206' $fake) + '-SmoothMotionAnyGpu')
    Check ($r.Code -eq 0 -and $r.Text -match 'developer test \(-SmoothMotionAnyGpu\)') 'RTX 30 with -SmoothMotionAnyGpu: the step runs and says why'
    Check ((Get-FakeDrsState $fake).app -eq 5 -and (Get-DrsRecord $game)) 'and changes and records as on an RTX 40'
    $r = Invoke-PackageUninstall $pkg $game -Extra @('-DrsHelper', $fake)
    Check ($r.Code -eq 0 -and $null -eq (Get-FakeDrsState $fake).app) 'the uninstall restores it there too'
}

Invoke-Case 'DR6: a value changed since the install is left as it is, without asking for administrator rights' {
    $pkg = New-PackageCopy 'DR6'
    $game = New-FakeGame 'DR6' -NoDxgi
    $fake = New-FakeDrs 'DR6'
    $r = Invoke-PackageInstall $pkg $game (Get-DrsArgs '10DE:2684' $fake)
    Check ($r.Code -eq 0 -and (Get-DrsRecord $game)) 'installed, Smooth Motion off'
    $state = Get-FakeDrsState $fake
    $state.app = 7
    Set-FakeDrsState $fake $state
    $r = Invoke-PackageUninstall $pkg $game -Extra @('-DrsHelper', $fake, '-DrsDeclineUac')
    Check ($r.Code -eq 0 -and $r.Text -match 'NVIDIA Smooth Motion: left as it is' -and $r.Text -match 'changed since') 'the uninstall leaves the 7 and says why'
    Check ((Get-FakeDrsState $fake).app -eq 7 -and (Get-FakeDrsCalls $fake) -eq 'status,off,status') 'the helper only read: no prompt (it would have been declined)'
    Check (-not (Test-Path -LiteralPath (Get-GameDxgi $game))) 'the rest is uninstalled'
}

Invoke-Case 'DR7: a failed helper or one that finds nothing to do is a note; the install goes on' {
    $pkg = New-PackageCopy 'DR7'
    $cases = @(
        # A failed off is followed by a second status (review finding A-3).
        @{ Name = 'admin'; Fake = @{ SaveFails = 'admin' }; Says = 'WARNING: NVIDIA Smooth Motion was not turned off: saving the driver settings needs administrator rights'; Calls = 'status,off,status' },
        @{ Name = 'error'; Fake = @{ SaveFails = 'error' }; Says = 'WARNING: NVIDIA Smooth Motion was not turned off: the driver settings could not be changed'; Calls = 'status,off,status' },
        @{ Name = 'global'; Fake = @{ GlobalApis = 5 }; Says = 'NVIDIA Smooth Motion: already kept away from Assetto Corsa .*from the global profile, without DX11\); nothing to change'; Calls = 'status' },
        @{ Name = 'nodriver'; Fake = @{ NoDriver = $true }; Says = 'WARNING: NVIDIA Smooth Motion was not checked: the NVIDIA driver settings could not be read'; Calls = 'status' },
        @{ Name = 'noprofile'; Fake = @{ Profile = '' }; Says = 'WARNING: NVIDIA Smooth Motion was not turned off: no NVIDIA driver profile holds .*, and ac-dlssg changes only the game''s own profile'; Calls = 'status' }
    )
    foreach ($c in $cases) {
        $game = New-FakeGame "DR7-$($c.Name)" -NoDxgi
        $f = $c.Fake
        $fake = New-FakeDrs "DR7-$($c.Name)" @f
        $r = Invoke-PackageInstall $pkg $game (Get-DrsArgs '10DE:2684' $fake)
        Check ($r.Code -eq 0 -and $r.Text -match $c.Says) "$($c.Name): it says so ($($c.Says))"
        Check ((Get-FakeDrsCalls $fake) -eq $c.Calls -and -not (Get-DrsRecord $game)) "$($c.Name): the helper ran $($c.Calls), nothing recorded"
        Check ((Test-SlMatches $game $slReal) -and (Test-ToolsInstalled $game)) "$($c.Name): everything else is installed"
    }
    $game = New-FakeGame 'DR7-missing' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game (Get-DrsArgs '10DE:2684' (Join-Path $FakeRoot 'drs\missing\ac-dlssg-drs.ps1'))
    Check ($r.Code -eq 0 -and $r.Text -match 'WARNING: NVIDIA Smooth Motion was not checked: the driver-profile helper .* is missing') 'a missing helper is a warning'
}

Invoke-Case 'DR8: a declined prompt at the uninstall is a warning with the steps by hand; the uninstall goes on' {
    $pkg = New-PackageCopy 'DR8'
    $game = New-FakeGame 'DR8' -NoDxgi
    $fake = New-FakeDrs 'DR8'
    $r = Invoke-PackageInstall $pkg $game (Get-DrsArgs '10DE:2684' $fake)
    Check ($r.Code -eq 0 -and (Get-DrsRecord $game)) 'installed, Smooth Motion off'
    $r = Invoke-PackageUninstall $pkg $game -Extra @('-DrsHelper', $fake, '-DrsDeclineUac')
    Check ($r.Code -eq 0) 'uninstall.ps1 exits 0'
    Check ($r.Text -match 'WARNING: NVIDIA Smooth Motion was not restored: the Windows prompt for administrator rights was declined') 'it warns that the prompt was declined'
    Check ($r.Text -match 'NVIDIA Profile Inspector' -and $r.Text -match 'Delete user-defined value') 'and says how to restore it by hand'
    Check ((Get-FakeDrsState $fake).app -eq 5) 'the driver profile is as the install left it'
    Check (-not (Test-Path -LiteralPath (Get-GameDxgi $game)) -and -not (Test-Path -LiteralPath (Get-ManifestPath $game))) 'the rest is uninstalled'
}

Invoke-Case 'DR9: the uninstaller in the game folder restores it with the helper there, then removes the helper with itself' {
    $pkg = New-PackageCopy 'DR9'
    $game = New-FakeGame "DR9 $cyrName & co" -NoDxgi
    $fake = New-FakeDrs 'DR9'
    $r = Invoke-PackageInstall $pkg $game (Get-DrsArgs '10DE:2684' $fake)
    Check ($r.Code -eq 0 -and (Get-DrsRecord $game) -and (Test-ToolsInstalled $game)) 'installed with the tools, the helper among them'
    Check ([string](Get-DrsRecord $game).exe -eq (Join-Path $game 'acs.exe')) 'the record names the game''s acs.exe (Cyrillic and & in its path)'
    Check (Remove-PackageFolder $pkg) 'the unpacked package is deleted'
    $r = Invoke-InstalledUninstall $game @('-NoPause', '-NoElevate', '-DrsHelper', $fake)
    Check ($r.Code -eq 0 -and $r.Text -match 'NVIDIA Smooth Motion: restored') '<game>\ac-dlssg\uninstall.bat restores it'
    Check ($null -eq (Get-FakeDrsState $fake).app) 'the setting is gone again'
    Check (Test-NoTools $game) 'the tools, the helper among them, are gone'
}

Invoke-Case 'DR10: an upgrade of a schema 6 install becomes schema 7 and gets the step' {
    $pkg = New-PackageCopy 'DR10'
    $game = New-FakeGame 'DR10' -NoDxgi
    $fake = New-FakeDrs 'DR10'
    $r = Invoke-PackageInstall $pkg $game ((Get-DrsArgs '10DE:2684' $fake) + '-KeepSmoothMotion')
    $m = Get-Manifest $game
    $m.schema = 6
    $m.PSObject.Properties.Remove('driverProfile')
    Set-Manifest $game $m
    $r = Invoke-PackageInstall $pkg $game (Get-DrsArgs '10DE:2684' $fake)
    $m = Get-Manifest $game
    Check ($r.Code -eq 0 -and $m.schema -eq 7 -and (Get-ManifestDriverProfile $m)) 'the manifest becomes schema 7 with the record'
    $r = Invoke-PackageUninstall $pkg $game -Extra @('-DrsHelper', $fake)
    Check ($r.Code -eq 0 -and $null -eq (Get-FakeDrsState $fake).app) 'and the uninstall restores it'
}

# Review finding A-1: an acs.exe outside a folder named assettocorsa gets
# NVIDIA's predefined "ACS" profile of another game, which the helper leaves
# alone (exit 8).
Invoke-Case 'DR11: another game''s predefined profile holds acs.exe: a warning with the steps by hand, no prompt, nothing recorded' {
    $pkg = New-PackageCopy 'DR11'
    $game = New-FakeGame 'DR11' -NoDxgi
    $fake = New-FakeDrs 'DR11' -Profile 'ACS' -Foreign
    $r = Invoke-PackageInstall $pkg $game ((Get-DrsArgs '10DE:2684' $fake) + '-DrsDeclineUac')
    Check ($r.Code -eq 0) 'install.ps1 exits 0'
    Check ($r.Text -match 'WARNING: NVIDIA Smooth Motion was not turned off: another game''s predefined NVIDIA driver profile holds') 'it warns that another game''s profile holds acs.exe'
    Check ($r.Text -match 'NVIDIA''s predefined profile "ACS"' -and $r.Text -match 'folder named assettocorsa' -and $r.Text -match 'NVIDIA Profile Inspector') 'and shows the helper''s reason and the steps by hand'
    Check ($r.Text -notmatch 'Windows now asks for administrator rights' -and $r.Text -notmatch 'declined') 'Windows is not asked'
    Check ((Get-FakeDrsCalls $fake) -eq 'status' -and -not (Get-DrsRecord $game)) 'the helper only read, nothing recorded'
    Check ((Test-SlMatches $game $slReal) -and (Test-ToolsInstalled $game)) 'everything else is installed'
    # A profile the user made, of any name, is changed as usual.
    $game = New-FakeGame 'DR11-user' -NoDxgi
    $fake = New-FakeDrs 'DR11-user' -Profile 'ACS'
    $r = Invoke-PackageInstall $pkg $game (Get-DrsArgs '10DE:2684' $fake)
    Check ($r.Code -eq 0 -and (Get-FakeDrsState $fake).app -eq 5 -and (Get-DrsRecord $game).profile -eq 'ACS') 'a user-made "ACS" profile is changed and recorded'
}

# Review finding A-3: off saved the change and failed after it (its read-back,
# exit 5, or its final record file, exit 7). The install reads the profile
# again, records the change it finds there, and the uninstall restores it.
Invoke-Case 'DR12: a change off saved before it failed is read again, recorded and restored' {
    $pkg = New-PackageCopy 'DR12'
    foreach ($mode in @('readback', 'json')) {
        $game = New-FakeGame "DR12-$mode" -NoDxgi
        $fake = New-FakeDrs "DR12-$mode" -OffFails $mode
        $r = Invoke-PackageInstall $pkg $game (Get-DrsArgs '10DE:2684' $fake)
        Check ($r.Code -eq 0) "$mode`: install.ps1 exits 0"
        Check ((Get-FakeDrsCalls $fake) -eq 'status,off,status') "$mode`: the helper reads the profile again after off ($(Get-FakeDrsCalls $fake))"
        $rec = Get-DrsRecord $game
        Check ($rec -and $rec.profile -eq 'Assetto Corsa' -and $rec.settingId -eq '0xB0CC0875' -and -not $rec.before.present -and
            [long]$rec.written -eq 5) "$mode`: the change is recorded: before not set, written 5"
        Check ($r.Text -match 'NVIDIA Smooth Motion: turned off for Assetto Corsa' -and $r.Text -match 'read back again after the helper ended with exit code') "$mode`: it says what it found"
        Check ($r.Text -notmatch 'WARNING: NVIDIA Smooth Motion was not turned off') "$mode`: no warning that it is not off"
        $r = Invoke-PackageUninstall $pkg $game -Extra @('-DrsHelper', $fake)
        Check ($r.Code -eq 0 -and $r.Text -match 'NVIDIA Smooth Motion: restored' -and $null -eq (Get-FakeDrsState $fake).app) "$mode`: the uninstall restores it"
    }
}

# Review finding A-2: files from a downloaded zip carry the mark of the web
# (a Zone.Identifier stream), which a copy keeps; Windows then shows
# SmartScreen before the UAC prompt of the elevated helper.
function Test-ZoneMark([string]$Path) {
    return @(Get-Item -LiteralPath $Path -Stream * -ErrorAction SilentlyContinue | Where-Object { $_.Stream -eq 'Zone.Identifier' }).Count -gt 0
}
function Set-ZoneMark([string]$Path) {
    Set-Content -LiteralPath $Path -Stream 'Zone.Identifier' -Value "[ZoneTransfer]`r`nZoneId=3"
}
Invoke-Case 'DR14: the installed helper carries no mark of the web, and the uninstall clears it before its elevated run' {
    $pkg = New-PackageCopy 'DR14'
    $pkgHelper = Join-Path $pkg "files\$($script:AcdbDataDirName)\$($script:AcdbDrsHelperName)"
    Set-ZoneMark $pkgHelper
    Check (Test-ZoneMark $pkgHelper) 'the package''s helper carries the mark of the web, as from a downloaded zip'
    $game = New-FakeGame 'DR14' -NoDxgi
    $fake = New-FakeDrs 'DR14'
    $r = Invoke-PackageInstall $pkg $game (Get-DrsArgs '10DE:2684' $fake)
    $installed = Join-Path $game "$($script:AcdbDataDirName)\$($script:AcdbDrsHelperName)"
    Check ($r.Code -eq 0 -and (Test-Path -LiteralPath $installed -PathType Leaf)) 'installed'
    Check (-not (Test-ZoneMark $installed)) 'the installed helper has no mark of the web'
    Check ((Get-Sha $installed) -eq (Get-Sha $pkgHelper)) 'and is the package''s helper, byte for byte'
    Set-ZoneMark $fake
    $r = Invoke-PackageUninstall $pkg $game -Extra @('-DrsHelper', $fake)
    Check ($r.Code -eq 0 -and $r.Text -match 'NVIDIA Smooth Motion: restored') 'the uninstall restores the setting'
    Check (-not (Test-ZoneMark $fake)) 'after clearing the mark of the helper it ran elevated'
}

# Review finding A-5: a restore that deletes the install's value brings back
# NVIDIA's predefined one, which a newer driver may have changed: the
# uninstall says the value it reads back, not the recorded one.
Invoke-Case 'DR13: the uninstall says the value it reads back, NVIDIA''s predefined one too' {
    $pkg = New-PackageCopy 'DR13'
    $game = New-FakeGame 'DR13' -NoDxgi
    $fake = New-FakeDrs 'DR13' -App 7 -AppPredefined
    $r = Invoke-PackageInstall $pkg $game (Get-DrsArgs '10DE:2684' $fake)
    $rec = Get-DrsRecord $game
    Check ($r.Code -eq 0 -and $rec -and $rec.before.present -and $rec.before.predefined -and [long]$rec.before.value -eq 7) 'the record has NVIDIA''s predefined 7'
    $state = Get-FakeDrsState $fake
    $state.predefinedNow = 3
    Set-FakeDrsState $fake $state
    $r = Invoke-PackageUninstall $pkg $game -Extra @('-DrsHelper', $fake)
    Check ($r.Code -eq 0 -and $r.Text -match ('restored: Smooth Motion - Enabled APIs in "Assetto Corsa" now reads 3 \(DX12, DX11\), NVIDIA''s ' +
        'predefined value \(before the install: 7 \(DX12, DX11, Vulkan\), NVIDIA''s predefined value\)')) 'the uninstall says what it read back'
    Check ($r.Text -notmatch 'is back in') 'and does not claim that the recorded value is back'
}

# ---------------------------------------------------------------------------
# Files downloaded by hand (an OverTake review: "remote server error"). A
# failed download says which address to open in a browser and which file to
# put next to install.bat; a rerun uses that file after the checks a
# download gets, and refuses one that does not match its pins. The runs pass
# -FailDownloads: every download fails at once, as without a network.

Invoke-Case 'DL1: a failed Streamline download says how to get the zip by hand; a wrong zip next to install.bat is refused' {
    $pkg = New-PackageCopy 'DL1'
    $game = New-FakeGame 'DL1' -NoDxgi
    $args1 = @('-NoSpoof', '-NoMfgUnlocker', '-FailDownloads')
    $r = Invoke-PackageInstallFromDeps $pkg $game $args1
    Check ($r.Code -ne 0 -and $r.Text -match 'getting Streamline failed' -and $r.Text -match 'Nothing was installed') 'the install stops'
    Check ($r.Text -match [regex]::Escape('https://github.com/NVIDIA-RTX/Streamline/releases/download/v2.14.1/streamline-sdk-v2.14.1.zip')) 'it names the address'
    Check ($r.Text -match 'open https://\S+ in a web browser' -and $r.Text -match 'saves the file streamline-sdk-v2\.14\.1\.zip' -and
        $r.Text -match 'next to install\.bat' -and $r.Text -match 'run install\.bat again') 'and says what to do by hand'
    Check (-not (Test-Path -LiteralPath (Get-GameDxgi $game))) 'nothing is installed'
    # A file of that name that is not NVIDIA's zip.
    $local = Join-Path $pkg 'streamline-sdk-v2.14.1.zip'
    Write-Text $local 'not the zip'
    $r = Invoke-PackageInstallFromDeps $pkg $game $args1
    Check ($r.Code -ne 0 -and $r.Text -match 'put next to install\.bat by hand' -and $r.Text -match 'expected \d+ bytes with SHA-256') 'a wrong zip next to install.bat is refused by its size and SHA-256'
    Check ($r.Text -notmatch 'download attempt' -and $r.Text -notmatch 'simulated failure') 'and nothing is downloaded instead'
    Check (Test-Path -LiteralPath $local -PathType Leaf) 'the file stays where the user put it'
}

Invoke-Case 'DL2: dlssg_for_sm86 files put next to install.bat are used after the checks of a download; a wrong one is refused' {
    $pkg = New-PackageCopy 'DL2'
    $game = New-FakeGame 'DL2-fail' -NoDxgi
    $base = @('-GpuDeviceIds', '10DE:2206', '-SpoofPins', $spoofPins, '-NoMfgUnlocker', '-FailDownloads')
    $r = Invoke-PackageInstall $pkg $game $base
    Check ($r.Code -ne 0 -and $r.Text -match [regex]::Escape((Get-SpoofUrl 'version.dll')) -and $r.Text -match 'saves the file version\.dll') 'a failed download names the address and the file'
    foreach ($n in $spoofNames) { Copy-Item -LiteralPath (Join-Path $spoofSrc $n) -Destination (Join-Path $pkg $n) }
    $game = New-FakeGame 'DL2-good' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game $base
    Check ($r.Code -eq 0 -and $r.Text -match 'put next to install\.bat by hand' -and (Test-SpoofInstalled $game)) 'the files next to install.bat are installed'
    Check ($r.Text -notmatch 'simulated failure') 'without a download'
    # A package of its own: the files above are staged in the first one now.
    $pkg = New-PackageCopy 'DL2-wrong'
    foreach ($n in $spoofNames) { Copy-Item -LiteralPath (Join-Path $spoofSrc $n) -Destination (Join-Path $pkg $n) }
    [IO.File]::AppendAllText((Join-Path $pkg 'version.dll'), 'x')
    $game = New-FakeGame 'DL2-wrong' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game $base
    Check ($r.Code -ne 0 -and $r.Text -match 'does not match its pins' -and -not (Test-Path -LiteralPath (Join-Path $game 'version.dll'))) 'a changed version.dll is refused'
}

Invoke-Case 'DL3: the MFG-Unlocker zip put next to install.bat is used after the checks of a download; a wrong one is refused' {
    $pkg = New-PackageCopy 'DL3'
    $base = @('-GpuDeviceIds', '10DE:2684', '-MfgPins', $mfgPins, '-NoSpoof', '-FailDownloads', '-KeepSmoothMotion')
    $game = New-FakeGame 'DL3-fail' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game $base
    Check ($r.Code -eq 0 -and $r.Text -match [regex]::Escape((Get-MfgUrl)) -and $r.Text -match "saves the file $([regex]::Escape($mfgAsset))") 'a failed download names the address and the file; the install goes on'
    Check (-not (Test-Path -LiteralPath (Get-MfgTarget $game))) 'without MFG-Unlocker'
    Copy-Item -LiteralPath (Join-Path $mfgSrc $mfgAsset) -Destination (Join-Path $pkg $mfgAsset)
    $game = New-FakeGame 'DL3-good' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game $base
    Check ($r.Code -eq 0 -and $r.Text -match 'put next to install\.bat by hand' -and (Test-Path -LiteralPath (Get-MfgTarget $game) -PathType Leaf)) 'the zip next to install.bat is installed'
    $pkg = New-PackageCopy 'DL3-wrong'
    Copy-Item -LiteralPath (Join-Path $mfgSrc $mfgAsset) -Destination (Join-Path $pkg $mfgAsset)
    [IO.File]::AppendAllText((Join-Path $pkg $mfgAsset), 'x')
    $game = New-FakeGame 'DL3-wrong' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game $base
    Check ($r.Code -eq 0 -and $r.Text -match 'put next to install\.bat by hand' -and $r.Text -match 'expected \d+ bytes with SHA-256' -and
        -not (Test-Path -LiteralPath (Get-MfgTarget $game))) 'a changed zip is refused'
}

# ---------------------------------------------------------------------------
# The folder picker of install.bat. Without -GameDir the installer asks for
# the game folder in a window first. The tests never show one: the picker and
# its message box are a stand-in script (-FolderPicker), the session counts
# as interactive only with -AssumeInteractive, and -SteamPath points the
# search for the game into the fake root.

$pickerScript = @'
# A stand-in for install.ps1's folder picker (tools\test-dev-scripts.ps1).
# -Mode pick appends "pick|<Initial>|<Title>" to calls.txt and answers the
# next line of answers.txt ("<cancel>", or no line left, is Cancel); -Mode
# warn appends "warn|<Text>".
param([string]$Mode, [string]$Title, [string]$Initial, [string]$Text)
$utf8 = New-Object System.Text.UTF8Encoding($false)
$calls = Join-Path $PSScriptRoot 'calls.txt'
if ($Mode -eq 'warn') {
    [IO.File]::AppendAllText($calls, "warn|$Text`r`n", $utf8)
    return
}
[IO.File]::AppendAllText($calls, "pick|$Initial|$Title`r`n", $utf8)
$answers = Join-Path $PSScriptRoot 'answers.txt'
$lines = @()
if (Test-Path -LiteralPath $answers) { $lines = @([IO.File]::ReadAllLines($answers, $utf8) | Where-Object { $_ }) }
if ($lines.Count -eq 0) { return $null }
[IO.File]::WriteAllLines($answers, [string[]]@($lines | Select-Object -Skip 1), $utf8)
if ($lines[0] -eq '<cancel>') { return $null }
return $lines[0]
'@

# A stand-in picker that answers these folders in turn ('<cancel>' cancels).
function New-FakePicker([string]$Name, [string[]]$Answers) {
    $dir = Join-Path $FakeRoot "picker\$Name"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $path = Join-Path $dir 'pick.ps1'
    Write-Text $path $pickerScript
    Write-Text (Join-Path $dir 'answers.txt') ((@($Answers) -join "`r`n") + "`r`n")
    return $path
}
function Get-PickerCalls([string]$Picker) {
    $p = Join-Path (Split-Path -Parent $Picker) 'calls.txt'
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    return @([IO.File]::ReadAllLines($p) | Where-Object { $_ })
}
# A Steam folder under the fake root whose only library holds $Game's folder
# name; '' for $Game: a library without Assetto Corsa.
function New-FakeSteam([string]$Name, [string]$GameName = '') {
    $steam = Join-Path $FakeRoot "steam-picker\$Name\steam"
    $lib = Join-Path $FakeRoot "steam-picker\$Name\library"
    New-Item -ItemType Directory -Path (Join-Path $steam 'steamapps') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $lib 'steamapps\common') -Force | Out-Null
    if ($GameName) {
        $ac = Join-Path $lib 'steamapps\common\assettocorsa'
        New-Item -ItemType Directory -Path $ac -Force | Out-Null
        Write-Text (Join-Path $ac 'acs.exe') 'fake'
    }
    $vdf = "`"libraryfolders`"`n{`n`t`"0`"`n`t{`n`t`t`"path`"`t`t`"$($lib.Replace('\', '\\'))`"`n`t`t`"apps`"`n`t`t{`n`t`t`t`"244210`"`t`t`"1`"`n`t`t}`n`t}`n}`n"
    Write-Text (Join-Path $steam 'steamapps\libraryfolders.vdf') $vdf
    return [pscustomobject]@{ Steam = $steam; Game = $(if ($GameName) { Join-Path $lib 'steamapps\common\assettocorsa' } else { '' }) }
}
function Invoke-PickerInstall([string]$Pkg, [string]$Steam, [string[]]$Extra) {
    return Invoke-Tool (Join-Path $Pkg 'scripts\install.ps1') (@('-SteamPath', $Steam, '-StreamlineDir', $slReal, '-NoPause', '-NoElevate',
        '-NoSpoof', '-NoMfgUnlocker') + @($Extra))
}

Invoke-Case 'FP0: the picker asks until a folder with acs.exe is chosen; Cancel; the elevated run gets -GameDir; the shim compiles (static)' {
    $good = New-FakeGame 'FP0-good' -NoDxgi
    $bad = Join-Path $FakeRoot 'picker\FP0-bad'
    New-Item -ItemType Directory -Path $bad -Force | Out-Null
    $script:fp0Answers = @($bad, $good)
    $script:fp0Calls = @()
    $script:fp0Warnings = @()
    $pick = { param($Title, $Initial) $script:fp0Calls += "$Initial|$Title"; $a = $script:fp0Answers[0]; $script:fp0Answers = @($script:fp0Answers | Select-Object -Skip 1); $a }
    $warn = { param($Text) $script:fp0Warnings += $Text }
    $chosen = Select-GameFolder 'C:\found' $pick $warn
    Check ($chosen -eq $good) "a folder without acs.exe is refused, the next one taken ($chosen)"
    Check ($script:fp0Calls.Count -eq 2 -and $script:fp0Calls[0] -like 'C:\found|ac-dlssg: choose the Assetto Corsa folder (the one with acs.exe)' -and
        $script:fp0Calls[1] -like "$bad|*") 'the found folder is preselected first, then the refused one'
    Check ($script:fp0Warnings.Count -eq 1 -and $script:fp0Warnings[0] -match 'has no acs\.exe') 'and the user is told why'
    $script:fp0Answers = @($null)
    Check ($null -eq (Select-GameFolder '' $pick $warn)) 'Cancel gives no folder'
    $forward = @(Get-InstallElevationArguments ([ordered]@{ NoSpoof = [System.Management.Automation.SwitchParameter]$true }) $good)
    $at = [array]::IndexOf($forward, '-GameDir')
    Check ($at -ge 0 -and $forward[$at + 1] -eq $good -and $forward -contains '-Elevated' -and $forward -contains '-NoSpoof') "the elevated run gets the chosen folder as -GameDir ($($forward -join ' '))"
    Initialize-FolderPickerShim
    Check ($null -ne ('AcDlssg.FolderPicker' -as [type])) 'the folder picker shim compiles under Windows PowerShell 5.1'
}

Invoke-Case 'FP1: -GameDir and -NoFolderDialog skip the picker; a non-interactive run does not call it' {
    $pkg = New-PackageCopy 'FP1'
    $game = New-FakeGame 'FP1' -NoDxgi
    $picker = New-FakePicker 'FP1' @($game)
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker', '-FolderPicker', $picker, '-AssumeInteractive')
    Check ($r.Code -eq 0 -and @(Get-PickerCalls $picker).Count -eq 0) '-GameDir: installed without the picker'
    $steam = New-FakeSteam 'FP1'
    $r = Invoke-PickerInstall $pkg $steam.Steam @('-NoFolderDialog', '-FolderPicker', $picker, '-AssumeInteractive')
    Check ($r.Code -ne 0 -and $r.Text -match 'not found through Steam' -and @(Get-PickerCalls $picker).Count -eq 0) '-NoFolderDialog: the folder found through Steam, without the picker'
    $r = Invoke-PickerInstall $pkg $steam.Steam @('-FolderPicker', $picker)
    Check ($r.Code -ne 0 -and $r.Text -match 'not found through Steam' -and @(Get-PickerCalls $picker).Count -eq 0) 'a non-interactive run finds the folder through Steam and does not call the picker'
}

Invoke-Case 'FP2: the picker preselects the folder found through Steam, asks again for a folder without acs.exe, and installs into the chosen one' {
    $pkg = New-PackageCopy 'FP2'
    $steam = New-FakeSteam 'FP2' 'assettocorsa'
    $game = New-FakeGame 'FP2' -NoDxgi
    $bad = Join-Path $FakeRoot 'picker\FP2-empty'
    New-Item -ItemType Directory -Path $bad -Force | Out-Null
    $picker = New-FakePicker 'FP2' @($bad, $game)
    $r = Invoke-PickerInstall $pkg $steam.Steam @('-FolderPicker', $picker, '-AssumeInteractive')
    $calls = @(Get-PickerCalls $picker)
    Check ($calls.Count -eq 3 -and $calls[0] -like "pick|$($steam.Game)|*" -and $calls[1] -like 'warn|*has no acs.exe*' -and $calls[2] -like "pick|$bad|*") "the found folder first, then the warning, then the picker again ($($calls -join ' / '))"
    Check ($r.Text -match 'has no acs\.exe') 'the console says why too'
    Check ($r.Code -eq 0 -and $r.Text -match ([regex]::Escape("game folder: $game")) -and (Test-Path -LiteralPath (Get-GameDxgi $game))) 'installed into the chosen folder'
    Check (-not (Test-Path -LiteralPath (Join-Path $steam.Game 'dxgi.dll'))) 'not into the folder found through Steam'
}

Invoke-Case 'FP3: Cancel ends the install with a plain line, a non-zero exit code and no change' {
    $pkg = New-PackageCopy 'FP3'
    $steam = New-FakeSteam 'FP3' 'assettocorsa'
    $picker = New-FakePicker 'FP3' @('<cancel>')
    $before = @(Get-ChildItem -LiteralPath $steam.Game -Recurse -Force | ForEach-Object { $_.FullName })
    $r = Invoke-PickerInstall $pkg $steam.Steam @('-FolderPicker', $picker, '-AssumeInteractive')
    Check ($r.Code -ne 0 -and $r.Text -match 'install: cancelled: no game folder was chosen; nothing was changed') 'it says so and exits non-zero'
    Check ((@(Get-ChildItem -LiteralPath $steam.Game -Recurse -Force | ForEach-Object { $_.FullName }) -join '|') -eq ($before -join '|')) 'nothing changed in the game folder'
    Check ($r.Text -notmatch 'Streamline') 'and nothing else happened'
}

# ---------------------------------------------------------------------------
# Administrator rights and the .bat launchers.

Invoke-Case 'EL1: arguments passed on to the elevated run keep spaces, trailing backslashes and Cyrillic' {
    $cyr = -join [char[]](0x0418, 0x0433, 0x0440, 0x044B)
    $bound = [ordered]@{ GameDir = "C:\Games\$cyr AC\"; NoSpoof = [System.Management.Automation.SwitchParameter]$true; NoPause = [System.Management.Automation.SwitchParameter]$false; GpuDeviceIds = @('8086:9A49', '10DE:25A0') }
    $list = @(Get-ForwardArguments $bound @{ Elevated = $true; GameDir = "D:\Steam Library\$cyr\" })
    Check (($list -join ' ') -eq "-GameDir D:\Steam Library\$cyr\ -NoSpoof -GpuDeviceIds 8086:9A49,10DE:25A0 -Elevated") "the forwarded arguments ($($list -join ' '))"
    $echo = Join-Path $FakeRoot 'el1\echo-args.ps1'
    Write-Text $echo "param([string]`$GameDir, [switch]`$NoSpoof, [string[]]`$GpuDeviceIds, [switch]`$Elevated)`r`n[IO.File]::WriteAllText(`$env:ACDB_ECHO, (@(`$GameDir, [bool]`$NoSpoof, (`$GpuDeviceIds -join ';'), [bool]`$Elevated) -join '|'), (New-Object Text.UTF8Encoding(`$false)))`r`n"
    $env:ACDB_ECHO = Join-Path $FakeRoot 'el1\echo.txt'
    try {
        $text = (@(@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $echo) + $list | ForEach-Object { ConvertTo-CommandLineArg $_ })) -join ' '
        $proc = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $text -NoNewWindow -PassThru
        [void]$proc.WaitForExit(60000)
        $got = [IO.File]::ReadAllText($env:ACDB_ECHO, $utf8)
    } finally {
        Remove-Item Env:\ACDB_ECHO -ErrorAction SilentlyContinue
    }
    Check ($got -eq "D:\Steam Library\$cyr\|True|8086:9A49,10DE:25A0|True") "a child PowerShell reads them back ($got)"
}

Invoke-Case 'EL2: a game folder this account may not write into: install and uninstall refuse with -NoElevate' {
    $pkg = New-PackageCopy 'EL2'
    $game = New-FakeGame 'EL2' -NoDxgi
    $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
    Check ($r.Code -eq 0) 'install exits 0 while the folder is writable'
    $before = Get-TreeState $game
    $sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
    $rights = [System.Security.AccessControl.FileSystemRights]'CreateFiles, CreateDirectories'
    $rule = New-Object System.Security.AccessControl.FileSystemAccessRule($sid, $rights, 'None', 'None', 'Deny')
    $acl = Get-Acl -LiteralPath $game
    $acl.AddAccessRule($rule)
    Set-Acl -LiteralPath $game -AclObject $acl
    try {
        $r = Invoke-PackageInstall $pkg $game @('-NoSpoof', '-NoMfgUnlocker')
        Check ((Test-Refused $r) -and $r.Text -match 'may not write into' -and $r.Text -match 'NoElevate') 'install refuses and names -NoElevate instead of asking for administrator rights'
        $r = Invoke-PackageUninstall $pkg $game
        Check ((Test-Refused $r) -and $r.Text -match 'may not change' -and $r.Text -match 'NoElevate') 'uninstall does the same'
        Check ((Get-TreeState $game) -eq $before) 'nothing changed in the game folder, and no probe file is left'
    } finally {
        $acl = Get-Acl -LiteralPath $game
        [void]$acl.RemoveAccessRule($rule)
        Set-Acl -LiteralPath $game -AclObject $acl
    }
    $r = Invoke-PackageUninstall $pkg $game -RemoveData
    Check ($r.Code -eq 0) 'uninstall exits 0 once the folder is writable'
}

Invoke-Case 'BAT: install.bat, uninstall.bat and collect-logs.bat from a folder with spaces and Cyrillic' {
    $p = Get-TestPackage
    $cyr = -join [char[]](0x043F, 0x0430, 0x043A, 0x0435, 0x0442)
    $dest = Join-Path $FakeRoot "packages\BAT $cyr & co\$(Split-Path -Leaf $p.Dir)"
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    foreach ($item in @(Get-ChildItem -LiteralPath (New-PackageCopy 'BAT-src') -Force)) { Copy-Item -LiteralPath $item.FullName -Destination $dest -Recurse }
    $game = New-FakeGame "BAT $cyr" -NoDxgi
    $r = Invoke-Bat (Join-Path $dest 'install.bat') (@('-GameDir', $game, '-StreamlineDir', $slReal, '-NoPause', '-NoElevate') + (Get-SpoofArgs '10DE:2206'))
    Check ($r.Code -eq 0) 'install.bat exits 0'
    Check ((Get-Sha (Get-GameDxgi $game)) -eq (Get-Sha $dllV1) -and (Test-SpoofInstalled $game) -and (Test-LuaMatches $game $luaReal)) 'the bridge, the spoof and the Lua app are installed'
    Check (Test-Path -LiteralPath (Join-Path (Get-StagedSpoofDir $dest) 'version.dll')) 'the download is staged in files\deps of that package'
    $r = Invoke-Bat (Join-Path $dest 'tools\collect-logs.bat') @('-GameDir', $game, '-AcDocsDir', (Join-Path $FakeRoot 'documents\none'), '-SkipSysinfo', '-NoPause')
    Check ($r.Code -eq 0 -and @(Get-ChildItem -LiteralPath (Join-Path $dest 'tools') -Filter 'ac-dlssg-logs-*.zip').Count -eq 1) 'collect-logs.bat writes its zip into tools\'
    $r = Invoke-Bat (Join-Path $dest 'tools\uninstall.bat') @('-GameDir', $game, '-RemoveData', '-NoPause', '-NoElevate')
    Check ($r.Code -eq 0 -and @(Get-ChildItem -LiteralPath $game -Force).Count -eq 1) 'uninstall.bat leaves only acs.exe'
    $r = Invoke-Bat (Join-Path $dest 'install.bat') @('-GameDir', (Join-Path $FakeRoot 'games\BAT none'), '-StreamlineDir', $slReal, '-NoSpoof', '-NoMfgUnlocker', '-NoPause', '-NoElevate')
    Check ($r.Code -ne 0 -and $r.Text -match 'REFUSED') 'install.bat passes the exit code of a refusal on'
}

# ---------------------------------------------------------------------------
Invoke-Case 'Q: helpers (Steam library discovery, PE check on real builds)' {
    $steam = Join-Path $FakeRoot 'steam\steam'
    $lib0 = Join-Path $FakeRoot 'steam\lib0'
    $lib1 = Join-Path $FakeRoot 'steam\lib 1'
    New-Item -ItemType Directory -Path (Join-Path $steam 'steamapps') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $lib0 'steamapps\common\assettocorsa') -Force | Out-Null
    $acDir = Join-Path $lib1 'steamapps\common\assettocorsa'
    Write-Text (Join-Path $acDir 'acs.exe') 'fake'
    $vdf = "`"libraryfolders`"`n{`n`t`"0`"`n`t{`n`t`t`"path`"`t`t`"$($lib0.Replace('\', '\\'))`"`n`t`t`"apps`"`n`t`t{`n`t`t`t`"244210`"`t`t`"0`"`n`t`t}`n`t}`n" +
    "`t`"1`"`n`t{`n`t`t`"path`"`t`t`"$($lib1.Replace('\', '\\'))`"`n`t`t`"label`"`t`t`"`"`n`t`t`"apps`"`n`t`t{`n`t`t`t`"244210`"`t`t`"123`"`n`t`t}`n`t}`n}`n"
    Write-Text (Join-Path $steam 'steamapps\libraryfolders.vdf') $vdf
    $found = Find-AssettoCorsaDir -SteamPath $steam
    Check ($found -and ([IO.Path]::GetFullPath($found) -eq [IO.Path]::GetFullPath($acDir))) 'libraryfolders.vdf (current format): skips a library without acs.exe, finds the second'
    $vdfOld = "`"LibraryFolders`"`n{`n`t`"TimeNextStatsReport`"`t`t`"1`"`n`t`"1`"`t`t`"$($lib1.Replace('\', '\\'))`"`n}`n"
    Write-Text (Join-Path $steam 'steamapps\libraryfolders.vdf') $vdfOld
    $found = Find-AssettoCorsaDir -SteamPath $steam
    Check ($found -and ([IO.Path]::GetFullPath($found) -eq [IO.Path]::GetFullPath($acDir))) 'libraryfolders.vdf (old format)'

    # GitHub issue 13: libraryfolders.vdf still lists a library on a drive
    # that no longer exists. That library is skipped; the search goes on.
    $letter = Get-FreeDriveLetter
    if (-not $letter) {
        Write-Host '    skip  no free drive letter for a library on a missing drive'
    } else {
        $gone = "${letter}:\SteamLibrary"
        $vdfGone = "`"libraryfolders`"`n{`n`t`"0`"`n`t{`n`t`t`"path`"`t`t`"$($gone.Replace('\', '\\'))`"`n`t}`n" +
            "`t`"1`"`n`t{`n`t`t`"path`"`t`t`"$($lib1.Replace('\', '\\'))`"`n`t}`n}`n"
        Write-Text (Join-Path $steam 'steamapps\libraryfolders.vdf') $vdfGone
        $found = $null
        $err = ''
        try { $found = Find-AssettoCorsaDir -SteamPath $steam } catch { $err = $_.Exception.Message }
        Check ($err -eq '') "a library on the missing drive ${letter}: is no error ($err)"
        Check ($found -and ([IO.Path]::GetFullPath($found) -eq [IO.Path]::GetFullPath($acDir))) 'the library listed after it is still searched and found'
        $vdfOnlyGone = "`"libraryfolders`"`n{`n`t`"1`"`n`t{`n`t`t`"path`"`t`t`"$($gone.Replace('\', '\\'))`"`n`t}`n}`n"
        Write-Text (Join-Path $steam 'steamapps\libraryfolders.vdf') $vdfOnlyGone
        $found = 'not called'
        $err = ''
        try { $found = Find-AssettoCorsaDir -SteamPath $steam } catch { $err = $_.Exception.Message }
        Check ($err -eq '' -and $null -eq $found) "only the library on ${letter}: listed: nothing found, no error ($err)"
        $refusal = ''
        try { Resolve-GameDir '' -SteamPath $steam | Out-Null } catch { $refusal = $_.Exception.Message }
        Write-Host "      | $refusal"
        Check ($refusal -match [regex]::Escape("$gone (drive ${letter}: does not exist)") -and $refusal -match '-GameDir') `
            'the refusal names the skipped library and why, and asks for -GameDir'
        # A library entry that is no usable path at all is skipped the same way.
        $vdfBad = "`"libraryfolders`"`n{`n`t`"1`"`n`t{`n`t`t`"path`"`t`t`"C:\\bad|name`"`n`t}`n" +
            "`t`"2`"`n`t{`n`t`t`"path`"`t`t`"$($lib1.Replace('\', '\\'))`"`n`t}`n}`n"
        Write-Text (Join-Path $steam 'steamapps\libraryfolders.vdf') $vdfBad
        $found = $null
        $err = ''
        try { $found = Find-AssettoCorsaDir -SteamPath $steam } catch { $err = $_.Exception.Message }
        Check ($err -eq '' -and $found -and ([IO.Path]::GetFullPath($found) -eq [IO.Path]::GetFullPath($acDir))) `
            "a library path with an invalid character is skipped ($err)"
        Write-Text (Join-Path $steam 'steamapps\libraryfolders.vdf') $vdfOld
    }
    Remove-Item -LiteralPath (Join-Path $acDir 'acs.exe')
    Check (-not (Find-AssettoCorsaDir -SteamPath $steam)) 'nothing found when no library has acs.exe'
    $defaultSteam = Join-Path ${env:ProgramFiles(x86)} 'Steam'
    Check (@(Get-SteamRoots | Where-Object { Test-SamePath $_ $defaultSteam }).Count -ge 1) 'Steam roots include the default C:\Program Files (x86)\Steam'

    foreach ($config in @('Release', 'Debug')) {
        $real = Join-Path $tools "..\build\$config\ac-dlssg.dll"
        if (Test-Path -LiteralPath $real -PathType Leaf) {
            $problems = @(Test-BridgeDll $real)
            Check ($problems.Count -eq 0) "the real $config build passes the DLL check ($($problems -join '; '))"
        } else {
            Write-Host "    skip  no $config build of ac-dlssg.dll"
        }
    }
}

# ---------------------------------------------------------------------------
# collect-logs.ps1 writes collect-logs.txt and its zip even when the
# documents folder is on a drive that no longer exists, or when one of its
# sections fails; a failed section is named with the script line.
Invoke-Case 'CL1: collect-logs.ps1 still writes collect-logs.txt and the zip when the documents folder is missing or a section fails' {
    $game = New-FakeGame 'CL1'
    Write-Text (Join-Path $game 'ac-dlssg\logs\bridge.log') "fake bridge log`r`n"
    $letter = Get-FreeDriveLetter
    $runs = @()
    if ($letter) {
        $runs += @{ Docs = "${letter}:\Users\x\Documents\Assetto Corsa"; Out = 'missing-drive'; Expect = 'documents folder not found' }
    } else {
        Write-Host '    skip  no free drive letter for a documents folder on a missing drive'
    }
    $runs += @{ Docs = 'C:\bad|name\Assetto Corsa'; Out = 'failing-section'; Expect = 'FAILED: documents: ' }
    foreach ($run in $runs) {
        $out = Join-Path $FakeRoot "cl1\$($run.Out)"
        New-Item -ItemType Directory -Force -Path $out | Out-Null
        $r = Invoke-Tool (Join-Path $tools 'collect-logs.ps1') @('-GameDir', $game, '-AcDocsDir', $run.Docs, '-SkipSysinfo',
            '-NoPause', '-OutDir', $out)
        Check ($r.Code -eq 0) "$($run.Out): collect-logs.ps1 exits 0"
        $zips = @(Get-ChildItem -LiteralPath $out -Filter 'ac-dlssg-logs-*.zip' -File)
        Check ($zips.Count -eq 1) "$($run.Out): it writes the zip"
        if ($zips.Count -ne 1) { continue }
        $names = @(Get-ZipEntryNames $zips[0].FullName)
        Check ($names -contains 'ac-dlssg/logs/bridge.log' -and $names -contains 'game-files.txt') `
            "$($run.Out): the zip still has the game folder's files"
        $text = Get-ZipEntryText $zips[0].FullName 'collect-logs.txt'
        Check ($null -ne $text -and $text.Contains($run.Expect)) "$($run.Out): collect-logs.txt says '$($run.Expect)'"
        if ($run.Out -eq 'failing-section') {
            Check ($text -match 'FAILED: documents: .+ \(collect-logs\.ps1:\d+\)') 'the FAILED line names the script and the line'
            Check ($r.Text -match 'FAILED: documents: ') 'the console shows the FAILED line too'
        }
        Check (@(Get-ChildItem -LiteralPath $out -Directory).Count -eq 0) "$($run.Out): the staging folder is deleted"
    }
}

# ---------------------------------------------------------------------------
# collect-sysinfo.ps1 runs dxdiag and writes its report next to itself, so it
# is checked as text, never run.
Invoke-Case 'R: collect-sysinfo.ps1 (HAGS section, read-only)' {
    $path = Join-Path $tools 'collect-sysinfo.ps1'
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
    Check (@($errors).Count -eq 0) 'collect-sysinfo.ps1 parses'
    $text = [IO.File]::ReadAllText($path)
    $m = [regex]::Match($text, "(?s)Section 'Hardware-accelerated GPU scheduling \(registry\)'(.*?)\r?\nSection ")
    Check $m.Success 'the HAGS section exists'
    $section = if ($m.Success) { $m.Groups[1].Value } else { '' }
    Check ($section -match 'can be absent while HAGS is on') 'it says HwSchMode can be absent while HAGS is on'
    Check ($section -match 'Hardware Scheduling' -and $section -match 'DirectX diagnostic') `
        'it points at the per-adapter ''Hardware Scheduling'' lines in the DirectX diagnostic section'
    Check ($section -notmatch '\(off, or not offered') 'a missing HwSchMode is not reported as off'
    $writers = @('Set-ItemProperty', 'New-ItemProperty', 'Remove-ItemProperty', 'Rename-ItemProperty',
        'Clear-ItemProperty', 'Set-Item', 'Remove-Item', 'Set-Content', 'Add-Content', 'reg', 'reg.exe', 'bcdedit',
        'Set-Service', 'Stop-Service', 'Stop-Process')
    $commands = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) |
        ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
    $bad = @($commands | Where-Object { $writers -contains $_ } | Sort-Object -Unique)
    Check ($bad.Count -eq 0) "no command that changes the system ($($bad -join ', '))"
}

# ---------------------------------------------------------------------------
Write-Host ''
if (@(Get-Process -Name acs -ErrorAction SilentlyContinue).Count -gt 0) {
    $script:failed++
    $script:failedNames.Add('end: an acs.exe process is still running')
}
if ($script:failed -gt 0) {
    Write-Host "test-dev-scripts: FAILED, $($script:failed) of $($script:passed + $script:failed) checks"
    foreach ($n in $script:failedNames) { Write-Host "  $n" }
    Write-Host "  the fake folders are kept in $FakeRoot"
    exit 1
}
if ($Keep) {
    Write-Host "test-dev-scripts: fake folders kept in $FakeRoot (-Keep)"
} else {
    # TEMP points inside the folder; move it out before deleting.
    $env:TEMP = Split-Path -Parent $FakeRoot
    $env:TMP = $env:TEMP
    if (-not (Remove-FakeRoot)) { exit 1 }
}
Write-Host "test-dev-scripts: OK, $($script:passed) checks passed"
exit 0
