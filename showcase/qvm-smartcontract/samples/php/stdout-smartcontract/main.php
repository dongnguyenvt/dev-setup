<?php
global $maxUser;
$maxUser = 100;

function constructor() {
  global $maxUser;
  $initialized = getenv("DB_QVM_INITIALIZED");
  if ($initialized != NULL && strcmp($initialized, "true") == 0) {
    fprintf(stderr, "contract is already initialized\n");
    return -1;
  }
  printf("DBW=QVM_INIT_MAXUSER=%d\n", $maxUser);
  return 0;
}

function initialize() {
  global $maxUser;
  $initialized = getenv("DB_QVM_INITIALIZED");
  if (!($initialized != NULL && strcmp($initialized, "true") == 0)) {
    // should not happen
    fprintf(stderr, "contract is not initialized\n");
    return -1;
  }
  $maxUser = (int) getenv("DB_QVM_INIT_MAXUSER");
  return 0;
}

class Contract
{
  public static function main($argv)
  {
    global $maxUser;
    if (count($argv) == 2 && strcmp($argv[1], "construct") == 0) {
      exit(constructor());
    } else {
      $ret = initialize();
      if ($ret != 0) {
        exit($ret);
      }
    }
    if (count($argv) == 3 && strcmp($argv[1], "register") == 0) {
      // GET THE CURRENT USER'S NAME
      $previousName = getenv("DB_USER_CURRENT");
      // OR DEFAULT TO "unknown" IF THIS IS THE FIRST CALL
      if ($previousName == NULL || strlen($previousName) == 0)
        $previousName = "unknown";
      // GET THE TOTAL USER COUNT
      $totalUserCount = (int) getenv("DB_TOTALUSERS");
      if ($totalUserCount + 1 > $maxUser) {
        fprintf(STDERR, "exceeded max user\n");
        exit(1);
      }
      // WRITE PREVIOUS USER NAME TO STDOUT
      printf("OUT=prevname: %s\n", $previousName);
      // UPDATE CURRENT USER NAME BY WRITING IT TO DB
      printf("DBW=USER_CURRENT=%s\n", $argv[2]);
      // STORE USER NAME UNDER A STORAGE SLOT FOR PERSISTENCE (CURRENT GETS OVERWRITTEN ON EACH CALL)
      printf("DBW=USER_%d=%s\n", $totalUserCount, $argv[2]);
      // INCREMENT THE TOTAL USER COUNT
      printf("DBW=TOTALUSERS=%d\n", $totalUserCount+1);
      exit(0);
    }
    if (count($argv) >= 2) {
      fprintf(STDERR, "Wrong CMD: %s\n", $argv[1]);
      exit(1);
    }
    fprintf(STDERR, "Wrong args!\n");
    exit(1);
  }
}

Contract::main($argv);
?>
