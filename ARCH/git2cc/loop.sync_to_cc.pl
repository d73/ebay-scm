#!/usr/bin/perl
$| = 1;

###################################################################################################
#
# Looping script to infinite loop and sleep the script which does work.  
#
# by Patrick Mrowczynski
#
# 14-Jun-2012 : Initial concept & implementation
# 28-Jun-2012 : Logging and e-mail notification
# 03-Jul-2012 : Removing test code
# 05-Jul-2012 : Bug fixing - uniqueness of error log
# 10-Jul-2012 : Adding ability to set daily messages (once per day)
# 16-Jul-2012 : Changing logging to take different messages
# 25-Sep-2012 : Forking parallel process
# 16-Oct-2012 : Working around API bug with pulling complete set of repositories via GitHub API
# 22-Oct-2014 : Using a generated cache file instead of ls-remote for checking github using ls-remote
#
###################################################################################################

### GLOBALS PREDEFINES
my $VERSION          = 0.1414038000;

my $PWD = `pwd`; chomp ($PWD);
my $FILE_LOGS        = "LOGS.txt";
my $FILE_LOGS_ERRORS = "ERROR.txt";
my $FILE_LOGS_DAILY  = "DAILY.txt";
my $DIR_TMP          = "$PWD/TMP";
my $DIR_LOGS         = "$PWD/LOGS";
my $DIR_CONTROL      = "$PWD/CONTROL";
my $DIR_LS_REMOTE    = "$PWD/LS-REMOTE";

my $SCRIPT     = "/git/repos/arch.git/git2cc/sync_to_cc.pl ";
my $SSH_SCRIPT = "/git/repos/arch.git/git2cc/get_urls_to_sync.pl";
my $CURL       = "/usr/bin/curl";
my $PS         = "/usr/bin/ps";
my $GREP       = "/usr/bin/grep";
my $LS         = "/usr/bin/ls";
my $GIT        = "/usr/bin/git";
my $PERL       = "/usr/bin/perl";

my $DIR_CONTROL = "$PWD/CONTROL";

my $TIME_SLEEP = 5;
my $TEST  = 0;
my $DEBUG = 0;
my $LOOP  = 0;
my $LIMIT_FORK = 12;

# my $MAX_LOOP = 5;  # 5 maximum runs - for testing...

### PASSED ARGUMENTS
my $args = "@ARGV";
if ($args =~ /-test/)
{ $TEST = 1;
  $DEBUG = 1;
}
if ($args =~ /-loop/)           { $LOOP = 1; }
if ($args =~ /-max (\d+)/)      { $MAX_LOOP = $1; }
if ($args =~ /-repos (\S+)/)    { $REPO_LIST = $1; }
if ($args =~ /--debug/)         { $DEBUG = 1; }
if ($args =~ /--time/)          { printf ("%s", time()); exit; }
if ($args =~ /--ver/)           { print "Version:  $VERSION\n"; exit; }
if ($args =~ /--force.sync/)    { $FORCE_SYNC = 1; }
if ($args =~ /-id (\d+)/)       { $ID = $1; }

my $TIME_START = time();

while ()
{
  my $TIME_LOCAL = localtime();
  print "START:  $TIME_LOCAL\n";

  $ITERATIONS++; 
  if (!$LOOP) { $TIME_START = time(); }
  my @ARRAY_REPOS = ();

  print "####################################################################\n";
  print "# SETUP & VALIDATION\n";
  print "#\n";
  print "# GRABBING UPDATES\n";	
  my $cmd_exec = "$GIT pull";
  if ($DEBUG) { print "CMD:  $cmd_exec\n"; }
  print "# ";
  print `$cmd_exec`;	

  ### DETERMINE IF CRITICAL DIRECTORIES EXIST
  {
    print "#\n";
    print "# CHECKING FOR CRITICAL DIRECTORIES\n";
    if (!-e "$DIR_CONTROL") 
    { print "# CREATING $DIR_CONTROL (for process management)\n";
      mkdir ("$DIR_CONTROL");
    } else
    { print "# EXISTS   $DIR_CONTROL (for process management)\n"; }

    if (!-e "$DIR_LOGS") 
    { print "# CREATING $DIR_LOGS (for long-term logging)\n";
      mkdir ("$DIR_LOGS");
    } else
    { print "# EXISTS   $DIR_LOGS (for long-term logging)\n"; }
	
    if (!-e "$DIR_TMP") 
    { print "# CREATING $DIR_TMP (for short-term logging)\n";
      mkdir ("$DIR_TMP");
    } else
    { print "# EXISTS   $DIR_TMP (for short-term logging)\n"; }	

    if (!-e "$DIR_LS_REMOTE") 
    { print "# CREATING $DIR_LS_REMOTE (for ls-remote caching)\n";
      mkdir ("$DIR_LS_REMOTE");
    } else
    { print "# EXISTS   $DIR_LS_REMOTE (for ls-remote caching)\n"; }		
	
  }
  
  ### GETTING LS-REMOTE INFORMATION TO VALIDATE AGAINST
  if (1)
  {
    print "# \n";
    print "# GETTING UNIQUE URLs (to reduce ls-remote count\n";
    print "# ";
    my $cmd_exec = "$PERL $SSH_SCRIPT";
    if ($DEBUG) { print "CMD:  $cmd_exec\n"; }
    print `$cmd_exec`;
  }
  
  sleep (5);
  ### PROCESS MANAGEMENT STATUS
  {
    my $cmd_exec = "ls $DIR_CONTROL";
	my @ARRAY_OUTPUT = `$cmd_exec`;
    @ARRAY_OUTPUT = ();
	if (@ARRAY_OUTPUT)
	{
	  print "# ALREADY RUNNING - VALIDATE\n";
	  foreach my $FILE (@ARRAY_OUTPUT)
	  {
	    my @OUT = ();
	    chomp ($FILE);
		my $cmd_exec = "cat $DIR_CONTROL/$FILE";
		my $PID = `$cmd_exec`;
		chomp ($PID);
        if ($PID)
		{
		  my $cmd_exec = "$PS -ef -p $PID";
		  @OUT = `$cmd_exec 2>1`;
		} else
		{ @OUT = ("ERROR - NO PID");
		}
		chomp (@OUT);
		if (!@OUT)
		{ printf ("#    %-20s [ %10s ] [ %-60s ]\n", $FILE, $PID, "ERROR:  $cmd_exec");		
		}
		elsif ($OUT[1])
		{ printf ("#    %-20s [ %10s ] [ %-60s ]\n", $FILE, $PID, $OUT[1]);
		} else
		{ printf ("#    %-20s [ %10s ] [ %-60s ]\n", $FILE, $PID, "@OUT");
		  unlink 
		}
	  }
	  print STDERR "# ERROR:  One or more control files exist.  Clear/Kill them to ensure you're not re-running this program\n";
	  print "####################################################################\n";
	  exit (255);
	}
  }
  print "####################################################################\n\n";

  ### GET LIST OF REPOSITORIES
  {
    my $cmd_exec = "$CURL -k -s https://e3d88e84feaaa2f893e23df9efadccd90f08b575\@github.scm.corp.ebay.com/api/v3/orgs/CLEARCASE/repos";
	my $cmd_exec = "$CURL -k -s https://e3d88e84feaaa2f893e23df9efadccd90f08b575\@github.scm.corp.ebay.com/SCM/scm.sync/raw/master/github/repos.txt | $GREP CLEARCASE";
	my $cmd_exec = "$CURL -k -s https://e3d88e84feaaa2f893e23df9efadccd90f08b575\@github.corp.ebay.com/SCM/scm.sync/raw/master/github/repos.txt | $GREP CLEARCASE";
	my $cmd_exec = "cat repos.txt | $GREP CLEARCASE";
	if ($DEBUG) { print "CMD:  $cmd_exec\n"; }
	
	
	my @ARRAY_OUTPUT = `$cmd_exec`;
	
	foreach (@ARRAY_OUTPUT)
	{
#	  if ($_ =~ /\"name\": \"(\S+)\"/)
	  if ($_ =~ /CLEARCASE\/(\S+)/)

	  {
	    my $REPO = $1;
		if ($REPO)
		{
		  $REPO =~ s/.git$//;
		  if ($REPO_LIST)
		  { 
		    if ($REPO_LIST =~ /$REPO/) 
			{ print "$REPO\n";
			  push (@ARRAY_REPOS, $REPO); 
			}
		  } else
		  { print "$REPO\n";
		    push (@ARRAY_REPOS, $REPO);
		  }
		}
	  }
	}
  }
  
  ### DATE STUFF
  $TIME_LOCAL =~ /(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)/;
  my $DAY          = $3;
  my $MONTH        = $2;
  my $YEAR         = $5;  
  my $TIME         = $4;
  my $DIR_LOGS_DAY = "$DAY-$MONTH-$YEAR";

  my $PPID = $$;
  print "[$PPID] [CONTROL] Parent / Control Process\n";
  
  if (!-e "$DIR_CONTROL") { mkdir ($DIR_CONTROL); }
  
  ### MAIN LOOP TO FORK CHILD PROCESSES, WITH THROTTLING
  for (my $j = 0; $j <= $#ARRAY_REPOS ; $j++)
  {
    my $REPO     = $ARRAY_REPOS[$j];
    my $REPO_URL = $ARRAY_REPOS_URL[$j];
    if ($REPO =~ /entities/) { next; }

    print "[$PPID] [CONTROL] Processing [$j / $#ARRAY_REPOS]\n";
	
	if (-e "$DIR_CONTROL/$REPO.pid")
	{
      print "[$PPID] [CONTROL] SKIPPING $REPO (in process)\n";	
	  next;
	} else
    {	
	
      my $CHILD_PID = fork();
      my $PID = $$;    

      if ($CHILD_PID)
      { # PARENT PROCESS HERE
        push (@ARRAY_CHILD_PIDS, $CHILD_PID);
	    push (@ARRAY_CHILD_REPOS, $REPO);
      } else
	  { # CHILD PROCESS HERE
	    my $PID = $$;	  

	    print "\t[$PID] [$REPO] RUNNING $ITERATIONS\n";
	    open (OUTFILE, ">$DIR_CONTROL/$REPO.pid");
		print OUTFILE "$PID";
	    close (OUTFILE);

        my $LOCAL_DATE = localtime();
        my $LOCAL_TIME = time();

		$TESTING = 0;
		
        if (!$TESTING)		
        {		
          ### REAL PROGRAM EXECUTION TO AND OUTPUT GATHERING
          my $cmd_exec   = "$PERL $SCRIPT -loop -repo $REPO";
		  if ($FORCE_SYNC) { $cmd_exec .= " --force_sync"; }
		  if ($ID)         { $cmd_exec .= " -id $ID"; }
		  $cmd_exec  .= " 2>\&1";
		  print "  CMD:  $cmd_exec\n";

		  if (1 == 2)
		  {
		    ### FORCE SYNC EVERY 600 TIMES (about 12 hours)
			my $DIV = $ITERATIONS % 600;
			if ($DIV == 0) { $cmd_exec .= " --force-sync"; }
		  }
          # my @ARRAY_OUTPUT = `$cmd_exec 2>&1`;	  
          open (OUTFILE, ">>$DIR_TMP/$REPO.txt");
          open (INSTREAM, "$cmd_exec |");
          while (<INSTREAM>)
          {
            my $LINE = $_;
            chomp ($LINE);
#            print "\t[$PID] [$REPO] $LINE\n";
            print OUTFILE "[ $LOCAL_TIME : $LOCAL_DATE ] \t $LINE\n";
          } 
          close (INSTREAM);
          close (OUTFILE);
        } else
        {
          
		  my $cmd_exec = "echo [ $LOCAL_DATE : $LOCAL_TIME ] >> $DIR_TMP/$REPO.txt";
		  print `$cmd_exec`;
	      if ($REPO =~ /jars/) { sleep (90); } else { sleep (5); }
        }		
        ### TRANSITION TEMP LOGS TO PERM ONES
        if (-e "$DIR_TMP/$REPO.txt")
        {
          open (OUTFILE, ">$DIR_LOGS/$REPO.txt");
          open (INFILE, "<$DIR_TMP/$REPO.txt");
          while (<INFILE>)
          {
            my $LINE = $_;
            chomp ($LINE);
            print OUTFILE "$LINE\n";
          }
          close (OUTFILE);
          close (INFILE);
          unlink ("$DIR_TMP/$REPO.txt");		
        }	
	    unlink ("$DIR_CONTROL/$REPO.pid");
	    print "\t[$PID] [$REPO] DONE\n";
	    exit;
	  }
    }
	
    ### CHECKING AND SLEEPING TO ENSURE WE DON'T GO PAST THROTTLE
    while ($#ARRAY_CHILD_PIDS + 1 >= $LIMIT_FORK )
    {
      for (my $i = 0; $i <= $#ARRAY_CHILD_PIDS; $i++)
      {
	    my $REPO = $ARRAY_CHILD_REPOS[$i];
        my $cmd_exec = "$PS -ef -p $ARRAY_CHILD_PIDS[$i]";
        my @OUT = `$cmd_exec`;
        chomp (@OUT);
        if ($OUT[1] =~ /\<defunct\>$/) 
        { 
          waitpid($ARRAY_CHILD_PIDS[$i],0);
          $ARRAY_CHILD_PIDS[$i] = 0;		  	  
        } else
		{
          if (-e "$DIR_TMP/$REPO.txt")
          {
            my @ARRAY_OUTPUT = ();
            my $LINE = "";
            open (INFILE, "<$DIR_TMP/$REPO.txt");
            while (<INFILE>) 
            { chomp (); 
              $_ =~ s/\e\[K//g;
              if ($_)
              { $LINE .= "$_\n"; }
            }
            close (INFILE);
            my @ARRAY_OUTPUT = split (/[\n\r]/,$LINE);
            if ($ARRAY_OUTPUT[$#ARRAY_OUTPUT])
            { print "\t[$ARRAY_CHILD_PIDS[$i]] [$REPO] Status: Alive.1  [ STATUS:  $ARRAY_OUTPUT[$#ARRAY_OUTPUT] ]\n";
            } else
            { print "\t[$ARRAY_CHILD_PIDS[$i]] [$REPO] Status: Alive.2\n";            
            }
          } else
          { print "\t[$ARRAY_CHILD_PIDS[$i]] [$REPO] Status: Alive.3 [ STATUS:  No log file ]\n";
          }
          $ARRAY_CHILD_PIDS[$i] = $ARRAY_CHILD_PIDS[$i];
        }
      }
      my @ARRAY_NEW_CHILD_PIDS  = ();
	  my @ARRAY_NEW_CHILD_REPOS = ();
      for (my $i = 0; $i <= $#ARRAY_CHILD_PIDS; $i++)
      {
        if ($ARRAY_CHILD_PIDS[$i] != 0)
        {
          push (@ARRAY_NEW_CHILD_PIDS,  $ARRAY_CHILD_PIDS[$i]);
          push (@ARRAY_NEW_CHILD_REPOS, $ARRAY_CHILD_REPOS[$i]);		  
        }
      }
      @ARRAY_CHILD_PIDS  = @ARRAY_NEW_CHILD_PIDS;
	  @ARRAY_CHILD_REPOS = @ARRAY_NEW_CHILD_REPOS;
      my $COUNT_PROCESSES = $#ARRAY_CHILD_PIDS + 1;
      if ($COUNT_PROCESSES >= $LIMIT_FORK)
      {
        print "[$PPID] [CONTROL] Sleeping for $TIME_SLEEP seconds because child processes ($COUNT_PROCESSES) reached limit ($LIMIT_FORK)\n";
        sleep ($TIME_SLEEP);
      }
    }
  }

  ### DONE FORKING, NOW WAITING FOR THE LAST ONES TO FINISH UP  
  {
    print "[$PPID] [CONTROL] $#ARRAY_CHILD_PIDS processes remaining\n";
    {
      while ($#ARRAY_CHILD_PIDS >= 0 )
      {
        my $COUNT_PROCESSES = $#ARRAY_CHILD_PIDS + 1;
        if ($COUNT_PROCESSES == 1)
        { print "[$PPID] [CONTROL] Waiting for 1 process to finish\n"; 
        }
        if ($COUNT_PROCESSES > 1)
        { print "[$PPID] [CONTROL] Waiting for $COUNT_PROCESSES processes to finish\n"; 
        }       
        for (my $i = 0; $i <= $#ARRAY_CHILD_PIDS; $i++)
        {
	      my $REPO = $ARRAY_CHILD_REPOS[$i];
          my $cmd_exec = "$PS -ef -p $ARRAY_CHILD_PIDS[$i]";
          my @OUT = `$cmd_exec`;
          chomp (@OUT);
          if ($OUT[1] =~ /\<defunct\>$/) 
          {  
            waitpid($ARRAY_CHILD_PIDS[$i],0);
            unlink ("$DIR_TMP/$REPO.txt");
            $ARRAY_CHILD_PIDS[$i] = 0;		  
          } else 
          {
            if (-e "$DIR_TMP/$REPO.txt")
            {
              my @ARRAY_OUTPUT = ();
              my $LINE = "";
              open (INFILE, "<$DIR_TMP/$REPO.txt");
              while (<INFILE>) 
              { chomp (); 
                $_ =~ s/\e\[K//g;
                if ($_)
                { $LINE .= "$_\n";
                }
              }
              close (INFILE);
              my @ARRAY_OUTPUT = split (/[\n\r]/,$LINE);        
              if ($ARRAY_OUTPUT[$#ARRAY_OUTPUT])
              { print "\t[$ARRAY_CHILD_PIDS[$i]] [$REPO] Status: Alive.4  [ STATUS:  $ARRAY_OUTPUT[$#ARRAY_OUTPUT] ]\n";
              } else 
              { print "\t[$ARRAY_CHILD_PIDS[$i]] [$REPO] Status: Alive.5\n";
              }
            } else
            { print "\t[$ARRAY_CHILD_PIDS[$i]] [$REPO] Status: Alive.6 [ STATUS:  No log file ]\n";
            }
            $ARRAY_CHILD_PIDS[$i] = $ARRAY_CHILD_PIDS[$i];
          }
        }
        my $COUNT_PROCESSES = $#ARRAY_CHILD_PIDS + 1;
        if ($COUNT_PROCESSES >= 0)
        {
          sleep ($TIME_SLEEP);
        }    
        my @ARRAY_NEW_CHILD_PIDS  = ();
	    my @ARRAY_NEW_CHILD_REPOS = ();
        for (my $i = 0; $i <= $#ARRAY_CHILD_PIDS; $i++)
        {
          if ($ARRAY_CHILD_PIDS[$i] != 0)
          {
            push (@ARRAY_NEW_CHILD_PIDS, $ARRAY_CHILD_PIDS[$i]);
            push (@ARRAY_NEW_CHILD_REPOS, $ARRAY_CHILD_REPOS[$i]);		  
          }
        }
        @ARRAY_CHILD_PIDS = @ARRAY_NEW_CHILD_PIDS;
	    @ARRAY_CHILD_REPOS = @ARRAY_NEW_CHILD_REPOS;
      }
    }
  }
  ### CLEANING UP SSH LS-REMOTE DATA
  my $cmd_exec = "rm $DIR_LS_REMOTE/*.txt";
  if ($DEBUG ) { print "CMD:  $cmd_exec\n"; }
  print `$cmd_exec`; 
  
  ### SHORT CIRCUIT OUT OF WHILE() OR RESTART
  if (!$LOOP)
  {
    my $TIME_ELAPSED = time() - $TIME_START;	
	print "[$PPID] DONE!\n";
    print "Elapsed time:  $TIME_ELAPSED\n";
    exit;		
  } else
  {
    if ($MAX_LOOP) 
    { if ($ITERATIONS >= $MAX_LOOP) { $LOOP = 0; }
    }
    print "[$PPID] [CONTROL] [ITERATION = $ITERATIONS] \n";
    print "[$PPID] [CONTROL] [ITERATION = $ITERATIONS] LOOPING [$ITERATIONS / $MAX_LOOP]\n";
    print "[$PPID] [CONTROL] [ITERATION = $ITERATIONS] Sleeping for 30 seconds\n\n";
    sleep (30);
  }
}

