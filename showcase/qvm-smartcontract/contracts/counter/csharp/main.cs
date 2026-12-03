// counter: a shared counter. See contracts/qvm/README.md.
using System;
using System.Globalization;

public class Contract
{
    private const long MaxValue = 1000000000;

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

    private static void SetCount(long n)
    {
        Emit($"OUT=count: {n}", $"DBW=COUNT={n}");
    }

    private static void Construct(string id)
    {
        Emit("DBW=OWNER=" + id, "DBW=COUNT=0");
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
            case "increment" when args.Length == 1:
            {
                var n = DbInt("COUNT");
                if (n >= MaxValue)
                {
                    throw new Failure("overflow");
                }
                SetCount(n + 1);
                break;
            }
            case "decrement" when args.Length == 1:
            {
                var n = DbInt("COUNT");
                if (n <= 0)
                {
                    throw new Failure("underflow");
                }
                SetCount(n - 1);
                break;
            }
            case "get" when args.Length == 1:
            {
                var n = DbInt("COUNT");
                Emit($"OUT=count: {n}");
                break;
            }
            case "reset" when args.Length == 1:
            {
                RequireOwner(SenderId());
                SetCount(0);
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
