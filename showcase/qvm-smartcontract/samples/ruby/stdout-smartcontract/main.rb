$maxUser = 100

class Contract
  def getEnv(key, default)
    if key.is_a?(String)
      return ::ENV[key] || default
    end
    return default
  end

  def constructor()
    initialized = getEnv("DB_QVM_INITIALIZED", "unknown")
    if initialized == "true"
      STDERR.puts "contract is already initialized"
      return -1
    end

    puts "DBW=QVM_INIT_MAXUSER=%d" % [$maxUser]
    return 0
  end

  def initializeContract()
    initialized = getEnv("DB_QVM_INITIALIZED", "unknown")
    if initialized != "true"
      STDERR.puts "contract is not initialized"
      return -1
    end
    $maxUser = getEnv("DB_QVM_INIT_MAXUSER", "0").to_i
    return 0
  end

  def contract(args)
    if args.length == 1 && args[0] == "construct"
      exit(constructor())
    else
      ret = initializeContract()
      if ret != 0
        exit(ret)
      end
    end
    if args.length == 2 && args[0] == "register"
      # GET THE CURRENT USER'S NAME
      # OR DEFAULT TO "unknown" IF THIS IS THE FIRST CALL
      previousName = ::ENV["DB_USER_CURRENT"] || "unknown"
      # GET THE TOTAL USER COUNT
      totalUserCount = getEnv("DB_TOTALUSERS", "0").to_i
      if totalUserCount + 1 > $maxUser
        STDERR.puts "exceeded max user"
        exit(1)
      end
      # WRITE PREVIOUS USER NAME TO STDOUT
      puts "OUT=prevname: %s" % [previousName]
      # UPDATE CURRENT USER NAME BY WRITING IT TO DB
      puts "DBW=USER_CURRENT=%s" % [args[1]]
      # STORE USER NAME UNDER A STORAGE SLOT FOR PERSISTENCE (CURRENT GETS OVERWRITTEN ON EACH CALL)
      puts "DBW=USER_%d=%s" % [totalUserCount, args[1]]
      # INCREMENT THE TOTAL USER COUNT
      puts "DBW=TOTALUSERS=%d" % [totalUserCount + 1]
      exit(0)
    end
    if args.length >= 2
        STDERR.puts "Wrong CMD: %s" % [args[0]]
        exit(1)
    end
    STDERR.puts "Wrong args!"
    exit(1)
  end
end

c = Contract.new
c.contract(ARGV)
