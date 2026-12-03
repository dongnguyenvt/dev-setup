// token: a minimal fungible token. See contracts/qvm/README.md.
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

constexpr long long kInitialSupply = 1000000;

long long amount(const std::string &s) {
    if (s.empty() || s.size() > 10 || s[0] == '0' || !consistsOf(s, "0123456789")) {
        fail("invalid amount");
    }
    const long long n = std::strtoll(s.c_str(), nullptr, 10);
    if (n > kMaxValue) {
        fail("invalid amount");
    }
    return n;
}

void writeInt(const std::string &key, long long n) {
    std::cout << "DBW=" << key << '=' << n << '\n';
}

void construct(const std::string &id) {
    std::cout << "DBW=OWNER=" << id << '\n';
    writeInt("SUPPLY", kInitialSupply);
    writeInt("BAL_" + id, kInitialSupply);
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
    if (method == "transfer" && args.size() == 3) {
        const std::string from = senderId();
        const std::string to = account(args[1]);
        const long long amt = amount(args[2]);
        if (to == from) {
            fail("self transfer");
        }
        const long long fromBal = dbInt("BAL_" + from);
        const long long toBal = dbInt("BAL_" + to);
        if (fromBal < amt) {
            fail("insufficient balance");
        }
        if (toBal > kMaxValue - amt) {
            fail("overflow");
        }
        std::cout << "OUT=transfer: " << from << ' ' << to << ' ' << amt << '\n';
        writeInt("BAL_" + from, fromBal - amt);
        writeInt("BAL_" + to, toBal + amt);
    } else if (method == "mint" && args.size() == 3) {
        requireOwner(senderId());
        const std::string to = account(args[1]);
        const long long amt = amount(args[2]);
        const long long supply = dbInt("SUPPLY");
        const long long toBal = dbInt("BAL_" + to);
        if (supply > kMaxValue - amt || toBal > kMaxValue - amt) {
            fail("overflow");
        }
        std::cout << "OUT=mint: " << to << ' ' << amt << '\n';
        writeInt("SUPPLY", supply + amt);
        writeInt("BAL_" + to, toBal + amt);
    } else if (method == "burn" && args.size() == 2) {
        const std::string from = senderId();
        const long long amt = amount(args[1]);
        const long long bal = dbInt("BAL_" + from);
        if (bal < amt) {
            fail("insufficient balance");
        }
        long long supply = dbInt("SUPPLY") - amt;
        if (supply < 0) {
            supply = 0;
        }
        std::cout << "OUT=burn: " << from << ' ' << amt << '\n';
        writeInt("SUPPLY", supply);
        writeInt("BAL_" + from, bal - amt);
    } else if (method == "balanceOf" && args.size() == 2) {
        const std::string id = account(args[1]);
        std::cout << "OUT=balance: " << dbInt("BAL_" + id) << '\n';
    } else if (method == "totalSupply" && args.size() == 1) {
        std::cout << "OUT=supply: " << dbInt("SUPPLY") << '\n';
    } else {
        fail("unknown command");
    }
    return 0;
}
