// Parts of the Hyprland plugin that do not depend on the compositor, kept
// apart so that tests/hyprland_selection.cpp can exercise them.
#pragma once
#include <fcntl.h>
#include <fstream>
#include <linux/input-event-codes.h>
#include <stdlib.h>
#include <string>
#include <unistd.h>
#include <vector>

namespace lorenz {
constexpr size_t maxPaths = 128;
constexpr size_t maxPayload = 256 * 1024;

// The settings dialog writes below XDG_CONFIG_HOME, or ~/.config when that is
// unset or not absolute; read the same file.
inline std::string configDirectory() {
    const char* xdg = getenv("XDG_CONFIG_HOME");
    if (xdg && xdg[0] == '/') return xdg;
    const char* home = getenv("HOME");
    return home && home[0] ? std::string(home) + "/.config" : std::string();
}

// install.sh puts the companion in ~/.local/bin, which a compositor started by
// a display manager often lacks in PATH. Prefer it, then let the PATH lookup
// decide. Isolated tests point LORENZ_BIN_DIR at freshly built binaries.
inline std::string desktopExecutable() {
    const char* dir = getenv("LORENZ_BIN_DIR");
    if (dir && dir[0]) return std::string(dir) + "/lorenz-desktop";
    const char* home = getenv("HOME");
    if (home && home[0]) {
        const auto local = std::string(home) + "/.local/bin/lorenz-desktop";
        if (access(local.c_str(), X_OK) == 0) return local;
    }
    return "lorenz-desktop";
}

// Match the companion's Wheels setting. An unavailable or duplicate key does
// not start a gesture; a configuration change is read on the next press.
inline std::string configuredMode(unsigned code) {
    std::string key;
    if (code == KEY_LEFTSHIFT || code == KEY_RIGHTSHIFT) key = "Shift";
    if (code == KEY_LEFTCTRL || code == KEY_RIGHTCTRL) key = "Control";
    if (code == KEY_LEFTALT || code == KEY_RIGHTALT) key = "Alt";
    if (key.empty()) return {};
    const auto directory = configDirectory();
    if (directory.empty()) return {};
    std::ifstream config(directory + "/lorenz/lorenz.conf");
    std::string line, section;
    std::string keys[] = {"Shift", "Control", "Alt"};
    while (std::getline(config, line)) {
        if (line == "[Wheels]") { section = "Wheels"; continue; }
        if (!line.empty() && line[0] == '[') { section.clear(); continue; }
        if (section != "Wheels") continue;
        auto eq = line.find('=');
        if (eq == std::string::npos) continue;
        auto name = line.substr(0, eq), value = line.substr(eq + 1);
        if (name == "Convert") keys[0] = value;
        if (name == "Tools") keys[1] = value;
        if (name == "Actions") keys[2] = value;
    }
    const std::string modes[] = {"convert", "tools", "actions"};
    for (int i = 0; i < 3; ++i)
        if (keys[i] == key) return modes[i];
    return {};
}

inline int hexDigit(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

// Local paths of a text/uri-list payload; remote URLs are skipped. More than
// maxPaths local paths rejects the whole selection: a truncated list would
// make the wheel act on part of what the user dragged.
inline std::vector<std::string> pathsFromUris(const std::string& data) {
    std::vector<std::string> paths;
    size_t start = 0;
    while (start < data.size()) {
        auto end = data.find('\n', start);
        if (end == std::string::npos) end = data.size();
        auto line = data.substr(start, end - start);
        start = end + 1;
        if (!line.empty() && line.back() == '\r') line.pop_back();
        if (line.rfind("file://", 0) != 0) continue;
        line.erase(0, 7);
        if (line.rfind("localhost/", 0) == 0) line.erase(0, 9);
        if (line.empty() || line[0] != '/') continue;
        std::string path;
        for (size_t i = 0; i < line.size(); ++i) {
            if (line[i] == '%' && i + 2 < line.size()) {
                const int hi = hexDigit(line[i+1]), lo = hexDigit(line[i+2]);
                if (hi >= 0 && lo >= 0) { path += char((hi << 4) | lo); i += 2; continue; }
            }
            path += line[i];
        }
        if (path.find('\0') != std::string::npos) continue;
        if (paths.size() == maxPaths) return {};
        paths.push_back(std::move(path));
    }
    return paths;
}

// Pipe handed to the drag source. Only the read end is non-blocking: the
// source writes with ordinary blocking calls, and a list longer than the pipe
// capacity must not be cut short.
inline bool openSelectionPipe(int fds[2]) {
    if (pipe2(fds, O_CLOEXEC) != 0) return false;
    if (fcntl(fds[0], F_SETFL, O_NONBLOCK) == 0) return true;
    close(fds[0]);
    close(fds[1]);
    return false;
}
}
