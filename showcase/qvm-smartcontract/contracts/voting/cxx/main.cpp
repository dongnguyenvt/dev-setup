// voting: a yes/no ballot, one vote per account. See contracts/qvm/README.md.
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

void printResult() {
    std::cout << "OUT=result: yes=" << dbInt("YES") << " no=" << dbInt("NO") << '\n';
}

void requireOpen() {
    if (db("OPEN") != "1") {
        fail("voting closed");
    }
}

void construct(const std::string &id) {
    std::cout << "DBW=OWNER=" << id << '\n' << "DBW=OPEN=1\nDBW=YES=0\nDBW=NO=0\n";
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
    if (method == "vote" && args.size() == 2) {
        const std::string id = senderId();
        const std::string choice = args[1];
        std::string total;
        if (choice == "yes") {
            total = "YES";
        } else if (choice == "no") {
            total = "NO";
        } else {
            fail("invalid choice");
        }
        requireOpen();
        if (!db("VT_" + id).empty()) {
            fail("already voted");
        }
        const long long n = dbInt(total);
        if (n >= kMaxValue) {
            fail("overflow");
        }
        std::cout << "OUT=vote: " << choice << '\n'
                  << "DBW=VT_" << id << '=' << choice << '\n'
                  << "DBW=" << total << '=' << n + 1 << '\n';
    } else if (method == "close" && args.size() == 1) {
        requireOwner(senderId());
        requireOpen();
        printResult();
        std::cout << "DBW=OPEN=0\n";
    } else if (method == "tally" && args.size() == 1) {
        printResult();
    } else {
        fail("unknown command");
    }
    return 0;
}
