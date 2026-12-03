// storage: an owned single-value store. See contracts/qvm/README.md.
#include <cstdlib>
#include <iostream>
#include <string>
#include <vector>

namespace {

constexpr long long kMaxValue = 1000000000;
constexpr std::size_t kIdLen = 28;
const std::string kHexLower = "0123456789abcdef";

[[noreturn]] void fail(const std::string &msg) {
    std::cerr << "error: " << msg << '\n';
    std::exit(1);
}

std::string env(const std::string &name) {
    const char *v = std::getenv(name.c_str());
    return v ? v : "";
}

// db returns the storage value of key, or "" if it is unset.
std::string db(const std::string &key) {
    return env("DB_" + key);
}

bool consistsOf(const std::string &s, const std::string &chars) {
    return s.find_first_not_of(chars) == std::string::npos;
}

// senderId returns the first kIdLen hex digits of MSG_SENDER in lowercase.
std::string senderId() {
    const std::string s = env("MSG_SENDER");
    if (s.size() != 42 || !s.starts_with("0x") || !consistsOf(s.substr(2), kHexLower + "ABCDEF")) {
        fail("invalid sender");
    }
    std::string id = s.substr(2, kIdLen);
    for (char &c : id) {
        if (c >= 'A' && c <= 'F') {
            c = static_cast<char>(c - 'A' + 'a');
        }
    }
    return id;
}

long long dbInt(const std::string &key) {
    return std::strtoll(db(key).c_str(), nullptr, 10);
}

void requireOwner(const std::string &id) {
    if (db("OWNER") != id) {
        fail("not owner");
    }
}

std::string account(const std::string &s) {
    if (s.size() != kIdLen || !consistsOf(s, kHexLower)) {
        fail("invalid account");
    }
    return s;
}

std::string value(const std::string &s) {
    const std::string allowed = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_.-";
    if (s.empty() || s.size() > 32 || s.starts_with("0x") || s.starts_with("0X") || !consistsOf(s, allowed)) {
        fail("invalid value");
    }
    return s;
}

void construct(const std::string &id) {
    std::cout << "DBW=OWNER=" << id << '\n' << "DBW=VERSION=0\n";
}

} // namespace

int main(int argc, char *argv[]) {
    const std::vector<std::string> args(argv + 1, argv + argc);
    const bool initialized = db("QVM_INITIALIZED") == "true";
    if (args.size() == 1 && args[0] == "construct") {
        if (initialized) {
            fail("already initialized");
        }
        construct(senderId());
        return 0;
    }
    if (!initialized) {
        fail("not initialized");
    }
    const std::string method = args.empty() ? "" : args[0];
    if (method == "set" && args.size() == 2) {
        requireOwner(senderId());
        const std::string v = value(args[1]);
        std::cout << "OUT=value: " << v << '\n'
                  << "DBW=VALUE=" << v << '\n'
                  << "DBW=VERSION=" << dbInt("VERSION") + 1 << '\n';
    } else if (method == "get" && args.size() == 1) {
        const std::string v = db("VALUE");
        std::cout << "OUT=value: " << (v.empty() ? "none" : v) << '\n';
    } else if (method == "transferOwnership" && args.size() == 2) {
        requireOwner(senderId());
        const std::string to = account(args[1]);
        std::cout << "OUT=owner: " << to << '\n' << "DBW=OWNER=" << to << '\n';
    } else {
        fail("unknown command");
    }
    return 0;
}
