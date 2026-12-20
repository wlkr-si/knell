#include "panel.hpp"
#include <objidl.h>
#include <gdiplus.h>
#include <dwmapi.h>
#include <wtsapi32.h>

namespace knell {
namespace {
constexpr wchar_t className[] = L"WLKR.SI.Knell";
constexpr DWORD style = WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX | WS_CLIPCHILDREN;
UINT trayCreated{};

int editValue(HWND hwnd, int maximum) {
    if (GetWindowTextLengthW(hwnd) > (maximum == 9999999 ? 7 : 5)) return 0;
    wchar_t chars[16]{};
    GetWindowTextW(hwnd, chars, 16);
    int value = 0;
    for (auto c : chars) {
        if (c == 0) break;
        if (c < L'0' || c > L'9') return 0;
        value = value * 10 + c - L'0';
        if (value > maximum) return 0;
    }
    return value;
}

RECT placement(UINT dpi, const RECT &work, const RECT *suggested = nullptr) {
    RECT frame{};
    AdjustWindowRectExForDpi(&frame, style, FALSE, 0, dpi);
    int availableWidth = work.right - work.left - (frame.right - frame.left);
    int availableHeight = work.bottom - work.top - (frame.bottom - frame.top);
    int scale = std::min({static_cast<int>(dpi), availableWidth * 96 / Width, availableHeight * 96 / Height});
    panel.dpi = static_cast<UINT>(std::max(72, scale));
    LONG width = panel.px(Width) + frame.right - frame.left;
    LONG height = panel.px(Height) + frame.bottom - frame.top;
    LONG x = suggested ? suggested->left : work.left + (work.right - work.left - width) / 2;
    LONG y = suggested ? suggested->top : work.top + (work.bottom - work.top - height) / 2;
    x = std::clamp(x, work.left, std::max(work.left, work.right - width));
    y = std::clamp(y, work.top, std::max(work.top, work.bottom - height));
    return {x, y, x + width, y + height};
}

void fitWindow(HWND hwnd, UINT dpi, const RECT &suggested) {
    MONITORINFO screen{};
    screen.cbSize = sizeof(screen);
    if (!GetMonitorInfoW(MonitorFromRect(&suggested, MONITOR_DEFAULTTONEAREST), &screen)) return;
    auto rect = placement(dpi, screen.rcWork, &suggested);
    SetWindowPos(hwnd, nullptr, rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top,
                 SWP_NOZORDER | SWP_NOACTIVATE);
    panel.layout();
}

void stopAndHide() {
    panel.stop();
    panel.prefs.save();
    if (panel.inTray)
        ShowWindow(panel.window, SW_HIDE);
    else
        DestroyWindow(panel.window);
}

LRESULT CALLBACK events(HWND hwnd, UINT msg, WPARAM key, LPARAM value) {
    if (msg == trayCreated && trayCreated != 0) {
        panel.inTray = false;
        panel.tray();
        if (!panel.inTray && !IsWindowVisible(hwnd)) panel.show();
        return 0;
    }
    switch (msg) {
    case WM_CREATE: {
        panel.window = hwnd;
        panel.prefs.load();
        panel.build();
        panel.bind();
        panel.tell(L"");
        WTSRegisterSessionNotification(hwnd, NOTIFY_FOR_THIS_SESSION);
        BOOL dark = TRUE;
        DwmSetWindowAttribute(hwnd, 20, &dark, sizeof(dark));
        return 0;
    }
    case WM_DPICHANGED: {
        panel.stop();
        fitWindow(hwnd, HIWORD(key), *reinterpret_cast<RECT *>(value));
        return 0;
    }
    case WM_SETTINGCHANGE:
        if (key != SPI_SETWORKAREA) break;
        [[fallthrough]];
    case WM_DISPLAYCHANGE: {
        panel.stop();
        RECT current{};
        if (!IsIconic(hwnd) && GetWindowRect(hwnd, &current)) fitWindow(hwnd, GetDpiForWindow(hwnd), current);
        return 0;
    }
    case WM_ERASEBKGND:
        return 1;
    case WM_PRINTCLIENT:
        panel.paint(reinterpret_cast<HDC>(key));
        return 0;
    case WM_PAINT: {
        PAINTSTRUCT ps{};
        HDC dc = BeginPaint(hwnd, &ps);
        panel.paint(dc);
        EndPaint(hwnd, &ps);
        return 0;
    }
    case WM_DRAWITEM:
        if (key != 0) {
            panel.paintButton(*reinterpret_cast<DRAWITEMSTRUCT *>(value));
            return TRUE;
        }
        break;
    case WM_CTLCOLOREDIT:
    case WM_CTLCOLORSTATIC: {
        HDC dc = reinterpret_cast<HDC>(key);
        int id = GetDlgCtrlID(reinterpret_cast<HWND>(value));
        SetTextColor(dc, id == Message ? RGB(192, 192, 192) : RGB(246, 246, 244));
        SetBkColor(dc, id == Limit ? RGB(16, 16, 16) : RGB(20, 20, 20));
        return reinterpret_cast<LRESULT>(id == Limit ? panel.field : panel.background);
    }
    case WM_COMMAND: {
        int id = LOWORD(key), note = HIWORD(key);
        if (id == Rate || id == Limit) {
            if (panel.editing || panel.busy()) return 0;
            auto field = reinterpret_cast<HWND>(value);
            if (note == EN_SETFOCUS || note == EN_KILLFOCUS) {
                if (note == EN_KILLFOCUS) {
                    panel.prefs.save();
                } else {
                    PostMessageW(field, EM_SETSEL, 0, -1);
                }
                InvalidateRect(hwnd, nullptr, FALSE);
            }
            if (note == EN_CHANGE) {
                int n = editValue(field, id == Limit ? 9999999 : panel.prefs.maximum());
                (id == Limit ? panel.invalidLimit : panel.invalidRate) = !n;
                if (n) {
                    if (id == Limit)
                        panel.prefs.limit = n;
                    else {
                        panel.prefs.rate = n;
                        SendMessageW(panel.control(Ruler), TBM_SETPOS, FALSE, n);
                        InvalidateRect(panel.control(Ruler), nullptr, FALSE);
                    }
                }
                panel.updateFields();
                panel.tell(L"");
                InvalidateRect(hwnd, nullptr, FALSE);
            }
            return 0;
        }
        if (id == IDCANCEL) {
            if (panel.busy())
                panel.stop();
            else {
                panel.invalidRate = panel.invalidLimit = false;
                panel.refresh();
                panel.tell(L"");
                SetFocus(panel.control(Action));
            }
        } else if (note == BN_CLICKED) {
            panel.command(id);
        }
        return 0;
    }
    case WM_HOTKEY:
        if (panel.busy())
            panel.stop();
        else if (key == Hotkey && !panel.ignoreToggle)
            panel.arm(true);
        return 0;
    case WM_TIMER:
        if (key == Tick) panel.tick();
        if (key == ReleaseKeys && !modifiersHeld()) {
            panel.ignoreToggle = false;
            KillTimer(hwnd, ReleaseKeys);
        }
        return 0;
    case UpdateResult:
        panel.checking = false;
        panel.newer = value == 1;
        panel.text(About, panel.newer ? L"Update" : L"v" + version());
        EnableWindow(panel.control(About), !panel.busy());
        if (!panel.busy())
            panel.tell(value == 1   ? L"New version available. Choose Update to view it."
                       : value == 0 ? L"Knell is up to date."
                                    : L"Couldn’t check for updates. Try again later.");
        return 0;
    case TrayMessage:
        if (value == WM_LBUTTONUP)
            panel.show();
        else if (value == WM_RBUTTONUP)
            panel.menu(Show);
        return 0;
    case WM_POWERBROADCAST:
        if (key == PBT_APMSUSPEND || key == PBT_APMRESUMEAUTOMATIC) panel.stop();
        return TRUE;
    case WM_WTSSESSION_CHANGE:
    case WM_QUERYENDSESSION:
        panel.stop();
        return TRUE;
    case WM_CLOSE:
        stopAndHide();
        return 0;
    case WM_DESTROY:
        panel.close();
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, key, value);
}
}

void Panel::tell(const std::wstring &s) {
    std::wstring next = s;
    if (invalidRate)
        next = prefs.interval ? L"Enter an interval from 1 to 60,000 ms." : L"Enter a rate from 1 to 10,000.";
    else if (invalidLimit)
        next = L"Enter a count from 1 to 9,999,999.";
    else if (next.empty() && !busy())
        next = bound ? L"Point at a target, then press the shortcut."
                     : L"That shortcut is in use. Choose another.";
    if (next != message) {
        message = next;
        text(Message, next);
    }
}

void Panel::bind() {
    if (bound) UnregisterHotKey(window, Hotkey);
    auto choice = shortcuts[prefs.shortcut];
    bound = RegisterHotKey(window, Hotkey, choice.modifiers | MOD_NOREPEAT, choice.key) != 0;
    InvalidateRect(window, nullptr, FALSE);
}

void Panel::tray(bool remove) {
    NOTIFYICONDATAW data{};
    data.cbSize = sizeof(data);
    data.hWnd = window;
    data.uID = 1;
    data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
    data.hIcon = icon;
    data.uCallbackMessage = TrayMessage;
    wcscpy_s(data.szTip, 128, busy() ? L"Knell — active" : L"Knell");
    if (remove) {
        if (inTray) Shell_NotifyIconW(NIM_DELETE, &data);
        inTray = false;
    } else {
        bool added = Shell_NotifyIconW(inTray ? NIM_MODIFY : NIM_ADD, &data) != FALSE;
        if (!added && inTray) added = Shell_NotifyIconW(NIM_ADD, &data) != FALSE;
        inTray = added;
    }
}

void Panel::show() {
    ShowWindow(window, SW_RESTORE);
    SetForegroundWindow(window);
}

void Panel::menu(int id) {
    HMENU popup = CreatePopupMenu();
    if (!popup) return;
    POINT point{};
    GetCursorPos(&point);
    if (id == Show) {
        SetForegroundWindow(window);
        AppendMenuW(popup, MF_STRING, Show, L"Show Knell");
        if (busy()) AppendMenuW(popup, MF_STRING, Action, L"Stop");
        AppendMenuW(popup, MF_STRING | (busy() || checking ? MF_GRAYED : 0), About,
                    newer ? L"View update" : L"Check for updates");
        AppendMenuW(popup, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(popup, MF_STRING, Quit, L"Quit Knell");
    } else {
        RECT place{};
        GetWindowRect(control(id), &place);
        point = {place.left, place.bottom};
        auto add = [&](int index, LPCWSTR name, bool checked) {
            AppendMenuW(popup, MF_STRING | (checked ? MF_CHECKED : 0), static_cast<UINT_PTR>(index + 1), name);
        };
        if (id == Unit) {
            add(0, L"Clicks per second", !prefs.interval);
            add(1, L"Milliseconds between clicks", prefs.interval);
        } else if (id == Repeat) {
            add(0, L"Until stopped", !prefs.limit);
            add(1, L"Number of clicks", prefs.limit != 0);
        } else {
            for (int i = 0; i < static_cast<int>(std::size(shortcuts)); ++i)
                add(i, shortcuts[i].label, i == prefs.shortcut);
        }
    }
    int item = TrackPopupMenu(popup, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, point.x, point.y, 0,
                              window, nullptr);
    DestroyMenu(popup);
    PostMessageW(window, WM_NULL, 0, 0);
    if (item == 0) return;
    if (id == Show) {
        command(item);
        return;
    }
    if (busy()) return;
    if (id == Unit) invalidRate = false;
    if (id == Unit && prefs.interval != (item == 2)) {
        prefs.rate = std::max(1, static_cast<int>(std::lround(1000.0 / prefs.rate)));
        prefs.interval = item == 2;
    } else if (id == Repeat) {
        invalidLimit = false;
        prefs.limit = item == 2 ? (prefs.limit ? prefs.limit : 10) : 0;
    } else if (id == Shortcut) {
        prefs.shortcut = item - 1;
        bind();
    }
    prefs.save();
    refresh();
    if (id == Repeat && prefs.limit) SetFocus(control(Limit));
    tell(L"");
}

void Panel::command(int id) {
    if (id == Show) {
        show();
        return;
    }
    if (id == Quit) {
        DestroyWindow(window);
        return;
    }
    if (id == Action && busy()) {
        stop();
        return;
    }
    if (busy()) return;
    if (id == About) {
        if (newer) {
            ShellExecuteW(window, L"open", L"https://github.com/wlkr-si/knell/releases/latest", nullptr,
                          nullptr, SW_SHOWNORMAL);
        } else if (!checking) {
            checking = true;
            show();
            EnableWindow(control(About), FALSE);
            tell(L"Checking for updates…");
            checkVersion(window);
        }
        return;
    }
    if (id == Unit || id == Repeat || id == Shortcut) {
        menu(id);
        return;
    }
    if (id == Action || id == Test) {
        if (!valid()) return;
        SetFocus(control(Action));
        if (id == Test)
            launch(true);
        else
            arm(false);
        return;
    }
    if (id == Minus || id == Plus)
        selectRate(prefs.rate + (id == Plus ? 1 : -1));
    else if (id >= Left && id <= Right)
        prefs.button = id - Left;
    else
        return;
    prefs.save();
    tell(L"");
    refresh();
}

bool Panel::valid() {
    if (!invalidRate && !invalidLimit) return true;
    tell(L"");
    SetFocus(control(invalidRate ? Rate : Limit));
    return false;
}

void Panel::arm(bool shortcut) {
    if (!valid()) return;
    escape = RegisterHotKey(window, Escape, MOD_NOREPEAT, VK_ESCAPE) != FALSE;
    if (!escape && !bound) {
        tell(L"Choose an available shortcut before starting.");
        return;
    }
    phase = shortcut ? Phase::Waiting : Phase::Aiming;
    countdown = 3;
    deadline = Clock::now() + 3s;
    if (!SetTimer(window, Tick, 32, nullptr)) {
        stop();
        tell(L"Couldn’t start the timer.");
        return;
    }
    tell(shortcut ? L"Release the shortcut to start." : L"Move your pointer to the target.");
    refresh();
}

void Panel::launch(bool local) {
    phase = local ? Phase::Testing : Phase::Clicking;
    deadline = Clock::now() + 3s;
    nextDisplay = Clock::now();
    if (!SetTimer(window, Tick, 32, nullptr) || !start(prefs, local)) {
        stop();
        tell(L"Couldn’t start. Try again.");
        return;
    }
    tell(local ? L"Testing inside Knell…" : L"Clicking at the pointer…");
    refresh();
}

void Panel::tick() {
    auto now = Clock::now();
    if (phase == Phase::Waiting) {
        if (now >= deadline)
            stop();
        else if (!modifiersHeld() && !(GetAsyncKeyState(shortcuts[prefs.shortcut].key) & 0x8000))
            launch(false);
        return;
    }
    if (phase == Phase::Aiming) {
        if (now >= deadline) {
            launch(false);
            return;
        }
        int current =
            1 + static_cast<int>(std::chrono::duration_cast<std::chrono::seconds>(deadline - now).count());
        if (current != countdown) {
            countdown = current;
            InvalidateRect(window, nullptr, FALSE);
        }
        return;
    }
    if (!busy()) return;
    auto progress = knell_poll();
    if (progress.state != Running || (phase == Phase::Testing && now >= deadline)) {
        stop();
        return;
    }
    if (now < nextDisplay) return;
    nextDisplay = now + 100ms;
    tell(std::to_wstring(progress.clicks) + (progress.clicks == 1 ? L" click" : L" clicks") +
         (phase == Phase::Testing ? L" tested" : L" sent"));
}

void Panel::stop() {
    if (!busy()) return;
    KillTimer(window, Tick);
    if (escape) UnregisterHotKey(window, Escape);
    escape = false;
    bool counting = phase == Phase::Aiming || phase == Phase::Waiting;
    std::wstring result = counting ? L"Countdown cancelled." : finish(phase == Phase::Testing);
    if (modifiersHeld()) {
        ignoreToggle = SetTimer(window, ReleaseKeys, 32, nullptr) != 0;
    }
    phase = Phase::Idle;
    refresh();
    tell(result);
}

void Panel::close() {
    stop();
    prefs.save();
    if (bound) UnregisterHotKey(window, Hotkey);
    WTSUnRegisterSessionNotification(window);
    tray(true);
    clearFonts();
    DeleteObject(field);
    DeleteObject(background);
}
}

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, LPWSTR, int) {
    using namespace knell;
    HANDLE lock = CreateMutexW(nullptr, FALSE, L"Local\\WLKR.SI.Knell");
    if (!lock || GetLastError() == ERROR_ALREADY_EXISTS) {
        if (HWND existing = FindWindowW(className, nullptr)) {
            ShowWindow(existing, SW_RESTORE);
            SetForegroundWindow(existing);
        }
        if (lock) CloseHandle(lock);
        return 0;
    }
    Gdiplus::GdiplusStartupInput startup;
    ULONG_PTR token = 0;
    if (Gdiplus::GdiplusStartup(&token, &startup, nullptr) != Gdiplus::Ok) return 1;
    HRESULT com = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    INITCOMMONCONTROLSEX controls{sizeof(controls), ICC_BAR_CLASSES};
    InitCommonControlsEx(&controls);
    trayCreated = RegisterWindowMessageW(L"TaskbarCreated");
    panel.icon = LoadIconW(instance, MAKEINTRESOURCEW(101));
    WNDCLASSW kind{};
    kind.lpfnWndProc = events;
    kind.hInstance = instance;
    kind.lpszClassName = className;
    kind.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    kind.hIcon = panel.icon;
    if (!RegisterClassW(&kind)) return 1;
    RECT work{};
    if (!SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0)) return 1;
    auto start = placement(GetDpiForSystem(), work);
    HWND hwnd = CreateWindowExW(0, className, L"Knell", style, start.left, start.top, start.right - start.left,
                                start.bottom - start.top, nullptr, nullptr, instance, nullptr);
    if (!hwnd) return 1;
    ShowWindow(hwnd, SW_SHOWNORMAL);
    UpdateWindow(hwnd);
    MSG event{};
    while (GetMessageW(&event, nullptr, 0, 0) > 0) {
        if (event.message == WM_KEYDOWN && event.wParam == VK_RETURN && GetParent(event.hwnd) == hwnd) {
            int id = GetDlgCtrlID(event.hwnd);
            if (id == Limit || id == Rate || id == Ruler)
                SetFocus(panel.control(Action));
            else
                panel.command(id);
            continue;
        }
        if (!IsDialogMessageW(hwnd, &event)) {
            TranslateMessage(&event);
            DispatchMessageW(&event);
        }
    }
    if (SUCCEEDED(com)) CoUninitialize();
    Gdiplus::GdiplusShutdown(token);
    CloseHandle(lock);
    return 0;
}
