// voting: a yes/no ballot, one vote per account. See contracts/qvm/README.md.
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

    private static string Result()
    {
        var yes = DbInt("YES");
        var no = DbInt("NO");
        return $"OUT=result: yes={yes} no={no}";
    }

    private static void RequireOpen()
    {
        if (Db("OPEN") != "1")
        {
            throw new Failure("voting closed");
        }
    }

    private static void Construct(string id)
    {
        Emit("DBW=OWNER=" + id, "DBW=OPEN=1", "DBW=YES=0", "DBW=NO=0");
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
            case "vote" when args.Length == 2:
            {
                var id = SenderId();
                var choice = args[1];
                var total = choice switch
                {
                    "yes" => "YES",
                    "no" => "NO",
                    _ => throw new Failure("invalid choice"),
                };
                RequireOpen();
                if (Db("VT_" + id) != "")
                {
                    throw new Failure("already voted");
                }
                var n = DbInt(total);
                if (n >= MaxValue)
                {
                    throw new Failure("overflow");
                }
                Emit("OUT=vote: " + choice, $"DBW=VT_{id}={choice}", $"DBW={total}={n + 1}");
                break;
            }
            case "close" when args.Length == 1:
            {
                RequireOwner(SenderId());
                RequireOpen();
                Emit(Result(), "DBW=OPEN=0");
                break;
            }
            case "tally" when args.Length == 1:
            {
                Emit(Result());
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
