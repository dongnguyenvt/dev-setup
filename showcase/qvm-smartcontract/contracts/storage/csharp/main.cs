// storage: an owned single-value store. See contracts/qvm/README.md.
using System;
using System.Globalization;

public class Contract
{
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

    private static string Value(string s)
    {
        if (s.Length < 1 || s.Length > 32 || s.StartsWith("0x", StringComparison.OrdinalIgnoreCase))
        {
            throw new Failure("invalid value");
        }
        foreach (var c in s)
        {
            if (!(char.IsAsciiLetterOrDigit(c) || c == '_' || c == '.' || c == '-'))
            {
                throw new Failure("invalid value");
            }
        }
        return s;
    }

    private static void Construct(string id)
    {
        Emit("DBW=OWNER=" + id, "DBW=VERSION=0");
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
            case "set" when args.Length == 2:
            {
                RequireOwner(SenderId());
                var v = Value(args[1]);
                var version = DbInt("VERSION") + 1;
                Emit("OUT=value: " + v, "DBW=VALUE=" + v, $"DBW=VERSION={version}");
                break;
            }
            case "get" when args.Length == 1:
            {
                var v = Db("VALUE");
                if (v == "")
                {
                    v = "none";
                }
                Emit("OUT=value: " + v);
                break;
            }
            case "transferOwnership" when args.Length == 2:
            {
                RequireOwner(SenderId());
                var to = Account(args[1]);
                Emit("OUT=owner: " + to, "DBW=OWNER=" + to);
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
