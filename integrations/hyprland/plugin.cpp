#include <src/plugins/PluginAPI.hpp>
#include <src/protocols/core/DataDevice.hpp>
#include <src/event/EventBus.hpp>
#include <src/Compositor.hpp>
#include <src/managers/input/InputManager.hpp>
#include <src/desktop/view/window/Window.hpp>
#include <src/desktop/view/window/WindowMetadata.hpp>
#include <src/desktop/view/window/WindowBackend.hpp>
#include <src/layout/target/WindowTarget.hpp>
#include <src/state/MonitorState.hpp>
#include <linux/input-event-codes.h>
#include <algorithm>
#include <chrono>
#include <cerrno>
#include <dlfcn.h>
#include <fcntl.h>
#include <fstream>
#include <spawn.h>
#include <stdexcept>
#include <string>
#include <sys/wait.h>
#include <unistd.h>
#include <vector>

extern char** environ;

namespace {
HANDLE handle = nullptr;
CFunctionHook* dragHook = nullptr;
CHyprSignalListener keyListener;
CHyprSignalListener tickListener;
CHyprSignalListener windowListener;
WP<CWLDataSourceResource> dragSource;
int readFd = -1;
wl_event_source* readEvent = nullptr;
wl_event_source* readTimer = nullptr;
std::string payload;
std::string wheelMode;
pid_t wheelPid = -1;
bool wheelPending = false;
Vector2D wheelAnchor;
PHLWINDOWREF wheelWindow;
std::chrono::steady_clock::time_point positionAt;

using StartDrag = void (*)(CWLDataDeviceProtocol*, WP<CWLDataSourceResource>, SP<CWLSurfaceResource>, SP<CWLSurfaceResource>);

void clearRead() {
    if (readEvent) wl_event_source_remove(readEvent);
    if (readTimer) wl_event_source_remove(readTimer);
    readEvent = nullptr;
    readTimer = nullptr;
    if (readFd >= 0) close(readFd);
    readFd = -1;
    payload.clear();
    wheelMode.clear();
}

// Match the companion's Wheels setting. An unavailable or duplicate key does
// not start a gesture; a configuration change is read on the next press.
std::string configuredMode(unsigned code) {
    std::string key;
    if (code == KEY_LEFTSHIFT || code == KEY_RIGHTSHIFT) key = "Shift";
    if (code == KEY_LEFTCTRL || code == KEY_RIGHTCTRL) key = "Control";
    if (code == KEY_LEFTALT || code == KEY_RIGHTALT) key = "Alt";
    if (key.empty()) return {};
    const char* home = getenv("HOME");
    if (!home) return {};
    std::ifstream config(std::string(home) + "/.config/lorenz/lorenz.conf");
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

int hexDigit(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

std::vector<std::string> pathsFromUris(const std::string& data) {
    std::vector<std::string> paths;
    size_t start = 0;
    while (start < data.size() && paths.size() < 128) {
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
        if (path.find('\0') == std::string::npos) paths.push_back(std::move(path));
    }
    return paths;
}

void launchWheel(const std::vector<std::string>& paths) {
    if (paths.empty()) return;
    PROTO::data->abortDndIfPresent();
    std::vector<std::string> args{"lorenz-desktop", "--wheel", wheelMode, "--"};
    args.insert(args.end(), paths.begin(), paths.end());
    std::vector<char*> argv;
    for (auto& arg : args) argv.push_back(arg.data());
    argv.push_back(nullptr);
    std::vector<std::string> environment;
    for (char** item = environ; *item; ++item) {
        std::string value(*item);
        if (value.rfind("WAYLAND_DISPLAY=", 0) == 0 || value.rfind("HYPRLAND_INSTANCE_SIGNATURE=", 0) == 0) continue;
        environment.push_back(std::move(value));
    }
    environment.push_back("WAYLAND_DISPLAY=" + g_pCompositor->m_wlDisplaySocket);
    environment.push_back("HYPRLAND_INSTANCE_SIGNATURE=" + g_pCompositor->m_instanceSignature);
    std::vector<char*> envp;
    for (auto& item : environment) envp.push_back(item.data());
    envp.push_back(nullptr);
    wheelPending = posix_spawnp(&wheelPid, "lorenz-desktop", nullptr, nullptr, argv.data(), envp.data()) == 0;
    if (!wheelPending) wheelPid = -1;
}

void onWindow(PHLWINDOW window) {
    if (!wheelPending || !window || window->backend().pid() != wheelPid || window->metadata().appID() != "lorenz-desktop") return;
    wheelPending = false;
    wheelWindow = window;
    positionAt = std::chrono::steady_clock::now() + std::chrono::milliseconds(250);
}

void onTick() {
    if (wheelPid > 0 && waitpid(wheelPid, nullptr, WNOHANG) == wheelPid) { wheelPid = -1; wheelPending = false; }
    if (wheelWindow && std::chrono::steady_clock::now() >= positionAt) {
        auto window = wheelWindow.lock();
        wheelWindow.reset();
        if (!window) return;
        auto target = window->windowTarget();
        if (!target) return;
        const auto box = target->position();
        if (box.w <= 0 || box.h <= 0) return;
        double x = wheelAnchor.x - box.w / 2, y = wheelAnchor.y - box.h / 2;
        if (auto monitor = State::monitorState()->query().vec(wheelAnchor).run()) {
            x = std::clamp(x, monitor->m_position.x, std::max(monitor->m_position.x, monitor->m_position.x + monitor->m_size.x - box.w));
            y = std::clamp(y, monitor->m_position.y, std::max(monitor->m_position.y, monitor->m_position.y + monitor->m_size.y - box.h));
        }
        target->setPositionGlobal(CBox(x, y, box.w, box.h));
    }
}

int onRead(int, uint32_t, void*) {
    if (readFd < 0 || !PROTO::data->dndActive()) { clearRead(); return 0; }
    char buffer[4096];
    for (;;) {
        const auto count = read(readFd, buffer, sizeof(buffer));
        if (count > 0) {
            payload.append(buffer, count);
            if (payload.size() > 256 * 1024) { clearRead(); return 0; }
        } else if (count == 0) {
            const auto paths = pathsFromUris(payload);
            launchWheel(paths);
            clearRead();
            return 0;
        } else if (errno == EAGAIN || errno == EWOULDBLOCK) return 0;
        else { clearRead(); return 0; }
    }
}

int onTimeout(void*) { clearRead(); return 0; }

void onKey(IKeyboard::SKeyEvent event, Event::SCallbackInfo&) {
    if (event.state != WL_KEYBOARD_KEY_STATE_PRESSED || readFd >= 0 || !PROTO::data->dndActive()) return;
    auto source = dragSource.lock();
    if (!source) return;
    wheelMode = configuredMode(event.keycode);
    if (wheelMode.empty()) return;
    wheelAnchor = g_pInputManager->getMouseCoordsInternal();
    const auto mimes = source->mimes();
    if (std::find(mimes.begin(), mimes.end(), "text/uri-list") == mimes.end()) { wheelMode.clear(); return; }
    int pipeFd[2];
    if (pipe2(pipeFd, O_CLOEXEC | O_NONBLOCK) != 0) { wheelMode.clear(); return; }
    readFd = pipeFd[0];
    readEvent = wl_event_loop_add_fd(g_pCompositor->m_wlEventLoop, readFd, WL_EVENT_READABLE, onRead, nullptr);
    readTimer = wl_event_loop_add_timer(g_pCompositor->m_wlEventLoop, onTimeout, nullptr);
    if (!readEvent || !readTimer) { clearRead(); close(pipeFd[1]); return; }
    wl_event_source_timer_update(readTimer, 5000);
    source->send("text/uri-list", Hyprutils::OS::CFileDescriptor(pipeFd[1]));
}

void onDrag(CWLDataDeviceProtocol* self, WP<CWLDataSourceResource> source,
            SP<CWLSurfaceResource> surface, SP<CWLSurfaceResource> origin) {
    clearRead();
    dragSource = source;
    reinterpret_cast<StartDrag>(dragHook->m_original)(self, source, std::move(surface), std::move(origin));
}
}

extern "C" EXPORT std::string PLUGIN_API_VERSION() { return HYPRLAND_API_VERSION; }

extern "C" EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE h) {
    handle = h;
    auto address = dlsym(RTLD_DEFAULT, "_ZN21CWLDataDeviceProtocol12initiateDragEN9Hyprutils6Memory12CWeakPointerI21CWLDataSourceResourceEENS1_14CSharedPointerI18CWLSurfaceResourceEES7_");
    if (!address) throw std::runtime_error("Lorenz: incompatible Hyprland drag API");
    dragHook = HyprlandAPI::createFunctionHook(h, address, reinterpret_cast<void*>(&onDrag));
    if (!dragHook || !dragHook->hook()) throw std::runtime_error("Lorenz: cannot hook drag source");
    keyListener = Event::bus()->m_events.input.keyboard.key.listen(onKey);
    tickListener = Event::bus()->m_events.tick.listen(onTick);
    windowListener = Event::bus()->m_events.window.openLate.listen(onWindow);
    return {"Lorenz", "File drag wheel for Hyprland", "Chaos-Tic", "0.1"};
}

extern "C" EXPORT void PLUGIN_EXIT() {
    keyListener.reset();
    tickListener.reset();
    windowListener.reset();
    clearRead();
    dragSource.reset();
    wheelWindow.reset();
    if (handle && dragHook) HyprlandAPI::removeFunctionHook(handle, dragHook);
}
