#pragma once
#include "knell.hpp"
#include <commctrl.h>
#include <shellapi.h>

namespace knell {
enum Id : int {
    About = 100,
    Minus,
    Rate,
    Unit,
    Plus,
    Ruler,
    Left,
    Middle,
    Right,
    Limit,
    Repeat,
    Shortcut,
    Test,
    Action,
    Message,
    Show,
    Quit,
    Hotkey,
    Escape,
    Tick,
    ReleaseKeys
};
enum class Phase { Idle, Waiting, Aiming, Testing, Clicking };

struct Panel {
    HWND window{};
    UINT dpi = 96;
    Settings prefs;
    Phase phase = Phase::Idle;
    bool bound = false, escape = false, checking = false, newer = false, editing = false, ignoreToggle = false;
    bool inTray = false;
    bool invalidRate = false, invalidLimit = false;
    int countdown = 0;
    Clock::time_point deadline{}, nextDisplay{};
    std::wstring message;
    HFONT normal{}, medium{}, large{}, title{}, captionFont{}, symbols{};
    HICON icon{};
    HBRUSH background{}, field{};

    int px(int v) const { return MulDiv(v, static_cast<int>(dpi), 96); }
    HWND control(int id) const { return GetDlgItem(window, id); }
    bool busy() const { return phase != Phase::Idle; }
    void text(int id, const std::wstring &s) const;
    void build();
    void layout();
    void layoutRate() const;
    void clearFonts();
    void paint(HDC dc) const;
    void paintButton(const DRAWITEMSTRUCT &item) const;
    void paintRuler(HWND ruler, HDC dc) const;
    void moveRuler(int x);
    void selectRate(int value);
    void updateFields() const;
    void refresh();
    void tell(const std::wstring &s);
    void bind();
    void tray(bool remove = false);
    void command(int id);
    void tick();
    void stop();
    void launch(bool local);
    bool valid();
    void arm(bool shortcut);
    void show();
    void menu(int id);
    void close();
};
inline Panel panel;
inline constexpr int Width = 428, Height = 480;
}
