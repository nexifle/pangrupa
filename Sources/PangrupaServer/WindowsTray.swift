#if os(Windows)
import Foundation
import PangrupaCLIKit
import WinSDK

/// Only the tray thread touches the window, menu or icon. An invisible top-level
/// window (not HWND_MESSAGE) receives TaskbarCreated when Explorer restarts.
private final class WindowsTray {
    let tray: Tray
    let taskbarCreated = "TaskbarCreated".withCString(encodedAs: UTF16.self) { RegisterWindowMessageW($0) }
    var icon = NOTIFYICONDATAW()
    var currentIcon: HICON?
    var lightTaskbar = false
    static let callback = UINT(WM_APP) + 1

    init(_ tray: Tray) { self.tray = tray }

    private static func systemUsesLightTaskbar() -> Bool {
        var value: DWORD = 0
        var size = DWORD(MemoryLayout<DWORD>.size)
        let status = "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize".withCString(encodedAs: UTF16.self) { subKey in
            "SystemUsesLightTheme".withCString(encodedAs: UTF16.self) { valueName in
                RegGetValueW(HKEY_CURRENT_USER, subKey, valueName, DWORD(RRF_RT_REG_DWORD), nil, &value, &size)
            }
        }
        return status == ERROR_SUCCESS && value != 0
    }

    private static func createIcon(lightTaskbar: Bool) throws -> HICON {
        // Vista and later accept PNG as an RT_ICON image, without an ICO directory.
        var png = Array(BundleAssets.trayIconPNG(pixels: 32, lightGlyph: !lightTaskbar))
        guard let image = png.withUnsafeMutableBufferPointer({
            CreateIconFromResourceEx($0.baseAddress, DWORD($0.count), true, 0x00030000, 0, 0, 0)
        }) else { throw Failure.missing }
        return image
    }

    func run() throws {
        let module = GetModuleHandleW(nil)
        try "\(PangrupaProduct.bundleID).Tray".withCString(encodedAs: UTF16.self) { name in
            var type = WNDCLASSW()
            type.hInstance = module
            type.lpszClassName = name
            type.lpfnWndProc = { window, message, wParam, lParam in
                if let window, let pointer = UnsafeMutableRawPointer(bitPattern: Int(GetWindowLongPtrW(window, GWLP_USERDATA))) {
                    let owner = Unmanaged<WindowsTray>.fromOpaque(pointer).takeUnretainedValue()
                    if owner.handle(window, message, wParam, lParam) { return 0 }
                }
                return DefWindowProcW(window, message, wParam, lParam)
            }
            guard RegisterClassW(&type) != 0 else { throw Failure.missing }
            defer { UnregisterClassW(name, module) }
            guard let window = CreateWindowExW(0, name, name, 0, 0, 0, 0, 0, nil, nil, module, nil) else {
                throw Failure.missing
            }
            defer { DestroyWindow(window) }
            let address = LONG_PTR(Int(bitPattern: Unmanaged.passUnretained(self).toOpaque()))
            SetWindowLongPtrW(window, GWLP_USERDATA, address)
            guard GetWindowLongPtrW(window, GWLP_USERDATA) == address else { throw Failure.missing }
            defer { SetWindowLongPtrW(window, GWLP_USERDATA, 0) }

            lightTaskbar = Self.systemUsesLightTaskbar()
            let image = try Self.createIcon(lightTaskbar: lightTaskbar)
            currentIcon = image
            defer {
                if let currentIcon { DestroyIcon(currentIcon) }
                currentIcon = nil
            }
            icon.cbSize = DWORD(MemoryLayout<NOTIFYICONDATAW>.size)
            icon.hWnd = window
            icon.uID = 1
            icon.uFlags = UINT(NIF_ICON | NIF_MESSAGE | NIF_TIP)
            icon.uCallbackMessage = Self.callback
            icon.hIcon = image
            withUnsafeMutableBytes(of: &icon.szTip) { bytes in
                let units = bytes.bindMemory(to: WCHAR.self)
                for (i, unit) in PangrupaProduct.name.utf16.enumerated() { units[i] = unit }
            }
            guard Shell_NotifyIconW(DWORD(NIM_ADD), &icon) else { throw Failure.missing }
            defer { Shell_NotifyIconW(DWORD(NIM_DELETE), &icon) }
            guard SetTimer(window, 1, 150, nil) != 0 else { throw Failure.missing }
            defer { KillTimer(window, 1) }
            var message = MSG()
            // Avoid GetMessageW: its -1 error and success are both true when
            // WinSDK imports BOOL as Bool. WaitMessage reports failures directly.
            while tray.running {
                if PeekMessageW(&message, nil, 0, 0, UINT(PM_REMOVE)) {
                    if message.message == WM_QUIT { return }
                    TranslateMessage(&message)
                    DispatchMessageW(&message)
                } else if !WaitMessage() { throw Failure.missing }
            }
        }
    }

    private func handle(_ window: HWND, _ message: UINT, _ id: WPARAM, _ event: LPARAM) -> Bool {
        if message == taskbarCreated && taskbarCreated != 0 {
            if !Shell_NotifyIconW(DWORD(NIM_ADD), &icon) { tray.unavailable() }
        } else if message == Self.callback && id == 1 {
            if event == WM_LBUTTONUP { tray.open() }
            if event == WM_RBUTTONUP { menu(window) }
        } else if message == WM_COMMAND {
            if id == 1 { tray.open() }
            if id == 2 { tray.quit() }
        } else if message == WM_SETTINGCHANGE {
            let nowLight = Self.systemUsesLightTaskbar()
            if nowLight != lightTaskbar, let next = try? Self.createIcon(lightTaskbar: nowLight) {
                let old = currentIcon
                currentIcon = next
                lightTaskbar = nowLight
                icon.hIcon = next
                _ = Shell_NotifyIconW(DWORD(NIM_MODIFY), &icon)
                if let old { DestroyIcon(old) }
            }
        } else if message == WM_CLOSE {
            tray.quit()
        } else if message == WM_TIMER && !tray.running {
            // Also dismiss a popup left open when Quit came from the browser.
            EndMenu()
        } else { return false }
        return true
    }

    private func menu(_ window: HWND) {
        var point = POINT()
        guard GetCursorPos(&point), let menu = CreatePopupMenu() else { return }
        defer { DestroyMenu(menu) }
        for (index, label) in ["Open", "Quit"].enumerated() {
            let added = label.withCString(encodedAs: UTF16.self) {
                AppendMenuW(menu, UINT(MF_STRING), UINT_PTR(index + 1), $0)
            }
            guard added else { return }
        }
        SetForegroundWindow(window)
        TrackPopupMenu(menu, UINT(TPM_RIGHTBUTTON), point.x, point.y, 0, window, nil)
        PostMessageW(window, UINT(WM_NULL), 0, 0)
    }
}

extension Tray {
    func runWindowsTray() {
        do { try WindowsTray(self).run() }
        catch { unavailable() }
    }
}
#endif
