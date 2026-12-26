#include "bootstrap.h"

#include <dxgi1_6.h>
#include <wrl/client.h>

#include <atomic>
#include <cstdio>
#include <mutex>
#include <optional>
#include <string>
#include <vector>

#include "adapter_caps.h"
#include "camera_channel.h"
#include "gpu_info.h"
#include "internal_call.h"
#include "log.h"
#include "mfg_loader.h"
#include "module_version.h"
#include "nvpresent.h"
#include "spoof_loader.h"
#include "panel_control.h"
#include "panel_status.h"
#include "smooth_motion.h"
#include "streamline_runtime.h"
#include "system_dxgi.h"
#include "triple_diag.h"

using Microsoft::WRL::ComPtr;

namespace acdb {
namespace {

std::atomic<HMODULE> g_module{nullptr};
std::once_flag g_once;
BootstrapState g_state;  // written once inside g_once, read-only afterwards

std::string ToUtf8(const std::wstring& w) {
    if (w.empty()) return {};
    const int n = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
    if (n <= 0) return {};
    std::string s(static_cast<size_t>(n), '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), s.data(), n, nullptr, nullptr);
    return s;
}

std::wstring ModuleFileName(HMODULE module) {
    std::wstring buf(MAX_PATH, L'\0');
    for (;;) {
        const DWORD n = GetModuleFileNameW(module, buf.data(), static_cast<DWORD>(buf.size()));
        if (n == 0) return {};
        if (n < buf.size()) {
            buf.resize(n);
            return buf;
        }
        if (buf.size() >= 32768) return {};
        buf.resize(buf.size() * 2);  // truncated: GetModuleFileNameW returns the buffer size
    }
}

std::wstring ParentDir(const std::wstring& path) {
    const size_t sep = path.find_last_of(L"\\/");
    return sep == std::wstring::npos ? std::wstring() : path.substr(0, sep);
}

bool FileExists(const std::wstring& path) {
    const DWORD attrs = GetFileAttributesW(path.c_str());
    return attrs != INVALID_FILE_ATTRIBUTES && !(attrs & FILE_ATTRIBUTE_DIRECTORY);
}

// GetVersionEx reports what the exe manifest allows; RtlGetVersion does not.
std::string WindowsBuild() {
    using RtlGetVersionFn = LONG(WINAPI*)(RTL_OSVERSIONINFOW*);
    RTL_OSVERSIONINFOW vi{};
    vi.dwOSVersionInfoSize = sizeof(vi);
    const HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
    const auto rtlGetVersion =
        ntdll ? reinterpret_cast<RtlGetVersionFn>(GetProcAddress(ntdll, "RtlGetVersion")) : nullptr;
    if (!rtlGetVersion || rtlGetVersion(&vi) != 0) return "unknown";

    DWORD ubr = 0;
    DWORD size = sizeof(ubr);
    const bool haveUbr = RegGetValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion", L"UBR",
                                      RRF_RT_REG_DWORD, nullptr, &ubr, &size) == ERROR_SUCCESS;
    char buf[64];
    if (haveUbr) {
        std::snprintf(buf, sizeof(buf), "%lu.%lu.%lu.%lu", vi.dwMajorVersion, vi.dwMinorVersion, vi.dwBuildNumber, ubr);
    } else {
        std::snprintf(buf, sizeof(buf), "%lu.%lu.%lu", vi.dwMajorVersion, vi.dwMinorVersion, vi.dwBuildNumber);
    }
    return buf;
}

const char* LevelName(LogLevel level) {
    switch (level) {
        case LogLevel::Error: return "error";
        case LogLevel::Warn: return "warn";
        case LogLevel::Info: return "info";
        case LogLevel::Debug: return "debug";
    }
    return "?";
}

std::string Opt(const std::optional<long long>& v) { return v ? std::to_string(*v) : std::string("unset"); }

bool SamePathNoCase(const std::wstring& a, const std::wstring& b) {
    return !a.empty() && CompareStringOrdinal(a.c_str(), static_cast<int>(a.size()), b.c_str(),
                                              static_cast<int>(b.size()), TRUE) == CSTR_EQUAL;
}

std::string Drs(const DrsValue& v) {
    if (!v.found) return "unset";
    char buf[16];
    std::snprintf(buf, sizeof(buf), "%lu", static_cast<unsigned long>(v.value));
    return buf;
}

void LogDriverProfile(const DriverProfileReport& r, const std::vector<DriverProfileNote>& notes) {
    if (!r.nvapi_ok) {
        LOGI("driver profile: not read: %s", r.error.c_str());
    } else {
        const std::string profile =
            r.app_profile.empty()
                ? std::string("(none)")
                : "\"" + ToUtf8(r.app_profile) + "\"" +
                      (r.app_profile_predefined
                           ? (IsForeignPredefinedProfile(r.app_profile, true) ? " (another game's predefined profile)"
                                                                               : " (predefined by NVIDIA)")
                           : " (user-defined)");
        LOGI("driver profile: app profile %s; 0x%08X (DLSS-G override mode) app=%s global=%s; 0x%08X (Streamline "
             "override) app=%s global=%s; 0x%08X (DLSS-FG override) app=%s global=%s; 0x%08X (Smooth Motion - "
             "Enabled APIs) app=%s global=%s",
             profile.c_str(), kDrsNgxDlssgMode, Drs(r.dlssg_mode_app).c_str(), Drs(r.dlssg_mode_base).c_str(),
             kDrsSlDlssOverride, Drs(r.sl_override_app).c_str(), Drs(r.sl_override_base).c_str(),
             kDrsNgxDlssFgOverride, Drs(r.fg_override_app).c_str(), Drs(r.fg_override_base).c_str(),
             kDrsSmoothMotionApis, Drs(r.smooth_motion_apis_app).c_str(), Drs(r.smooth_motion_apis_base).c_str());
    }
    for (const DriverProfileNote& n : notes) {
        if (n.kind == DriverNoteKind::Warning) {
            LOGW("driver profile: %s", n.text.c_str());
        } else {
            LOGI("driver profile: %s", n.text.c_str());
        }
    }
    // Diagnostics (GitHub issue 10): every setting of the game's profile and
    // the global profile's non-default ones, to see whether the driver
    // attaches its own frame generation to the game.
    if (!r.nvapi_ok && r.app_settings.empty() && r.base_settings.empty()) return;
    if (!r.settings_error.empty()) LOGI("diag: driver profile settings not listed fully: %s", r.settings_error.c_str());
    LOGI("diag: driver profile: %zu settings in the app profile, %zu non-default ones in the global profile",
         r.app_settings.size(), r.base_settings.size());
    for (const DrsSetting& s : r.app_settings) LOGI("diag:   app %s", DrsSettingText(s).c_str());
    for (const DrsSetting& s : r.base_settings) LOGI("diag:   global %s", DrsSettingText(s).c_str());
}

// Every adapter, in DXGI's order, for PredictRenderAdapter.
std::vector<AdapterId> LogAdapters() {
    std::vector<AdapterId> list;
    const SystemDxgi& sys = GetSystemDxgi();
    if (!sys.CreateDXGIFactory1) {
        LOGW("adapters: System32 dxgi.dll or its CreateDXGIFactory1 is not available");
        return list;
    }
    InternalCallScope internal;
    ComPtr<IDXGIFactory1> factory;
    const HRESULT hr =
        sys.CreateDXGIFactory1(__uuidof(IDXGIFactory1), reinterpret_cast<void**>(factory.GetAddressOf()));
    if (FAILED(hr) || !factory) {
        LOGW("adapters: CreateDXGIFactory1 failed (0x%08lX)", static_cast<unsigned long>(hr));
        return list;
    }
    UINT i = 0;
    for (; i < 64; ++i) {
        ComPtr<IDXGIAdapter1> adapter;
        const HRESULT ehr = factory->EnumAdapters1(i, &adapter);
        if (ehr == DXGI_ERROR_NOT_FOUND) break;
        if (FAILED(ehr) || !adapter) {
            LOGW("adapter %u: EnumAdapters1 failed (0x%08lX)", i, static_cast<unsigned long>(ehr));
            break;
        }
        DXGI_ADAPTER_DESC1 d{};
        if (FAILED(adapter->GetDesc1(&d))) {
            LOGW("adapter %u: GetDesc1 failed", i);
            continue;
        }
        list.push_back({d.VendorId, d.DeviceId, (d.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) != 0, ToUtf8(d.Description)});
        LARGE_INTEGER umd{};
        const bool haveUmd = SUCCEEDED(adapter->CheckInterfaceSupport(__uuidof(IDXGIDevice), &umd));
        const std::string driver = haveUmd ? DriverVersionText(d.VendorId, umd.QuadPart) : std::string("unknown");
        LOGI("adapter %u: %s, vendor 0x%04X device 0x%04X subsys 0x%08X rev %u, LUID %08lX:%08lX, %s%s%s, "
             "%llu MB dedicated, driver %s",
             i, ToUtf8(d.Description).c_str(), d.VendorId, d.DeviceId, d.SubSysId, d.Revision,
             static_cast<unsigned long>(d.AdapterLuid.HighPart), static_cast<unsigned long>(d.AdapterLuid.LowPart),
             ArchName(ArchFromIds(d.VendorId, d.DeviceId)),
             SpoofGpuLogTag(SpoofGpuOf(d.VendorId, d.DeviceId, ToUtf8(d.Description))),
             (d.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) ? ", software" : "",
             static_cast<unsigned long long>(d.DedicatedVideoMemory / (1024 * 1024)), driver.c_str());
        // Hybrid (Optimus) diagnostics, for the log only: decisions use the
        // LUID of CSP's device, never an adapter's position or its outputs.
        UINT outputs = 0;
        for (ComPtr<IDXGIOutput> o; outputs < 64 && SUCCEEDED(adapter->EnumOutputs(outputs, &o)); o.Reset()) ++outputs;
        LOGI("adapter %u D3DKMT: %s", i, AdapterKmtText(QueryAdapterKmt(d.AdapterLuid), outputs).c_str());
        if (d.VendorId == 0x10DE && haveUmd) {
            for (const std::string& w : NvidiaDriverWarnings(NvidiaDriverVersion(umd.QuadPart)))
                LOGW("adapter %u: %s", i, w.c_str());
        }
    }
    if (i == 0) LOGW("adapters: none found");
    return list;
}

void LogCompatInputs(const CompatInputs& c) {
    LOGI("compat: dxgi_tweaks.ini OLD_SWAPCHAIN=%s EXCLUSIVE_FULLSCREEN=%s ALLOW_STRETCHING=%s [HDR] ENABLED=%s",
         Opt(c.old_swapchain).c_str(), Opt(c.exclusive_fullscreen).c_str(), Opt(c.allow_stretching).c_str(),
         Opt(c.hdr_enabled).c_str());
    LOGI("compat: graphics_adjustments.ini [FSR] ACTIVE=%s OLD_IMPLEMENTATION=%s", Opt(c.fsr_active).c_str(),
         Opt(c.fsr_old_implementation).c_str());
    // Review finding B-6: CSP's DLSS needs Extra FX, and in triple-screen
    // mode its "Allow in triple" too.
    LOGI("compat: extra_fx.ini [BASIC] ENABLED=%s ALLOW_IN_TRIPLE=%s (CSP's DLSS needs Extra FX on, and in "
         "triple-screen mode ALLOW_IN_TRIPLE=1)",
         Opt(c.extra_fx_enabled).c_str(), Opt(c.extra_fx_allow_in_triple).c_str());
    LOGI("compat: video.ini AASAMPLES=%s WIDTH=%s HEIGHT=%s [CAMERA] MODE=%s", Opt(c.aasamples).c_str(),
         Opt(c.video_width).c_str(), Opt(c.video_height).c_str(),
         c.camera_mode ? c.camera_mode->c_str() : "unset");
    LOGI("compat: HAGS registry fallback (HwSchMode) %s, used only when D3DKMT cannot answer for the render "
         "adapter; DLSS 5 Bridge %s, renodx-dlss5.addon64 %s",
         c.hags_on ? "on" : "off", c.dlss5_bridge_loaded ? (c.dlss5_bridge_file + " loaded").c_str() : "not loaded",
         c.renodx_dlss5_loaded ? "loaded" : "not loaded");
}

// Spec 6.9: the panel's sections exist even when the bridge is disabled, so
// that the window can say why it does nothing.
void SetUpPanel(const BootstrapState& s) {
    PanelStatusChannel& status = PanelStatusChannel::Get();
    std::string err;
    if (!status.Create(&err)) {
        LOGW("panel: %s; the in-game panel gets no status", err.c_str());
        return;
    }
    if (!status.Owned()) {
        LOGI("panel: %s belongs to the bridge of process %u; this process publishes no status and reads no panel "
             "request",
             ToUtf8(status.SectionName()).c_str(), status.ForeignOwner());
        return;
    }
    PanelControlChannel& control = PanelControlChannel::Get();
    if (!control.Create(&err)) LOGW("panel: %s; panel requests are not read", err.c_str());
    const Config& c = s.config;
    const std::string hotkey = HotkeyText(c.hotkey);
    const std::string reason = s.possible ? std::string("waiting for the game's swap chain") : s.reason;
    status.Update([&](StatusLayout& st) {
        st.bridgeState = s.possible ? kPanelNotLoaded : kPanelPassThrough;
        st.mode = s.mode == BridgeMode::Standalone ? kPanelModeStandalone : kPanelModeReShade;
        st.fgUserOn = c.start_with_fg ? 1u : 0u;
        st.startWithFg = c.start_with_fg ? 1u : 0u;
        st.cameraFlipHandedness = c.camera_flip_handedness ? 1u : 0u;
        st.cameraNegateSide = c.camera_negate_side ? 1u : 0u;
        st.spoofLoaded = s.spoof_panel;
        st.rtx40 = s.predicted_rtx40 ? 1u : 0u;
        st.mfgUnlockerLoaded = s.mfg_loaded ? 1u : 0u;
        st.driverWarning = DriverNotesPanelCode(s.driver_notes);
        CopyText(st.warning, DriverNotesPanelText(s.driver_notes));
        CopyText(st.hotkey, hotkey);
        CopyText(st.reason, reason);
        CopyText(st.stateReason, reason);
    });
    LOGI("panel: status section %s and control section %s ready", ToUtf8(status.SectionName()).c_str(),
         ToUtf8(control.SectionName()).c_str());
}

void Run(BootstrapState* s) {
    const std::wstring exe = ModuleFileName(nullptr);
    s->game_dir = ParentDir(exe);
    s->data_dir = s->game_dir.empty() ? std::wstring(L"ac-dlssg") : s->game_dir + L"\\ac-dlssg";

    const std::wstring iniPath = s->data_dir + L"\\ac-dlssg.ini";
    s->config_path = iniPath;
    const bool iniFound = FileExists(iniPath);
    s->config = LoadConfig(iniPath);

    // The previous run's log survives one relaunch, so a crash or freeze can
    // still be analysed after the game was started again.
    const std::wstring logPath = s->data_dir + L"\\logs\\bridge.log";
    const std::wstring prevLogPath = s->data_dir + L"\\logs\\bridge.prev.log";
    const bool keptPrevious = MoveFileExW(logPath.c_str(), prevLogPath.c_str(), MOVEFILE_REPLACE_EXISTING) != FALSE;
    LogOpen(logPath, s->config.log_level);

    LOGI("%s", BannerLine().c_str());
    LOGI("host: %s (pid %lu)", ToUtf8(exe).c_str(), GetCurrentProcessId());
    const HMODULE bridge = g_module.load();
    const std::wstring bridgePath = bridge ? ModuleFileName(bridge) : std::wstring();
    s->mode = BridgeModeFromPath(bridgePath);
    LOGI("bridge module: %s", bridge ? ToUtf8(bridgePath).c_str() : "(not set)");
    if (s->mode == BridgeMode::Standalone) {
        LOGI("mode: standalone: the bridge is the process's dxgi.dll and forwards to System32\\dxgi.dll");
    } else {
        const size_t sep = bridgePath.find_last_of(L"\\/");
        LOGI("mode: proxy: the bridge is loaded as %s, not as dxgi.dll (ReShade's [PROXY] ProxyLibrary)",
             ToUtf8(sep == std::wstring::npos ? bridgePath : bridgePath.substr(sep + 1)).c_str());
    }
    LOGI("Windows %s", WindowsBuild().c_str());
    LOGI("smooth motion: %s at bridge init", NvPresentLoadedText().c_str());
    if (const HMODULE version = GetModuleHandleW(L"version.dll"))
        LOGI("version.dll loaded from %s, version %s", ToUtf8(ModuleFileName(version)).c_str(),
             ModuleVersionText(version).c_str());
    // By full path: System32's dxgi.dll is loaded as well. In standalone mode
    // the game folder's dxgi.dll is this bridge. CSP is dwrite.dll.
    const HMODULE gameDxgi = s->game_dir.empty() ? nullptr : GetModuleHandleW((s->game_dir + L"\\dxgi.dll").c_str());
    LOGI("%s", GameFolderDxgiLine(gameDxgi != nullptr, gameDxgi != nullptr && gameDxgi == bridge,
                                  gameDxgi ? ToUtf8(ModuleFileName(gameDxgi)) : std::string(),
                                  gameDxgi ? ModuleVersionText(gameDxgi) : std::string())
                   .c_str());
    const HMODULE csp = s->game_dir.empty() ? nullptr : GetModuleHandleW((s->game_dir + L"\\dwrite.dll").c_str());
    if (csp) {
        LOGI("CSP: %s, version %s", ToUtf8(ModuleFileName(csp)).c_str(), ModuleVersionText(csp).c_str());
    } else {
        LOGI("CSP: dwrite.dll is not loaded from the game folder");
    }
    LOGI("data dir: %s", ToUtf8(s->data_dir).c_str());
    if (keptPrevious) LOGI("the previous log was kept as %s", ToUtf8(prevLogPath).c_str());

    const Config& c = s->config;
    LOGI("config: %s%s", ToUtf8(iniPath).c_str(), iniFound ? "" : " (not found, using defaults)");
    LOGI("config: enabled=%d start_with_fg=%d hotkey=%s%s%svk 0x%02X max_frame_latency=%u log_level=%s",
         c.enabled ? 1 : 0, c.start_with_fg ? 1 : 0, c.hotkey.ctrl ? "ctrl+" : "", c.hotkey.shift ? "shift+" : "",
         c.hotkey.alt ? "alt+" : "", c.hotkey.vk, c.max_frame_latency, LevelName(c.log_level));
    LOGI("config: camera_flip_handedness=%d camera_negate_side=%d proxy_without_fg=%d tag_without_fg=%d "
         "fg_vram_headroom_mib=%s spoof_load_any=%d fg_multiplier=%u mfg_unlocker=%d",
         c.camera_flip_handedness ? 1 : 0, c.camera_negate_side ? 1 : 0, c.proxy_without_fg ? 1 : 0,
         c.tag_without_fg ? 1 : 0,
         c.fg_vram_headroom_auto ? "auto" : std::to_string(c.fg_vram_headroom_mib).c_str(),
         c.spoof_load_any ? 1 : 0, c.fg_multiplier, c.mfg_unlocker ? 1 : 0);
    LOGI("config: [debug] triple_diag=%d [experimental] triple_fg=%d", c.triple_diag ? 1 : 0,
         c.triple_angled ? 2 : c.triple_fg ? 1 : 0);
    for (const auto& w : c.warnings) LOGW("config: %s", w.c_str());

    const PredictedAdapter renderAdapter = PredictRenderAdapter(LogAdapters());
    const GpuArch renderArch =
        renderAdapter.known ? ArchFromIds(renderAdapter.vendor, renderAdapter.device) : GpuArch::Unknown;
    s->predicted_rtx40 = renderArch == GpuArch::Ada;

    s->docs_ac_dir = DocumentsAcDir();
    LOGI("game dir: %s", ToUtf8(s->game_dir).c_str());
    LOGI("documents dir: %s", s->docs_ac_dir.empty() ? "(not found)" : ToUtf8(s->docs_ac_dir).c_str());
    s->compat = ReadCompatInputs(s->game_dir, s->docs_ac_dir);
    s->compat.triple_diag = c.triple_diag;
    s->compat.triple_fg = c.triple_fg;
    LogCompatInputs(s->compat);
    if (c.triple_fg) {
        if (c.triple_diag) {
            LOGI("triple-fg: [experimental] triple_fg=1, but [debug] triple_diag=1 wins: frame generation stays off "
                 "while the diagnostics run");
        } else if (TripleFgActive(c.triple_fg, c.triple_diag, s->compat.camera_mode)) {
            LOGI("triple-fg: [experimental] triple_fg=1 in triple-screen mode: if the bridge proxies the game's swap "
                 "chain, frame generation runs in the single view and in the triple view of flat, symmetric "
                 "screens (experimental)");
        } else {
            LOGI("triple-fg: [experimental] triple_fg=1, but video.ini [CAMERA] MODE is %s, not TRIPLE: nothing to do",
                 s->compat.camera_mode ? s->compat.camera_mode->c_str() : "unset");
        }
    }
    if (c.triple_diag) {
        if (TripleDiagActive(c.triple_diag, s->compat.camera_mode)) {
            // Before the swap chain is decided on (review finding B-7): the
            // presenter's "triple-diag: on" says that it was proxied.
            LOGI("triple-diag: [debug] triple_diag=1 in triple-screen mode: if the bridge proxies the game's swap "
                 "chain, it keeps frame generation off and logs CSP's DLSS evaluates (\"triple-diag: on\" below)");
        } else {
            LOGI("triple-diag: [debug] triple_diag=1, but video.ini [CAMERA] MODE is %s, not TRIPLE: nothing to log",
                 s->compat.camera_mode ? s->compat.camera_mode->c_str() : "unset");
        }
    }
    // In VR the bridge starts nothing (Streamline, MFG-Unlocker, the camera
    // section), as when it is disabled.
    const BridgeStart plan = PlanBridgeStart(c.enabled, s->compat);
    if (plan.vr) LOGI("bridge: stays off for this session: %s", plan.reason.c_str());

    // Spoof: dlssg_for_sm86's version.dll next to acs.exe (spec 10). On
    // Windows 11 25H2 the process can bind VERSION.dll to System32 before
    // acs.exe's own import; then the pinned spoof is loaded here, before slInit.
    // A game-folder version.dll is identified first (issue 2): the pinned
    // spoof by its hash, a copy of MFG-Unlocker by its export, else unknown.
    {
        SpoofInputs si;
        si.allow_any = s->config.spoof_load_any;
        const std::wstring gameFile = s->game_dir + L"\\version.dll";
        if (const HMODULE version = GetModuleHandleW(L"version.dll")) {
            si.version_loaded = true;
            si.loaded_path = ModuleFileName(version);
            si.loaded_from_game_dir = SamePathNoCase(ParentDir(si.loaded_path), s->game_dir);
            if (si.loaded_from_game_dir) {
                si.loaded_is_mfg = GetProcAddress(version, kMfgQueryExport) != nullptr;
                std::string hashErr;
                if (!Sha256File(si.loaded_path, &si.loaded_sha256, &hashErr))
                    LOGW("spoof: could not hash %s: %s", ToUtf8(si.loaded_path).c_str(), hashErr.c_str());
            }
        }
        si.game_file_exists = GetFileAttributesW(gameFile.c_str()) != INVALID_FILE_ATTRIBUTES;
        if (si.game_file_exists && !si.loaded_from_game_dir) {
            std::string hashErr;
            if (!Sha256File(gameFile, &si.game_file_sha256, &hashErr))
                LOGW("spoof: could not hash %s: %s", ToUtf8(gameFile).c_str(), hashErr.c_str());
            std::string probeErr;
            si.game_file_is_mfg = FileExportsName(gameFile, kMfgQueryExport, &probeErr);
            if (!probeErr.empty())
                LOGW("spoof: could not read the exports of %s: %s", ToUtf8(gameFile).c_str(), probeErr.c_str());
        }
        const SpoofDecision d = DecideSpoof(si);
        switch (d.action) {
            case SpoofAction::AlreadyLoaded:
                s->spoof_loaded = true;
                s->spoof_panel = SpoofPanelCode(d);
                LOGI("spoof: %s", d.reason.c_str());
                break;
            case SpoofAction::NotPresent:
            case SpoofAction::NotTheSpoof:
                LOGI("spoof: %s", d.reason.c_str());
                break;
            case SpoofAction::Refused:
                LOGW("spoof: %s", d.reason.c_str());
                break;
            case SpoofAction::LoadExplicitly:
                if (!plan.start) {
                    LOGI("spoof: %s; not done: %s", d.reason.c_str(), plan.reason.c_str());
                    break;
                }
                LOGI("spoof: %s", d.reason.c_str());
                std::string loadErr;
                if (LoadSpoofModule(gameFile, &loadErr)) {
                    s->spoof_loaded = true;
                    s->spoof_panel = SpoofPanelCode(d);
                    LOGI("spoof: loaded %s explicitly", ToUtf8(gameFile).c_str());
                } else {
                    LOGW("spoof: loading %s failed: %s", ToUtf8(gameFile).c_str(), loadErr.c_str());
                }
                break;
        }
    }

    // MFG-Unlocker on an RTX 40: the pinned copy the installer put into
    // data_dir\mfg, by full path, before NVAPI and Streamline's interposer
    // are loaded, so that it sees sl.dlss_g and nvngx_dlssg arrive. Never in VR.
    if (plan.vr) {
        LOGI("mfg-unlocker: not loaded: %s", plan.reason.c_str());
    } else {
        MfgInputs mi;
        mi.enabled = c.enabled;
        mi.configured = c.mfg_unlocker;
        const std::wstring mfgPath = MfgPath(s->data_dir);
        mi.file_exists = FileExists(mfgPath);
        if (mi.file_exists) {
            std::string hashErr;
            if (!Sha256File(mfgPath, &mi.file_sha256, &hashErr))
                LOGW("mfg-unlocker: could not hash %s: %s", ToUtf8(mfgPath).c_str(), hashErr.c_str());
        }
        mi.render_adapter_known = renderAdapter.known;
        mi.render_arch = renderArch;
        mi.render_adapter = renderAdapter.name;
        mi.spoof_loaded = s->spoof_loaded;
        mi.spoof_unidentified = s->spoof_panel == kPanelSpoofUnidentified;
        mi.other_copy_loaded = FindLoadedMfgCopy(&mi.other_copy_path);
        const MfgDecision d = DecideMfg(mi);
        switch (d.action) {
            case MfgAction::NotInstalled:
                LOGI("mfg-unlocker: %s", d.reason.c_str());
                break;
            case MfgAction::Skip:
                if (d.warn) {
                    LOGW("mfg-unlocker: %s", d.reason.c_str());
                } else {
                    LOGI("mfg-unlocker: %s", d.reason.c_str());
                }
                break;
            case MfgAction::AlreadyLoaded:
                s->mfg_loaded = true;
                LOGI("mfg-unlocker: %s", d.reason.c_str());
                break;
            case MfgAction::Load: {
                LOGI("mfg-unlocker: %s", d.reason.c_str());
                double ms = 0;
                std::string loadErr;
                if (const HMODULE m = LoadMfgModule(mfgPath, &ms, &loadErr)) {
                    s->mfg_loaded = true;
                    LOGI("mfg-unlocker: %s",
                         MfgLoadedLine(ToUtf8(mfgPath), ms, ModuleVersionText(m),
                                       GetProcAddress(m, kMfgQueryExport) != nullptr)
                             .c_str());
                } else {
                    LOGW("mfg-unlocker: loading %s failed after %.0f ms: %s; frame generation stays at 2X",
                         ToUtf8(mfgPath).c_str(), ms, loadErr.c_str());
                }
                break;
            }
        }
    }

    // Driver profile before any D3D device exists (spec 6.8). Another DLSS-G
    // than ac-dlssg\sl's is a problem only for the add-ons tied to it.
    s->driver_profile = ReadDriverProfile(exe);
    DriverProfileContext dpc;
    const bool spoofGpu = renderAdapter.known &&
                          SpoofGpuOf(renderAdapter.vendor, renderAdapter.device, renderAdapter.name) != SpoofGpu::None;
    if (s->spoof_loaded || spoofGpu) {
        dpc.pinned_dlssg_user = "dlssg_for_sm86";
    } else if (s->mfg_loaded) {
        dpc.pinned_dlssg_user = "MFG-Unlocker";
    }
    s->driver_notes = DriverProfileNotes(s->driver_profile, dpc);
    LogDriverProfile(s->driver_profile, s->driver_notes);
    // What the Smooth Motion reason says (compat rule 0, review finding B-10).
    s->compat.sm_profile = ToUtf8(s->driver_profile.app_profile);
    s->compat.sm_profile_foreign =
        IsForeignPredefinedProfile(s->driver_profile.app_profile, s->driver_profile.app_profile_predefined);
    s->compat.sm_dx11_excluded = SmoothMotionDx11Excluded(s->driver_profile);

    // Streamline is loaded only for an enabled bridge outside VR: disabled
    // means the game runs as without the mod.
    if (plan.start) {
        // Spec 6.6: the camera section exists before CSP's Lua app opens it.
        std::string camErr;
        if (CameraChannel::Get().Create(&camErr)) {
            LOGI("camera: section %s created", ToUtf8(CameraChannel::Get().SectionName()).c_str());
        } else {
            LOGW("camera: %s; DLSS-G gets no camera", camErr.c_str());
        }
        const std::wstring slDir = s->data_dir + L"\\sl";
        s->streamline_ok = StreamlineRuntime::Get().Init(slDir, s->data_dir + L"\\logs", &s->streamline_error);
        if (s->streamline_ok) {
            LOGI("Streamline: initialised from %s", ToUtf8(slDir).c_str());
        } else {
            LOGW("Streamline: not available: %s", s->streamline_error.c_str());
        }
    } else {
        s->streamline_error = plan.vr ? "not loaded: VR" : "not loaded: the bridge is disabled";
        LOGI("Streamline: %s", s->streamline_error.c_str());
    }

    s->possible = plan.start && s->streamline_ok;
    if (!plan.start) {
        s->reason = plan.reason;
    } else if (!s->streamline_ok) {
        s->reason = "Streamline: " + s->streamline_error;
    }
    if (s->possible) {
        LOGI("bridge: possible; compatibility is checked per swap chain");
    } else {
        LOGI("bridge: not possible: %s", s->reason.c_str());
    }
    SetUpPanel(*s);
}

}  // namespace

BridgeMode BridgeModeFromPath(const std::wstring& modulePath) {
    const size_t sep = modulePath.find_last_of(L"\\/");
    const std::wstring file = sep == std::wstring::npos ? modulePath : modulePath.substr(sep + 1);
    constexpr wchar_t kDxgi[] = L"dxgi.dll";
    return CompareStringOrdinal(file.c_str(), static_cast<int>(file.size()), kDxgi, -1, TRUE) == CSTR_EQUAL
               ? BridgeMode::Standalone
               : BridgeMode::Proxy;
}

const char* BridgeModeName(BridgeMode mode) { return mode == BridgeMode::Standalone ? "standalone" : "proxy"; }

BridgeStart PlanBridgeStart(bool enabled, const CompatInputs& compat) {
    BridgeStart b;
    if (!enabled) {
        b.reason = "disabled in ac-dlssg.ini";
        return b;
    }
    b.reason = VrRefusal(compat.camera_mode);
    b.vr = !b.reason.empty();
    b.start = !b.vr;
    return b;
}

std::string BannerLine() {
    return std::string("ac-dlssg ") + ACDB_VERSION +
           " (DLSS Frame Generation 2X/3X/4X and Reflex through NVIDIA Streamline for Assetto Corsa with CSP)";
}

std::string GameFolderDxgiLine(bool loaded, bool isThisBridge, const std::string& path, const std::string& version) {
    if (isThisBridge) return "dxgi.dll: " + path + " is this bridge (standalone), not ReShade";
    if (loaded) return "ReShade: " + path + ", version " + version;
    return "ReShade: dxgi.dll is not loaded from the game folder";
}

void SetBridgeModule(HMODULE module) { g_module.store(module); }

HMODULE BridgeModule() { return g_module.load(); }

const BootstrapState& BootstrapRunOnce() {
    try {
        std::call_once(g_once, [] {
            try {
                Run(&g_state);
            } catch (...) {
                g_state.possible = false;
                g_state.reason = "bootstrap failed with an exception";
                LOGE("bootstrap failed with an exception; the bridge passes through");
            }
        });
    } catch (...) {
        // call_once itself failed; g_state keeps possible == false.
    }
    return g_state;
}

}  // namespace acdb
