#pragma once

// Shared helpers for the Windows PAL backends. Included by platform/windows/ sources and, under
// Q_OS_WIN, by platform/qt/QtMediaDevices.cpp (the graphics-adapter check).

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <dxgi1_2.h>   // IDXGIOutput1 / IDXGIOutputDuplication (DesktopDuplicationRefused); includes dxgi.h
#include <d3d11.h>     // the device DuplicateOutput needs (d3d11.dll is loaded at run time, nothing linked)

#include <algorithm>
#include <string>
#include <string_view>
#include <vector>

namespace bps::platform::win {
template <typename Fn>
inline Fn ProcAddress(HMODULE module, const char* name) {
    return reinterpret_cast<Fn>(reinterpret_cast<void*>(GetProcAddress(module, name)));
}

// UTF-16 -> UTF-8 (WideCharToMultiByte); empty on failure.
inline std::string Utf8(std::wstring_view w) {
    if (w.empty()) return {};
    int len = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), nullptr, 0,
                                  nullptr, nullptr);
    if (len <= 0) return {};
    std::string out(static_cast<size_t>(len), '\0');
    WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), out.data(), len,
                        nullptr, nullptr);
    return out;
}

// UTF-8 -> UTF-16 (MultiByteToWideChar); empty on failure.
inline std::wstring Wide(std::string_view s) {
    if (s.empty()) return {};
    int len = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
    if (len <= 0) return {};
    std::wstring out(static_cast<size_t>(len), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), out.data(), len);
    return out;
}

inline std::string LastErrorString(DWORD code) {
    char* buf = nullptr;
    DWORD n = FormatMessageA(FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM |
                                 FORMAT_MESSAGE_IGNORE_INSERTS,
                             nullptr, code, 0, reinterpret_cast<char*>(&buf), 0, nullptr);
    std::string out = (n > 0 && buf) ? std::string(buf, n) : "unknown error";
    if (buf) LocalFree(buf);
    while (!out.empty() && (out.back() == '\r' || out.back() == '\n')) out.pop_back();
    return out;
}

// ---------------------------------------------------------------------------------------------------------
// THE GRAPHICS ADAPTERS — one DXGI read for the whole app (dxgi.dll loaded at run time, nothing linked),
// done once and kept. Header-only on purpose: the engine (WindowsEnvironment / WindowsPlatform: the GPU
// name and its VRAM) and the media library below it (QtMediaDevices: which screen-capture backend works)
// both ask, and a .cpp in either library would make the other depend on it.
// ---------------------------------------------------------------------------------------------------------
struct DxgiAdapter {
    std::string name;                    // "NVIDIA GeForce RTX 4060 Laptop GPU"
    unsigned long long vramBytes = 0;    // dedicated video memory
    LUID luid{};
    bool drivesDisplay = false;          // at least one display is connected to it
};

// Every hardware adapter, in DXGI's order (the software rasterizer left out).
inline const std::vector<DxgiAdapter>& HardwareAdapters() {
    static const std::vector<DxgiAdapter> adapters = [] {
        std::vector<DxgiAdapter> list;
        HMODULE lib = LoadLibraryW(L"dxgi.dll");
        if (!lib) return list;
        using CreateFactory = HRESULT(WINAPI*)(REFIID, void**);
        auto create = ProcAddress<CreateFactory>(lib, "CreateDXGIFactory1");
        IDXGIFactory1* factory = nullptr;
        if (create && SUCCEEDED(create(__uuidof(IDXGIFactory1), reinterpret_cast<void**>(&factory))) && factory) {
            IDXGIAdapter1* adapter = nullptr;
            for (UINT i = 0; factory->EnumAdapters1(i, &adapter) != DXGI_ERROR_NOT_FOUND; ++i) {
                DXGI_ADAPTER_DESC1 desc{};
                if (SUCCEEDED(adapter->GetDesc1(&desc)) && !(desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE)) {
                    IDXGIOutput* output = nullptr;
                    const bool drives = adapter->EnumOutputs(0, &output) != DXGI_ERROR_NOT_FOUND;
                    if (output) output->Release();
                    list.push_back({Utf8(desc.Description), desc.DedicatedVideoMemory, desc.AdapterLuid, drives});
                }
                adapter->Release();
            }
            factory->Release();
        }
        FreeLibrary(lib);
        return list;
    }();
    return adapters;
}

// The strongest adapter (most dedicated video memory; the first one on a tie) — the one the app renders
// on, since main.cpp asks for the discrete GPU (NvOptimusEnablement). Empty name when there is none.
struct GpuInfo {
    std::string name;
    unsigned long long vramBytes = 0;
};
inline const GpuInfo& PrimaryGpu() {
    static const GpuInfo info = [] {
        GpuInfo best;
        for (const DxgiAdapter& a : HardwareAdapters())
            if (best.name.empty() || a.vramBytes > best.vramBytes) best = {a.name, a.vramBytes};
        return best;
    }();
    return info;
}

// DesktopDuplicationProbe: the HRESULT of trying DXGI desktop duplication once in this process (S_OK = it
// works; DXGI_ERROR_UNSUPPORTED 0x887A0004 on a hybrid laptop). DesktopDuplicationRefused: it did not work —
// true when DXGI desktop duplication is REFUSED to this process (QtMediaDevices' ChooseScreenCaptureBackend
// then picks Qt's grabwindow backend). Asked by trying it once — the same steps Qt's DXGI backend takes: a
// D3D11 device on the adapter that lists the display, then DuplicateOutput — and the answer kept.
//
// Not guessed from the adapter list: in a process that asks for the discrete GPU (NvOptimusEnablement, as
// the app and the unit tests do) a hybrid laptop's driver lists the NVIDIA adapter FIRST and reports the
// displays as ITS outputs, though they hang off the Intel one — measured on an RTX A2000 + UHD laptop:
// every adapter-list test said "fine" and DuplicateOutput failed with DXGI_ERROR_UNSUPPORTED (0x887a0004).
// Anything other than a clean success (no display, no d3d11.dll, access lost) counts as refused: grabwindow
// works everywhere, duplication only where it is offered.
inline long DesktopDuplicationProbe() {
    static const long result = [] {
        HMODULE dxgiLib = LoadLibraryW(L"dxgi.dll");
        HMODULE d3dLib = LoadLibraryW(L"d3d11.dll");
        long hr = static_cast<long>(DXGI_ERROR_NOT_FOUND);   // no display found to try
        using CreateFactory = HRESULT(WINAPI*)(REFIID, void**);
        using CreateDevice = HRESULT(WINAPI*)(IDXGIAdapter*, D3D_DRIVER_TYPE, HMODULE, UINT, const D3D_FEATURE_LEVEL*,
                                              UINT, UINT, ID3D11Device**, D3D_FEATURE_LEVEL*, ID3D11DeviceContext**);
        auto createFactory = dxgiLib ? ProcAddress<CreateFactory>(dxgiLib, "CreateDXGIFactory1") : nullptr;
        auto createDevice = d3dLib ? ProcAddress<CreateDevice>(d3dLib, "D3D11CreateDevice") : nullptr;
        IDXGIFactory1* factory = nullptr;
        if (createFactory && createDevice &&
            SUCCEEDED(createFactory(__uuidof(IDXGIFactory1), reinterpret_cast<void**>(&factory))) && factory) {
            IDXGIAdapter1* adapter = nullptr;
            for (UINT i = 0; factory->EnumAdapters1(i, &adapter) != DXGI_ERROR_NOT_FOUND; ++i) {
                IDXGIOutput* output = nullptr;
                if (adapter->EnumOutputs(0, &output) != DXGI_ERROR_NOT_FOUND && output) {
                    ID3D11Device* device = nullptr;
                    IDXGIOutput1* output1 = nullptr;
                    IDXGIOutputDuplication* dup = nullptr;
                    hr = createDevice(adapter, D3D_DRIVER_TYPE_UNKNOWN, nullptr, 0, nullptr, 0,
                                      D3D11_SDK_VERSION, &device, nullptr, nullptr);
                    if (SUCCEEDED(hr) && device)
                        hr = output->QueryInterface(__uuidof(IDXGIOutput1), reinterpret_cast<void**>(&output1));
                    if (SUCCEEDED(hr) && output1)
                        hr = output1->DuplicateOutput(device, &dup);
                    if (SUCCEEDED(hr) && !dup) hr = E_FAIL;
                    if (dup) dup->Release();
                    if (output1) output1->Release();
                    if (device) device->Release();
                    output->Release();
                    adapter->Release();
                    break;   // the first adapter that lists a display is the one Qt duplicates through
                }
                if (output) output->Release();
                adapter->Release();
            }
            factory->Release();
        }
        if (d3dLib) FreeLibrary(d3dLib);
        if (dxgiLib) FreeLibrary(dxgiLib);
        if (!createFactory || !createDevice) hr = E_NOINTERFACE;   // no dxgi.dll / d3d11.dll
        return hr;
    }();
    return result;
}
inline bool DesktopDuplicationRefused() { return DesktopDuplicationProbe() < 0; }

// A window's picture, whole (frame and all): PrintWindow with PW_RENDERFULLCONTENT, which asks the window to
// paint what DWM composes. This Qt build (MinGW) has only the GDI BitBlt window capture, and a GPU-composited
// window — Chromium, Electron (Claude, VS Code, Discord), many video players — answers BitBlt and plain
// PrintWindow with ZEROS: measured on the Claude desktop app, every pixel 0 including alpha (tools/…/pw_test),
// while PW_RENDERFULLCONTENT gave the real picture. Ordinary windows are drawn correctly by both.
// `id` is the window's HWND (the number in a "win:<id>" source). Returns tightly packed BGRA, alpha forced to
// 255 (PrintWindow leaves it 0 on some windows), false when the window is gone, minimised or has no area.
// Safe off the interface thread: PrintWindow asks the TARGET's thread to paint, it touches none of ours.
inline bool GrabWindowBgra(unsigned long long id, int& width, int& height, std::vector<unsigned char>& bgra) {
    HWND hwnd = reinterpret_cast<HWND>(static_cast<uintptr_t>(id));
    if (!hwnd || !IsWindow(hwnd) || IsIconic(hwnd)) return false;
    RECT r{};
    if (!GetWindowRect(hwnd, &r)) return false;
    const int w = static_cast<int>(r.right - r.left), h = static_cast<int>(r.bottom - r.top);
    if (w <= 0 || h <= 0 || w > 16384 || h > 16384) return false;
    HDC screen = GetDC(nullptr);
    if (!screen) return false;
    HDC mem = CreateCompatibleDC(screen);
    BITMAPINFO bi{};
    bi.bmiHeader.biSize = sizeof(bi.bmiHeader);
    bi.bmiHeader.biWidth = w;
    bi.bmiHeader.biHeight = -h;   // top-down
    bi.bmiHeader.biPlanes = 1;
    bi.bmiHeader.biBitCount = 32;
    bi.bmiHeader.biCompression = BI_RGB;
    void* bits = nullptr;
    HBITMAP bmp = mem ? CreateDIBSection(screen, &bi, DIB_RGB_COLORS, &bits, nullptr, 0) : nullptr;
    bool ok = false;
    if (bmp && bits) {
        HGDIOBJ old = SelectObject(mem, bmp);
        constexpr UINT kRenderFullContent = 0x00000002;   // PW_RENDERFULLCONTENT (Windows 8.1+)
        ok = PrintWindow(hwnd, mem, kRenderFullContent) != FALSE;
        if (ok) {
            const size_t bytes = static_cast<size_t>(w) * static_cast<size_t>(h) * 4;
            bgra.assign(static_cast<const unsigned char*>(bits), static_cast<const unsigned char*>(bits) + bytes);
            for (size_t i = 3; i < bytes; i += 4) bgra[i] = 255;
            width = w;
            height = h;
        }
        SelectObject(mem, old);
    }
    if (bmp) DeleteObject(bmp);
    if (mem) DeleteDC(mem);
    ReleaseDC(nullptr, screen);
    return ok;
}
} // namespace bps::platform::win
#endif // _WIN32