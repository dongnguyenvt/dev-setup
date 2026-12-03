public class Contract
{
    private static int maxUser = 100;

    private static string getEnv(string key, string deft)
    {
        var val = Environment.GetEnvironmentVariable(key);
        if (string.IsNullOrEmpty(val))
            return deft;
        return val;
    }

    private static int atoi(string val)
    {
        try
        {
            return int.Parse(val);
        }
        catch (FormatException)
        {
            return 0;
        }
    }

    private static int constructor()
    {
        if (getEnv("DB_QVM_INITIALIZED", "") == "true")
        {
            Console.Error.WriteLine("contract is already initialized");
            return 1;
        }

        Console.Out.WriteLine($"DBW=QVM_INIT_MAXUSER={maxUser}");
        return 0;
    }

    private static int initialize()
    {
        if (getEnv("DB_QVM_INITIALIZED", "") != "true")
        {
            Console.Error.WriteLine("contract is not initialized");
            return 1;
        }

        maxUser = atoi(getEnv("DB_QVM_INIT_MAXUSER", "0"));
        return 0;
    }

    public static void Main(string[] args)
    {
        if (args.Length == 1 && args[0] == "construct")
        {
            Environment.Exit(constructor());
        }
        // THIS SAMPLE ONLY SUPPORTS THE "register" FUNCTION
        if (args.Length == 2 && args[0] == "register")
        {
            var ret = initialize();
            if (ret != 0)
            {
                Environment.Exit(ret);
            }
            // GET THE CURRENT USER'S NAME OR DEFAULT TO "unknown" IF THIS IS THE FIRST CALL
            var previousName = getEnv("DB_USER_CURRENT", "unknown");
            // GET THE TOTAL USER COUNT
            var totalUserCount = atoi(getEnv("DB_TOTALUSERS", "0"));
            if (totalUserCount + 1 > maxUser)
            {
                Console.Error.WriteLine("exceeded max user");
                Environment.Exit(1);
            }

            // WRITE PREVIOUS USER NAME TO STDOUT
            Console.Out.WriteLine($"OUT=prevname: {previousName}");
            // UPDATE CURRENT USER NAME BY WRITING IT TO DB
            Console.Out.WriteLine($"DBW=USER_CURRENT={args[1]}");
            // STORE USER NAME UNDER A STORAGE SLOT FOR PERSISTENCE (CURRENT GETS OVERWRITTEN ON EACH CALL)
            Console.Out.WriteLine($"DBW=USER_{totalUserCount}={args[1]}");
            // INCREMENT THE TOTAL USER COUNT
            Console.Out.WriteLine($"DBW=TOTALUSERS={totalUserCount + 1}");
            Environment.Exit(0);
        }

        if (args.Length >= 1)
        {
            Console.Error.WriteLine("Wrong CMD: " + args[0]);
            Environment.Exit(1);
        }

        Console.Error.WriteLine("Wrong args!");
        Environment.Exit(1);
    }
}
