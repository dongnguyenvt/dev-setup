// token: a minimal fungible token. See contracts/qvm/README.md.
using System;
using System.Globalization;

public class Contract
{
    private const long MaxValue = 1000000000;
    private const long InitialSupply = 1000000;

    private sealed class Failure : Exception
    {
        public Failure(string message) : base(message) { }
    }

    private static void Emit(params string[] lines)
    {
        foreach (var line in lines)
        {
            Console.Out.Write(line + "\n");
        }
    }

    private static bool IsHex(string s)
    {
        foreach (var c in s)
        {
            if (!(c >= '0' && c <= '9' || c >= 'a' && c <= 'f'))
            {
                return false;
            }
        }
        return true;
    }

    private static string GetEnv(string key)
    {
        return Environment.GetEnvironmentVariable(key) ?? "";
    }

    private static string SenderId()
    {
        var s = GetEnv("MSG_SENDER");
        if (s.Length != 42 || !s.StartsWith("0x", StringComparison.Ordinal) || !IsHex(s.Substring(2).ToLowerInvariant()))
        {
            throw new Failure("invalid sender");
        }
        return s.Substring(2, 28).ToLowerInvariant();
    }

    private static string Db(string key)
    {
        return GetEnv("DB_" + key);
    }

    private static long DbInt(string key)
    {
        long.TryParse(Db(key), NumberStyles.None, CultureInfo.InvariantCulture, out var n);
        return n;
    }

    private static void RequireOwner(string id)
    {
        if (Db("OWNER") != id)
        {
            throw new Failure("not owner");
        }
    }

    private static string Account(string s)
    {
        if (s.Length != 28 || !IsHex(s))
        {
            throw new Failure("invalid account");
        }
        return s;
    }

    private static long Amount(string s)
    {
        if (s.Length < 1 || s.Length > 10 || s[0] == '0')
        {
            throw new Failure("invalid amount");
        }
        foreach (var c in s)
        {
            if (!char.IsAsciiDigit(c))
            {
                throw new Failure("invalid amount");
            }
        }
        var n = long.Parse(s, NumberStyles.None, CultureInfo.InvariantCulture);
        if (n > MaxValue)
        {
            throw new Failure("invalid amount");
        }
        return n;
    }

    private static string Write(string key, long n)
    {
        return $"DBW={key}={n}";
    }

    private static void Construct(string id)
    {
        Emit("DBW=OWNER=" + id, Write("SUPPLY", InitialSupply), Write("BAL_" + id, InitialSupply));
    }

    private static void Run(string[] args)
    {
        var initialized = Db("QVM_INITIALIZED") == "true";
        if (args.Length == 1 && args[0] == "construct")
        {
            if (initialized)
            {
                throw new Failure("already initialized");
            }
            Construct(SenderId());
            return;
        }
        if (!initialized)
        {
            throw new Failure("not initialized");
        }
        var method = args.Length > 0 ? args[0] : "";
        switch (method)
        {
            case "transfer" when args.Length == 3:
            {
                var from = SenderId();
                var to = Account(args[1]);
                var amt = Amount(args[2]);
                if (to == from)
                {
                    throw new Failure("self transfer");
                }
                var fromBal = DbInt("BAL_" + from);
                var toBal = DbInt("BAL_" + to);
                if (fromBal < amt)
                {
                    throw new Failure("insufficient balance");
                }
                if (toBal > MaxValue - amt)
                {
                    throw new Failure("overflow");
                }
                Emit($"OUT=transfer: {from} {to} {amt}",
                    Write("BAL_" + from, fromBal - amt), Write("BAL_" + to, toBal + amt));
                break;
            }
            case "mint" when args.Length == 3:
            {
                RequireOwner(SenderId());
                var to = Account(args[1]);
                var amt = Amount(args[2]);
                var supply = DbInt("SUPPLY");
                var toBal = DbInt("BAL_" + to);
                if (supply > MaxValue - amt || toBal > MaxValue - amt)
                {
                    throw new Failure("overflow");
                }
                Emit($"OUT=mint: {to} {amt}", Write("SUPPLY", supply + amt), Write("BAL_" + to, toBal + amt));
                break;
            }
            case "burn" when args.Length == 2:
            {
                var from = SenderId();
                var amt = Amount(args[1]);
                var bal = DbInt("BAL_" + from);
                if (bal < amt)
                {
                    throw new Failure("insufficient balance");
                }
                var supply = Math.Max(DbInt("SUPPLY") - amt, 0);
                Emit($"OUT=burn: {from} {amt}", Write("SUPPLY", supply), Write("BAL_" + from, bal - amt));
                break;
            }
            case "balanceOf" when args.Length == 2:
            {
                var id = Account(args[1]);
                var bal = DbInt("BAL_" + id);
                Emit($"OUT=balance: {bal}");
                break;
            }
            case "totalSupply" when args.Length == 1:
            {
                var supply = DbInt("SUPPLY");
                Emit($"OUT=supply: {supply}");
                break;
            }
            default:
                throw new Failure("unknown command");
        }
    }

    public static int Main(string[] args)
    {
        try
        {
            Run(args);
            return 0;
        }
        catch (Failure e)
        {
            Console.Error.Write("error: " + e.Message + "\n");
            return 1;
        }
    }
}
