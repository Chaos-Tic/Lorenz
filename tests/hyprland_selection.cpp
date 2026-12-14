// Compositor-independent parts of the Hyprland plugin: settings location,
// companion lookup, URI list limits and the pipe given to the drag source.
#include "../integrations/hyprland/selection.h"
#include <cerrno>
#include <cstdio>
#include <filesystem>
#include <poll.h>
#include <sys/stat.h>
#include <thread>

static int failures = 0;
#define CHECK(condition) \
    do { if (!(condition)) { std::fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #condition); ++failures; } } while (0)

static std::string uriList(size_t count, size_t nameLength = 1) {
    std::string data;
    for (size_t i = 0; i < count; ++i)
        data += "file:///tmp/" + std::string(nameLength, 'a') + std::to_string(i) + ".png\r\n";
    return data;
}

int main() {
    namespace fs = std::filesystem;
    char pattern[] = "/tmp/lorenz-hyprland-test-XXXXXX";
    const fs::path root = mkdtemp(pattern);
    const fs::path home = root / "home", xdg = root / "xdg";
    fs::create_directories(home / ".config/lorenz");
    fs::create_directories(home / ".local/bin");
    fs::create_directories(xdg / "lorenz");
    setenv("HOME", home.c_str(), 1);
    unsetenv("LORENZ_BIN_DIR");

    // URI lists: decoding, remote URLs, and the 128-path limit.
    auto paths = lorenz::pathsFromUris("file:///tmp/a%20b.png\r\nhttps://example.org/x.png\r\nfile://localhost/tmp/c.png\n# note\nfile://host/tmp/d.png\n");
    CHECK(paths.size() == 2);
    CHECK(paths.size() == 2 && paths[0] == "/tmp/a b.png" && paths[1] == "/tmp/c.png");
    CHECK(lorenz::pathsFromUris("https://example.org/x.png\r\n").empty());
    CHECK(lorenz::pathsFromUris(uriList(128)).size() == 128);
    CHECK(lorenz::pathsFromUris(uriList(129)).empty());
    CHECK(lorenz::pathsFromUris(uriList(128) + "https://example.org/x.png\r\n").size() == 128);

    // Settings: the file below XDG_CONFIG_HOME wins over ~/.config.
    std::ofstream(home / ".config/lorenz/lorenz.conf") << "[Wheels]\nConvert=Control\nTools=Shift\nActions=None\n";
    std::ofstream(xdg / "lorenz/lorenz.conf") << "[General]\nConvert=Shift\n[Wheels]\nConvert=Alt\nTools=None\n";
    unsetenv("XDG_CONFIG_HOME");
    CHECK(lorenz::configDirectory() == (home / ".config").string());
    CHECK(lorenz::configuredMode(KEY_LEFTSHIFT) == "tools");
    CHECK(lorenz::configuredMode(KEY_RIGHTCTRL) == "convert");
    CHECK(lorenz::configuredMode(KEY_LEFTALT).empty());
    setenv("XDG_CONFIG_HOME", "relative/config", 1);
    CHECK(lorenz::configDirectory() == (home / ".config").string());
    setenv("XDG_CONFIG_HOME", xdg.c_str(), 1);
    CHECK(lorenz::configDirectory() == xdg.string());
    CHECK(lorenz::configuredMode(KEY_LEFTALT) == "convert");
    CHECK(lorenz::configuredMode(KEY_LEFTCTRL).empty());   // Tools is off
    CHECK(lorenz::configuredMode(KEY_LEFTSHIFT).empty());  // Actions keeps Alt, taken by Convert
    CHECK(lorenz::configuredMode(KEY_A).empty());

    // Companion: ~/.local/bin is used even when PATH does not list it.
    CHECK(lorenz::desktopExecutable() == "lorenz-desktop");
    const auto local = home / ".local/bin/lorenz-desktop";
    std::ofstream(local) << "#!/bin/sh\n";
    CHECK(lorenz::desktopExecutable() == "lorenz-desktop");
    chmod(local.c_str(), 0755);
    CHECK(lorenz::desktopExecutable() == local.string());
    setenv("LORENZ_BIN_DIR", "/opt/build", 1);
    CHECK(lorenz::desktopExecutable() == "/opt/build/lorenz-desktop");

    // Pipe: a blocking writer delivers a list larger than the pipe capacity.
    int fds[2];
    CHECK(lorenz::openSelectionPipe(fds));
    CHECK((fcntl(fds[0], F_GETFL) & O_NONBLOCK) != 0);
    CHECK((fcntl(fds[1], F_GETFL) & O_NONBLOCK) == 0);
    CHECK((fcntl(fds[0], F_GETFD) & FD_CLOEXEC) != 0 && (fcntl(fds[1], F_GETFD) & FD_CLOEXEC) != 0);
    const auto sent = uriList(128, 1000);
    CHECK(sent.size() > 65536 && sent.size() <= lorenz::maxPayload);
    bool complete = false;
    std::thread writer([&] {
        // What an ordinary drag source does: one write, then close.
        complete = write(fds[1], sent.data(), sent.size()) == ssize_t(sent.size());
        close(fds[1]);
    });
    std::string received;
    for (bool open = true; open;) {
        pollfd item{fds[0], POLLIN, 0};
        if (poll(&item, 1, 5000) <= 0) break;
        char buffer[4096];
        for (;;) {
            const auto count = read(fds[0], buffer, sizeof(buffer));
            if (count > 0) received.append(buffer, count);
            else { open = count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK); break; }
        }
    }
    writer.join();
    close(fds[0]);
    CHECK(complete);
    CHECK(received == sent);
    paths = lorenz::pathsFromUris(received);
    CHECK(paths.size() == 128);
    CHECK(paths.size() == 128 && paths.back() == "/tmp/" + std::string(1000, 'a') + "127.png");

    fs::remove_all(root);
    if (failures) return 1;
    std::puts("hyprland selection: ok");
    return 0;
}
