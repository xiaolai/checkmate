#include "phone_stockfish.h"

#include <atomic>
#include <cerrno>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <filesystem>
#include <iostream>
#include <memory>
#include <mutex>
#include <streambuf>
#include <string>
#include <vector>

#include <TargetConditionals.h>
#include <pthread.h>
#include <unistd.h>
#if !TARGET_OS_IPHONE
#include <libproc.h>
#endif

#include "attacks.h"
#include "misc.h"
#include "position.h"
#include "tune.h"
#include "uci.h"

namespace {

class PipeIn: public std::streambuf {
   public:
    explicit PipeIn(int fd): fd(fd) {}

   protected:
    int_type underflow() override {
        if (gptr() < egptr()) return traits_type::to_int_type(*gptr());
        ssize_t n;
        do { n = ::read(fd, buffer, sizeof buffer); } while (n < 0 && errno == EINTR);
        if (n <= 0) return traits_type::eof();
        setg(buffer, buffer, buffer + n);
        return traits_type::to_int_type(*gptr());
    }

   private:
    int  fd;
    char buffer[4096];
};

class PipeOut: public std::streambuf {
   public:
    explicit PipeOut(int fd): fd(fd) {}

   protected:
    int_type overflow(int_type ch) override {
        if (traits_type::eq_int_type(ch, traits_type::eof())) return traits_type::not_eof(ch);
        char c = traits_type::to_char_type(ch);
        ssize_t n;
        do { n = ::write(fd, &c, 1); } while (n < 0 && errno == EINTR);
        if (n != 1) return traits_type::eof();
        return ch;
    }
    int sync() override { return 0; }

   private:
    int fd;
};

// Heap-owned so process exit does not destroy mutexes or joinable threads
// while the UCI loop is still running. Shutdown joins both threads first.
struct EngineState {
    int to_engine[2] = {-1, -1};
    int from_engine[2] = {-1, -1};
    PipeIn* input = nullptr;
    PipeOut* output = nullptr;
    std::streambuf* original_cin = nullptr;
    std::streambuf* original_cout = nullptr;
    pthread_t engine_thread{};
    pthread_t reader_thread{};
    bool engine_started = false;
    bool reader_started = false;
    std::atomic<unsigned long long> engine_pthread{0};
    std::mutex commands_lock;
    std::vector<std::string> commands;
    std::mutex lines_lock;
    std::condition_variable lines_ready;
    std::deque<std::string> lines;
    std::string argv0_storage;
    bool started = false;
};

EngineState* g = nullptr;

void write_all(int fd, const char* bytes, size_t left) {
    while (left > 0) {
        ssize_t n = ::write(fd, bytes, left);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return;
        bytes += n;
        left -= static_cast<size_t>(n);
    }
}

void* reader_main(void*) {
    std::string partial;
    char buffer[1024];
    while (true) {
        ssize_t n;
        do { n = ::read(g->from_engine[0], buffer, sizeof buffer); } while (n < 0 && errno == EINTR);
        if (n <= 0) return nullptr;
        std::lock_guard<std::mutex> lock(g->lines_lock);
        for (ssize_t i = 0; i < n; ++i) {
            if (buffer[i] == '\n') {
                g->lines.push_back(partial);
                partial.clear();
                g->lines_ready.notify_one();
            } else if (buffer[i] != '\r') {
                partial.push_back(buffer[i]);
            }
        }
    }
}

void* engine_main(void*) {
    g->engine_pthread.store(static_cast<unsigned long long>(reinterpret_cast<uintptr_t>(pthread_self())));
    Stockfish::Attacks::init();
    Stockfish::Position::init();
    char* argv[] = {g->argv0_storage.data(), nullptr};
    auto cli = Stockfish::CommandLine(1, argv);
    auto uci = std::make_unique<Stockfish::UCIEngine>(std::move(cli));
    Stockfish::Tune::init(uci->engine_options());
    uci->loop();
    return nullptr;
}

void shutdown_phone_stockfish() {
    if (g == nullptr || !g->started) return;
    g->started = false;
    write_all(g->to_engine[1], "quit\n", 5);
    if (g->engine_started) {
        pthread_join(g->engine_thread, nullptr);
        g->engine_started = false;
    }
    if (g->from_engine[1] >= 0) {
        ::close(g->from_engine[1]);
        g->from_engine[1] = -1;
    }
    if (g->reader_started) {
        pthread_join(g->reader_thread, nullptr);
        g->reader_started = false;
    }
    if (g->original_cin) std::cin.rdbuf(g->original_cin);
    if (g->original_cout) std::cout.rdbuf(g->original_cout);
}

}  // namespace

int phone_stockfish_start(const char* network_file) {
    if (g != nullptr && g->started) return 0;
    if (network_file == nullptr || network_file[0] == '\0') return -1;
    if (g == nullptr) g = new EngineState;
    if (::pipe(g->to_engine) != 0 || ::pipe(g->from_engine) != 0) return -1;
    std::ios_base::sync_with_stdio(false);
    g->original_cin = std::cin.rdbuf();
    g->original_cout = std::cout.rdbuf();
    g->input = new PipeIn(g->to_engine[0]);
    g->output = new PipeOut(g->from_engine[1]);
    std::cin.rdbuf(g->input);
    std::cout.rdbuf(g->output);
    g->argv0_storage = (std::filesystem::path(network_file).parent_path() / "phone-stockfish").string();
    if (pthread_create(&g->reader_thread, nullptr, reader_main, nullptr) != 0) return -1;
    g->reader_started = true;
    if (pthread_create(&g->engine_thread, nullptr, engine_main, nullptr) != 0) return -1;
    g->engine_started = true;
    g->started = true;
    std::atexit(shutdown_phone_stockfish);
    return 0;
}

void phone_stockfish_write(const char* line) {
    if (g == nullptr || !g->started || line == nullptr) return;
    std::string text(line);
    while (!text.empty() && (text.back() == '\n' || text.back() == '\r')) text.pop_back();
    {
        std::lock_guard<std::mutex> lock(g->commands_lock);
        g->commands.push_back(text);
    }
    text.push_back('\n');
    write_all(g->to_engine[1], text.data(), text.size());
}

int phone_stockfish_read_line(char* buffer, int capacity) {
    if (g == nullptr || !g->started || buffer == nullptr || capacity < 2) return -1;
    std::unique_lock<std::mutex> lock(g->lines_lock);
    if (!g->lines_ready.wait_for(lock, std::chrono::seconds(60), [] { return !g->lines.empty(); })) return -1;
    std::string text = std::move(g->lines.front());
    g->lines.pop_front();
    lock.unlock();
    int length = static_cast<int>(text.size());
    if (length >= capacity) length = capacity - 1;
    std::memcpy(buffer, text.data(), static_cast<size_t>(length));
    buffer[length] = '\0';
    return length;
}

unsigned long long phone_stockfish_engine_thread(void) {
    return g == nullptr ? 0 : g->engine_pthread.load();
}

int phone_stockfish_child_count(void) {
#if TARGET_OS_IPHONE
    return 0;
#else
    // A zero-size query returns a byte hint, not a pid count, and that hint moves
    // while the process is alive. Fill a buffer and count the pids the kernel wrote.
    int guess = proc_listchildpids(getpid(), nullptr, 0);
    if (guess < 0) return 0;
    int slots = guess / static_cast<int>(sizeof(pid_t));
    if (slots < 1) slots = 1;
    std::vector<pid_t> pids(static_cast<size_t>(slots) + 8, 0);
    int used = proc_listchildpids(getpid(), pids.data(), static_cast<int>(pids.size() * sizeof(pid_t)));
    if (used <= 0) return 0;
    int limit = used / static_cast<int>(sizeof(pid_t));
    if (limit > static_cast<int>(pids.size())) limit = static_cast<int>(pids.size());
    int count = 0;
    for (int i = 0; i < limit; ++i) if (pids[i] > 0) ++count;
    return count;
#endif
}

int phone_stockfish_command_count(void) {
    if (g == nullptr) return 0;
    std::lock_guard<std::mutex> lock(g->commands_lock);
    return static_cast<int>(g->commands.size());
}

int phone_stockfish_command(int index, char* buffer, int capacity) {
    if (g == nullptr || buffer == nullptr || capacity < 2) return -1;
    std::lock_guard<std::mutex> lock(g->commands_lock);
    if (index < 0 || index >= static_cast<int>(g->commands.size())) return -1;
    const std::string& text = g->commands[static_cast<size_t>(index)];
    int length = static_cast<int>(text.size());
    if (length >= capacity) length = capacity - 1;
    std::memcpy(buffer, text.data(), static_cast<size_t>(length));
    buffer[length] = '\0';
    return length;
}
