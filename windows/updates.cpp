#include "knell.hpp"
#include <winhttp.h>
#include <optional>
#include <thread>

namespace knell {
namespace {
using Version = std::array<unsigned, 3>;

std::optional<Version> parse(const std::wstring &name) {
    Version parts{};
    size_t pos = 0;
    for (size_t i = 0; i < parts.size(); ++i) {
        if (i && (pos >= name.size() || name[pos++] != L'.')) return {};
        size_t begin = pos;
        while (pos < name.size() && name[pos] >= L'0' && name[pos] <= L'9') {
            if (pos - begin >= 5) return {};
            parts[i] = parts[i] * 10 + static_cast<unsigned>(name[pos++] - L'0');
        }
        if (pos == begin || (pos - begin > 1 && name[begin] == L'0')) return {};
    }
    if (pos != name.size()) return {};
    return parts;
}

struct Http {
    HINTERNET h;
    ~Http() {
        if (h) WinHttpCloseHandle(h);
    }
};

int compareLatest() {
    Http session{WinHttpOpen(L"Knell", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, nullptr, nullptr, 0)};
    if (!session.h) return -1;
    WinHttpSetTimeouts(session.h, 5000, 5000, 5000, 5000);
    Http host{WinHttpConnect(session.h, L"github.com", INTERNET_DEFAULT_HTTPS_PORT, 0)};
    if (!host.h) return -1;
    Http query{WinHttpOpenRequest(host.h, L"HEAD", L"/wlkr-si/knell/releases/latest", nullptr, nullptr, nullptr,
                                  WINHTTP_FLAG_SECURE)};
    DWORD disabled = WINHTTP_DISABLE_REDIRECTS | WINHTTP_DISABLE_COOKIES;
    if (!query.h || !WinHttpSetOption(query.h, WINHTTP_OPTION_DISABLE_FEATURE, &disabled, sizeof(disabled)) ||
        !WinHttpSendRequest(query.h, nullptr, 0, nullptr, 0, 0, 0) || !WinHttpReceiveResponse(query.h, nullptr))
        return -1;
    wchar_t location[256]{};
    DWORD length = sizeof(location);
    if (!WinHttpQueryHeaders(query.h, WINHTTP_QUERY_LOCATION, nullptr, location, &length, nullptr)) return -1;
    const std::wstring prefix = L"https://github.com/wlkr-si/knell/releases/tag/v";
    std::wstring url(location);
    if (url.compare(0, prefix.size(), prefix) != 0) return -1;
    auto remote = parse(url.substr(prefix.size()));
    auto installed = parse(version());
    if (!remote || !installed) return -1;
    return *remote > *installed ? 1 : 0;
}
}

std::wstring version() { return KNELL_VERSION; }

void checkVersion(HWND window) {
    std::thread([window] {
        int state = compareLatest();
        PostMessageW(window, UpdateResult, 0, state);
    }).detach();
}
}
