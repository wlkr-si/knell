#include "knell.hpp"
#include <string_view>

namespace knell {
namespace {
constexpr wchar_t prefKey[] = L"Software\\WLKR.SI\\Knell";

int readSetting(const wchar_t *key, int low, int high, int fallback) {
    DWORD value = 0;
    DWORD bytes = sizeof(value);
    if (RegGetValueW(HKEY_CURRENT_USER, prefKey, key, RRF_RT_REG_DWORD, nullptr, &value, &bytes) !=
            ERROR_SUCCESS ||
        value < static_cast<DWORD>(low) || value > static_cast<DWORD>(high))
        return fallback;
    return static_cast<int>(value);
}

void writeSetting(const wchar_t *key, DWORD value) {
    RegSetKeyValueW(HKEY_CURRENT_USER, prefKey, key, REG_DWORD, &value, sizeof(value));
}

struct Pair {
    INPUT events[2]{};
    bool local = false;
    Clock::time_point first, last;
} pair;

constexpr DWORD down[] = {MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_RIGHTDOWN};
constexpr DWORD up[] = {MOUSEEVENTF_LEFTUP, MOUSEEVENTF_MIDDLEUP, MOUSEEVENTF_RIGHTUP};

Stop guard() {
    if ((GetAsyncKeyState(VK_ESCAPE) & 0x8000) != 0) return Stopped;
    if (modifiersHeld()) return Modifier;
    POINT point{};
    if (!GetCursorPos(&point)) return Unsafe;
    HWND target = WindowFromPoint(point);
    DWORD owner = 0;
    if (!target || !GetWindowThreadProcessId(target, &owner)) return Unsafe;
    if (owner == GetCurrentProcessId()) return OurWindow;
    wchar_t kind[64]{};
    HWND root = GetAncestor(target, GA_ROOT);
    if (!root || !GetClassNameW(root, kind, 64)) return Unsafe;
    if (wcscmp(kind, L"Shell_TrayWnd") == 0 || wcscmp(kind, L"Shell_SecondaryTrayWnd") == 0 ||
        wcscmp(kind, L"NotifyIconOverflowWindow") == 0)
        return Taskbar;
    return None;
}

uint32_t emit(uint64_t number) {
    if (pair.local) {
        if (pair.events[0].type != INPUT_MOUSE || pair.events[1].type != INPUT_MOUSE ||
            pair.events[1].mi.dwFlags != (pair.events[0].mi.dwFlags << 1))
            return Unsafe;
        pair.last = Clock::now();
        if (number == 1) pair.first = pair.last;
        return None;
    }
    if (auto reason = guard(); reason != None) return reason;
    UINT sent = SendInput(2, pair.events, sizeof(INPUT));
    if (sent == 1) SendInput(1, &pair.events[1], sizeof(INPUT));
    return sent == 2 ? None : Blocked;
}
}

bool modifiersHeld() {
    for (int key : {VK_SHIFT, VK_CONTROL, VK_MENU, VK_LWIN, VK_RWIN}) {
        if ((GetAsyncKeyState(key) & 0x8000) != 0) return true;
    }
    return false;
}

void Settings::load() {
    interval = readSetting(L"Interval", 0, 1, 0) == 1;
    rate = readSetting(L"Rate", 1, maximum(), 10);
    limit = readSetting(L"Limit", 0, 9999999, 0);
    button = readSetting(L"Button", 0, 2, 0);
    shortcut = readSetting(L"Shortcut", 0, static_cast<int>(std::size(shortcuts)) - 1, 0);
}

void Settings::save() const {
    writeSetting(L"Interval", interval);
    writeSetting(L"Rate", rate);
    writeSetting(L"Limit", limit);
    writeSetting(L"Button", button);
    writeSetting(L"Shortcut", shortcut);
}

bool start(const Settings &options, bool local) {
    pair = {};
    pair.local = local;
    pair.events[0].type = pair.events[1].type = INPUT_MOUSE;
    pair.events[0].mi.dwFlags = down[options.button];
    pair.events[1].mi.dwFlags = up[options.button];
    return knell_start(options.rate, options.interval, options.limit, emit);
}

std::wstring finish(bool local) {
    KnellProgress result = knell_stop();
    std::wstring count = std::to_wstring(result.clicks) + (result.clicks == 1 ? L" click" : L" clicks");
    switch (result.state) {
    case Stalled:
        return L"Stopped because Knell was unresponsive.";
    case Taskbar:
        return L"Stopped at the taskbar. " + count + L" sent.";
    case OurWindow:
        return result.clicks ? L"Stopped over Knell. " + count + L" sent."
                             : L"Move the pointer outside Knell to start.";
    case Blocked:
        return L"Windows blocked the click. Try a regular window.";
    case Unsafe:
        return L"Couldn’t confirm the target. Stopped.";
    case Modifier:
        return L"Stopped on a modifier key. " + count + L" sent.";
    default:
        break;
    }
    if (!local) return count + L" sent.";
    double seconds = std::chrono::duration<double>(pair.last - pair.first).count();
    if (result.clicks < 2 || seconds <= 0) return count + L" tested inside Knell.";
    wchar_t rate[48]{};
    swprintf_s(rate, 48, L"%.1f", static_cast<double>(result.clicks - 1) / seconds);
    return L"Tested " + count + L"  ·  " + rate +
           (std::wstring_view(rate) == L"1.0" ? L" click/sec" : L" clicks/sec");
}
}
