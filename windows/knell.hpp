#pragma once

#define NOMINMAX
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <string>
#include "../include/knell.h"

namespace knell {
using Clock = std::chrono::steady_clock;
using namespace std::chrono_literals;
inline constexpr UINT UpdateResult = WM_APP + 2;
inline constexpr UINT TrayMessage = WM_APP + 3;

enum Stop : uint32_t {
    None,
    Running,
    Complete,
    Stopped,
    Stalled,
    Taskbar,
    OurWindow,
    Blocked,
    Unsafe,
    Modifier
};

struct Settings {
    int rate = 10;
    int button = 0;
    int limit = 0;
    int shortcut = 0;
    bool interval = false;

    int maximum() const { return interval ? 60000 : 10000; }
    void load();
    void save() const;
};

struct Binding {
    const wchar_t *label;
    UINT modifiers;
    UINT key;
};

inline constexpr Binding shortcuts[] = {{L"Ctrl + Shift + Space", MOD_CONTROL | MOD_SHIFT, VK_SPACE},
                                        {L"Ctrl + Alt + K", MOD_CONTROL | MOD_ALT, 'K'},
                                        {L"Ctrl + Shift + .", MOD_CONTROL | MOD_SHIFT, VK_OEM_PERIOD},
                                        {L"F6", 0, VK_F6},
                                        {L"F8", 0, VK_F8},
                                        {L"F9", 0, VK_F9}};

bool modifiersHeld();
bool start(const Settings &options, bool local);
std::wstring finish(bool local);
void checkVersion(HWND window);
std::wstring version();
}
