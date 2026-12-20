#include "panel.hpp"
#include <objidl.h>
#include <gdiplus.h>
#include <initguid.h>
#include <oleacc.h>
#include <windowsx.h>
#include <vector>

namespace knell {
namespace {
constexpr COLORREF bg = RGB(20, 20, 20), card = RGB(31, 31, 31), ink = RGB(244, 244, 242),
                   muted = RGB(179, 179, 179), border = RGB(59, 59, 59), accent = RGB(255, 103, 47);

void fill(HDC dc, RECT rect, COLORREF color) {
    SetDCBrushColor(dc, color);
    FillRect(dc, &rect, static_cast<HBRUSH>(GetStockObject(DC_BRUSH)));
}

void rounded(HDC dc, RECT r, int radius, COLORREF color, COLORREF edge) {
    using namespace Gdiplus;
    Graphics canvas(dc);
    canvas.SetSmoothingMode(SmoothingModeAntiAlias);
    auto convert = [](COLORREF value) { return Color(GetRValue(value), GetGValue(value), GetBValue(value)); };
    int d = radius * 2, right = r.right - 1, bottom = r.bottom - 1;
    GraphicsPath shape;
    shape.AddArc(r.left, r.top, d, d, 180, 90);
    shape.AddArc(right - d, r.top, d, d, 270, 90);
    shape.AddArc(right - d, bottom - d, d, d, 0, 90);
    shape.AddArc(r.left, bottom - d, d, d, 90, 90);
    shape.CloseFigure();
    SolidBrush brush(convert(color));
    canvas.FillPath(&brush, &shape);
    Pen pen(convert(edge));
    canvas.DrawPath(&pen, &shape);
}

void label(HDC dc, RECT rect, const std::wstring &s, HFONT font, COLORREF color, UINT align = DT_LEFT) {
    auto old = SelectObject(dc, font);
    SetBkMode(dc, TRANSPARENT);
    SetTextColor(dc, color);
    DrawTextW(dc, s.c_str(), -1, &rect, DT_SINGLELINE | DT_VCENTER | DT_NOPREFIX | align);
    SelectObject(dc, old);
}

const std::vector<int> &steps(bool interval) {
    static const std::vector<int> cps{1, 5, 10, 25, 50, 100, 250, 500, 1000, 2000, 5000, 10000};
    static const std::vector<int> ms{1, 10, 50, 100, 250, 500, 1000, 5000, 10000, 30000, 60000};
    return interval ? ms : cps;
}

double position(const Settings &prefs) {
    const auto &scale = steps(prefs.interval);
    size_t i = 1;
    while (i + 1 < scale.size() && scale[i] < prefs.rate)
        ++i;
    double ratio = double(prefs.rate - scale[i - 1]) / (scale[i] - scale[i - 1]);
    return (static_cast<double>(i - 1) + ratio) / static_cast<double>(scale.size() - 1);
}

LRESULT CALLBACK rulerProc(HWND hwnd, UINT msg, WPARAM key, LPARAM param, UINT_PTR, DWORD_PTR) {
    switch (msg) {
    case WM_ERASEBKGND:
        return 1;
    case WM_PAINT: {
        PAINTSTRUCT ps{};
        HDC dc = BeginPaint(hwnd, &ps);
        panel.paintRuler(hwnd, dc);
        EndPaint(hwnd, &ps);
        return 0;
    }
    case WM_PRINTCLIENT:
        panel.paintRuler(hwnd, reinterpret_cast<HDC>(key));
        return 0;
    case WM_LBUTTONDOWN:
        SetFocus(hwnd);
        SetCapture(hwnd);
        panel.moveRuler(static_cast<short>(LOWORD(param)));
        return 0;
    case WM_MOUSEMOVE:
        if (GetCapture() == hwnd) panel.moveRuler(static_cast<short>(LOWORD(param)));
        return 0;
    case WM_LBUTTONUP:
        if (GetCapture() == hwnd) ReleaseCapture();
        panel.prefs.save();
        return 0;
    case WM_KEYDOWN: {
        int value = panel.prefs.rate;
        switch (key) {
        case VK_HOME:
            value = 1;
            break;
        case VK_END:
            value = panel.prefs.maximum();
            break;
        case VK_UP:
        case VK_RIGHT:
            ++value;
            break;
        case VK_DOWN:
        case VK_LEFT:
            --value;
            break;
        case VK_PRIOR:
            value += 10;
            break;
        case VK_NEXT:
            value -= 10;
            break;
        default:
            return DefSubclassProc(hwnd, msg, key, param);
        }
        panel.selectRate(value);
        panel.prefs.save();
        return 0;
    }
    case WM_GETDLGCODE:
        return DLGC_WANTARROWS;
    case WM_SETFOCUS:
    case WM_KILLFOCUS:
        InvalidateRect(hwnd, nullptr, FALSE);
        break;
    }
    return DefSubclassProc(hwnd, msg, key, param);
}

LRESULT CALLBACK buttonProc(HWND hwnd, UINT msg, WPARAM key, LPARAM param, UINT_PTR, DWORD_PTR) {
    if (msg == WM_MOUSEMOVE) {
        INPUT_MESSAGE_SOURCE source{};
        bool touch = GetCurrentInputMessageSource(&source) && source.deviceType == IMDT_TOUCH;
        if (touch) {
            if (RemovePropW(hwnd, L"KnellHover")) InvalidateRect(hwnd, nullptr, FALSE);
        } else if (!GetPropW(hwnd, L"KnellHover")) {
            TRACKMOUSEEVENT event{sizeof(TRACKMOUSEEVENT), TME_LEAVE, hwnd, 0};
            if (TrackMouseEvent(&event)) SetPropW(hwnd, L"KnellHover", reinterpret_cast<HANDLE>(1));
            InvalidateRect(hwnd, nullptr, FALSE);
        }
    }
    if (msg == WM_MOUSELEAVE || msg == WM_NCDESTROY) {
        RemovePropW(hwnd, L"KnellHover");
        if (msg == WM_MOUSELEAVE) InvalidateRect(hwnd, nullptr, FALSE);
    }
    if (msg == WM_SETCURSOR && IsWindowEnabled(hwnd)) {
        SetCursor(LoadCursorW(nullptr, IDC_HAND));
        return TRUE;
    }
    return DefSubclassProc(hwnd, msg, key, param);
}

std::wstring compact(int value, bool interval) {
    return value >= 1000 ? std::to_wstring(value / 1000) + (interval ? L"s" : L"k") : std::to_wstring(value);
}
}

void Panel::text(int id, const std::wstring &s) const {
    wchar_t current[256]{};
    GetWindowTextW(control(id), current, 256);
    if (s != current) {
        SetWindowTextW(control(id), s.c_str());
        if (id != Message) InvalidateRect(control(id), nullptr, FALSE);
    }
}

void Panel::build() {
    background = CreateSolidBrush(bg);
    field = CreateSolidBrush(RGB(16, 16, 16));
    auto add = [&](int id, LPCWSTR type, LPCWSTR name, DWORD style) {
        return CreateWindowExW(0, type, name, WS_VISIBLE | WS_CHILD | WS_TABSTOP | style, 0, 0, 0, 0, window,
                               reinterpret_cast<HMENU>(static_cast<INT_PTR>(id)), GetModuleHandleW(nullptr),
                               nullptr);
    };
    auto button = [&](int id, LPCWSTR name) {
        HWND child = add(id, L"BUTTON", name, BS_OWNERDRAW);
        SetWindowSubclass(child, buttonProc, 1, 0);
    };
    button(About, (L"v" + version()).c_str());
    button(Minus, L"Decrease speed");
    add(Rate, L"EDIT", L"", ES_NUMBER | ES_CENTER | ES_AUTOHSCROLL);
    SendMessageW(control(Rate), EM_SETLIMITTEXT, 15, 0);
    button(Unit, L"clicks / sec");
    button(Plus, L"Increase speed");
    HWND track = add(Ruler, TRACKBAR_CLASSW, L"Click rate", TBS_NOTICKS);
    SetWindowSubclass(track, rulerProc, 1, 0);
    button(Left, L"Left");
    button(Middle, L"Middle");
    button(Right, L"Right");
    add(Limit, L"EDIT", L"", ES_NUMBER | ES_CENTER | ES_AUTOHSCROLL);
    SendMessageW(control(Limit), EM_SETLIMITTEXT, 15, 0);
    button(Repeat, L"Until stopped");
    button(Shortcut, L"Ctrl + Shift + Space");
    button(Test, L"Test");
    button(Action, L"Start in 3s");
    CreateWindowExW(0, L"STATIC", L"", WS_VISIBLE | WS_CHILD | SS_CENTER | SS_CENTERIMAGE | SS_NOPREFIX, 0, 0,
                    0, 0, window, reinterpret_cast<HMENU>(static_cast<INT_PTR>(Message)),
                    GetModuleHandleW(nullptr), nullptr);
    IAccPropServices *names = nullptr;
    if (SUCCEEDED(CoCreateInstance(CLSID_AccPropServices, nullptr, CLSCTX_INPROC_SERVER, IID_IAccPropServices,
                                   reinterpret_cast<void **>(&names)))) {
        auto name = [&](int id, LPCWSTR accessibleName) {
            names->SetHwndPropStr(control(id), static_cast<DWORD>(OBJID_CLIENT), CHILDID_SELF, PROPID_ACC_NAME,
                                  accessibleName);
        };
        name(Rate, L"Click rate or interval");
        name(Limit, L"Number of clicks");
        name(Ruler, L"Adjust click rate or interval");
        name(About, L"Check for updates");
        names->Release();
    }
    layout();
    refresh();
}

void Panel::clearFonts() {
    for (HFONT font : {normal, medium, large, title, captionFont, symbols})
        if (font) DeleteObject(font);
}

void Panel::layout() {
    auto font = [&](int size, int weight, LPCWSTR name = L"Segoe UI") {
        return CreateFontW(-px(size), 0, 0, 0, weight, FALSE, FALSE, FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS,
                           CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY, DEFAULT_PITCH, name);
    };
    clearFonts();
    captionFont = font(12, FW_NORMAL);
    normal = font(14, FW_NORMAL);
    medium = font(15, FW_SEMIBOLD);
    title = font(24, FW_BOLD);
    large = font(43, FW_SEMIBOLD);
    symbols = font(23, FW_NORMAL);
    auto place = [&](int id, int x, int y, int w, int h, HFONT face) {
        HWND child = control(id);
        SendMessageW(child, WM_SETFONT, reinterpret_cast<WPARAM>(face), FALSE);
        MoveWindow(child, px(x), px(y), px(w), px(h), TRUE);
    };
    int badge = std::clamp(22 + static_cast<int>(version().size()) * 7, 68, 136);
    place(About, 141, 22, badge, 30, captionFont);
    place(Minus, 22, 86, 40, 40, symbols);
    layoutRate();
    place(Unit, 213, 75, 142, 32, medium);
    place(Plus, 366, 86, 40, 40, symbols);
    place(Ruler, 16, 141, 396, 62, captionFont);
    place(Left, 211, 224, 58, 32, normal);
    place(Middle, 270, 224, 65, 32, normal);
    place(Right, 336, 224, 58, 32, normal);
    place(Limit, 201, 280, 84, 21, medium);
    place(Repeat, prefs.limit ? 294 : 211, 274, prefs.limit ? 100 : 183, 32, medium);
    place(Shortcut, 180, 324, 214, 32, medium);
    place(Message, 10, 370, 408, 35, normal);
    place(Test, 22, 414, 108, 44, medium);
    place(Action, 140, 414, 266, 44, medium);
    InvalidateRect(window, nullptr, TRUE);
}

void Panel::layoutRate() const {
    auto rateControl = control(Rate);
    bool longInput = GetWindowTextLengthW(rateControl) > 5;
    SetWindowFont(rateControl, longInput ? medium : large, FALSE);
    MoveWindow(rateControl, px(68), px(longInput ? 95 : 77), px(140), px(longInput ? 22 : 58), TRUE);
}

void Panel::paint(HDC dc) const {
    auto rect = [this](int x, int y, int w, int h) { return RECT{px(x), px(y), px(x + w), px(y + h)}; };
    RECT bounds{};
    GetClientRect(window, &bounds);
    fill(dc, bounds, bg);
    DrawIconEx(dc, px(22), px(18), icon, px(39), px(39), 0, nullptr, DI_NORMAL);
    label(dc, rect(72, 17, 63, 39), L"Knell", title, ink);
    std::wstring state = !bound ? L"Shortcut busy" : L"Ready";
    bool invalid = invalidRate || invalidLimit;
    if (invalid) state = L"Check input";
    if (phase == Phase::Waiting) state = L"Release keys";
    if (phase == Phase::Aiming) state = L"Starting in " + std::to_wstring(countdown);
    if (phase == Phase::Testing) state = L"Testing";
    if (phase == Phase::Clicking) state = L"Clicking";
    auto status = rect(215, 19, 191, 35);
    label(dc, status, state, medium, muted, DT_RIGHT);
    SIZE size{};
    auto previous = SelectObject(dc, medium);
    GetTextExtentPoint32W(dc, state.c_str(), static_cast<int>(state.size()), &size);
    SelectObject(dc, previous);
    status.right -= size.cx + px(8);
    auto dot = busy() ? accent : invalid || !bound ? RGB(230, 153, 33) : RGB(57, 190, 112);
    label(dc, status, L"●", medium, dot, DT_RIGHT);
    wchar_t alt[48]{};
    bool perMinute = prefs.interval && prefs.rate > 1000;
    double other = (perMinute ? 60000.0 : 1000.0) / prefs.rate;
    swprintf_s(alt, 48, L"%.2f", other);
    std::wstring alternate(alt);
    while (alternate.back() == L'0')
        alternate.pop_back();
    if (alternate.back() == L'.') alternate.pop_back();
    alternate += !prefs.interval ? L" ms apart" : (perMinute ? L" / min" : L" / sec");
    if (!invalidRate) label(dc, rect(224, 107, 144, 24), alternate, normal, muted);
    rounded(dc, rect(22, 215, 384, 150), px(14), card, border);
    for (int y : {265, 315})
        fill(dc, rect(36, y, 356, 1), border);
    label(dc, rect(40, 215, 156, 50), L"Mouse button", medium, ink);
    label(dc, rect(40, 265, 150, 50), L"Repeat", medium, ink);
    label(dc, rect(40, 315, 140, 50), L"Shortcut", medium, ink);
    if (prefs.limit)
        rounded(dc, rect(194, 275, 98, 30), px(6), RGB(16, 16, 16),
                invalidLimit || GetFocus() == control(Limit) ? accent : border);
    if (invalidRate || GetFocus() == control(Rate)) fill(dc, rect(82, 135, 112, 2), accent);
}

void Panel::paintButton(const DRAWITEMSTRUCT &item) const {
    int id = static_cast<int>(item.CtlID);
    bool onCard = id >= Left && id <= Shortcut;
    bool active = id == Action, selected = id == Left + prefs.button;
    bool focused = (item.itemState & ODS_FOCUS) != 0, pressed = (item.itemState & ODS_SELECTED) != 0;
    bool disabled = (item.itemState & ODS_DISABLED) != 0;
    bool hover = !disabled && GetPropW(item.hwndItem, L"KnellHover") != nullptr;
    bool choice = id == Unit || id == Repeat || id == Shortcut;
    bool sign = id == Plus || id == Minus;
    HDC dc = item.hDC;
    RECT r = item.rcItem;
    COLORREF base = onCard ? card : bg;
    fill(dc, r, base);
    COLORREF surface = active     ? ink
                       : selected ? RGB(66, 66, 66)
                       : choice   ? base
                       : onCard   ? RGB(16, 16, 16)
                                  : card;
    if (hover) surface = active ? RGB(222, 222, 222) : selected ? RGB(80, 80, 80) : RGB(48, 48, 48);
    if (pressed) surface = active ? RGB(198, 198, 198) : RGB(63, 63, 63);
    if (active && disabled) surface = card;
    if (active && busy()) surface = pressed ? RGB(152, 44, 14) : hover ? RGB(195, 63, 22) : RGB(182, 53, 18);
    COLORREF outline = focused ? accent : sign || id == Test ? RGB(70, 70, 70) : surface;
    rounded(dc, r, px(onCard || id == About ? 6 : 9), surface, outline);
    wchar_t caption[128]{};
    GetWindowTextW(item.hwndItem, caption, 128);
    std::wstring s = sign ? (id == Plus ? L"+" : L"−") : caption;
    if (choice) {
        int x = r.right - px(16), y = r.bottom / 2 - px(2);
        POINT pts[]{{x - px(4), y}, {x, y + px(4)}, {x + px(4), y}};
        auto pen = CreatePen(PS_SOLID, px(2), muted);
        auto old = SelectObject(dc, pen);
        Polyline(dc, pts, 3);
        SelectObject(dc, old);
        DeleteObject(pen);
        r.right -= px(30);
        r.left += px(10);
    }
    COLORREF color = disabled                                                  ? RGB(136, 136, 136)
                     : active && !busy()                                       ? bg
                     : id == About || (id >= Left && id <= Right && !selected) ? muted
                                                                               : ink;
    auto font = reinterpret_cast<HFONT>(SendMessageW(item.hwndItem, WM_GETFONT, 0, 0));
    label(dc, r, s, font, color, !choice ? DT_CENTER : id == Unit ? DT_LEFT : DT_RIGHT);
}

void Panel::paintRuler(HWND ruler, HDC dc) const {
    RECT rect{};
    GetClientRect(ruler, &rect);
    fill(dc, rect, bg);
    int inset = px(18), span = rect.right - 2 * inset;
    int current = inset + static_cast<int>(std::lround(position(prefs) * span));
    const auto &scale = steps(prefs.interval);
    int divisions = static_cast<int>(scale.size() - 1);
    for (int i = 0; i <= divisions * 5; ++i) {
        int x = inset + MulDiv(i, span, divisions * 5);
        bool major = i % 5 == 0;
        COLORREF tone = x <= current ? accent : major ? RGB(145, 145, 145) : RGB(75, 75, 75);
        fill(dc, RECT{x, px(major ? 11 : 23), x + px(1), px(34)}, tone);
        if (major)
            label(dc, RECT{x - px(19), px(36), x + px(19), px(56)}, compact(scale[i / 5], prefs.interval),
                  captionFont, muted, DT_CENTER);
    }
    rounded(dc, RECT{current - px(2), px(5), current + px(2), px(37)}, px(1), accent, accent);
    if (GetFocus() == ruler) fill(dc, RECT{px(6), px(59), rect.right - px(6), px(61)}, accent);
}

void Panel::moveRuler(int x) {
    RECT rect{};
    GetClientRect(control(Ruler), &rect);
    const auto &scale = steps(prefs.interval);
    double pos = std::clamp(double(x - px(18)) / (rect.right - 2 * px(18)), 0.0, 1.0) *
                 static_cast<double>(scale.size() - 1);
    size_t left = std::min(static_cast<size_t>(pos), scale.size() - 2);
    selectRate(scale[left] + static_cast<int>(std::lround((pos - static_cast<double>(left)) *
                                                          (scale[left + 1] - scale[left]))));
}

void Panel::selectRate(int value) {
    bool wasInvalid = invalidRate;
    invalidRate = false;
    prefs.rate = std::clamp(value, 1, prefs.maximum());
    editing = true;
    text(Rate, std::to_wstring(prefs.rate));
    editing = false;
    SendMessageW(control(Ruler), TBM_SETRANGEMAX, FALSE, prefs.maximum());
    SendMessageW(control(Ruler), TBM_SETRANGEMIN, FALSE, 1);
    SendMessageW(control(Ruler), TBM_SETPOS, FALSE, prefs.rate);
    InvalidateRect(control(Ruler), nullptr, FALSE);
    RECT speed{px(212), px(107), px(368), px(132)};
    InvalidateRect(window, &speed, FALSE);
    updateFields();
    if (wasInvalid) {
        tell(L"");
        InvalidateRect(window, nullptr, FALSE);
    }
}

void Panel::updateFields() const {
    auto rateFont = GetWindowTextLengthW(control(Rate)) > 5 ? medium : large;
    if (GetWindowFont(control(Rate)) != rateFont) layoutRate();
    text(Unit, prefs.interval ? (prefs.rate == 1 ? L"millisecond" : L"milliseconds")
                              : (prefs.rate == 1 ? L"click / sec" : L"clicks / sec"));
    text(Repeat, prefs.limit == 0 ? L"Until stopped" : (prefs.limit == 1 ? L"click" : L"clicks"));
    EnableWindow(control(Test), !busy() && !invalidRate && !invalidLimit);
    EnableWindow(control(Action), busy() || (!invalidRate && !invalidLimit));
    EnableWindow(control(Minus), !busy() && prefs.rate > 1);
    EnableWindow(control(Plus), !busy() && prefs.rate < prefs.maximum());
}

void Panel::refresh() {
    if (!invalidRate) selectRate(prefs.rate);
    text(Minus, prefs.interval ? L"Decrease interval" : L"Decrease rate");
    text(Plus, prefs.interval ? L"Increase interval" : L"Increase rate");
    ShowWindow(control(Limit), prefs.limit ? SW_SHOW : SW_HIDE);
    if (prefs.limit && !invalidLimit) {
        editing = true;
        text(Limit, std::to_wstring(prefs.limit));
        editing = false;
    }
    MoveWindow(control(Repeat), px(prefs.limit ? 294 : 211), px(274), px(prefs.limit ? 100 : 183), px(32),
               TRUE);
    text(Shortcut, shortcuts[prefs.shortcut].label);
    text(Action, phase == Phase::Testing  ? L"Stop test"
                 : phase == Phase::Aiming ? L"Cancel countdown"
                 : busy()                 ? L"Stop clicking"
                                          : L"Start in 3s");
    for (int i = About; i < Test; ++i) {
        if (i == Minus || i == Plus) continue;
        EnableWindow(control(i), !busy() && !(i == About && checking));
        InvalidateRect(control(i), nullptr, FALSE);
    }
    updateFields();
    InvalidateRect(window, nullptr, FALSE);
    tray();
}
}
