<#
.SYNOPSIS
  Runs the test application scenarios (spec 11) and prints a PASS/FAIL table.

.DESCRIPTION
  Runs build\tools\testapp\<Config>\testapp.exe once per scenario, in
  sequence, each with a timeout. The test app loads ac-dlssg.dll from
  its own directory the way ReShade loads its ProxyLibrary; the build copies
  the DLL and the fixtures there, and the staged Streamline DLLs to
  ac-dlssg\sl, the layout of <game>\ac-dlssg\sl.

  M2: a proxy presents through Streamline's proxy chain with Reflex and the
  PCL markers; the test app checks that in the bridge log (--expect-proxy).
  Streamline allows one lifetime per process and the first proxy's final
  Release shuts it down, so with --recreate the second chain is a pass-through
  with the reason "Streamline already shut down".

  For the default scenario the script also prints the bridge's "stats:" lines
  and checks the GPU budget of success criterion 3 (spec 2): the average of
  bridge_gpu_ms d3d11 + d3d12 over those lines must not exceed 0.5 ms. The
  default scenario presents 6000 frames rather than the test app's 600, so
  that the uncapped run (1000-2200 fps through the bridge on the reference
  machine) lasts well over the bridge's one-second statistics period. The Bridge ms column shows the same average for every scenario that
  logged statistics.

  For every run the test app's output and the bridge log are kept in
  <BuildDir>\testapp-logs\<Config>\<scenario>.out.txt and
  <scenario>.bridge.log. The test app runs with TEMP and TMP pointing at
  <BuildDir>\tmp, so that nothing it or the driver stack writes lands outside
  the build tree; the D3D shader-cache folders that the runtime creates in
  %LOCALAPPDATA%\D3DSCache regardless are removed at the end
  (clean-shader-cache.ps1). The exit code is the number of failed scenarios;
  a skipped scenario is not a failure.

  The test app's window stays hidden (--hidden): DXGI still paces and
  presents its chains, but nothing appears on screen. -Visible shows it
  instead, without taking the focus, for a check of the real on-screen path.

  The reshade scenarios run the production chain: testapp.exe -> ReShade's
  dxgi.dll -> [PROXY] ProxyLibrary=ac-dlssg.dll. They run in their own folder,
  <BuildDir>\testapp-reshade\<Config>, which holds testapp.exe, ac-dlssg.dll,
  the fixtures, a copy of ReShade's dxgi.dll and a generated ReShade.ini
  (proxy library on, no effect or texture search paths, the effect cache in
  that folder, tutorial done), the Streamline DLLs in ac-dlssg\sl; no add-ons
  or shaders. There testapp.exe loads
  ReShade at process start through d3d11.dll's dxgi.dll import, as acs.exe
  does, and --via-dxgi makes it take its factory from ReShade. Besides the
  test app's own checks, the run folder's ReShade.log must show that ReShade
  loaded ac-dlssg.dll as its export module, saw exactly the test app's swap
  chains (not the bridge's D3D12 or hidden chains) and initialised one effect
  runtime on each, re-created after each ResizeBuffers on the wrapper whose
  address the test app printed, and must not show "Failed to create back
  buffer render targets!" or "Skipping swap chain". ReShade.log is kept as
  <scenario>.reshade.log next to the other logs. ReShade checks
  api.github.com for updates once per process, synchronously, while it sets up
  its runtime on the new swap chain; a slow network therefore delays the swap
  chain's creation by seconds, but not the frames.

  The standalone scenarios run the bridge without ReShade, installed as the
  game's dxgi.dll. They run in <BuildDir>\testapp-standalone\<Config>, which
  holds testapp.exe, the bridge copied as dxgi.dll (and no ac-dlssg.dll), the
  fixtures, the Streamline DLLs in ac-dlssg\sl and ac-dlssg\ac-dlssg.ini with
  the defaults dev-install.ps1 writes (log_level=debug). With --standalone the
  test app never loads the bridge by path: d3d11.dll's dxgi.dll import binds
  it at process start, the app's factory comes from LoadLibraryW(L"dxgi.dll")
  by name, and the app checks that d3d11.dll's and Streamline's DXGI imports
  are bound to the bridge. They pass the same log checks as the default
  scenario, and the bridge log must say "mode: standalone" and read that
  ac-dlssg.ini.

  Before every run the script writes <exe dir>\ac-dlssg\ac-dlssg.ini for
  the scenario. On this machine Streamline reports DLSS-G unsupported (an
  RTX 30 without the dlssg_for_sm86 spoof, which the test app never loads),
  and from M3 on the default (proxy_without_fg=0) then passes the chain
  through (spec 2, criterion 5). So every scenario gets proxy_without_fg=1
  and keeps proxying, except fg-unsupported-passthrough, which keeps the
  default and expects a pass-through whose decision or failure line names
  "DLSS-G is not supported on this adapter".

  M3 scenarios (spec 6.5-6.7, 7): the test app plays CSP's DLSS calls
  (--fake-ngx: fake_nvngx.dll, the build's fake NGX module, copied next to
  testapp.exe) and the CSP Lua app's camera writer (--fake-camera), with
  tag_without_fg=1 so that the capture -> camera -> constants -> tags path
  runs although DLSS-G itself cannot. fg-pipeline and fg-pipeline-resize
  expect the bridge's once-only capture, camera, constants and first-tags
  lines and, after the first statistics line, captures, camera_fresh and
  tagged each at 90% of base_fps or more, no double evaluates and no
  undelivered frames; fg-no-camera expects captures but no fresh camera, no
  tags, and a throttled "fg: frame without DLSS-G:" warning naming the
  camera. The camera section Local\AcDlssg.Camera.v1 is shared by every
  process of the logon session, so these scenarios SKIP while acs.exe runs.
  DLSS-G generating frames is never seen here; the user checks it in game.

  The panel scenario (spec 6.9): the test app plays the CSP Lua app's settings
  window (--fake-panel). It reads Local\AcDlssg.Status.v1, which the bridge
  creates at bootstrap, and writes the window's requests into
  Local\AcDlssg.Control.v1: frame generation off, a camera switch, the 3X
  button, "Save as default", frame generation on. The bridge must apply each
  at its next frame (the log lines "fg: panel -> off|on", "panel:
  camera_flip_handedness 0 -> 1", "fg: multiplier 2X -> 3X requested" and
  "panel: saved ..."), publish the result in the status (3X asked for, and
  used unless the multiplier note says why not; the restart note after the
  save), edit the scenario's ac-dlssg.ini key by key (start_with_fg=1 becomes
  0 in place, the camera keys and fg_multiplier=3 are added under [bridge]),
  keep the heartbeat going and publish pass-through after the release. Those
  sections are per logon session too, so the scenario SKIPs while acs.exe
  runs.

  The triple-diag scenario (1.3.0): AC in triple-screen mode (the triple
  fixture's video.ini) with [debug] triple_diag=1 and the test app playing
  CSP's DLSS calls. The chain must be proxied, DLSS-G must never turn on,
  and the bridge log must have the triple-diag lines of a whole window of
  300 frames (each scenario's LogMust patterns must match a line of the
  kept bridge log, and no line may match one of its LogMustNot patterns).
  It shares the camera section, so it SKIPs while acs.exe runs.

  -ReShadeDll names ReShade's dxgi.dll. By default it is the dxgi.dll in the
  Assetto Corsa folder found through Steam's libraryfolders.vdf; it is only
  read and copied. A DLL whose version resource ProductName is not "ReShade",
  or no DLL at all, makes the reshade scenarios SKIP rather than fail.

  -Scenario runs only the named scenarios.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File tools\run-testapp.ps1 -Config Debug,Release
#>
param(
    [string[]]$Config = @('Debug'),
    [string]$BuildDir = (Join-Path (Split-Path -Parent $PSScriptRoot) 'build'),
    [int]$TimeoutSeconds = 120,
    [double]$BudgetMs = 0.5,
    [string]$ReShadeDll = '',
    [string[]]$Scenario = @(),
    [switch]$Visible
)

$ErrorActionPreference = 'Stop'
$invariant = [System.Globalization.CultureInfo]::InvariantCulture
# Steam discovery (Find-AssettoCorsaDir); dot-sourcing it only defines functions.
. (Join-Path $PSScriptRoot 'dev-common.ps1')

# "powershell -File" passes "-Config Debug,Release" as one string.
$Config = @($Config | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$Scenario = @($Scenario | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })

$scenarios = @(
    @{ Name = 'default';      Args = @('--frames', '6000', '--expect-proxy'); Budget = $true },
    @{ Name = 'vsync';        Args = @('--vsync', '--expect-proxy') },
    @{ Name = 'resize';       Args = @('--resize', '--expect-proxy') },
    @{ Name = 'test-present'; Args = @('--test-present', '--expect-proxy') },
    # The second chain passes through with "Streamline already shut down"
    # (see the description), as in every scenario with --recreate.
    @{ Name = 'recreate';     Args = @('--recreate', '--expect-proxy') },
    @{ Name = 'stall';        Args = @('--stall', '--expect-proxy') },
    # Since M2 the re-created chain passes through ("Streamline already shut
    # down"), so only the first chain has the debug stall (its 30th frame) and
    # the resize back at frame 400 goes to DXGI's chain. A resize that falls
    # into a stall is deferred (resize_pending in d3d12_presenter.cpp); the
    # test app notes it when the log shows one.
    @{ Name = 'stall-resize'; Args = @('--stall', '--resize', '--recreate', '--expect-proxy') },
    # NVIDIA Smooth Motion (GitHub issue 10): the main chain is created from a
    # stand-in NvPresent64.dll; the bridge passes it through and says why.
    @{ Name = 'smooth-motion'; Args = @('--fake-nvpresent', '--expect-passthrough', '--expect-passthrough-reason',
                                        '"NVIDIA Smooth Motion"') },
    # VR (video.ini [CAMERA] MODE=OPENVR): the bridge starts nothing and passes
    # the game through with the VR reason.
    @{ Name = 'vr-passthrough'; Args = @('--fixture', 'vr', '--expect-passthrough', '--expect-passthrough-reason',
                                         '"VR (MODE=OPENVR): DLSS Frame Generation works only on a monitor"') },
    # The refusal path, with every chain operation, as a baseline against real DXGI.
    @{ Name = 'passthrough';  Args = @('--fixture', 'passthrough', '--expect-passthrough', '--resize', '--recreate',
                                       '--test-present') },
    @{ Name = 'combined';     Args = @('--vsync', '--resize', '--recreate', '--test-present', '--expect-proxy') },
    # The production chain through ReShade (see the description). More frames
    # than the default, so that the run lasts past the bridge's first
    # statistics second and ReShade's first second of overlay messages.
    @{ Name = 'reshade';        Args = @('--via-dxgi', '--frames', '3000', '--expect-proxy'); ReShade = $true },
    @{ Name = 'reshade-resize'; Args = @('--via-dxgi', '--resize', '--test-present', '--expect-proxy'); ReShade = $true;
       Resizes = 2 },
    # The bridge as the game's dxgi.dll, without ReShade (see the description).
    @{ Name = 'standalone';          Args = @('--standalone', '--frames', '3000', '--expect-proxy'); Standalone = $true },
    @{ Name = 'standalone-combined'; Args = @('--standalone', '--vsync', '--resize', '--recreate', '--test-present',
                                              '--expect-proxy'); Standalone = $true },
    # M3 (see the description): with the default proxy_without_fg=0 a chain
    # whose adapter Streamline refuses DLSS-G for passes through.
    @{ Name = 'fg-unsupported-passthrough'; Args = @('--expect-passthrough', '--expect-passthrough-reason',
                                                     '"DLSS-G is not supported on this adapter"'); DefaultFg = $true },
    # The capture -> camera -> constants -> tags path with CSP's DLSS calls
    # and the Lua app's camera played by the test app; tag_without_fg=1 runs
    # it although DLSS-G itself is unsupported here. 3000 frames at 500 fps:
    # about six statistics lines.
    # fg_multiplier=3: without DLSS-G nothing lowers the request, so every
    # statistics line reports fg_mult=3 (multi frame generation's config path).
    @{ Name = 'fg-pipeline';        Args = @('--fake-ngx', '--fake-camera', '--frames', '3000', '--fps-cap', '500',
                                             '--expect-proxy', '--expect-fg', 'pipeline', '--expect-fg-mult', '3');
       Ini = @('tag_without_fg=1', 'fg_multiplier=3'); Camera = $true },
    @{ Name = 'fg-pipeline-resize'; Args = @('--fake-ngx', '--fake-camera', '--resize', '--frames', '3000',
                                             '--fps-cap', '500', '--expect-proxy', '--expect-fg', 'pipeline');
       Ini = @('tag_without_fg=1'); Camera = $true },
    # DLSS's inputs without the Lua app: captured, never tagged, and the
    # throttled per-frame reason names the camera.
    @{ Name = 'fg-no-camera';       Args = @('--fake-ngx', '--frames', '3000', '--fps-cap', '500', '--expect-proxy',
                                             '--expect-fg', 'no-camera'); Ini = @('tag_without_fg=1'); Camera = $true },
    # The in-game panel (see the description): the Lua app's window played by
    # the test app. 1500 frames at 500 fps: the requests, then about two
    # statistics lines for the heartbeat.
    @{ Name = 'panel';              Args = @('--fake-panel', '--frames', '1500', '--fps-cap', '500', '--expect-proxy');
       Ini = @('start_with_fg=1'); Panel = $true },
    # Experimental triple-screen frame generation ([experimental] triple_fg=1):
    # the triple fixture and the Lua app's camera of the triple view of flat
    # screens (--camera-flags 272: kCamTriple | kCamTripleFlat). The whole
    # pipeline runs as for one screen (captures, a fresh camera, constants
    # and tags; tag_without_fg=1, since DLSS-G itself may be unsupported here),
    # and nothing names the triple-screen refusal or the layout reason.
    @{ Name = 'triple-fg';          Args = @('--fixture', 'triple', '--fake-ngx', '--fake-camera', '--camera-flags', '272',
                                             '--frames', '3000', '--fps-cap', '500', '--expect-proxy', '--expect-fg',
                                             'pipeline');
       Ini = @('tag_without_fg=1', '[experimental]', 'triple_fg=1'); Camera = $true;
       LogMust = @(' INFO config: \[debug\] triple_diag=0 \[experimental\] triple_fg=1', ' INFO triple-fg: on \(',
           ' INFO triple-fg: the camera shows the triple view of flat, symmetric screens');
       LogMustNot = @('camera mode TRIPLE \(triple screen\) is not supported', 'VR or triple-screen mode',
           'flat, symmetric screens for now', 'triple-diag: on') },
    # The same in the triple view of angled, symmetric screens, which only
    # triple_fg=2 lets through (--camera-flags 2576: kCamTriple |
    # kCamTripleLayout | kCamTripleAngled).
    @{ Name = 'triple-fg-angled';   Args = @('--fixture', 'triple', '--fake-ngx', '--fake-camera', '--camera-flags', '2576',
                                             '--frames', '3000', '--fps-cap', '500', '--expect-proxy', '--expect-fg',
                                             'pipeline');
       Ini = @('tag_without_fg=1', '[experimental]', 'triple_fg=2'); Camera = $true;
       LogMust = @(' INFO config: \[debug\] triple_diag=0 \[experimental\] triple_fg=2', ' INFO triple-fg: triple_fg=2 ',
           ' INFO triple-fg: the camera shows the triple view of angled, symmetric screens');
       LogMustNot = @('camera mode TRIPLE \(triple screen\) is not supported', 'VR or triple-screen mode',
           'flat, symmetric screens for now', 'triple-diag: on') },
    # The triple-screen diagnostics (see the description): 600 frames at 500
    # fps, so that a window of 300 frames ends inside the run.
    @{ Name = 'triple-diag';        Args = @('--fixture', 'triple', '--fake-ngx', '--fake-camera', '--frames', '600',
                                             '--fps-cap', '500', '--expect-proxy');
       Ini = @('[debug]', 'triple_diag=1'); Camera = $true;
       # The bootstrap's line comes before the swap chain is decided on, so it
       # says what happens if it is proxied (review finding B-7).
       LogMust = @(' INFO triple-diag: \[debug\] triple_diag=1 in triple-screen mode: if the bridge proxies the game''s swap chain, ',
           ' INFO triple-diag: on \(',
           ' INFO triple-diag: window 1 of 4: ', ' INFO triple-diag: frame 1 evaluate 1: feature 0x[0-9A-F]+; context [0-9A-F]+ immediate, on the game''s device; create ',
           ' INFO triple-diag: frame 300: [1-9][0-9]* DLSS evaluates; swap chain 1280x720$',
           ' INFO triple-diag: window 1 done after 300 frames', 'triple-screen diagnostics \(\[debug\] triple_diag=1\)');
       # Nothing is captured while the diagnostics run (review finding B-1).
       LogMustNot = @('fg: DLSS-G on', 'camera mode TRIPLE \(triple screen\) is not supported', ' capture: slot ',
           ' capture: first counted evaluate') }
)
if ($Scenario.Count) {
    $unknown = @($Scenario | Where-Object { $n = $_; -not ($scenarios | Where-Object { $_.Name -eq $n }) })
    if ($unknown.Count) { throw "unknown scenario(s): $($unknown -join ', ')" }
    $scenarios = @($scenarios | Where-Object { $Scenario -contains $_.Name })
}

function Format-Ms([double]$value) { $value.ToString('0.000', $invariant) }

# ReShade's dxgi.dll for the reshade scenarios: -ReShadeDll, else the one in
# the Assetto Corsa folder. Path is $null, with the reason, when there is none.
function Resolve-ReShadeDll([string]$Requested) {
    $path = $Requested
    if (-not $path) {
        $game = Find-AssettoCorsaDir
        if (-not $game) {
            return [pscustomobject]@{ Path = $null; Version = ''
                Reason = 'Assetto Corsa not found through Steam''s libraryfolders.vdf; pass -ReShadeDll' }
        }
        $path = Join-Path $game 'dxgi.dll'
    }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return [pscustomobject]@{ Path = $null; Version = ''; Reason = "no ReShade dxgi.dll at $path" }
    }
    $path = (Resolve-Path -LiteralPath $path).ProviderPath
    $vi = (Get-Item -LiteralPath $path).VersionInfo
    if (-not $vi.ProductName -or $vi.ProductName.Trim() -ne 'ReShade') {
        return [pscustomobject]@{ Path = $null; Version = ''
            Reason = "$path is not ReShade (version resource ProductName '$($vi.ProductName)')" }
    }
    return [pscustomobject]@{ Path = $path; Version = $vi.FileVersion; Reason = '' }
}

# The run folder of the reshade scenarios. Existing files are replaced, and
# nothing else in the folder is deleted.
function Initialize-ReShadeRunDir([string]$RunDir, [string]$TestAppDir, [string]$ReShadePath) {
    New-Item -ItemType Directory -Force -Path $RunDir | Out-Null
    foreach ($file in @('testapp.exe', 'ac-dlssg.dll', 'fake_nvngx.dll')) {
        Copy-Item -LiteralPath (Join-Path $TestAppDir $file) -Destination (Join-Path $RunDir $file) -Force
    }
    Copy-Item -Path (Join-Path $PSScriptRoot 'testapp\fixtures\*') -Destination $RunDir -Recurse -Force
    # The Streamline DLLs the build staged next to testapp.exe.
    $slDir = Join-Path $RunDir 'ac-dlssg\sl'
    New-Item -ItemType Directory -Force -Path $slDir | Out-Null
    Copy-Item -Path (Join-Path $TestAppDir 'ac-dlssg\sl\*.dll') -Destination $slDir -Force
    Copy-Item -LiteralPath $ReShadePath -Destination (Join-Path $RunDir 'dxgi.dll') -Force
    New-Item -ItemType Directory -Force -Path (Join-Path $RunDir 'reshade-cache') | Out-Null
}

# The run folder of the standalone scenarios: the bridge is dxgi.dll there.
# Existing files are replaced; an ac-dlssg.dll left from elsewhere is removed,
# because the bridge must only be reachable as dxgi.dll.
function Initialize-StandaloneRunDir([string]$RunDir, [string]$TestAppDir) {
    New-Item -ItemType Directory -Force -Path $RunDir | Out-Null
    foreach ($file in @('testapp.exe', 'fake_nvngx.dll')) {
        Copy-Item -LiteralPath (Join-Path $TestAppDir $file) -Destination (Join-Path $RunDir $file) -Force
    }
    Copy-Item -LiteralPath (Join-Path $TestAppDir 'ac-dlssg.dll') -Destination (Join-Path $RunDir 'dxgi.dll') -Force
    Remove-Item -LiteralPath (Join-Path $RunDir 'ac-dlssg.dll') -Force -ErrorAction SilentlyContinue
    Copy-Item -Path (Join-Path $PSScriptRoot 'testapp\fixtures\*') -Destination $RunDir -Recurse -Force
    $slDir = Join-Path $RunDir 'ac-dlssg\sl'
    New-Item -ItemType Directory -Force -Path $slDir | Out-Null
    Copy-Item -Path (Join-Path $TestAppDir 'ac-dlssg\sl\*.dll') -Destination $slDir -Force
}

# The ac-dlssg.ini of one scenario, written into <exe dir>\ac-dlssg before
# every run. DLSS-G is unsupported on a machine without it (an RTX 30 without
# the dlssg_for_sm86 spoof, which the test app never loads), and from M3 on
# the default then passes the chain through; so every scenario proxies
# anyway (proxy_without_fg=1) except those that test the default
# (DefaultFg). The standalone scenarios get dev-install.ps1's defaults too
# (log_level=debug). Ini holds the scenario's own extra lines.
function Write-BridgeIni([string]$ExeDir, $Scenario) {
    $lines = @("; ac-dlssg settings written by run-testapp.ps1 for the scenario $($Scenario.Name).", '[bridge]')
    if ($Scenario.Standalone) { $lines += @('enabled=1', 'start_with_fg=1', 'hotkey=ctrl+f10', 'log_level=debug') }
    if (-not $Scenario.DefaultFg) { $lines += 'proxy_without_fg=1' }
    if ($Scenario.Ini) { $lines += @($Scenario.Ini) }
    $dir = Join-Path $ExeDir 'ac-dlssg'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $dir 'ac-dlssg.ini'), (($lines + '') -join "`r`n"), $utf8NoBom)
}

# Bridge log checks of a standalone scenario on top of the test app's own.
function Test-StandaloneLog([string]$LogPath, [string]$RunDir) {
    $problems = New-Object System.Collections.Generic.List[string]
    if (-not (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
        $problems.Add('no bridge log')
        return $problems
    }
    $lines = @([System.IO.File]::ReadAllLines($LogPath))
    $bridge = [regex]::Escape((Join-Path $RunDir 'dxgi.dll'))
    if (-not @($lines | Where-Object { $_ -match "bridge module: $bridge$" }).Count) {
        $problems.Add('no "bridge module: ' + (Join-Path $RunDir 'dxgi.dll') + '" line')
    }
    if (@($lines | Where-Object { $_ -match '\] INFO mode: standalone: ' }).Count -ne 1) {
        $problems.Add('no single "mode: standalone" line')
    }
    $ini = [regex]::Escape((Join-Path $RunDir 'ac-dlssg\ac-dlssg.ini'))
    if (-not @($lines | Where-Object { $_ -match "config: $ini$" }).Count) {
        $problems.Add('the bridge did not read ac-dlssg\ac-dlssg.ini')
    }
    # M3 appends its keys after log_level.
    if (-not @($lines | Where-Object { $_ -match 'config: enabled=1 .* log_level=debug( |$)' }).Count) {
        $problems.Add('the config line does not show enabled=1 and log_level=debug')
    }
    return $problems
}

# Written before every run: ReShade saves its settings back on exit.
function Write-ReShadeIni([string]$RunDir) {
    $lines = @(
        '[ADDON]',
        '',
        '[GENERAL]',
        'EffectSearchPaths=',
        ('IntermediateCachePath=' + (Join-Path $RunDir 'reshade-cache')),
        'NoReloadOnInit=0',
        'TextureSearchPaths=',
        '',
        '[OVERLAY]',
        'TutorialProgress=4',
        '',
        '[PROXY]',
        'EnableProxyLibrary=1',
        'ProxyLibrary=ac-dlssg.dll',
        ''
    )
    [System.IO.File]::WriteAllText((Join-Path $RunDir 'ReShade.ini'), ($lines -join "`r`n"), $utf8NoBom)
}

# ReShade.log of a reshade scenario, in ReShade 6.8.0's wording. Problems fail
# the scenario; Evidence holds the relevant lines in log order, for printing.
function Test-ReShadeLog([string]$LogPath, [string]$RunDir, [int]$Resizes, [string[]]$Wrappers = @()) {
    $problems = New-Object System.Collections.Generic.List[string]
    $evidence = New-Object System.Collections.Generic.List[string]
    if (-not (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
        $problems.Add("no ReShade.log in $RunDir")
        return [pscustomobject]@{ Problems = $problems; Evidence = $evidence }
    }
    $lines = @([System.IO.File]::ReadAllLines($LogPath))
    $has = { param($pattern) @($lines | Where-Object { $_ -match $pattern }) }

    # ReShade resolves its DXGI exports from the ProxyLibrary, and leaves
    # System32's dxgi.dll alone ("Registering hooks for ...dxgi.dll", "> Skipped.").
    $bridge = [regex]::Escape((Join-Path $RunDir 'ac-dlssg.dll'))
    $exports = @(& $has "Installing export hooks for '")
    if (-not @($exports | Where-Object { $_ -match "Installing export hooks for '$bridge'" }).Count) {
        $problems.Add('no "Installing export hooks for ''...\ac-dlssg.dll''"')
    }
    foreach ($line in @($exports | Where-Object { $_ -notmatch "'$bridge'" })) {
        $problems.Add("export hooks for a module other than ac-dlssg.dll: $line")
    }
    foreach ($pattern in @('Failed to load ', 'Failed to create back buffer render targets', 'Skipping swap chain',
            '\| ERROR \|')) {
        foreach ($line in (& $has $pattern)) { $problems.Add("ReShade.log: $line") }
    }

    # The test app's D3D11CreateDevice resolves through ReShade, which wraps
    # the device; a swap chain created on an unwrapped device is skipped.
    $device = @(& $has 'Redirecting D3D11CreateDevice\(')
    if ($device.Count -ne 1) {
        $problems.Add("$($device.Count) ""Redirecting D3D11CreateDevice"" lines, expected the test app's one")
    }
    # ReShade must see the test app's chain and only that one. The bridge
    # creates its hidden D3D11 chain and its D3D12 chain on native factories,
    # and its D3D12 device inside ReShade's CreateSwapChainForHwnd, where
    # ReShade's D3D12CreateDevice hook passes the call through without a log line.
    $created = @(& $has 'Redirecting IDXGIFactory\d?::CreateSwapChain')
    if ($created.Count -ne 1) {
        $problems.Add("ReShade saw $($created.Count) swap chain creations, expected exactly the test app's one")
    }
    foreach ($line in (& $has 'Redirecting D3D12CreateDevice|Redirecting ID3D12')) {
        $problems.Add("ReShade intercepted the bridge's D3D12 objects: $line")
    }
    # One runtime; initialised at creation and again after every ResizeBuffers.
    $recreated = @(& $has 'Recreated runtime environment on runtime ')
    $resized = @(& $has 'Redirecting IDXGISwapChain\d?::ResizeBuffers')
    $runtimes = @($recreated | ForEach-Object {
            if ($_ -match 'on runtime ([0-9A-Fa-f]+)') { $Matches[1] } } | Sort-Object -Unique)
    if ($runtimes.Count -ne 1) {
        $problems.Add("$($runtimes.Count) runtimes in ""Recreated runtime environment"" lines, expected one")
    }
    if ($resized.Count -ne $Resizes) {
        $problems.Add("$($resized.Count) ResizeBuffers calls, expected $Resizes")
    }
    if ($recreated.Count -ne 1 + $Resizes) {
        $problems.Add("""Recreated runtime environment"" $($recreated.Count) times, expected $(1 + $Resizes) " +
            "(creation and $Resizes resizes)")
    }
    # The chain whose runtime ReShade re-created is the one the test app
    # holds: the "this" of ReShade's ResizeBuffers lines is the wrapper address
    # the test app printed ("ReShade's wrapper <address>").
    $held = @($Wrappers | Where-Object { $_ } | ForEach-Object { [Convert]::ToUInt64($_, 16) })
    if ($held.Count -ne $created.Count) {
        $problems.Add("the test app reported $($held.Count) ReShade wrappers for $($created.Count) swap chain creations")
    }
    foreach ($line in $resized) {
        if ($line -match 'this = ([0-9A-Fa-f]+)' -and $held -contains [Convert]::ToUInt64($Matches[1], 16)) { continue }
        $problems.Add("ResizeBuffers on a chain the test app does not hold: $line")
    }

    $dxgiHooks = "Registering hooks for '[^']*[\\/]dxgi\.dll'"
    $evidencePattern = "Initializing crosire's ReShade|Installing export hooks|$dxgiHooks|" +
        'Redirecting (D3D11CreateDevice\(|CreateDXGIFactory|IDXGIFactory|IDXGISwapChain|D3D12|ID3D12)|' +
        '\| (BufferCount|Flags)\s+\||d3d12|Running on |runtime environment on runtime |Skipping|Failed|\| ERROR \|'
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match $evidencePattern) { $evidence.Add($lines[$i]) }
        elseif ($i -gt 0 -and $lines[$i - 1] -match $dxgiHooks) { $evidence.Add($lines[$i]) }
    }
    return [pscustomobject]@{ Problems = $problems; Evidence = $evidence }
}

# The bridge's per-second statistics lines (d3d12_presenter.cpp), with the
# bridge GPU time d3d11 + d3d12 of each line that has both values.
function Get-BridgeStats([string]$logPath) {
    $lines = New-Object System.Collections.Generic.List[string]
    $sums = New-Object System.Collections.Generic.List[double]
    if (Test-Path -LiteralPath $logPath -PathType Leaf) {
        foreach ($line in [System.IO.File]::ReadAllLines($logPath)) {
            if ($line -notmatch ' stats: base_fps=') { continue }
            $lines.Add($line)
            if ($line -match 'bridge_gpu_ms d3d11=([0-9.]+) d3d12=([0-9.]+)') {
                $sums.Add([double]::Parse($Matches[1], $invariant) + [double]::Parse($Matches[2], $invariant))
            }
        }
    }
    $average = if ($sums.Count) { ($sums | Measure-Object -Average).Average } else { $null }
    $maximum = if ($sums.Count) { ($sums | Measure-Object -Maximum).Maximum } else { $null }
    [pscustomobject]@{ Lines = $lines; Samples = $sums.Count; Average = $average; Maximum = $maximum }
}

$tmpDir = Join-Path $BuildDir 'tmp'
New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null

# The NGX runtime in the test app starts about six nvngx_update.exe per run
# with inherited handles, and they live for many minutes. The test app keeps
# its own standard handles out of them; this keeps this script's out too
# (the test app inherits them and would pass them on), so that whoever reads
# this script's output is not held until the updaters exit. Add-Type's
# compiler files go to $tmpDir.
$savedTemp = $env:TEMP, $env:TMP
try {
    $env:TEMP = $tmpDir
    $env:TMP = $tmpDir
    Add-Type -Namespace AcdbRunTestApp -Name Native -MemberDefinition (
        '[DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int nStdHandle);' +
        '[DllImport("kernel32.dll")] public static extern bool SetHandleInformation(IntPtr h, uint mask, uint flags);')
    foreach ($std in @(-10, -11, -12)) {
        $h = [AcdbRunTestApp.Native]::GetStdHandle($std)
        if ($h -ne [IntPtr]::Zero -and $h -ne [IntPtr](-1)) { [void][AcdbRunTestApp.Native]::SetHandleInformation($h, 1, 0) }
    }
} catch {
    Write-Host "note: the standard handles stay inheritable ($($_.Exception.Message))"
} finally {
    $env:TEMP, $env:TMP = $savedTemp
}
$utf8NoBom = New-Object System.Text.UTF8Encoding $false
$results = New-Object System.Collections.Generic.List[object]
$reshade = $null
if (@($scenarios | Where-Object { $_.ReShade }).Count) {
    $reshade = Resolve-ReShadeDll $ReShadeDll
    if ($reshade.Path) {
        Write-Host "ReShade for the reshade scenarios: $($reshade.Path) (version $($reshade.Version))"
    } else {
        Write-Host "ReShade for the reshade scenarios: none ($($reshade.Reason)); they are skipped"
    }
}

foreach ($cfg in $Config) {
    $testAppDir = Join-Path $BuildDir "tools\testapp\$cfg"
    $reshadeDir = Join-Path $BuildDir "testapp-reshade\$cfg"
    $reshadeReady = $false
    $standaloneDir = Join-Path $BuildDir "testapp-standalone\$cfg"
    $standaloneReady = $false
    $logDir = Join-Path $BuildDir "testapp-logs\$cfg"
    New-Item -ItemType Directory -Force -Path $logDir | Out-Null

    foreach ($s in $scenarios) {
        $argList = @($s.Args)
        if (-not $Visible) { $argList += '--hidden' }
        $argText = $argList -join ' '
        $outFile = Join-Path $logDir "$($s.Name).out.txt"
        $keptLog = Join-Path $logDir "$($s.Name).bridge.log"
        $keptReShadeLog = Join-Path $logDir "$($s.Name).reshade.log"
        Remove-Item -LiteralPath $outFile, $keptLog, $keptReShadeLog -Force -ErrorAction SilentlyContinue

        $exeDir = if ($s.ReShade) { $reshadeDir } elseif ($s.Standalone) { $standaloneDir } else { $testAppDir }
        $exe = Join-Path $exeDir 'testapp.exe'
        $bridgeLog = Join-Path $exeDir 'ac-dlssg\logs\bridge.log'
        $reshadeLog = Join-Path $exeDir 'ReShade.log'

        if (-not (Test-Path -LiteralPath (Join-Path $testAppDir 'testapp.exe') -PathType Leaf)) {
            $results.Add([pscustomobject]@{ Config = $cfg; Scenario = $s.Name; Result = 'FAIL'; Seconds = 0.0;
                    BridgeMs = ''; Detail = "not built: $(Join-Path $testAppDir 'testapp.exe')"; Args = $argText })
            continue
        }
        if ($s.ReShade) {
            if (-not $reshade.Path) {
                $results.Add([pscustomobject]@{ Config = $cfg; Scenario = $s.Name; Result = 'SKIP'; Seconds = 0.0;
                        BridgeMs = ''; Detail = $reshade.Reason; Args = $argText })
                continue
            }
            if (-not $reshadeReady) {
                Initialize-ReShadeRunDir $reshadeDir $testAppDir $reshade.Path
                $reshadeReady = $true
            }
            Write-ReShadeIni $reshadeDir
            Remove-Item -LiteralPath $reshadeLog -Force -ErrorAction SilentlyContinue
        }
        if ($s.Standalone -and -not $standaloneReady) {
            Initialize-StandaloneRunDir $standaloneDir $testAppDir
            $standaloneReady = $true
        }
        # The camera section Local\AcDlssg.Camera.v1 is per logon session: a
        # running game (its bridge and its Lua app) would share it with the
        # test app, and each would read the other's camera. The panel's
        # sections likewise: the game's bridge would apply the fake panel's
        # requests.
        if ($s.Camera -or $s.Panel) {
            $game = @(Get-RunningGame)
            if ($game.Count) {
                $shared = if ($s.Panel) { 'panel sections Local\AcDlssg.Status.v1 and Local\AcDlssg.Control.v1' }
                    else { 'camera section Local\AcDlssg.Camera.v1' }
                $results.Add([pscustomobject]@{ Config = $cfg; Scenario = $s.Name; Result = 'SKIP'; Seconds = 0.0;
                        BridgeMs = ''; Args = $argText
                        Detail = "acs.exe is running (pid $(($game | ForEach-Object { $_.Id }) -join ', ')), and the " +
                            "$shared would be shared with it" })
                continue
            }
        }
        Write-BridgeIni $exeDir $s

        Write-Host "[$cfg] $($s.Name): testapp $argText$(if ($s.ReShade -or $s.Standalone) { " (in $exeDir)" })"
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $exe
        $psi.Arguments = $argText
        $psi.WorkingDirectory = $exeDir
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        $psi.EnvironmentVariables['TEMP'] = $tmpDir
        $psi.EnvironmentVariables['TMP'] = $tmpDir
        # ReShade reads RESHADE_BASE_PATH_OVERRIDE and friends; its base path
        # must be the run folder.
        foreach ($name in @($psi.EnvironmentVariables.Keys | Where-Object { $_ -like 'RESHADE_*' })) {
            $psi.EnvironmentVariables.Remove($name)
        }

        $watch = [System.Diagnostics.Stopwatch]::StartNew()
        $proc = [System.Diagnostics.Process]::Start($psi)
        # Read both streams asynchronously so that a full pipe cannot block the app.
        $stdout = $proc.StandardOutput.ReadToEndAsync()
        $stderr = $proc.StandardError.ReadToEndAsync()
        $timedOut = -not $proc.WaitForExit($TimeoutSeconds * 1000)
        if ($timedOut) {
            try { $proc.Kill() } catch { }
            $proc.WaitForExit()
        }
        $watch.Stop()
        # A child process that inherited the pipes (the NGX runtime starts
        # nvngx_update.exe) keeps them open after the test app exited; the
        # test app makes its handles non-inheritable, and this is the backstop.
        if ($stdout.Wait(30000) -and $stderr.Wait(5000)) {
            $output = $stdout.Result + $stderr.Result
        } else {
            $output = "run-testapp: the test app's output pipes were still open 30 s after it exited (a child " +
                "process holds them); its output is lost`r`n"
        }
        [System.IO.File]::WriteAllText($outFile, $output, $utf8NoBom)
        if (Test-Path -LiteralPath $bridgeLog -PathType Leaf) {
            Copy-Item -LiteralPath $bridgeLog -Destination $keptLog -Force
        }
        $stats = Get-BridgeStats $keptLog

        $lines = @($output -split "`r?`n" | Where-Object { $_ -ne '' })
        $summary = @($lines | Where-Object { $_ -match '^testapp: (PASS|FAIL)' } | Select-Object -Last 1)
        if ($timedOut) {
            $result = 'TIMEOUT'
            $detail = "killed after $TimeoutSeconds s"
        } elseif ($proc.ExitCode -eq 0) {
            $result = 'PASS'
            $detail = if ($summary.Count) { $summary[0] -replace '^testapp: ', '' } else { '' }
        } else {
            $result = 'FAIL'
            $detail = "exit $($proc.ExitCode): " + $(if ($summary.Count) { $summary[0] -replace '^testapp: ', '' }
                else { ($lines | Select-Object -Last 1) })
        }

        if ($s.ReShade) {
            if (Test-Path -LiteralPath $reshadeLog -PathType Leaf) {
                Copy-Item -LiteralPath $reshadeLog -Destination $keptReShadeLog -Force
            }
            $resizes = if ($s.Resizes) { [int]$s.Resizes } else { 0 }
            $wrapperLines = @($lines | Where-Object { $_ -match "ReShade's wrapper [0-9A-Fa-f]+ " })
            $wrappers = @($wrapperLines | ForEach-Object {
                    if ($_ -match "ReShade's wrapper ([0-9A-Fa-f]+) ") { $Matches[1] } })
            $check = Test-ReShadeLog $keptReShadeLog $exeDir $resizes $wrappers
            $wrapperLines | ForEach-Object { Write-Host "  $_" }
            Write-Host "  ReShade.log evidence:"
            $check.Evidence | ForEach-Object { Write-Host "    $_" }
            $bridgeReShade = @(if (Test-Path -LiteralPath $keptLog -PathType Leaf) {
                    [System.IO.File]::ReadAllLines($keptLog) | Where-Object { $_ -match ' ReShade: ' } })
            $bridgeReShade | ForEach-Object { Write-Host "  bridge.log: $_" }
            if ($check.Problems.Count) {
                $check.Problems | ForEach-Object { Write-Host "  PROBLEM: $_" }
                if ($result -eq 'PASS') { $result = 'FAIL' }
                $detail += "; " + ($check.Problems -join '; ')
            } elseif ($result -eq 'PASS') {
                $detail += "; ReShade.log: ProxyLibrary loaded, one runtime on the proxy chain"
            }
        }

        if ($s.Standalone) {
            $problems = @(Test-StandaloneLog $keptLog $exeDir)
            @($lines | Where-Object { $_ -match '^testapp: standalone: ' }) | ForEach-Object { Write-Host "  $_" }
            if ($problems.Count) {
                $problems | ForEach-Object { Write-Host "  PROBLEM: $_" }
                if ($result -eq 'PASS') { $result = 'FAIL' }
                $detail += "; " + ($problems -join '; ')
            } elseif ($result -eq 'PASS') {
                $detail += '; bridge loaded as dxgi.dll (mode: standalone)'
            }
        }

        if ($s.Camera -or $s.DefaultFg) {
            # The test app checks these lines itself; they are printed as evidence.
            $fgPattern = ' (NGX hook: |capture: first |camera: first |constants: |fg: first |fg: DLSS-G |' +
                'fg: frame without DLSS-G: |stats: base_fps=)|CreateSwapChainForHwnd: .*\(main window\)|' +
                'proxy swap chain (created|creation failed)'
            $evidence = @(if (Test-Path -LiteralPath $keptLog -PathType Leaf) {
                    [System.IO.File]::ReadAllLines($keptLog) | Where-Object { $_ -match $fgPattern } })
            Write-Host "  bridge.log M3 evidence ($($evidence.Count) lines):"
            $evidence | ForEach-Object { Write-Host "    $_" }
            @($lines | Where-Object { $_ -match '^testapp: (fake |note: fg)' }) | ForEach-Object { Write-Host "  $_" }
        }

        if ($s.Panel) {
            # The test app checks these itself; they are printed as evidence.
            @($lines | Where-Object { $_ -match '^testapp: (fake panel|note: panel)' }) | ForEach-Object { Write-Host "  $_" }
        }

        if ($s.LogMust -or $s.LogMustNot) {
            $logLines = @(if (Test-Path -LiteralPath $keptLog -PathType Leaf) { [System.IO.File]::ReadAllLines($keptLog) })
            $logProblems = @()
            foreach ($pattern in @($s.LogMust)) {
                $hit = @($logLines | Where-Object { $_ -match $pattern } | Select-Object -First 1)
                if ($hit.Count) { Write-Host "  bridge.log: $($hit[0])" } else { $logProblems += "no bridge.log line matches '$pattern'" }
            }
            foreach ($pattern in @($s.LogMustNot)) {
                $hit = @($logLines | Where-Object { $_ -match $pattern } | Select-Object -First 1)
                if ($hit.Count) { $logProblems += "bridge.log has '$($hit[0])'" }
            }
            if ($logProblems.Count) {
                $logProblems | ForEach-Object { Write-Host "  PROBLEM: $_" }
                if ($result -eq 'PASS') { $result = 'FAIL' }
                $detail += "; " + ($logProblems -join '; ')
            } elseif ($result -eq 'PASS') {
                $detail += "; bridge.log has the $(@($s.LogMust).Count) expected lines"
            }
        }

        if ($s.Budget) {
            # Success criterion 3: both frame copies together below the budget.
            Write-Host "  bridge statistics ($($stats.Lines.Count) lines):"
            $stats.Lines | ForEach-Object { Write-Host "    $_" }
            if ($stats.Samples -eq 0) {
                if ($result -eq 'PASS') { $result = 'FAIL' }
                $detail += "; no bridge_gpu_ms statistics, the $(Format-Ms $BudgetMs) ms budget is not checked"
            } else {
                $verdict = if ($stats.Average -le $BudgetMs) { 'within' } else { 'OVER' }
                Write-Host ("  bridge GPU time d3d11+d3d12: average {0} ms, maximum {1} ms over {2} lines: {3} the {4} ms budget" -f
                    (Format-Ms $stats.Average), (Format-Ms $stats.Maximum), $stats.Samples, $verdict, (Format-Ms $BudgetMs))
                if ($stats.Average -gt $BudgetMs) {
                    if ($result -eq 'PASS') { $result = 'FAIL' }
                    $detail += "; bridge GPU time $(Format-Ms $stats.Average) ms exceeds the $(Format-Ms $BudgetMs) ms budget"
                }
            }
        }

        if ($result -ne 'PASS') {
            Write-Host "---- output of $($s.Name) ($cfg) ----"
            $lines | ForEach-Object { Write-Host "  $_" }
            Write-Host '----'
        }
        $results.Add([pscustomobject]@{ Config = $cfg; Scenario = $s.Name; Result = $result;
                Seconds = $watch.Elapsed.TotalSeconds.ToString('0.0', $invariant);
                BridgeMs = $(if ($stats.Samples) { Format-Ms $stats.Average } else { '' }); Detail = $detail;
                Args = $argText })
    }
}

Write-Host ''
Write-Host ('{0,-8} {1,-27} {2,-7} {3,7} {4,9}  {5}' -f 'Config', 'Scenario', 'Result', 'Time', 'Bridge ms', 'Detail')
Write-Host ('{0,-8} {1,-27} {2,-7} {3,7} {4,9}  {5}' -f '------', '--------', '------', '----', '---------', '------')
foreach ($r in $results) {
    Write-Host ('{0,-8} {1,-27} {2,-7} {3,6}s {4,9}  {5}' -f $r.Config, $r.Scenario, $r.Result, $r.Seconds, $r.BridgeMs,
        $r.Detail)
}
$skipped = @($results | Where-Object { $_.Result -eq 'SKIP' }).Count
$failures = @($results | Where-Object { $_.Result -ne 'PASS' -and $_.Result -ne 'SKIP' }).Count
# The D3D runtime's per-executable shader cache lands in %LOCALAPPDATA%;
# nothing of the test runs may stay outside the work tree.
# Through a pipe: this script's own standard handles are not inheritable.
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'clean-shader-cache.ps1') 2>&1 |
    ForEach-Object { Write-Host "$_" }
Write-Host ''
Write-Host ("Bridge ms: average bridge_gpu_ms d3d11 + d3d12 from the bridge's stats lines; the default scenario " +
    "fails above $(Format-Ms $BudgetMs) ms (spec 2, criterion 3).")
Write-Host ("run-testapp: $($results.Count - $failures - $skipped) passed, $failures failed, $skipped skipped " +
    "(logs in $(Join-Path $BuildDir 'testapp-logs'))")
exit $failures
