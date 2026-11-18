###############################################################################################################################
#
# SYNC TO CLEARCASE
#
# by Patrick Mrowczynski
#
# 30-May-2012 : Initial Concept
# 31-May-2012 : Fleshing out skeleton
# 07-Jun-2012 : Moving view creation/removal out of loop
# 08-Jun-2012 : Updating customization via repo file & multiple passes
# 11-Jun-2012 : Changed repos.txt file to take full URL's
# 18-Jun-2012 : Bug fix on branch reference in section 7 (refs/heads/*)
# 19-Jun-2012 : Integration with DB stuff
# 21-Jun-2012 : Finish DB integration
# 05-Jul-2012 : Fixing formatting
# 16-Jul-2012 : Updating error logging
# 06-Aug-2012 : Error check / fix
# 07-Aug-2012 : Formatting fixes and removal of pull, substituting fetch and check out of refs/remotes/origin directly
# 03-Oct-2012 : Adding metrics (checkin / seconds)
# 27-Mar-2013 : Fixed bugs related to EoL characters for paths, changing to https:// the git protocol
#               Undoing checkouts if the checkin fails (-ide is gone), if the file exists if git diff shows 'A'
#               treat it as a modify.
# 09-Apr-2013 : Cleanup.  Moving sync log to end of each commit and removing rm_repo()
# 01-May-2013 : Adding email notification
# 07-May-2013 : ID Check (bypass) and getting information pertinent to caboose
# 24-Jul-2013 : Implement evil-twin avoidance
# 31-Jul-2013 : Evil twin avoidance and updated base for commits (saving to DB)
# 14-Aug-2013 : Evil twin avoidance - multiple DBIDs
# 15-Aug-2013 : File path is too long, shortening view tag.
# 28-Aug-2013 : Fixed a bug where the last sync information would carry over
# 20-Sep-2013 : Evil twin checkout of linked elements
# 22-Oct-2013 : Adding ability to do force syncs based upon control file containing user names (for notification)
# 18-Nov-2013 : Latest version creates a view only if there are changes and won't save to the DB until the 2nd go-around
#               by checking to ensure changes done is zero, and there are changes identified between the current sync 
#               and latest commit
# 11-Dec-2013 : Fixed bug that involved file showing as existing (-e) but technically not there due to a rename.,
# 30-Apr-2014 : Fixing issue of empty commit (merge w/o changes)
#               Escaping double quotes to prevent errors
# 22-Oct-2014 : Using a generated cache file instead of ls-remote for checking github using ls-remote
# 11-Nov-2014 : Nasty problem with symbolic and hard link directories
# 13-Nov-2014 : Resolving problem with symbolically linked files
# 
# Improvement suggestions:
# - Sub routines for processing wget/db calls
# - Removal of log file references
#
###############################################################################################################################
$| = 1;
###############################################################################################################################
### GLOBALS AND PREDEFINES
my @ARRAY_REPOS            = ();
my @ARRAY_REPOS_ID         = ();
my @ARRAY_REPOS_DB_ID      = ();
my @ARRAY_REPOS_BRANCH_GIT = ();
my @ARRAY_REPOS_BRANCH_CC  = ();
my @ARRAY_REPOS_URL        = ();

my @ARRAY_REPOS_USER            = ();
my @ARRAY_REPOS_CREATOR         = ();
my @ARRAY_REPOS_NOTIFY          = ();
my @ARRAY_REPOS_BRANCH_CABOOSE  = ();
my @ARRAY_REPOS_BRANCH_TARGET   = ();
my @ARRAY_REPOS_ENABLED         = ();
my @ARRAY_FORCE_SYNC_BRANCH     = ();
my @ARRAY_FORCE_SYNC_STATUS     = ();
my @ARRAY_FORCE_SYNC_CHANGES    = ();
my @ARRAY_FORCE_SYNC_CHECKOUTS  = ();
my @ARRAY_FORCE_SYNC_URL        = ();
my @ARRAY_FORCE_SYNC_BASE       = ();
my @ARRAY_FORCE_SYNC_BASE_ID    = ();
my @ARRAY_BAD_URLS              = ();

my $GIT              = "/usr/bin/git";
my $CT               = "cleartool";
my $HOME             = "/git/repos";
my $TMP              = "/tmp";
my $PWD              = `pwd`; chomp ($PWD);
my $REMOTE_CACHE     = "$PWD/ls-remote";

my $HOST             = "CRP-CCGIT01";
my $DEBUG            = 0;
my $EMPTY_DIR        = "total 0";      ### OUTPUT OF AN EMPTY DIRECTORY IN RM_PATH()
my $DIR_CONTROL      = "$PWD/CONTROL";
my $DIR_LS_REMOTE    = "$PWD/LS-REMOTE";

my $VERSION          = 0.1414038000;

my $TIME_LOCAL       = localtime();
my $TIME_START       = time();

my $DB_URL_REPO      = "http://crp-scmtools-03.corp.ebay.com/cc2git/?debug=0\&op=read\&table=git_repos";          # Always a read
my $DB_URL_LOG       = "http://crp-scmtools-03.corp.ebay.com/cc2git/?debug=0\&op=create\&table=git_sync_log";     # Always an update
my $DB_URL_STATUS    = "http://crp-scmtools-03.corp.ebay.com/cc2git/?debug=0\&table=git_sync_status";             # \&op=create or \&op=update
my $DB_URL_FILE      = "wget.output.$$";
my $WGET             = "/usr/bin/wget --quiet";
my $CURL             = "/usr/bin/curl --silent";
my $PERL             = "/usr/bin/perl";
my $DIFF             = "diff";
my $SUM_CHANGES      = 0;
my $SUM_BRANCHES     = 0;
my $SCRIPT_FIND_BASE = "/git/repos/arch.git/git2cc/find_base.pl";
my $LOOP;            # Throttles output
my $VIEW_TAG;
my $FORCE_SYNC;      # Forces a check of all files identified via the diff and compares to CC.  
my $CONTROL;          # Removes the CONTROL/$REPO.pid file in case had a long one-off and wanted the regular sync script to take back over once the job is done
my $FLAG_CHANGES_DEL = 0;

###############################################################################################################################
### PASSED ARGUMENTS
my $args = "@ARGV";
if ($args =~ /-repos (\S+)/  )  { $REPO_CHECK = $1; }
if ($args =~ /-repo (\S+)/  )   { $REPO_CHECK = $1; }
if ($args =~ /-debug/)          { $DEBUG = 1; }
if ($args =~ /-loop/)           { $LOOP = 1; }
if ($args =~ /-id (\d+)/)       { $ID_CHECK = $1; }
if ($args =~ /--time/)          { printf ("%s", time()); exit; }
if ($args =~ /-viewtag (\S+)/)  { $REUSE_VIEWTAG = $1; }
if ($args =~ /--force.sync/)    { $FORCE_SYNC = 1; }
if ($args =~ /-control on/)     { $CONTROL = "on"; }
if ($args =~ /-control off/)    { $CONTROL = "off"; }
if ($args =~ /--ver/)           { print "Version:  $VERSION\n"; exit; }

my $PATH_REPO   = "$HOME/BRIDGE/$ORG/$REPO";
my $DIR_CONTROL = "$PWD/CONTROL";

###############################################################################
### START MAIN PROGRAM
if ($DEBUG) { print "----- MAIN() -----\n"; }
{
  ### VALIDITY & SANITY CHECKS
  {
    ### Must be run as ccadmin
    my $ID = `id`;
    if ($ID !~ /ccadmin/)
    {
      print STDERR "  ERROR:  Please run this as ccadmin or VOB owner\n";
      print STDERR "  ERROR:  ABORTING\n";
      exit ("ERROR:  Must be run as ccadmin");
    }
  }

  ### DETERMINE IF WE NEED TO BLOCK FOR THIS RUN
  {
    if ($CONTROL)
    {
      if (!$REPO)
      { print STDERR "ERROR:  Please pass a repository (singular) name via -repo <repo>\n";
        exit(255);
      } else
      {
        if (!-e "$DIR_CONTROL/$REPO.pid")
        { open (OUTFILE, ">$DIR_CONTROL/$REPO.pid");
          print OUTFILE "$REPO";
          close (OUTFILE);
        } else
        {
          print STDERR "ERROR: Control file exists\n";
          print STDERR "ERROR:  $DIR_CONTROL/$REPO.pid\n";      
        }
      }
    }
  }
  
  ### SEE IF A FORCE SYNC IS IN PLAY
#  if (1 == 2)  
  {
    if (-e "$DIR_CONTROL/force.$REPO_CHECK.txt")
    {
      print "FORCE SYNC IN PLAY\n";
      $FORCE_SYNC = 1;
    }
  }
  
  ### GET SYNC REPOS FROM DB
  {
    my $cmd_exec = "$WGET --quiet -O $DB_URL_FILE \"$DB_URL_REPO\"";
    if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
    $? = 0;
    my $OUT = `$cmd_exec 2>&1`;
    if ($?)
    {  print STDERR "ERROR:  $cmd_exec\n";
       print STDERR "ERROR:  $OUT\n";
       exit;
    }
    if (-e "$DB_URL_FILE")
    {
      my $caboose_branch;
      my $target_branch;
      my $creator;
      my $user;
      my $notifier;
      my $enabled;
      open (INFILE, "<$DB_URL_FILE");
      while (<INFILE>)
      { 
        chomp ();
        my $line = $_;
        if ($line =~ /\"id\": \"(\d+)\"/)
        {
          if (
          ($#ARRAY_REPOS_URL != $#ARRAY_REPOS_BRANCH_GIT)
          || ($#ARRAY_REPOS_URL != $#ARRAY_REPOS_BRANCH_CC)
          || ($#ARRAY_REPOS_URL != $#ARRAY_REPOS_ENABLED)
#          || ($#ARRAY_REPOS_URL != $#ARRAY_REPOS_USERS)
          )
          {
            print "  ERROR:  Mismatch between the number of:  URL's, Git Branches and CC branches\n";
            print "  ERROR:  $#ARRAY_REPOS_URL : $#ARRAY_REPOS_BRANCH_GIT : $#ARRAY_REPOS_BRANCH_CC\n";
            print "  ERROR:  Stopping at ID:  $ARRAY_REPOS_ID[$#ARRAY_REPOS_ID]\n";
            exit;
          }
          push (@ARRAY_REPOS_ID, "$1");
          push (@ARRAY_REPOS_DB_ID, "$1");
#          if (!$LOOP) { print "$#ARRAY_REPOS_URL $#ARRAY_REPOS_USER - $#ARRAY_REPOS_ENABLED - $user\n"; }
        }
        ### GET THE READ BRANCH
        if ($line =~ /\"git_branch\": \"(.+)\"/)
        { my $GIT_BRANCH = $1;
          $GIT_BRANCH =~ s/\s//g;
          push (@ARRAY_REPOS_BRANCH_GIT, "$GIT_BRANCH");
        }

        ### GET THE TARGET/WRITE CLEARCASE BRANCH
        if ($line =~ /\"cc_branch\": \"(.+)\"/)
        { my $CC_BRANCH = $1;
          $CC_BRANCH =~ s/\s//g;
          push (@ARRAY_REPOS_BRANCH_CC, "$CC_BRANCH");
        }

        ### GET THE URL
        if ($line =~ /\"url\": \"(.+)\"/)
        {
          my $url = $1;
          $url =~ s/\s//g;
          $url =~ s/\\\//\//g;
          $url =~ s/\.git$//;
          push (@ARRAY_REPOS_URL, "$url");
        }

        ### TARGET BRANCH FOR AUTOMERGE\
        if ($line =~ /\"target_branch\"/)
        {
          if ($line =~ /\"target_branch\": \"(.+)\"/)
          { my $TARGET_BRANCH = $1;
            $TARGET_BRANCH =~ s/\s//g;
            push (@ARRAY_REPOS_BRANCH_TARGET, "$TARGET_BRANCH");
          } else
          { push (@ARRAY_REPOS_BRANCH_TARGET, "");
          }
        }
    
        ### GET THE FLAG FOR IF THIS IS A CABOOSE BRANCH
        if ($line =~ /\"caboose_branch\":/)
        {
          if ($line =~ /\"caboose_branch\": \"(.+)\"/)
          { my $CABOOSE_BRANCH = $1;
            $CABOOSE_BRANCH =~ s/\s//g;
            push (@ARRAY_REPOS_BRANCH_CABOOSE, "$CABOOSE_BRANCH");
          } else
          { push (@ARRAY_REPOS_BRANCH_CABOOSE, "");
          }    
        }

        ### GET THE USER
        if ($line =~ /\"user\":/)
        {
          if ($line =~ /\"user\": \"(.+)\"/)
          { my $USER = $1;
            push (@ARRAY_REPOS_CREATOR, "$USER");
            push (@ARRAY_REPOS_USER, "$USER");
          } else
          { push (@ARRAY_REPOS_CREATOR, "");
            push (@ARRAY_REPOS_USER, "");
          }
        }

        ### GET THE NOTIFY LIST
        if ($line =~ /\"notify\":/)
        {
          if ($line =~ /\"notify\": \"(.+)\"/i)
          { my $NOTIFY = $1;
            $NOTIFY =~ s/\s//g;
            push (@ARRAY_REPOS_NOTIFY, "$NOTIFY");
          } else
          { push (@ARRAY_REPOS_NOTIFY, "");
          }
        } 

        ### GET THE SYNC ENABLED
        if ($line =~ /\"enabled\":/)
        {
          if ($line =~ /\"enabled\": \"(.+)\"/i)
          { my $ENABLED = $1;
            $ENABLED =~ s/\s//g;
            push (@ARRAY_REPOS_ENABLED, "$ENABLED");
          } else
          { push (@ARRAY_REPOS_ENABLED, "");
          }
        }
        ### FIND THE AGE OF THIS SYNC JOB
        if ($line =~ /\"epochtime\":/)
        {
          if ($line =~ /\"epochtime\": \"(\d+)\"/)
          { my $EPOCH_TIME = $1;
            $EPOCH_TIME =~ s/\s//g;
            push (@ARRAY_REPOS_EPOCH_TIME, "$EPOCH_TIME");
          } else
          { push (@ARRAY_REPOS_EPOCH_TIME, "");
          }
        }    
      }
      close (INFILE);
    } else
    {
      print "ERROR:  Unable to load $DB_URL_FILE\n";
      print "ERROR:  CMD:  $cmd_exec\n";
      print `ls -l $DB_URL_FILE`;
      exit;
    }
    unlink ("$DB_URL_FILE");
  }

  if ($DEBUG)
  {
    print "Field counts are as follows\n";
    print "  REPO IDS:              $#ARRAY_REPOS_ID\n";
    print "  REPO DBIDS:            $#ARRAY_REPOS_DB_ID\n";  
    print "  REPOS ENABLED:         $#ARRAY_REPOS_ENABLED\n";
    print "  REPOS CREATOR:         $#ARRAY_REPOS_CREATOR\n";
    print "  REPOS USERS:           $#ARRAY_REPOS_USER\n";
    print "  REPOS URL:             $#ARRAY_REPOS_URL\n";
    print "  REPOS BRANCH CC:       $#ARRAY_REPOS_BRANCH_CC\n";
    print "  REPOS BRANCH GIT:      $#ARRAY_REPOS_BRANCH_GIT\n";  
    print "  REPOS BRANCH CABOOSE:  $#ARRAY_REPOS_BRANCH_CABOOSE\n";
    print "  REPOS BRANCH TARGET    $#ARRAY_REPOS_BRANCH_TARGET\n";  
    print "  REPOS NOTIFY:          $#ARRAY_REPOS_NOTIFY\n";
    print "  REPOS EPOCH TIME       $#ARRAY_REPOS_EPOCH_TIME\n";
  }
 
  
  for (my $k=0; $k <= $#ARRAY_REPOS_ID; $k++)
  {
    my @ARRAY_SYNC_LIST = ();
    my @ARRAY_LOGS      = ();
    my @ARRAY_TAGS      = ();
    my @ARRAY_ID_TAGS   = ();
    my @ARRAY_CHANGES   = ();

    my $ID_LINE;
    my $VOB_PATH;
    my $BRANCH;
    my $BRANCH_TARGET;
    my $BASE;
    my $BASE_ID;
    my $ORG;
    my $CHANGES;
    my $SYNC;
    my $URL;
    my $DB_ID;
    my $DB_ID_SYNC;
    my $COMMIT_LAST;
    my $REF;
    my $SYNC_LAST;
    my $EPOCH_TIME;

    my $caboose_branch;
    my $target_branch;
    my $user;
    my $notify;
    my $enabled;

    # PROCESS THE INCOMING LINE DATA
    {
      $DB_ID         = $ARRAY_REPOS_DB_ID[$k];
      $URL           = $ARRAY_REPOS_URL[$k];
      $BRANCH        = $ARRAY_REPOS_BRANCH_GIT[$k];
      $BRANCH_TARGET = $ARRAY_REPOS_BRANCH_CC[$k];
      $EPOCH_TIME    = $ARRAY_REPOS_EPOCH_TIME[$k];

      if ($BRANCH_TARGET eq "") { $BRANCH_TARGET = $BRANCH; }

      $caboose_branch = $ARRAY_REPOS_BRANCH_CABOOSE[$k];
      $target_branch  = $ARRAY_REPOS_BRANCH_TARGET[$k];
      $user           = $ARRAY_REPOS_CREATOR[$k];
      $notify         = $ARRAY_REPOS_NOTIFY[$k];
      $enabled        = $ARRAY_REPOS_ENABLED[$k];
    }

    ### DEBUGGING SET FOR SPECIFIC IDS ###
  

  
    ### ERROR ON DB ENTRIES
#    if ($DB_ID == 504) { next; } ### BUG HERE WITH A FILE WITH QUOTES  
#    if ($DB_ID == 505) { next; } ### BUG HERE WITH A FILE WITH QUOTES  
  
  if ($ID_SKIP)
  {
    if ($DB_ID ne $ID_CHECK)
    {
      next;
    } else
    {
      print "ALLOWING $DB_ID : $ID_SKIP : $ID_CHECK\n";
      $DEBUG_BREAK = 1;
    }
    if ($ID_SKIP =~ / $DB_ID /) 
    { 
#      if ($DEBUG) { print "SKIPPING $DB_ID\n"; }
      next;
    }
  }
  
  if ($ID_CHECK)
  {
    if ($DB_ID ne $ID_CHECK)
    {
#      if ($DEBUG) { print STDERR "  SKIPPING $DB_ID\n"; }
      next;
    }
  }
  
    ### VALIDATION
    # IGNORE CERTAIN BRANCHES:  /MAIN, /MASTER, /E### AND /R###
    #print "  DAILY:  Running validation:  /main, /master, /E###, /R###\n";
    if($BRANCH_TARGET =~ /^main$/i)     { print STDERR "  ERROR:  Skipping $BRANCH_TARGET due to exclusion\n"; next; }
    if($BRANCH_TARGET eq /^master$/i)   { print STDERR "  ERROR:  Skipping $BRANCH_TARGET due to exclusion\n"; next; }
    if($BRANCH_TARGET eq /^E\d\d\d\_/i) { print STDERR "  ERROR:  Skipping $BRANCH_TARGET due to exclusion\n"; next; }
    if($BRANCH_TARGET eq /^R\d\d\d\_/i) { print STDERR "  ERROR:  Skipping $BRANCH_TARGET due to exclusion\n"; next; }
    
    my $ID_LINE = "$URL - $BRANCH - $BRANCH_TARGET";
    print "ID LINE:  $ID_LINE ($DB_ID)\n";
    ### BREAK THE URL INTO ORG/REPO
    if ($URL !~ /\@/)
    {
      my @ARRAY_MINI = split (/\//,$URL);
      $ORG  = $ARRAY_MINI[$#ARRAY_MINI-1];
      $REPO = $ARRAY_MINI[$#ARRAY_MINI];
      $REPO =~ s/\.git$//;
    if (!$REPO) { $REPO = "*"; }    
      $PATH_REPO = "$HOME/BRIDGE/$ORG/$REPO";
    } elsif ($URL =~ /\:(\S+)\/(\S+)$/)
    {
      $URL =~ /\:(\S+)\/(\S+)$/;
      $ORG = $1;
      $REPO = $2;
      $REPO =~ s/\.git$//;
      if (!$REPO) { $REPO = "*"; }
      $PATH_REPO = "$HOME/BRIDGE/$ORG/$REPO";
    } else
    {
      $URL =~ /\:(\S+)$/;
      $ORG = $1;
      $ORG =~ s/\W//;
      $REPO = "*";
      $PATH_REPO = "$HOME/BRIDGE/$ORG/$REPO";
    }

    print "REPO:  $DB_ID - $ORG - $URL - $REPO\n";
  
    my $EPOCH_TIME_SINCE = time () - $EPOCH_TIME;
    my $EPOCH_TIME_SINCE_DAYS = int ($EPOCH_TIME_SINCE / 86400);
    if ($EPOCH_TIME_SINCE_DAYS > 365)
    {
      if ($DEBUG) { print "Skipping $URL and removing $ORG/$REPO due to age limit of 365 days\n"; }
      if ($REPO =~ /\*/)
      {
        print "  Wildcard [$DB_ID] - skipping cleanup for $HOME/BRIDGE/$ORG/$REPO\n";
        next;
      } elsif (-e "$HOME/BRIDGE/$ORG/$REPO") 
      { 
        my $cmd_exec = "rm -rf $HOME/BRIDGE/$ORG/$REPO";  
        print "$cmd_exec\n";
        exit;
        if ($DEBUG) { print "$cmd_exec\n"; }
        print `$cmd_exec`;
      }
#     print "$URL:  $EPOCH_TIME is older than now by $EPOCH_TIME_SINCE seconds or $EPOCH_TIME_SINCE_DAYS days\n";    
      next;    
    }  
  
    if (!-e "$HOME/BRIDGE/$ORG") { mkdir ("$HOME/BRIDGE/$ORG"); }

    if ($REPO_CHECK)
    { 
      ### HANDLING WILD CARDS IN THE URL
      if ($REPO eq "*")
      {
        if ($DEBUG) { print "  WILDCARD:  $ID_LINE\n"; }
        $REPO = $REPO_CHECK;
        $URL =~ s/\*/$REPO/;
        $ID_LINE =~ s/\*/$REPO/;
        $PATH_REPO =~ s/\*/$REPO/;
      }    
      if ($REPO ne $REPO_CHECK) { next; }
      $SUM_BRANCHES++;
    }

    ### VERIFY URL
    my $BAD_URL = 0;
    foreach my $URL_BAD (@ARRAY_BAD_URLS)
    {
      if ($URL eq $URL_BAD) 
      { if ($DEBUG) { print STDERR " ERROR:  FLAGGED AS BAD URL:  $URL\n";  }
        $BAD_URL = 1; 
        next; 
      }
    }

    if ($BAD_URL) { next; } 
  
    ### SEE IF A CACHE FILE EXISTS, IF SO, USE IT
	if (0)
	{
      my $CACHE_FILE = "$ORG.$REPO.txt";
      if (!-e "$DIR_LS_REMOTE/$CACHE_FILE")
      {
        if ($DEBUG) { print STDERR "  [$k] =========================================================================================================\n";  }  
        print STDERR "  ERROR:  Invalid Repository:   $URL\n";
        print STDERR "  ERROR:  No Cache File Found:  $DIR_LS_REMOTE/$CACHE_FILE\n";
        push (@ARRAY_BAD_URLS, $URL);
        next;  
      }
  
      my $SIZE = -s "$DIR_LS_REMOTE/$CACHE_FILE";
      if ($SIZE == 0)
      {
        if ($DEBUG) { print STDERR "  [$k] =========================================================================================================\n";  }  
        print STDERR "  ERROR:  Empty Repository:  $URL\n";
        print STDERR "  ERROR:  Empty Cache File:  $DIR_LS_REMOTE/$CACHE_FILE\n";
        push (@ARRAY_BAD_URLS, $URL);
        next;  
      }
    }
    ### OBSOLETE IF WE'RE DOING A FILE CHECK INSTEAD
    if (1)
    {
      my $cmd_exec = "$GIT ls-remote $URL";
      if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
      $? = 0;
      my $OUT = `$cmd_exec 2>&1`;
      chomp ($OUT);
      if ($?)
      {
        if ($DEBUG) { print STDERR "  [$k] =========================================================================================================\n";  }  
      if ($OUT =~ /Repository not found/)
      {
        print STDERR "  ERROR:  Invalid repository:  $URL\n";
      } else
      {
          print STDERR "  ERROR:  $DB_ID:  INVALID URL:  $URL\n";
          print STDERR "  ERROR:  $DB_ID:  $ID_LINE\n";
          print STDERR "  ERROR:  $DB_ID:  $OUT\n";
          print STDERR "  ERROR:  $DB_ID:  CMD:  $cmd_exec\n";
          my @ARRAY_OUT = split (/\n/,$OUT);
          foreach (@ARRAY_OUT) { print STDERR "        $_\n"; }
      }
      push (@ARRAY_BAD_URLS, $URL);
      next;
      }
    }

    ### VERIFY BRANCH ON REPO
    ### OBSOLETE IF WE'RE DOING A FILE CHECK INSTEAD
    if (1)
    {
      my $cmd_exec = "$GIT ls-remote $URL refs/heads/$BRANCH";
      $? = 0;
      my $OUT = `$cmd_exec 2>&1`;
      if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }  
      chomp ($OUT);
      $OUT =~ /^(.......)/;
      $COMMIT_LAST = $1;

      if (($?) || (!$OUT))
      {
        if ($DEBUG) { print "  [$k] =========================================================================================================\n";  }
        print STDERR "  ERROR:  $DB_ID:  BRANCH NOT FOUND:  $ID_LINE\n";
        print STDERR "  ERROR:  $DB_ID:  CMD:  $cmd_exec\n";    
        next;
      }
    }

    ### VERIFY BRANCH ON REPO USING A CACHE FILE!
    ### SOME BRANCHES MAY HAVE BEEN REMOVED ... SO SKIP THEM :)
    {
      my $cmd_exec = "cat $DIR_LS_REMOTE/$CACHE_FILE | grep refs/heads/$BRANCH";
	  if ($DEBUG) { print "CMD:  $DEBUG\n"; }
      $? = 0;
      my $OUT = `$cmd_exec 2>&1`;
      if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }  
      chomp ($OUT);
      if (($?) || (!$OUT))
      {
        if ($DEBUG) { print "  [$k] =========================================================================================================\n";  }
        print STDERR "  ERROR:  $DB_ID:  BRANCH NOT FOUND:  $ID_LINE\n";
        print STDERR "  ERROR:  $DB_ID:  CMD:  $cmd_exec\n";    
        next;
      } else
      {
          $OUT =~ /^(.......)/;
          $COMMIT_LAST = $1;
      }
    }
    if (!$COMMIT_LAST)
    {
      print STDERR "  ERROR:  $DB_ID:  No last commit found ... next!\n";
      next;
    }
    if ($DEBUG) { print "  ----- 6 GET LAST SYNC\n" };

    ### LAST SYNC
    {
      my $cmd_exec = "$WGET --quiet -O $DB_URL_FILE \"$DB_URL_STATUS\&op=read\"";

      if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
      my $OUT = `$cmd_exec 2>&1`;
      if ($DEBUG) { print "  OUT:  $OUT\n"; }
      if (-e "$DB_URL_FILE")
      {
        open (INFILE, "<$DB_URL_FILE");
        my $id;
        my $url;
        my $git_branch;
        my $cc_branch;
        my $commit;
    
        while (<INFILE>)
        {
          chomp ();
          my $line = $_;
          if ($line =~ /\"id\": \"(\d+)\"/)
          {
            $id = $1;
            if ($url || $git_branch || $cc_branch)
            {
              if ($DEBUG) { print "  [$k] =========================================================================================================\n"; }
              print "  ERROR: FATAL:  Mismatch between the number of:  URL's, Git Branches and CC branches\n";
              print "  ERROR: FATAL:  $url : $git_branch : $cc_branch\n";
              print "  ERROR: FATAL:  HARD stop at ID:  $id\n";
              exit;
            }
          }
          if ($line =~ /\"commit\": \"(\S+)\"/)     { $commit     = "$1"; }
          if ($line =~ /\"git_branch\": \"(\S+)\"/) { $git_branch = "$1"; }
          if ($line =~ /\"cc_branch\": \"(\S+)\"/)  { $cc_branch  = "$1"; }
          if ($line =~ /\"url\": \"(\S+)\"/)
          {
            $url = $1;
            $url =~ s/\\\//\//g;
            $url =~ s/\.git$//;
          }
          if ($id && $url && $git_branch && $cc_branch && $commit)
          { if ($DEBUG) { print "    $id -- $url -- $git_branch -- $cc_branch -- $commit\n"; }
            if (($url eq $URL) && ($git_branch eq $BRANCH) && ($cc_branch eq $BRANCH_TARGET))
            {
#             print "MATCH at $URL / $BRANCH / $BRANCH_TARGET / $commit\n";
              $DB_ID_SYNC = $id;
              $SYNC_LAST = $commit;
              last;
            }
            $id         = "";
            $url        = "";
            $git_branch = "";
            $cc_branch  = "";
            $commit     = "";
          }
        }
        close (INFILE);
      } else
      {
        print "Unable to load $DB_URL_REPO\n";
        exit;
      }
      unlink ("$DB_URL_FILE");
    }
  
    if ($DEBUG) { print "[$k] =========================================================================================================\n";  }

    if (!$enabled)
    { print "DISABLED:  $DB_ID:  $ID_LINE\n";
      next;
    }

    if ($FORCE_SYNC)
    { $SYNC_LAST = "000000";
      print "  FORCE SYNC:  $DB_ID:  $ID_LINE - $COMMIT_LAST != $SYNC_LAST\n";  
    } else
    {
      if (($SYNC_LAST eq $COMMIT_LAST) || ($SYNC_LAST =~ /$COMMIT_LAST/))
      {
        if (!$LOOP)
        { print "  SYNCD:  $DB_ID:  $ID_LINE - $COMMIT_LAST\n";
        }
        next;
      } else
      { print "  NOT IN SYNC:  $DB_ID:  $ID_LINE - $COMMIT_LAST != $SYNC_LAST\n";
      }
    }
    ### GET THE REPO
 
    if (-e "$PATH_REPO")
    {
      chdir("$PATH_REPO");    
      my $cmd_exec = "$GIT reset --hard";
      if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
      `$cmd_exec 2>&1`;

      my $cmd_exec = "rm -f .git/FETCH_HEAD";
      `$cmd_exec`;

      my $cmd_exec = "$GIT fetch";
      if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
      print `$cmd_exec 2>&1`;
    
    } else
    { my $cmd_exec = "$GIT clone $URL $PATH_REPO";
      if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
      `$cmd_exec 2>&1`;
      chdir ("$PATH_REPO");
      if ($DEBUG) { print "  chdir ($PATH_REPO)\n"; }
    }
    if ($DEBUG) { print "  ----- 1 BRANCH CHECK & CREATION\n"; }

    ### If the branch doesn't exist, create it
    my $cmd_exec = "$CT lslock brtype:$BRANCH_TARGET\@\\\\$REPO";  ## UNIX:  FIX FORMATTING
    if ($DEBUG > 2) { print "  CMD:  $cmd_exec\n"; };
    $? = 0;
    my $OUT = `$cmd_exec 2>&1`;
    if ($DEBUG > 2) { print "     OUT:  $OUT"; }  
    if ($?)
    {
      print "  ERROR:  $OUT\n";
      if ($OUT =~ /Branch type not found/i)
      {
        my $cmd_exec = "$CT mkbrtype -c \"Branch type created for sync from Git\" $BRANCH_TARGET\@\\\\$REPO"; ## UNIX:  FIX FORMATTING
        if ($DEBUG > 2) { print "  CMD:  $cmd_exec\n"; }
        $? = 0;
        my $OUT = `$cmd_exec 2>&1`;
        if ($DEBUG > 2) { print "  OUT:  $OUT"; }    
        if ($?)
        {
          print "  ERROR:  $DB_ID - Unable to create branch with command in ClearCase\n";
          print "  ERROR:  $DB_ID - $ID_LINE\n";
          print "  ERROR:  $DB_ID - $OUT\n";
          print "  ERROR:  $DB_ID - $cmd_exec\n";
          next;
        }
      }
    }
    if ($OUT =~ /Locked for all users/)
    { my $cmd_exec = "$CT lock -replace -nusers ccadmin brtype:$BRANCH_TARGET\@\\\\$REPO";
      if ($DEBUG > 2) { print "  CMD:  $cmd_exec\n"; };
      print `$cmd_exec`;
    }
    if ($OUT !~ /Locked except for users.+ccadmin/)
    { my $cmd_exec = "$CT lock -replace -nusers ccadmin brtype:$BRANCH_TARGET\@\\\\$REPO";
      if ($DEBUG > 2) { print "  CMD:  $cmd_exec\n"; };  
      print `$cmd_exec`;
    }

    if (-e "$PATH_REPO")
    {
      chdir ("$PATH_REPO");
      my $cmd_exec = "$GIT show-ref | grep refs/remotes/origin/$BRANCH";
      my $OUT = `$cmd_exec`;
      $OUT =~ /(\S+) (\S+)/;
      $REF = $1;

      my $cmd_exec = "$GIT checkout refs/remotes/origin/$BRANCH";
      my $cmd_exec = "$GIT checkout $REF";
      if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
      `$cmd_exec 2>&1`;
    } else
    {
      print "  ERROR:  $DB_ID - Unable to change to $PATH_REPO.  Did the repo get created?\n";
      print "  ERROR:  $DB_ID - $ID_LINE\n";
      next;
    }
    if ($DEBUG) { print "  ----- 2 GET BASES\n" };

    ### GET THE BASE OF THE BRANCH
    {
      if ($DEBUG) { print "  ----- 4 GET THE BASE\n" };
      my @ARRAY_BASE_LOGS = ();

      my $cmd_exec = "$GIT show-ref | grep refs/remotes/origin/$BRANCH";
      my $OUT = `$cmd_exec`;
      $OUT =~ /(\S+) (\S+)/;
      my $REF = $1;

      # EXTERNAL SCRIPT TO FIND BASE
      my $cmd_exec = "$PERL $SCRIPT_FIND_BASE -repo $PATH_REPO -ref $REF --first-parent";
      if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
      my $OUT = `$cmd_exec`;
      if ($OUT eq "000000")
      { $BASE = "";
      } else
      {
        $OUT =~ /(\S+)\s+(\S+)/;
        $BASE_ID = $1;
        $BASE    = $2;
      }

      if (!$BASE)
      {
        print "  ERROR:  $DB_ID:  UNABLE TO FIND BASE\n";
        print "  ERROR:  $DB_ID:  SKIPPING -- Don't want to bring in too many things\n";
      }
      if ($DEBUG) { print "  $BASE_ID -- $BASE\n"; }
    }
    ### IF NO BASE, SKIP TO THE NEXT COMMIT
    if (!$BASE)
    {
      print "  ERROR:  $DB_ID:  BASE NOT FOUND\n";
      print "  ERROR:  $DB_ID:  $ID_LINE\n";
      next;
    }

    ### VALIDATE THE LAST SYNC
    if (($SYNC_LAST) && ($SYNC_LAST ne "00000") && ($SYNC_LAST ne "000000"))
    {
      my $cmd_exec = "$GIT log --first-parent --oneline --pretty=format:\%h $SYNC_LAST";
      if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
      @ARRAY_SYNC_LIST = `$cmd_exec`;
    } else
    { print "  ERROR:  $DB_ID:  NO MATCHING URL/BRANCH/BRANCH_TARGET FOR SYNC : $ID_LINE\n";
    }
  
    if (!@ARRAY_SYNC_LIST)
    { print "  ERROR:  $DB_ID:  NO LAST SYNC:  $ID_LINE\n";

      # FIND THE ORIGINAL BASE
      # 15-Nov
      my $cmd_exec = "$PERL $SCRIPT_FIND_BASE --original -repo $PATH_REPO -ref $REF --first-parent";
      if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
      my $OUT = `$cmd_exec`;
      if ($OUT eq "000000")
      { $BASE = "";
      } else
      {
        $OUT =~ /(\S+)\s+(\S+)/;
        $SYNC_LAST = $1;
      }
    }
    print "LAST SYNC:  $SYNC_LAST\n";    
	
    ### CHANGING IT TO ONLY SYNC BASED UPON THE LATEST COMMIT

    my $COMMIT_CURRENT;
    my $COMMIT_PREV;
  
    {
      chdir ("$PATH_REPO");  
      my @ARRAY_CHECKINS = ();
      my @ARRAY_CHANGES = ();
      $COMMIT_PREV = $SYNC_LAST;
      chomp ($REF);
      $COMMIT_CURRENT = $REF;
  
      my $cmd_exec = "$GIT log -1 --pretty=format:%B $COMMIT_CURRENT";
      if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
      $COMMIT_MESSAGE = `$cmd_exec`;
      $COMMIT_MESSAGE =~ s/\"/\\\"/g;
  
      chomp ($COMMIT_MESSAGE);

      my $LENGTH = length ($COMMIT_MESSAGE);
      if ($LENGTH > 256) { $COMMIT_MESSAGE = "Commit message is too large ($LENGTH characters)"; }

      my $GH_URL = $URL;
      $GH_URL =~ s/^git://i;
      $GH_URL =~ s/^https://i;
      $GH_URL =~ s/^git\@//i;
      $GH_URL =~ s/^\/\///;
      $GH_URL =~ s/:/\//;
      $GH_URL =~ s/\.git$//;
      $GH_URL = "https://$GH_URL/commit/$COMMIT_CURRENT";

      print "\n  ---------------------------------------- [$COMMIT_CURRENT : \"$COMMIT_MESSAGE\" : $GH_URL] \n";

      print "  ----- 7A IDENTIFY DELTAS \n";

      ### IF DELTAS THEN SWITCH TO COMMIT
      { 
        my $ID = $ARRAY_LOGS[0];
        my $cmd_exec = "$GIT diff --name-status $SYNC_LAST $COMMIT_CURRENT";    
        if ($DEBUG) { print "    CMD:  $cmd_exec --\n"; }
        @ARRAY_CHANGES =`$cmd_exec`;
      }
  
      if (@ARRAY_CHANGES)
      {
        ### CREATE THE VIEW & MOUNT THE VOB
        {
          if(!$REUSE_VIEWTAG)
          { $VIEW_TAG = "$BRANCH_TARGET.$$";
          } else
          { $VIEW_TAG = $REUSE_VIEWTAG;
          }
          my $HPATH = "c:\\\\viewstore\\\\$VIEW_TAG.vws";
          my $GPATH = "\\\\\\\\$HOST\\\\viewstore\\\\$VIEW_TAG.vws";   
          if ($DEBUG) { print "  ----- 5 CREATE VIEW AND MOUNT VOB AND SET CONFIG SPEC\n" };    
          if (!-e "M:\\$VIEW_TAG")
          {
            my $cmd_exec = "$CT lsview $VIEW_TAG";
            if ($DEBUG > 2) { print "  CMD:  $cmd_exec\n"; };
            $? = 0;
            my $OUT = `$cmd_exec 2>&1`;
            if ($DEBUG > 2) { print "  OUT:  $OUT"; }
            if ($?)
            {
              ### VIEW DOES NOT EXIST
              if ($DEBUG) { print "  CREATING VIEW $VIEW_TAG\n"; }
              my $cmd_exec = "$CT mkview -tag $VIEW_TAG -tmode msdos -host $HOST -hpath $HPATH -gpath $GPATH $GPATH";
              if ($DEBUG > 2) { print "  CMD:  $cmd_exec\n"; };
              $? = 0;
              my $OUT = `$cmd_exec 2>&1`;
              if ($DEBUG > 2) { print "     OUT:  $OUT"; }      
              if ($?)
              {
                print "  ERROR:  $DB_ID:  ERROR CREATING VIEW:  $VIEW_TAG\n";
                print "  ERROR:  $DB_ID:  Did you start the script w/ ccperl instead of perl?\n";
                print "  ERROR:  OUTPUT:  $OUT\n";
                exit;
              }
            } else
            {
              ### VIEW NOT STARTED
              if ($DEBUG) { print "  STARTING VIEW $VIEW_TAG\n"; }
              my $cmd_exec = "$CT startview $VIEW_TAG";
              if ($DEBUG > 2) { print "  CMD:  $cmd_exec\n"; };
              $? = 0;
              my $OUT = `$cmd_exec 2>&1`;
              if ($DEBUG > 2) { print "     OUT:  $OUT"; }      
              if ($?)
              {
                print "  ERROR:  $DB_ID:  ERROR STARTING VIEW\n";
                print "  ERROR:  $DB_ID:  $ID_LINE\n";
                print "  ERROR:  $DB_ID:  $OUT\n";
                &RM_VIEW("$VIEW_TAG");
                next;
              }
            }
          } else
          { print "    REUSING VIEW:  $VIEW_TAG\n";
          }
          if (!-e "M:\\$VIEW_TAG")
          {
            print STDERR "ERROR:  Even after all that, still can't locate M:\\$VIEW_TAG\n";
            &RM_VIEW("$VIEW_TAG");
            exit(255);
          }
    
          #######################################
          # MOUNT THE VOBS IF NOT MOUNTED
          if ($VOB !~ /^\\/) { $VOB = "\\\\$REPO"; }
          $VOB_PATH = "M:/$VIEW_TAG/$REPO";
          if (!-e "$VOB_PATH")
          {
            print "  ERROR:  $DB_ID:  Not found -> $VOB_PATH\n";

            my $cmd_exec = "$CT mount -all";
            if ($DEBUG > 2) { print "  CMD:  $cmd_exec\n"; };
            $? = 0;
            my $OUT = `$cmd_exec 2>&1`;
            if ($DEBUG > 2) { print "     OUT:  $OUT"; }      
            if ($?)
            {
              if ($OUT !~ /already mounted/)
              {
                print "  ERROR:  Mounting VOB $VOB_PATH\n";
                &RM_VIEW("$VIEW_TAG");
                next;
              }
            }
          }
        }
  
        ########################################
        # SET THE CONFIG SPEC
        my $CONFIG_SPEC = "$TMP/$$.config.spec.txt";
        open (OUTFILE, ">$CONFIG_SPEC");
        print OUTFILE "# $TIME_LOCAL\n";
        print OUTFILE "element * CHECKEDOUT\n";
        print OUTFILE "element * .../$BRANCH_TARGET/LATEST\n";
        print OUTFILE "mkbranch $BRANCH_TARGET\n";
        print OUTFILE "element * $BASE\n";
        print OUTFILE "element * /main/0\n";
        close (OUTFILE);
        my $cmd_exec = "$CT setcs -tag $VIEW_TAG c:/cygwin/$CONFIG_SPEC";
        if ($DEBUG > 2) { print "  CMD:  $cmd_exec\n"; };    
        `$cmd_exec 2>&1`;
        if ($DEBUG)
        {
          my $cmd_exec = "$CT catcs -tag $VIEW_TAG";
          if ($DEBUG > 2) { print "  CMD:  $cmd_exec\n"; };
          my @ARRAY_OUT = `$cmd_exec 2>&1`;
          foreach (@ARRAY_OUT)
          { chomp();
            print "  $_\n";
          }
		  print "\n";
        }
        unlink ($CONFIG_SPEC);
        ########################################  
  
        ### IDENTIFY BAD CHARACTERS IN FILE NAME
        { 
          my $INVALID = 0;
          for (my $k =0 ; $k <= $#ARRAY_CHANGES; $k++)
          {
		    $ARRAY_CHANGES[$k] =~ s/\s+$//;
            my $line = $ARRAY_CHANGES[$k];
            if ($line =~ /\"/)
            {
			  print "  ######\n";
              print "    FIXING Invalid character for line:  $line\n";
			  print "  ######\n";			  
              $ARRAY_CHANGES[$k] =~ s/\"/\\\"/g;      
            }
            if ($line =~ /\'/)
            {
			  print "  ######\n";			
              print "  FIXING Invalid character for line:  $line\n";
			  print "  ######\n";			  
              $ARRAY_CHANGES[$k] =~ s/\'/\\\'/g;
            }
          }
          if ($INVALID)
          {
		    print "  ###\n";
			print "  FAILURE:  Invalid character for line:  $line\n";
            print "  Invalid character found and changed to $ARRAY_CHANGES[$k]\n";
			print "  ABORTING\n";
			print "  ###\n";
            &RM_VIEW ("$VIEW_TAG");
            exit(255);
          }
        }
  
        ### MAKE SURE WE DON'T HAVE ANY LEFT OVER FILES
        my $cmd_exec = "$GIT reset --hard";
        if ($DEBUG) { print "    CMD:  $cmd_exec\n"; }
        my $OUT = `$cmd_exec 2>&1`;
		if ($DEBUG) { print "    OUT:  $OUT\n"; }
 
        my $cmd_exec = "$GIT clean -fd";
        if ($DEBUG) { print "    CMD:  $cmd_exec\n"; }
        my $OUT = `$cmd_exec 2>&1`;
        if ($DEBUG) { print "    OUT:  $OUT\n"; }
  
        ### SWITCH TO THE COMMIT IN QUESTION
        my $cmd_exec = "$GIT checkout $COMMIT_CURRENT";
        if ($DEBUG) { print "    CMD:  $cmd_exec\n"; }
        $? = 0;
        my $OUTPUT = `$cmd_exec 2>&1`;
        if ($?)
        {
          print STDERR "ERROR:  $OUTPUT\n";
          print STDERR "ERROR:  Unable to checkout $COMMIT_CURRENT in $REPO_PATH\n";
          print STDERR "ERROR:  ABORTING AND STOPPING HERE!!!\n";
          &RM_VIEW("$VIEW_TAG");
          exit (255);
        }

        ### CATEGORIZE DAM FILES
        my $VAL_CHANGES = $#ARRAY_CHANGES + 1;
        my $FOUND_ADD = 0;
        my $FOUND_MOD = 0;
        my $FOUND_DEL = 0;
		
        my @ARRAY_CHANGES_ADD = ();
        my @ARRAY_CHANGES_MOD = ();
        my @ARRAY_CHANGES_DEL = ();
    
        print "  $VAL_CHANGES CHANGES FOUND\n";

        ### IDENTIFY SYMBOLIC LINKS ... and remove them!
     
	    if (1==2)
        {
          my @ARRAY_NEW_CHANGES = ();
          my $COUNT = 0;
          for (my $k=0; $k <= $#ARRAY_CHANGES; $k++)
          {
		    my $line = $ARRAY_CHANGES[$k];
            $line =~ /^.\s+(.+)/;
			my $LOCAL_PATH = $1;
            if ($line eq "") { next; }
            my $REPO_PATH        = "$PATH_REPO/$LOCAL_PATH";
		    my $FILE_PATH_TO_CC  = "$VOB_PATH/$LOCAL_PATH";
			if (-l "$FILE_PATH_TO_CC")
			{
              if ($DEBUG) { print "[ $COUNT / $#ARRAY_CHANGES ] SYMLINK -- $FILE_PATH_TO_CC\n"; }
              my $cmd_exec = "ls -ld $FILE_PATH_TO_CC";
              if ($DEBUG ) { print "  CMD:  $cmd_exec\n"; }
              my $OUT = `$cmd_exec`;
              chomp ($OUT);
              if ($DEBUG) { print "  OUT:  $OUT\n"; }
			} elsif (-l "$REPO_PATH")
            {
              if ($DEBUG) { print "[ $COUNT / $#ARRAY_CHANGES ] SYMLINK -- $REPO_PATH\n"; }
              my $cmd_exec = "ls -ld $REPO_PATH";
              if ($DEBUG ) { print "  CMD:  $cmd_exec\n"; }
              my $OUT = `$cmd_exec`;
              chomp ($OUT);
              if ($DEBUG) { print "  OUT:  $OUT\n"; }
            } else
            { push (@ARRAY_NEW_CHANGES, "$line");
            }
            $COUNT++;
          }
    
          my $PREV_SIZE = $#ARRAY_CHANGES + 1;
          my $NEW_SIZE  = $#ARRAY_NEW_CHANGES + 1;
    
          if ($NEW_SIZE != $PREV_SIZE)
          {
            if ($DEBUG) { print "#################################################\n"; }
            if ($DEBUG) { print "### Symbolic linkes identified.  Removing them\n"; }
            if ($DEBUG) { print "### Before:  $PREV_SIZE\n"; }
            if ($DEBUG) { print "### After:   $NEW_SIZE\n"; }
            if ($DEBUG) { print "#################################################\n\n"; }
            @ARRAY_CHANGES = @ARRAY_NEW_CHANGES;
          }
        }
		
        my $VAL_CHANGES = $#ARRAY_CHANGES + 1;
        print "  $VAL_CHANGES CHANGES FOUND [Post Symbolic Link Check]\n";
		print "\n\n";
		
        print "  PRE-PROCESSING TO SPLIT THE LIST INTO THREE:  MODIFY, DELETE AND ADDS\n";
		
        ### IDENTIFY THE FILES AND WHAT NEEDS TO BE DONE TO THEM
		for (my $k = 0; $k <= $#ARRAY_CHANGES; $k++)
		{
#		  if ($ARRAY_CHANGES[$k] !~ /WASAE_ApplicationServerConfigurationFiles/) { next; }
		  $ARRAY_CHANGES[$k] =~ s/\s+$//;
		  my $line_original = $ARRAY_CHANGES[$k];
		  
		  $ARRAY_CHANGES[$k] =~ s/^.\s+//;
		  my $line = $ARRAY_CHANGES[$k];
  
		  my $FILE_PATH_TO_REPO = "$PATH_REPO/$ARRAY_CHANGES[$k]";
		  my $FILE_PATH_TO_CC   = "$VOB_PATH/$ARRAY_CHANGES[$k]";
		  
#		  print "REPO:  $FILE_PATH_TO_REPO\n";
#		  print "CC:    $FILE_PATH_TO_CC\n";
		  
		  ### DELETE == REPO DNE & CC EXISTS
	  
		  if (!-e "$FILE_PATH_TO_REPO")
		  {  
		    if (-e "$FILE_PATH_TO_CC")
			{
			  print "  EXISTS:  $FILE_PATH_TO_CC\n";
              print "[$k / $#ARRAY_CHANGES] D    $ARRAY_CHANGES[$k]\n";
		      push (@ARRAY_CHANGES_DEL, "D    $line");
			} else
			{
#			  print "  GOOD:  $line DNE in CC or REPO\n";
			}
		  } else
		  {
		    ### MODIFY == BOTH LOCATIONS EXIT 
		    if (-e "$FILE_PATH_TO_CC")
		    {
              print "[$k / $#ARRAY_CHANGES] M    $ARRAY_CHANGES[$k]\n";

 			  ### IF BOTH SOURCE AND TARGET ARE DIRECTORIES, SKIP
			  if (-d "$FILE_PATH_TO_CC")
			  { 
			    if (-d "$FILE_PATH_TO_REPO")
			    {
			      print "[$k / $#ARRAY_CHANGES] DIR  $ARRAY_CHANGES[$k]\n";
				  next;
			    }
			  }
		      push (@ARRAY_CHANGES_MOD, "M    $line");
		    } else
			{
		      print "[$k / $#ARRAY_CHANGES] A    $ARRAY_CHANGES[$k]\n";
		      push (@ARRAY_CHANGES_ADD, "A    $line");
		    }
		  }	
		}
		
        my $VAL_ADD     = $#ARRAY_CHANGES_ADD + 1;
        my $VAL_MOD     = $#ARRAY_CHANGES_MOD + 1;
        my $VAL_DEL     = $#ARRAY_CHANGES_DEL + 1;

        print "\n";
        print "  #############################\n";
        print "    TOTAL FILES:          $VAL_CHANGES\n";
        print "      ADD FILES:          $VAL_ADD\n";
        print "      MOD FILES:          $VAL_MOD\n";
        print "      DEL FILES:          $VAL_DEL\n";
		if ($GIT_LIES)  { print "    GIT LIES:  $GIT_LIES\n"; }
        print "    VIEWTAG:              $VIEW_TAG\n";  
        print "   #############################\n\n";  

        push (@ARRAY_FORCE_SYNC_CHANGES, "$VAL_CHANGES");
        push (@ARRAY_FORCE_SYNC_URL, "$URL");  
        print "  ----- 7B DAM SUBROUTINES\n";
		
		if (@ARRAY_CHANGES_DEL)
		{
		  print "############################################\n";
		  print "### NEW PRIORITIZATION ... DELETES SOLELY.\n";
		  print "### THEN ADDS AND MODIFIES\n";
		  print "### IF ONLY ADDS AND MODIFIES, SAVE\n";
		  print "############################################\n";
		  @ARRAY_CHANGES_MOD = ();
		  @ARRAY_CHANGES_ADD = ();
		  $FLAG_CHANGES_DEL = 1;
		}

for (@ARRAY_CHANGES_DEL)
{ print "DEL:  $_\n";
}		

for (@ARRAY_CHANGES_ADD)
{ print "ADD:  $_\n";
}		


#@ARRAY_CHANGES_DEL = ();

        ### DELETIONS OF FILES
        print "       ----- DELETE -----\n";
#        if (1==2)
		{
          my @ARRAY_CHECKOUTS = ();
          foreach my $line (@ARRAY_CHANGES_DEL)
          {
            if ($line !~ /^D\s+/) { next; }
            if ($line =~ /\@\@/)  { next; }  
            chomp ($line);
            $line =~ s/^D\s+//;	
			
            print "       DELETING ... $line\n";
            my $FILE_PATH = "$VOB_PATH/$line";
            my $ELEMENT = &GET_ELEMENT ($line);
            my $PATH    = &GET_PATH    ($line);
            my $FOUND = 0;
            for my $CO(@ARRAY_CHECKOUTS)
            {
              if ($CO eq "$VOB_PATH/$PATH")
              { $FOUND = 1;
                last;
              }
            }
            if (!$FOUND)
            {
              my $cmd_exec = "$CT checkout -unr -nc \"$VOB_PATH/$PATH\"";
              if ($DEBUG > 2) { print "  CMD:  $cmd_exec\n"; };
              my $OUT = `$cmd_exec 2>&1`;
              if ($DEBUG > 2) { print "  OUT:  $OUT\n"; }      
              push (@ARRAY_CHECKOUTS, "$VOB_PATH/$PATH");
            }

            if (-e "$FILE_PATH")
            {
              my $cmd_exec = "$CT rmname -force \"$FILE_PATH\"";
              if ($DEBUG > 2) { print "                CMD:  $cmd_exec\n"; }
              my $OUT = `$cmd_exec 2>&1`;
              if ($DEBUG > 2) { print "                OUT:  $OUT\n"; }
              &RM_PATH("$VOB_PATH/$line");
            } else
            {
              print "                WAR:     Unable to locate $FILE_PATH\n";
              print "                WAR:     Life goes on.\n";
              &RM_PATH("$VOB_PATH/$line");
            }
          }
          foreach my $CO (@ARRAY_CHECKOUTS)
          {
            my $cmd_exec = "$CT checkin -c \"$COMMIT_CURRENT : $COMMIT_MESSAGE : $GH_URL\" \"$CO\"";
            if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
            my $OUT = `$cmd_exec 2>&1`;
            if ($DEBUG > 2) { print "       OUT:  $OUT\n"; }
            $CHANGES++;
          }
        }
        ### END DELETIONS

#if (@ARRAY_CHANGES_ADD || @ARRAY_CHANGES_DEL)
if (@ARRAY_CHANGES_DEL)
{
  &RM_VIEW("$VIEW_TAG");
  exit;
} else
{
  print "Nothing to delete...  Carrying on\n";
}
		
### SERIOUSLY WTF?!?
#ccadmin@CRP-CCGIT01 /git/repos/BRIDGE/PFS-4GLEE/v3buildconfig
#$ git diff --name-status 02195b4 1cb46b | grep APIStg
#D       deliverables/APIStg
#A       deliverables/APIStg/ApplicationConfigurationFiles/AppsList.xml
#
# DELETE DIRECTORY BUT ADD FILE



        ### FILE MODIFICATIONS
        print "       ----- MOD -----\n";
#		if (1==2)
        {
          my @ARRAY_CHECKOUTS = ();
          foreach my $line (@ARRAY_CHANGES_MOD)
          {
            if ($line !~ /^M\s+/) { next; }
            if ($line =~ /\@\@/)  { next; }
            $line =~ s/^M\s+//;			
			### CONFIRMING FILE EXISTS
			{

			my $FILE_PATH_TO_REPO = "$REPO_PATH/$line";
			  if (-e "$FILE_PATH_TO_REPO")
			  {
				my $cmd_exec = "ls -l $FILE_PATH_TO_REPO";
				print "       CMD:  $cmd_exec\n";
				print `$cmd_exec 2>&1`;			  
			    print "       EXISTS ... $FILE_PATH_TO_REPO\n";
			  }
			}			
            print "       COMPARING ... $line\n";

            my $FILE_PATH = "$VOB_PATH/$line";
            if (-e "$FILE_PATH")
            {
              ### TEXT FILE PARSING VERSUS BINARY
              my $TEXT_FILE_TYPE = "xml text_file";
              my $cmd_exec = "$CT desc \"$FILE_PATH\"";
              if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }      
              my $OUTPUT = `$cmd_exec`;
              $OUTPUT =~ /  element type: (\S+)/;
              my $FILE_TYPE = $1;
              if ($TEXT_FILE_TYPE =~ /$FILE_TYPE/)
              { $cmd_exec = "$DIFF --binary --ignore-trailing-space \"$PATH_REPO/$line\" \"$FILE_PATH\"";
              } else
              { $cmd_exec = "$DIFF --binary \"$PATH_REPO/$line\" \"$FILE_PATH\"";
              }
              if ($DEBUG) { print "       CMD:  $cmd_exec\n"; }

              my @ARRAY_DIFFERENCES = `$cmd_exec`;
              if (@ARRAY_DIFFERENCES)
              {
                if ($DEBUG) { print "       FILE TYPE:  $FILE_TYPE\n"; }  
                if ($DEBUG) { print "       DIFFERENCES NOTED:  $#ARRAY_DIFFERENCES + 1\n"; }

                print "                [IS TARGET A SYMBOLIC LINK $VOB_PATH/$line\n"; 
  		        my $cmd_exec = "$CT ls -l $VOB_PATH/$line";
                if ($DEBUG) { print "                CMD:  $cmd_exec\n"; }
                $OUT = `$cmd_exec 2>&1`;				
			    if ($DEBUG) { print "  OUT:  $OUT\n"; }
			    if ($OUT =~ /symbolic link/)
				{
				  print "                  IS SYMBOLIC LINK:  $OUT\n";
                  my $PATH            = &GET_PATH($line);
				  my $cmd_exec        = "$CT lsco -cview -d $VOB_PATH/$PATH";
                  print "     CMD:  $cmd_exec\n";
				  my $CHECKED_OUT = `$cmd_exec`;
				  chomp ($CHECKED_OUT);
				  $CHECKED_OUT =~ s/\s+$//;
				  $CHECKED_OUT =~ s/^\s+//;
				  print "CHECKED_OUT == \"$CHECKED_OUT\"\n";
				  if (!$CHECKED_OUT)
				  {
				    print "NOT CHECKED OUT:  $VOB_PATH/$PATH\n";
				    my $cmd_exec = "$CT co -nc -unr $VOB_PATH/$PATH";
                    if ($DEBUG) { print "     CMD:  $cmd_exec\n"; }
                    $OUT = `$cmd_exec 2>&1`;
                    if ($DEBUG) { print "     OUT:  $OUT"; }
                    push (@ARRAY_CHECKOUTS, "$VOB_PATH/$PATH");
				  }
                  my $cmd_exec = "$CT rmname $VOB_PATH/$line";
                  if ($DEBUG) { print "     CMD:  $cmd_exec\n"; }
                  $OUT = `$cmd_exec 2>&1`;
                  if ($DEBUG) { print "     OUT:  $OUT"; }
				  
                  my $cmd_exec = "$CT mkelem -c \"$COMMIT_MESSAGE\" \"$VOB_PATH/$line\"";
                  if ($DEBUG) { print "     CMD:  $cmd_exec\n"; }
                  $OUT = `$cmd_exec 2>&1`;
                  if ($DEBUG) { print "     OUT:  $OUT"; }

                  my $cmd_exec = "cp \"$PATH_REPO/$line\" \"$VOB_PATH/$line\"";
                  if ($DEBUG) { print "       CMD:  $cmd_exec\n"; }
                  my $OUT = `$cmd_exec 2>&1`;
                  if ($DEBUG > 2) { print "       OUT:  $OUT"; }

                  push (@ARRAY_CHECKOUTS, "$VOB_PATH/$line");
			      push (@ARRAY_SYM_LINK_REPLACED, "$line");
				} else 
				{ ### NOT A SYMBOLIC LINK .. JUST CHECKOUT AND MODIFY  
                  my $cmd_exec = "$CT checkout -unr -nc \"$FILE_PATH\"";
                  if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
                  my $OUT = `$cmd_exec 2>&1`;
                  if ($DEBUG > 2) { print "       OUT:  $OUT"; }

                  my $cmd_exec = "cp \"$PATH_REPO/$line\" \"$FILE_PATH\"";
                  if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
                  my $OUT = `$cmd_exec 2>&1`;
                  if ($DEBUG > 2) { print "       OUT:  $OUT"; }
      
                  my $cmd_exec = "$CT checkin -c \"$COMMIT_CURRENT : $COMMIT_MESSAGE : $GH_URL\" \"$FILE_PATH\"";
                  if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
                  $? = 0;
                  my $OUT = `$cmd_exec 2>&1`;
                  if ($?)
                  {
                    if ($OUT =~ /not an element/i)
                    {
                      print "OKAY:  Not an element!\n";
                      print "OKAY:  $OUT\n";
                    } else
                    {
                      print STDERR "ERROR CHECKING IN $FILE_PATH\n";
                      push (@ARRAY_CHECKOUTS, "$FILE_PATH");
                    }
                  } else
                  { if ($DEBUG > 2) { print "       OUT:  $OUT"; }
                  }
				}
              } else
              { 
                if ($DEBUG) { print "       FILES IDENTICAL:  \"$PATH_REPO/$line\" and \"$FILE_PATH\"\n"; }
              }
            } else
            {
              print "  ERROR:     Unable to locate $FILE_PATH\n";
              my $cmd_exec = "ls -l $FILE_PATH";
              if ($DEBUG > 2) { print "  CMD:  $cmd_exec\n"; };
              my $OUT = `$cmd_exec 2>&1`;
              if ($DEBUG > 2) { print "  OUT:  $OUT\n"; }
            
              my $cmd_exec = "$CT ls $FILE_PATH";
              if ($DEBUG > 2) { print "  CMD:  $cmd_exec\n"; };      
              my $OUT = `$cmd_exec 2>&1`;
              if ($DEBUG > 2) { print "  OUT:  $OUT"; }
            
              print STDERR "  ERROR:     One or more files could not be located - going to stop here\n";
              print STDERR "  ERROR:     Understand that one or more sync's were supposed to be done but weren't.  Will need to roll back\n";
              &RM_VIEW("$VIEW_TAG");    
              exit ("ERROR:  One or more files could not be found to checkout, modify and checkin.  Sync broke");   ### DEBUGING COMMENT OUT THIS LINE
            }
          }
    
          foreach my $CO (@ARRAY_CHECKOUTS)
          {
            ### DO WE WANT TO ALLOW CHECKIN -IDENTICALS?
            my $cmd_exec = "$CT checkin -c \"$COMMIT_CURRENT : $COMMIT_MESSAGE : $GH_URL\" \"$CO\"";
            if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
            my $OUT = `$cmd_exec 2>&1`;
            if ($DEBUG > 2) { print "       OUT:  $OUT\n"; }
            if ($OUT =~ /cleartool: Error: By default, won't create version with data identical to predecessor./)
            {
              if ($DEBUG) { print "       MSG:  Undoing identical checkout\n"; }
              my $cmd_exec = "$CT unco -rm \"$CO\"";
              if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
              my $OUT = `$cmd_exec 2>&1`;
            if ($DEBUG > 2) { print "       OUT:  $OUT"; }
              $CHANGES--;
            }
            $CHANGES++;     
          }
        }
        ### END MODIFICATIONS  
		
        ### ### NEW FILES / DIRECTORIES
        print "       ----- ADD -----\n";
		{
          my @ARRAY_CHECKOUTS = ();
          foreach my $line (@ARRAY_CHANGES_ADD)
          {
            if ($line !~ /^A\s+/) { next; }
            if ($line =~ /\@\@/)  { next; }
            $line =~ s/^A\s+//;			
            chomp ($line);
            print "       CREATING ... $line\n";	
            my $ELEMENT = &GET_ELEMENT ($line);
            my $PATH    = &GET_PATH    ($line);
            my @ARRAY_COS = ();
			
            ### CHECK PARENT DIRECTORY
            if (!-e "$VOB_PATH/$PATH")
            {    
              ### PARENT DIRECTORY DNE, CREATE
              @ARRAY_COS = &MK_PATH("$VOB_PATH/$line");
              foreach my $COS(@ARRAY_COS)
              {
                my $FOUND = 0;
                for my $CO(@ARRAY_CHECKOUTS)
                {
                  if ($CO eq $COS)
                  { $FOUND = 1;
                    last;
                  }
                }
                if (!$FOUND)
                {      
                  push (@ARRAY_CHECKOUTS, "$COS");
                }
              }
            } else
            {
              my $FOUND = 0;
              for my $CO(@ARRAY_CHECKOUTS)
              {
                if ($CO eq "$VOB_PATH/$PATH")
                { $FOUND = 1;
                  last;
                }
              }
              if (!$FOUND)
              {
                if (!-e "$VOB_PATH/$line")
                {
                  my $cmd_exec = "$CT checkout -unr -nc \"$VOB_PATH/$PATH\"";
                  if ($DEBUG > 2) { print "                CMD:  $cmd_exec\n"; }
                  my $OUT = `$cmd_exec 2>&1`;
                  if ($DEBUG > 2) { print "                OUT:  $OUT"; }
                  my $DIR = "$VOB_PATH/$PATH";
                  $DIR =~ s/\/$//;
                  push (@ARRAY_CHECKOUTS, "$DIR");
                }
              }
            }
			
            if (-f "$PATH_REPO/$line")
            {
              print "                [IS FILE (mkelem)] $PATH_REPO/$line\n"; 
              if (-e "$VOB_PATH/$line")
              {
                my $cmd_exec = "$DIFF --binary \"$PATH_REPO/$line\" \"$VOB_PATH/$line\"";
                if ($DEBUG) { print "       CMD:  $cmd_exec\n"; }
                my @ARRAY_DIFFERENCES = `$cmd_exec`;
                if (@ARRAY_DIFFERENCES)
                {
                  print "       DIFFERENCES NOTED:  $#ARRAY_DIFFERENCES\n";

                  my $cmd_exec = "$CT checkout -unr -c \"$COMMIT_MESSAGE\" \"$VOB_PATH/$line\"";
                  if ($DEBUG) { print "                CMD:  $cmd_exec\n"; }
                  $OUT = `$cmd_exec 2>&1`;
                  my $cmd_exec = "cp \"$PATH_REPO/$line\" \"$VOB_PATH/$line\"";
                  if ($DEBUG) { print "                CMD:  $cmd_exec\n"; }
                  $OUT = `$cmd_exec 2>&1`;
                } else
                { if ($DEBUG ) { print "       FILES IDENTICAL:  \"$PATH_REPO/$line\" and \"$VOB_PATH/$line\"\n"; }
                }
              } else
              {  
                print "                [IS TARGET A SYMBOLIC LINK $VOB_PATH/$line\n"; 
	            {
			      my $cmd_exec = "$CT ls -l $VOB_PATH/$line";
                  if ($DEBUG) { print "                CMD:  $cmd_exec\n"; }
                  $OUT = `$cmd_exec 2>&1`;				
			      if ($DEBUG) { print "  OUT:  $OUT\n"; }
			      if ($OUT =~ /symbolic link/)
				  {
				    print "                  IS SYMBOLIC LINK:  $OUT\n";
					my $cmd_exec = "$CT rmname $VOB_PATH/$line";
                    if ($DEBUG) { print "                CMD:  $cmd_exec\n"; }					
					print `$cmd_exec`;
				  }
			    }
				
                ##########################################################################################
                print "     EVIL TWIN CHECK!!! #2\n";
                print "     MKELEM (FILE) HERE\n";
                print "     PATH:  $VOB_PATH/$line\n";
                my $DBID;
                my $XPN_PATH;
                my $LOCAL_PATH = "/$REPO/$line";
                print "     LOCAL PATH:  $LOCAL_PATH\n";
           
                my $NEW_ELEMENT = 0;
                my $EVIL_TWIN_URL  = "http://crp-scmtools-03.corp.ebay.com/find/index.pl?limit=1\&format=json\&fields=dbid\&sortby=timestamp\&sortorder=desc\&exactpath=1";
                my $EVIL_TWIN_URL  = "http://crp-scmtools-03.corp.ebay.com/find/index.pl?format=json\&fields=dbid\&sortby=timestamp\&sortorder=desc\&exactpath=1";      
                   $EVIL_TWIN_URL .= "\&vobs=$REPO";
                   $EVIL_TWIN_URL .= "\&paths=$LOCAL_PATH";
                   $EVIL_TWIN_URL .= "\&filetype=f";
                my $cmd_exec = "$CURL -k \"$EVIL_TWIN_URL\"";
                if ($DEBUG) { print "     CMD:  $cmd_exec\n"; }
                my $OUTPUT = `$cmd_exec`;

                my @ARRAY_DBIDS = split (/,/,$OUTPUT);
                foreach my $LINE (@ARRAY_DBIDS)
                {
                  chomp ($LINE);
                  $LINE =~ s/\"dbid\"//;
                  if ($LINE =~ /\"(\d+)\"/)
                  { $LINE = $1;
                  }
                }
                @ARRAY_DBIDS = reverse(@ARRAY_DBIDS);

              foreach my $ITEM (@ARRAY_DBIDS)
              { 
                my $cmd_exec = "$CT desc -fmt \"%Xn\" dbid:$ITEM\@\\\\$REPO";
                if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }
                $? = 0;
                my $OUT = `$cmd_exec 2>&1`;
                if ($DEBUG > 2) { print "     OUT:  $OUT"; }        
                if (!$?)
                {
                  print " [ VALID ] $ITEM\n";
                  chdir ("M:/$VIEW_TAG/$REPO");
                  ### CONFIRM WE'RE TALKING ABOUT A FILE AND NOT A DIR
                  my $cmd_exec = "$CT desc -fmt \"%m\" dbid:$ITEM\@\\\\$REPO";
                  if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }
                  my $OUT = `$cmd_exec`;
                  if ($DEBUG > 2) { print "     OUT:  $OUT\n"; }
                  if ($OUT eq "version") 
                  { $DBID = $ITEM;
                  last;
                  }
                  chdir ("$PATH_REPO");
                }
              }

              if (($DBID) && ($DBID ne "0"))
              {
                ### NEED THE REAL VERSION EXTENDED PATHNAME
                chdir ("M:/$VIEW_TAG/$REPO");         
                my $cmd_exec = "$CT desc -fmt \"%Xn\" dbid:$DBID\@\\\\$REPO";
                if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }
                $XPN_PATH = `$cmd_exec`;
                $XPN_PATH =~ s/\\/\//g;
                if ($DEBUG > 2) { print "XPN_PATH:  $XPN_PATH\n"; }
                chdir ("$PATH_REPO");
              } else
              { $NEW_ELEMENT = 1;
              }
      
              my $PATH_PREV;
              my @ARRAY_COMPONENTS = split (/\//,"$VOB_PATH/$line");
              for (my $i=0; $i < $#ARRAY_COMPONENTS; $i++)
              { $PATH_PREV .= "$ARRAY_COMPONENTS[$i]/";
              }
      
              print "     PREV PATH:  $PATH_PREV\n";
  
              my $cmd_exec = "$CT ls -d $PATH_PREV";
              if ($DEBUG > 2) { print "    CMD:  $cmd_exec\n"; }
              my $OUT = `$cmd_exec 2>&1`;
              if ($DEBUG > 2) { print "    OUT:  $OUT"; }      
              $OUT =~ s/\s+$//;

              if ($OUT !~ /Rule: CHECKEDOUT$/)
              {
                my $cmd_exec = "$CT checkout -nc -unr $PATH_PREV";
                if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }
                $? = 0;
                my $OUT = `$cmd_exec 2>&1`;
                if ($DEBUG > 2) { print "     OUT:  $OUT"; }
                if ($?)
                {
                  print STDERR "ERROR:  Error checking out parent directory:  $PATH_PREV\n";
                  print STDERR "ERROR:  $OUT\n";
                }
                push (@ARRAY_CHECKOUTS, "$PATH_PREV");
              }      
      
              if (!$NEW_ELEMENT)
              { 
			    print "     EXISTING ELEMENT - NEED TO LINK #2\n";
                my $cmd_exec = "$CT ln $XPN_PATH \"$VOB_PATH/$line\"";
                if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }
                $? = 0;
                my $OUT = `$cmd_exec 2>&1`;
                if ($DEBUG > 2) { print "     OUT:  $OUT"; }        
                if ($?)
                { print STDERR "     ERROR CREATING LINK\n";
                  print STDERR "     ERROR:  $OUT\n";
                  $NEW_ELEMENT = 1;
                } else
                { if ($DEBUG) { print "     LN OKAY:  $OUT\n"; }
                } 
                my $cmd_exec = "$CT checkout -unr -nc \"$VOB_PATH/$line\"";
                if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
                my $OUT = `$cmd_exec 2>&1`;
                if ($DEBUG > 2) { print "       OUT:  $OUT"; }
              } 
              if ($NEW_ELEMENT) 
              { print "NEW ELEMENT - GOOD TO GO!\n";
                my $cmd_exec = "$CT mkelem -c \"$COMMIT_MESSAGE\" \"$VOB_PATH/$line\"";
                if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }
                $OUT = `$cmd_exec 2>&1`;
                if ($DEBUG > 2) { print "     OUT:  $OUT"; }
              }
              my $cmd_exec = "cp \"$PATH_REPO/$line\" \"$VOB_PATH/$line\"";
              if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
              my $OUT = `$cmd_exec 2>&1`;
              if ($DEBUG > 2) { print "       OUT:  $OUT"; }
              push (@ARRAY_CHECKOUTS, "$VOB_PATH/$line");
              ##########################################################################################
            }
          } else
          {    
            print "                [IS DIR (mkdir)] $PATH_REPO/$line\n";
            ##########################################################################################
            print "     EVIL TWIN CHECK!!! #3\n";
            print "     MKELEM (DIR) HERE\n";
            print "     PATH:  $VOB_PATH/$line\n";
            my $DBID;
            my $XPN_PATH;
            my $LOCAL_PATH = "/$REPO/$line";
            print "     LOCAL PATH:  $LOCAL_PATH\n";
            my $NEW_ELEMENT = 0;
            my $EVIL_TWIN_URL  = "http://crp-scmtools-03.corp.ebay.com/find/index.pl?limit=1\&format=json\&fields=dbid\&sortby=timestamp\&sortorder=desc\&exactpath=1";
            my $EVIL_TWIN_URL  = "http://crp-scmtools-03.corp.ebay.com/find/index.pl?format=json\&fields=dbid\&sortby=timestamp\&sortorder=desc\&exactpath=1";      
               $EVIL_TWIN_URL .= "\&vobs=$REPO";
               $EVIL_TWIN_URL .= "\&paths=$LOCAL_PATH";
               $EVIL_TWIN_URL .= "\&filetype=d";
            my $cmd_exec = "$CURL -k \"$EVIL_TWIN_URL\"";
            if ($DEBUG) { print "     CMD:  $cmd_exec\n"; }
            my $OUTPUT = `$cmd_exec`;
            my @ARRAY_DBIDS = split (/,/,$OUTPUT);
            foreach my $LINE (@ARRAY_DBIDS)
            {
              chomp ($LINE);
              $LINE =~ s/\"dbid\"//;
              if ($LINE =~ /\"(\d+)\"/)
              { $LINE = $1;
              }
            }
            @ARRAY_DBIDS = reverse(@ARRAY_DBIDS);

            foreach my $ITEM (@ARRAY_DBIDS)
            { 
              my $cmd_exec = "$CT desc -fmt \"%Xn\" dbid:$ITEM\@\\\\$REPO";
              if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }          
              $? = 0;
              my $OUT = `$cmd_exec 2>&1`;
              if ($DEBUG > 2) { print "     OUT:  $OUT"; }
              if (!$?)
              {
                print " [ VALID ] $ITEM\n";
                chdir ("M:/$VIEW_TAG/$REPO");
                ### CONFIRM WE'RE TALKING ABOUT A DIRECTORY AND NOT A FILE
                my $cmd_exec = "$CT desc -fmt \"%m\" dbid:$ITEM\@\\\\$REPO";
                if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }
                my $OUT = `$cmd_exec`;
                if ($DEBUG > 2) { print "     OUT:  $OUT"; }
                if ($OUT eq "directory version") 
                { $DBID = $ITEM;
                  last;
                }
                chdir ("$PATH_REPO");
              }
            }      
      
            if ($DBID)
            {
              ### NEED THE REAL VERSION EXTENDED PATHNAME
              chdir ("M:/$VIEW_TAG/$REPO");
              my $cmd_exec = "$CT desc -fmt \"%Xn\" dbid:$DBID\@\\\\$REPO";
              if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }
              $XPN_PATH = `$cmd_exec`;
              if ($DEBUG > 2) { print "     OUT:  $XPN_PATH"; }      
              $XPN_PATH =~ s/\\/\//g;        
              if ($DEBUG) { print "XPN_PATH:  $XPN_PATH\n"; }
              chdir ("$PATH_REPO");  
            } else
            { $NEW_ELEMENT = 1;
            }
      
            if (!$NEW_ELEMENT)
            { print "     EXISTING ELEMENT - NEED TO LINK #3\n";
              my $cmd_exec = "$CT ln $XPN_PATH \"$VOB_PATH/$line\"";
              if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }
              $? = 0;
              my $OUT = `$cmd_exec 2>&1`;
              if ($DEBUG > 2) { print "     OUT:  $OUT"; }
              if ($?)
              { print STDERR "     ERROR CREATING LINK\n"; 
                print STDERR "     ERROR:  $OUT\n";
                $NEW_ELEMENT = 1;
              } else
              { if ($DEBUG) { print "     LN OKAY:  $OUT\n"; }
              }
              my $cmd_exec = "$CT checkout -unr -nc \"$VOB_PATH/$line\"";
              if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
              my $OUT = `$cmd_exec 2>&1`;
              if ($DEBUG > 2) { print "       OUT:  $OUT"; }
            } 
     
            if ($NEW_ELEMENT)
            {
              my $cmd_exec = "$CT mkdir -nc \"$VOB_PATH/$line\"";
              if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
              my $OUT = `$cmd_exec 2>&1`;
              if ($DEBUG > 2) { print "       OUT:  $OUT"; }
    
              my $cmd_exec = "$CT checkout -unr -nc \"$VOB_PATH/$line\"";
              if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
              my $OUT = `$cmd_exec 2>&1`;
              if ($DEBUG > 2) { print "       OUT:  $OUT"; }
            }
            ##########################################################################################
            push (@ARRAY_CHECKOUTS, "$VOB_PATH/$line");      
          }
        }
		
        foreach my $CO (@ARRAY_CHECKOUTS)
        {
          my $cmd_exec = "$CT checkin -c \"$COMMIT_CURRENT : $COMMIT_MESSAGE : $GH_URL\" \"$CO\"";
          if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
          my $OUT = `$cmd_exec 2>&1`;
          if ($DEBUG > 2) { print "       OUT:  $OUT\n"; }
          if ($OUT =~ /cleartool: Error: By default, won't create version with data identical to predecessor./)
          {
            if ($DEBUG) { print "       MSG:  Undoing identical checkout\n"; }    
            my $cmd_exec = "$CT unco -rm \"$CO\"";
            if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
            my $OUT = `$cmd_exec 2>&1`;
            if ($DEBUG > 2) { print "       OUT:  $OUT"; }      
            $CHANGES--;
          }
          $CHANGES++;
        }
      }
      ### END ADDITIONS   

        ### CHECKIN CONFIRMATION
        {
          my $cmd_exec = "$CT lsco -cview -all -short $VOB_PATH";
          if ($DEBUG > 2) { print "    CMD:  $cmd_exec"; }    
          my @ARRAY_REMAINING_CHECKOUTS = `$cmd_exec`;
          foreach my $CO (@ARRAY_REMAINING_CHECKOUTS)
          {
            chomp ($CO);
            $CO =~ s/\\/\//g;
            $CO =~ s/\s+$//;
            my $cmd_exec = "$CT ls \"$CO\"";
            if ($DEBUG > 2) { print "  CMD:  $cmd_exec"; }
            my $OUT = `$cmd_exec`;
            if ($DEBUG > 2) { print "  OUT:  $OUT"; }
    
            my $cmd_exec = "$CT checkin -c \"$COMMIT_CURRENT : $COMMIT_MESSAGE : $GH_URL\" \"$CO\"";
            if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
            my $OUT = `$cmd_exec 2>&1`;
            if ($DEBUG > 2) { print "       OUT:  $OUT\n"; }
            ### UNDO CHECKOUT IF STILL PENDING
            my $cmd_exec = "$CT unco -rm \"$CO\"";
            if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
            my $OUT = `$cmd_exec 2>&1`;
            if ($DEBUG > 2) { print "       OUT:  $OUT"; }
          }
          my $cmd_exec = "$CT lsco -cview -all -short $VOB_PATH";
          if ($DEBUG > 2) { print "       CMD:  $cmd_exec"; }    
          my $OUT = `$cmd_exec`;
          if ($DEBUG > 2) { print "       OUT:  $OUT"; }    
          if ($OUT =~ /\w/) 
          { print "Pending checkouts!\n";
            print "$OUT\n";  
            print "$CT checkin -c \"$COMMIT_CURRENT : $COMMIT_MESSAGE : $GH_URL\" <filename>\"\n";
            exit (255); 
          }
        }
  
        ### DEBUGGING
        #    $SKIP_DB = 1;
        ### END DEBUGGING
        my $CC_BASE;
        my $CC_BASE_ID;
        ########################################
        ### GET THE BASE OF THE COMMIT
        {
          # EXTERNAL SCRIPT TO FIND BASE
          my $cmd_exec = "$PERL $SCRIPT_FIND_BASE -repo $PATH_REPO -ref $COMMIT_CURRENT";
          if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
          my $OUT = `$cmd_exec`;
          if ($OUT eq "000000")
          { $COMMIT_BASE = "";
            $COMMIT_BASE_ID = "";
          } else
          {
            $OUT =~ /(\S+)\s+(\S+)/;
            $CC_BASE_ID = $1;
            $CC_BASE    = $2;
          }
          if (!$CC_BASE)
          {
            print "  ERROR:  $DB_ID:  UNABLE TO FIND COMMIT BASE\n";
          }
          if ($DEBUG) { print "  $CC_BASE_ID -- $CC_BASE\n"; }
        }
       ########################################
      }
  
      if ($DEBUG) { print "  ----- 8 SAVE SYNCHRONIZATION \n" }
      ### SAVE SYNCHRONIZATION TO DATABASE
    
      if ($FLAG_CHANGES_DEL)
      {
        print "SORRY, will not push anything to the DB this time - there were deletes made and doing a 2nd pass\n";
      } else
      {
        ### To try and keep to a short/abbreviated format
        $COMMIT_CURRENT =~ /^(\w\w\w\w\w\w\w)/;
        my $COMMIT_CURRENT = $1;      
    
        print "  -- Writing SYNC STATUS to DB\n";
        my $DB_URL   = "$DB_URL_STATUS";
        ### SEE IF WE ALREADY HAVE A SYNC RECORD
  
        my $cmd_exec = "$CURL -k \"$DB_URL_STATUS\&op=read\&URL=$URL\&GIT_BRANCH=$BRANCH\&CC_BRANCH=$BRANCH_TARGET\"";
        if ($DEBUG) { print "CURL CMD:  $cmd_exec\n"; }
        my $OUT = `$cmd_exec`;
        if ($OUT =~ /"id": "(\d+)"/)
        { print "     UPDATING DB ENTRY WITH $COMMIT_CURRENT\n";
          $DB_ID_SYNC = $1;
          $DB_URL  .= "\&op=update";
          $DB_URL  .= "\&id=$DB_ID_SYNC";
        } else
        { print "     CREATING DB ENTRY WITH $COMMIT_CURRENT\n";
          $DB_URL .= "\&op=create";
        }

        my $OLD_URL = $URL;
        $DB_URL  .= "\&URL=$URL";
        $DB_URL  .= "\&GIT_BRANCH=$BRANCH";
        $DB_URL  .= "\&CC_BRANCH=$BRANCH_TARGET";
        $DB_URL  .= "\&commit=$COMMIT_CURRENT";
        $DB_URL  .= "\&ccbase=$CC_BASE";
        my $cmd_exec =  "$WGET \"$DB_URL\"";
        if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
        my $OUT = `$cmd_exec 2>&1`;
        if ($DEBUG) { print "  OUT:  $OUT\n"; }
        print "  -- Writing SYNC LOG\n";
        my $DB_URL   = "$DB_URL_LOG";

        $DB_URL  .= "\&URL=$URL";
        $DB_URL  .= "\&GIT_BRANCH=$BRANCH";
        $DB_URL  .= "\&CC_BRANCH=$BRANCH_TARGET";
        $DB_URL  .= "\&commit=$COMMIT_CURRENT";
        my $cmd_exec =  "$WGET \"$DB_URL\"";
        if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
        my $OUT = `$cmd_exec 2>&1`;
        if ($DEBUG) { print "  OUT:  $OUT\n"; }
      
        push (@ARRAY_FORCE_SYNC_BRANCH, "$BRANCH");
        push (@ARRAY_FORCE_SYNC_STATUS, "$COMMIT_CURRENT");
        push (@ARRAY_FORCE_SYNC_BASE, "$CC_BASE");
        push (@ARRAY_FORCE_SYNC_BASE_ID, "$BASE_ID");
      }

      ### EMAIL NOTIFICATION
      if ($CHANGES != 0)
      {
        my $FILE_MAIL = "$$.mail.txt";
        open (OUTFILE, ">$FILE_MAIL");
        print OUTFILE "From:  git2cc <no-reply\@ebay.com>\n";
        print OUTFILE "To:  pmrowczynski\@corp.ebay.com\n";
        print OUTFILE "Subject:  Sync done with $CHANGES changes [$REPO]\n";
        print OUTFILE "\nSync from Git to ClearCase is complete with $CHANGES processed\n\n";
        print OUTFILE "GitHub URL:  $GH_URL\n";
        print OUTFILE "Branches:    $BRANCH to $BRANCH_TARGET\n";
        print OUTFILE "Commit:      $COMMIT_CURRENT\n";
        print OUTFILE "Comment =====\n";
        print OUTFILE "$COMMIT_MESSAGE\n";
        close (OUTFILE);
        my @ARRAY_MSG = ("-file $FILE_MAIL");
        &SEND_MAIL(@ARRAY_MSG);
      }

      push (@ARRAY_FORCE_SYNC_CHECKOUTS, "$CHANGES");
 
      $SUM_CHANGES += $CHANGES;
      $CHANGES = 0;
  
      if ($DEBUG) { print "  ---------------------------------------- DONE [ $COMMIT_CURRENT ]\n"; }
    
    ### DEBUGGING - REMOVE NEXT LINE TO CONTINUE TO PROCESS OTHER COMMITS
#    last;
    ### DEBUGGING - DONT FORGET TO REMOVE THE ABOVE LINE!!!
  
    } # END INDIVIDUAL COMMIT PROCESSING
    ####################################
    if ($DEBUG) { print "  ----- 9 CLEANUP \n" };

    ### BEGIN BRANCH ACCESS AND PROMOTION STUFF
#   print "\n ### BEGIN BRANCH ACCESS STUFF TESTING -- $CHANGES ### \n";

    if (($SUM_CHANGES != 0) && ($target_branch) && ($target_branch ne "null"))
    {
      my $URL_TO_CHECK_SAMPLE = "http://crp-scmtools-03.corp.ebay.com/cc2git/merge/branchaccess.pl?user=pmrowczy&source=f1234_test&target=f1234&vob=v3trading";
      my $URL_TO_CHECK        = "http://crp-scmtools-03.corp.ebay.com/cc2git/merge/branchaccess.pl?user=$user\&source=$BRANCH_TARGET\&target=$target_branch\&vob=$REPO";
      my $cmd_exec            = "$CURL -k --silent \"$URL_TO_CHECK\"";
      if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
      my $OUT = `$cmd_exec`;
      $OUT =~ s/\s+$//;
      if ($OUT ne "1")
      { print " ERROR:  $user DENIED BRANCH DUE TO BRANCH ACCESS\n";
        print " ERROR:  $OUT\n";
        my $FILE_MAIL = "$$.mail.txt";
        open (OUTFILE, ">$FILE_MAIL");
        print OUTFILE "From:  git2cc <no-reply\@ebay.com>\n";
#      print OUTFILE "To:  pmrowczynski\@ebay.com; pmrowczynski\@paypal.com; $user\@corp.ebay.com; $notify\n";
        print OUTFILE "To:  pmrowczynski\@ebay.com; pmrowczynski\@paypal.com;\n";
        print OUTFILE "Subject:  Branch access denied to \"$user\" for \"$REPO\"\n";
        print OUTFILE "Mime-Version: 1.0;\nContent-Type: text/html; charset=\"ISO-8859-1\";\nContent-Transfer-Encoding: 7bit;\n\n";
        print OUTFILE "Sorry, but we cannot proceed with the auto-merge of your code changes from one ClearCase branch to another.  This is probably because you do not have branch access!<br><br>\n";
        print OUTFILE "<b>GitHub URL:</b>  $URL<br>\n";
        print OUTFILE "<b>Branches:</b>  $BRANCH (git) \-\-\-\> $BRANCH_TARGET (ClearCase)<br><br>\n";
        print OUTFILE "Attempting to auto-merge from <b>$BRANCH_TARGET (r)</b> \-\-\-\> <b>$target_branch (r+w)</b><br>\n";
        print OUTFILE "<br><b>Message is as follows:</b><br>\n";
        $OUT =~ s/\n/\<br\>\n/g;
        print OUTFILE "$OUT<br>\n";
        print OUTFILE "<br>For any questions or concers about this, please contact <a mailto=DL-EBAY-GLEE-SUPPORT\@ebay.com>DL-EBAY-GLEE-SUPPORT\@ebay.com</a>";
        close (OUTFILE);
        my @ARRAY_MSG = ("-file $FILE_MAIL");
        &SEND_MAIL(@ARRAY_MSG);
      } else
      {
        ### PROMOTION STUFF
        my $URL_TO_PROMOTE_SAMPLE = "http://crp-scmtools-03.corp.ebay.com/cc2git/merge/automerge.pl?source=m_dlau&target=m_dlau2&user=dlau&notify=dl-ebay-foobar,dl-ebay-blah&vobs=v3core,v3dal,vobX&preview=1&debug=1";
        my $URL_TO_PROMOTE        = "http://crp-scmtools-03.corp.ebay.com/cc2git/merge/automerge.pl?source=$BRANCH_TARGET\&target=$target_branch\&user=$user\&notify=$notify\&vobs=$REPO";
        my $cmd_exec = "$CURL -k --silent \"$URL_TO_PROMOTE\"";
        if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
        my $OUT = `$cmd_exec`;

        my $FILE_MAIL = "$$.mail.txt";
        open (OUTFILE, ">$FILE_MAIL");
        print OUTFILE "From:  git2cc <no-reply\@ebay.com>\n";
        print OUTFILE "To:  pmrowczynski\@ebay.com; pmrowczynski\@paypal.com; $user\@corp.ebay.com; $notify\n";
        print OUTFILE "Subject:  Starting promotion for $BRANCH_TARGET to $target_branch for $REPO\n";
        print OUTFILE "Mime-Version: 1.0;\nContent-Type: text/html; charset=\"ISO-8859-1\";\nContent-Transfer-Encoding: 7bit;\n\n";
        print OUTFILE "Starting the auto-merge from $BRANCH_TARGET to $target_branch for $REPO<br><br>\n";
        print OUTFILE "<b>GitHub URL:</b>  $URL<br>\n";
        print OUTFILE "<b>Branches:</b>  $BRANCH (git) \-\-\-\> $BRANCH_TARGET (ClearCase)<br><br>\n";
        print OUTFILE "Attempting to auto-merge from <b>$BRANCH_TARGET (r)</b> \-\-\-\> <b>$target_branch (r+w)</b><br>\n";
        if ($OUT)
        { print OUTFILE "<br><b>Message is as follows:</b><br>\n";
          $OUT =~ s/\n/\<br\>\n/g;
          print OUTFILE "$OUT<br>\n";
        }
        print OUTFILE "<br>For any questions or concers about this, please contact <a mailto=DL-EBAY-GLEE-SUPPORT\@ebay.com>DL-EBAY-GLEE-SUPPORT\@ebay.com</a>";
        close (OUTFILE);
        my @ARRAY_MSG = ("-file $FILE_MAIL");
        &SEND_MAIL(@ARRAY_MSG);
      }
    }
 #   print "\n ### END BRANCH ACCESS STUFF TESTING ### \n";
    ### END   BRANCH ACCESS AND PROMOTION STUFF

    ### CLEANUP
    chdir ($PWD);
    if ($VIEW_TAG)
    { &RM_VIEW("$VIEW_TAG");
    }
      $SUM_CHANGES = 0;
    }
  
  ### NOTIFICATION FOR FORCE SYNCS
#  if (1 == 2)  
  {
    if (-e "$DIR_CONTROL/force.$REPO_CHECK.txt")
    {
      print "FORCE SYNC IN PLAY\n";
      print "=== $DIR_CONTROL/force.$REPO_CHECK.txt\n\n";
      {
        ### TO PORTION
        my @ARRAY_NOTIFY = ();  
        open (INFILE, "<$DIR_CONTROL/force.$REPO_CHECK.txt");
        while (<INFILE>)
        {
          my $LINE = $_;
          chomp ($LINE);
          print "LINE:  $LINE\n";
          if ($LINE)
          { push (@ARRAY_NOTIFY, "$LINE");
          }
        }
        close (INFILE);
          
        print "Generating e-mail\n";
        my $FILE_MAIL = "$$.mail.txt";
        open (OUTFILE, ">$FILE_MAIL");
        print OUTFILE "From:  git2cc <no-reply\@ebay.com>\n";
        print OUTFILE "To:  pmrowczynski\@corp.ebay.com; ";
    
        foreach my $LINE (@ARRAY_NOTIFY)
        { my @ARRAY_ITEMS = split (/ /,$LINE);
          foreach my $name (@ARRAY_ITEMS)
          { if ($name =~ /pmrowczynski/) { next; } # ALREADY THERE BY DEFAULT
            print OUTFILE "$name\@corp.ebay.com; "; 
          }
        }
        print OUTFILE "\n";
    
        ### CC PORTION
        print OUTFILE "Cc:  pmrowczynski\@corp.ebay.com; ";
        open (INFILE, "<$DIR_CONTROL/force.ALL.txt");
        while (<INFILE>)
        {
          my $LINE = $_;
          chomp ($LINE);
          print "LINE:  $LINE\n";
          if ($LINE)
          { push (@ARRAY_CC_NOTIFY, "$LINE");
          }
        }
        close (INFILE);    
        foreach my $LINE (@ARRAY_CC_NOTIFY)
        { 
          my @ARRAY_ITEMS = split (/ /,$LINE);
          foreach my $name (@ARRAY_ITEMS)
          { if ($name =~ /pmrowczynski/) { next; } # ALREADY THERE BY DEFAULT
            print OUTFILE "$name\@corp.ebay.com; "; 
          }
        }  
        print OUTFILE "\n";

        print OUTFILE "Subject:  FORCE SYNC done to $REPO_CHECK\n";
        print OUTFILE "Mime-Version: 1.0;\nContent-Type: text/html; charset=\"ISO-8859-1\";\nContent-Transfer-Encoding: 7bit;\n";
        print OUTFILE "\n<br>Hello!<br><br>We have completed a force sync for the $REPO_CHECK repository.<br>\n";
        print OUTFILE "This can be either a scheduled job, or one requested on demand<br>";
    
        if (@ARRAY_FORCE_SYNC_BRANCH)
        {
          print OUTFILE "\n<br>We have updated/verified the following branches:<br><br>\n";
          print OUTFILE "<table border = 1>\n";
          print OUTFILE "<tr bgcolor=CCCCCC><th>&nbsp;Branch&nbsp;</th><th>&nbsp;Commit&nbsp;</th><th>&nbsp;Changes&nbsp;</th><th>&nbsp;Checkouts&nbsp;</th></tr>\n";
          for (my $i=0; $i <= $#ARRAY_FORCE_SYNC_BRANCH; $i++)
          {
            my $BRANCH    = $ARRAY_FORCE_SYNC_BRANCH[$i];
            my $STATUS    = $ARRAY_FORCE_SYNC_STATUS[$i];
            my $CHANGES   = $ARRAY_FORCE_SYNC_CHANGES[$i];
            my $CHECKOUTS = $ARRAY_FORCE_SYNC_CHECKOUTS[$i];
            my $BASE      = $ARRAY_FORCE_SYNC_BASE[$i];
            my $BASE_ID   = $ARRAY_FORCE_SYNC_BASE_ID[$i];
            my $URL       = $ARRAY_FORCE_SYNC_URL[$i];
            $URL =~ s/^git:/https:/;
            print OUTFILE "<tr><td>&nbsp;<a href=$URL/commits/$BRANCH>$BRANCH</a></td><td align=center>&nbsp;<a href=$URL/commit/$STATUS>$STATUS</a>&nbsp;</td>";
            if (!$CHANGES)
            { print OUTFILE "<td align=center><a href=$URL/compare/$BASE_ID...$BRANCH>0</a></td>";
            } else
            { print OUTFILE "<td align=center><a href=$URL/compare/$BASE_ID...$BRANCH>$CHANGES</a></td>";
            }
            if (!$CHECKOUTS)
            { print OUTFILE "<td align=center>0</td>";
            } else
            { print OUTFILE "<td align=center>$CHECKOUTS</td>";
            }  
            print OUTFILE "</tr>\n";
          }
          print OUTFILE "</table>";
        } else
        {
          print OUTFILE "\n<br>Even though a repository was specified, we could find no branches to verify/sync<br>\n";
        }
        print OUTFILE "<br>If you have any questions or are the unintended recepient of this (and consider it 'spam') then please contact me<br>\n";
        print OUTFILE "<br>-- <a href=mailto:pmrowczynski\@corp.ebay.com>Patrick Mrowczynski</a><br>\n";
        my $TIME_ELAPSED = time() - $TIME_START;    
        print OUTFILE "\n<br>Time Elapsed:  $TIME_ELAPSED seconds<br><br>\n\n";
        close (OUTFILE);
        my @ARRAY_MSG = ("-file $FILE_MAIL");
        print `cat $FILE_MAIL`;
        &SEND_MAIL(@ARRAY_MSG);   
      }
      $FORCE_SYNC = 0;
      unlink ("$DIR_CONTROL/force.$REPO_CHECK.txt");
    }
  }  
  
  my $TIME_ELAPSED = time () - $TIME_START;
  if ($DEBUG) { print "----- MAIN() DONE in $TIME_ELAPSED seconds -----\n"; }
  print " TOTAL CHANGES:  $SUM_CHANGES\n";
  if ($SUM_CHANGES > 0)
  {
    my $TIME_CHANGES = $SUM_CHANGES / $TIME_ELAPSED;
    print "   TIME FOR CHANGES:  $SUM_CHANGES / $TIME_ELAPSED = $TIME_CHANGES\n";
  }
  print " TOTAL BRANCHES:  $SUM_BRANCHES\n";
  print " Elapsed time:  $TIME_ELAPSED seconds\n";
  
  if ($CONTROL eq "off")
  {
    if (-e "$DIR_CONTROL/$REPO.pid")
    { unlink ("$DIR_CONTROL/$REPO.pid");
    }
  } 
}

### STOP MAIN PROGRAM
###############################################################################

###############################################################################
### SUBROUTINES

sub RM_VIEW()
{
  my $VIEW_TAG = "@_";
  if ($REUSE_VIEWTAG)
  {
    print "REUSING VIEW:     $VIEW_TAG\n";
    print "WILL NOT DELETE:  $VIEW_TAG\n";
    return (0);
  } else
  {
    print "     REMOVING VIEW:  $VIEW_TAG\n"; 
    my $cmd_exec = "$CT rmview -tag $VIEW_TAG";
    if ($DEBUG > 2) { print "  CMD:  $cmd_exec\n"; }
    my $OUT = `$cmd_exec 2>&1`;
    if ($DEBUG > 2) { print "  OUT:  $OUT"; }  
  }
  return (0);
}

sub RM_PATH()
{
  if ($DEBUG) { print "        SUB:  RM_PATH() -- @_\n"; }
  my @ARRAY_COMPONENTS = split (/\//,"@_");
  for (my $i = $#ARRAY_COMPONENTS - 1; $i > 0; $i--)
  {
    my $PATH_CHECK;
    my $PATH_PREV;
    for (my $j = 0; $j <= $i; $j++)
    {
      if (!$PATH_CHECK)
      { $PATH_CHECK = "$ARRAY_COMPONENTS[$j]";
      } else
      { $PATH_PREV = $PATH_CHECK;
        $PATH_CHECK .= "/$ARRAY_COMPONENTS[$j]";
      }
    }

    if (-e "$PATH_CHECK")
    {
  
      my $cmd_exec = "ls -l $PATH_CHECK";
      if ($DEBUG > 2) { print "  CMD:  $cmd_exec\n"; }
      my $OUT = `$cmd_exec 2>&1`;
      chomp ($OUT);

      if ($OUT eq "$EMPTY_DIR")
      {
	    if ($DEBUG > 2) { print "  IS EMPTY:  $PATH_CHECK\n"; }
        
        my $cmd_exec = "$CT checkin -c \"Removing directory\" $PATH_CHECK";
        if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
        my $OUT = `$cmd_exec 2>&1`;
        if ($DEBUG > 2) { print "       OUT:  $OUT"; }    
        
        my $cmd_exec = "$CT checkout -nc $PATH_PREV";
        if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
        my $OUT = `$cmd_exec 2>&1`;
        if ($DEBUG > 2) { print "       OUT:  $OUT"; }    
        
        my $cmd_exec = "$CT rmname -force $PATH_CHECK";
        if ($DEBUG > 2) { print "$cmd_exec\n"; }
        my $OUT = `$cmd_exec 2>&1`;
        if ($DEBUG > 2) { print "       OUT:  $OUT"; }    
        
        my $cmd_exec = "$CT checkin -c \"$COMMIT_CURRENT : $COMMIT_MESSAGE : $GH_URL\" $PATH_PREV";
        if ($DEBUG > 2) { print "$cmd_exec\n"; }
        my $OUT = `$cmd_exec 2>&1`;
        if ($DEBUG > 2) { print "       OUT:  $OUT"; }    
      }
    } else
    {
	  print   "NOT EMPTY:  $PATH_CHECK\n";
      if ($DEBUG) { print "     [DNE] $PATH_CHECK\n"; }
    }
  }
}

sub GET_ELEMENT()
{
  # print "    SUB:  GET_ELEMENT() -- @_\n";
  my @ARRAY_COMPONENTS = split (/\//,"@_");
  my $ELEMENT = "$ARRAY_COMPONENTS[$#ARRAY_COMPONENTS]";
  # print "ELEMENT:  $ELEMENT\n";
  return ("$ELEMENT");
}

sub GET_PATH()
{
  # print "    SUB:  GET_PATH() -- @_\n";
  my @ARRAY_COMPONENTS = split (/\//,"@_");
  my $PATH;
  for (my $i = 0; $i < $#ARRAY_COMPONENTS; $i++)
  {
    if (!$PATH)
    { $PATH = "$ARRAY_COMPONENTS[$i]";
    } else
    { $PATH .= "/$ARRAY_COMPONENTS[$i]";
    }
  }
  # print "PATH:  $PATH\n";
  return ($PATH);
}

sub MK_PATH()
{
  print "    SUB:  MKPATH() -- @_\n";
  $PATH = "@_";
  my @ARRAY_COMPONENTS = split (/\//,$PATH);
  my @ARRAY_COS = ();
  my $PATH_PREV;


  for (my $i = 0; $i < $#ARRAY_COMPONENTS; $i++)
  {
    my $PATH_CHECK;
    for (my $j = 0; $j <= $i; $j++)
    {
      if (!$PATH_CHECK)
      { $PATH_CHECK = "$ARRAY_COMPONENTS[$j]/";
      } else
      { $PATH_CHECK .= "$ARRAY_COMPONENTS[$j]/";
      }
    }
    $PATH_CHECK =~ s/\/$//;
    if (-e "$PATH_CHECK/")
    {
#      print "[EXISTS] $PATH_CHECK\n";
      $PATH_PREV = $PATH_CHECK;
    } else
    {
      ########################################################################################
      print "     EVIL TWIN CHECK!!! #1\n";
      print "     MKELEM (DIR)\n";
      print "     PATH doesn't exist\n";
      print "     PATH:        $PATH_CHECK\n";
      my $DBID;
      my $XPN_PATH;
      my $LOCAL_PATH = $PATH_CHECK;
         $LOCAL_PATH =~ s/^.+$VIEW_TAG//g;


      my $NEW_ELEMENT = 0;
      my $EVIL_TWIN_URL  = "http://crp-scmtools-03.corp.ebay.com/find/index.pl?limit=1\&format=json\&fields=dbid\&sortby=timestamp\&sortorder=desc\&exactpath=1";
      my $EVIL_TWIN_URL  = "http://crp-scmtools-03.corp.ebay.com/find/index.pl?format=json\&fields=dbid\&sortby=timestamp\&sortorder=desc\&exactpath=1";    
         $EVIL_TWIN_URL .= "\&vobs=$REPO";
         $EVIL_TWIN_URL .= "\&paths=$LOCAL_PATH";
         $EVIL_TWIN_URL .= "\&filetype=d";
      my $cmd_exec = "$CURL -k \"$EVIL_TWIN_URL\"";
      if ($DEBUG) { print "     CMD:  $cmd_exec\n"; }

      my $OUTPUT = `$cmd_exec`;
    
      my @ARRAY_DBIDS = split (/,/,$OUTPUT);
      foreach my $LINE (@ARRAY_DBIDS)
      {
        chomp ($LINE);
        $LINE =~ s/\"dbid\"//;
        if ($LINE =~ /\"(\d+)\"/)
        { $LINE = $1;
        }
      }
      @ARRAY_DBIDS = reverse(@ARRAY_DBIDS);

      foreach my $ITEM (@ARRAY_DBIDS)
      { 
        my $cmd_exec = "$CT desc -fmt \"%Xn\" dbid:$ITEM\@\\\\$REPO";
        if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }
        my $OUT = `$cmd_exec 2>&1`;
        if ($DEBUG > 2) { print "     OUT:  $OUT"; }    
        if (!$?)
        {
          print " [ VALID ] $ITEM\n";
          chdir ("M:/$VIEW_TAG/$REPO");
          ### CONFIRM WE'RE TALKING ABOUT A DIRECTORY AND NOT A FILE
          my $cmd_exec = "$CT desc -fmt \"%m\" dbid:$ITEM\@\\\\$REPO";
          if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }
          my $OUT = `$cmd_exec`;
          if ($DEBUG > 2) { print "     OUT:  $OUT"; }      
          if ($OUT eq "directory version") 
          { $DBID = $ITEM;
            last;
          }
          chdir ("$PATH_REPO");
        }
      }

      if ($DBID)
      {
        ### NEED THE REAL VERSION EXTENDED PATHNAME
        chdir ("M:/$VIEW_TAG/$REPO");
        my $cmd_exec = "$CT desc -fmt \"%Xn\" dbid:$DBID\@\\\\$REPO";
        if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }    
        $XPN_PATH = `$cmd_exec`;
        $XPN_PATH =~ s/\\/\//g;
        if ($DEBUG > 2) { print "XPN_PATH:  $XPN_PATH\n"; }  
        chdir ("$PATH_REPO");
      } else
      { $NEW_ELEMENT = 1;
      }

      if ($DEBUG) { print "     [DNE] $PATH_CHECK\n"; }

      if (!$PATH_PREV) 
      { print "NO PREV PATH:  $cmd_exec\n"; 
        &RM_VIEW($VIEW_TAG);
        exit;
      }
    
      my $cmd_exec = "$CT ls -d $PATH_PREV";
      if ($DEBUG > 2) { print "       CMD:  $cmd_exec"; }
      my $OUT = `$cmd_exec 2>&1`;
      if ($DEBUG > 2) { print "       OUT:  $OUT"; }
    
    $OUT =~ s/\s+$//;

    if ($OUT !~ /Rule: CHECKEDOUT$/)
    {
        my $cmd_exec = "$CT checkout -nc -unr $PATH_PREV";
        if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }
        $? = 0;
        my $OUT = `$cmd_exec 2>&1`;
        if ($DEBUG > 2) { print "     OUT:  $OUT"; }
        if ($?)
        {
          print STDERR "ERROR:  Error checking out parent directory:  $PATH_PREV\n";
          print STDERR "ERROR:  $OUT\n";
        }
        push (@ARRAY_COS, "$PATH_PREV");
      }
    
      if (!$NEW_ELEMENT)
      {
        print "     EXISTING ELEMENT - NEED TO LINK #1\n";
        my $cmd_exec = "$CT ln $XPN_PATH $PATH_CHECK";
        if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }
        $? = 0;
        my $OUT = `$cmd_exec 2>&1`;
        if ($DEBUG > 2) { print "     OUT:  $OUT"; }    
        if ($?)
        { print STDERR "     ERROR CREATING LINK\n";
          print STDERR "     ERROR:  $OUT\n";
          $NEW_ELEMENT = 1;  ### 9-AUG-2013 DEBUGGING  
        } else
        { if ($DEBUG) { print "     LN OKAY:  $OUT\n"; }
        }
    
        my $cmd_exec = "$CT ls -d $PATH_CHECK";
        if ($DEBUG > 2) { print "     CMD:  $cmd_exec"; }
        my $OUT = `$cmd_exec 2>&1`;
        $OUT =~ s/\s+$//;
        if ($DEBUG > 2) { print "     OUT:  $OUT"; }    
        if ($OUT !~ /Rule: CHECKEDOUT$/)
        {    
          my $cmd_exec = "$CT checkout -unr -nc \"$PATH_CHECK\"";
          if ($DEBUG > 2) { print "       CMD:  $cmd_exec\n"; }
          my $OUT =  `$cmd_exec 2>&1`;
          if ($DEBUG > 2) { print "     OUT:  $OUT"; }      
      push (@ARRAY_COS, "$PATH_CHECK");
    }
      }
    
      if ($NEW_ELEMENT) ### 9-Aug-2013 DEBUGGING
      { print "     NEW ELEMENT - GOOD TO GO!\n";
        my $cmd_exec = "$CT mkdir -nc $PATH_CHECK";
        if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }
        my $OUT = `$cmd_exec 2>&1`;
        if ($DEBUG > 2) { print "     OUT:  $OUT"; }
    
        my $cmd_exec = "$CT checkout -unr -nc \"$PATH_CHECK\"";
        if ($DEBUG > 2) { print "     CMD:  $cmd_exec\n"; }
        `$cmd_exec 2>&1`;
    if ($DEBUG > 2) { print "     OUT:  $OUT"; }
        push (@ARRAY_COS, "$PATH_CHECK");
      }
      $PATH_PREV = $PATH_CHECK;    
    ##########################################################################################
    }
  }
  return (@ARRAY_COS);
}

sub SEND_MAIL(@ARRAY_HEADERS)
{

  ### FORMAT AS FOLLOWS
  #   From:    git2cc <no-reply\@ebay.com>
  #   To:      pmrowczynski@ebay.com
  #   Cc:      pmrowczynski@ebay.com
  #   Subject: This is a test
  #   <blank line>
  #   Body
  #   Body
  #   Body
  my $TIME_LOCAL = localtime();

  @ARRAY_HEADERS = @_;
  my $CMD_SENDMAIL = "/usr/sbin/sendmail";
  my $ADDRESS_FROM  = 'git2cc <no-replay@ebay.com>';

  my $FILE = "@ARRAY_HEADERS";
  if ($FILE =~ /^-file (\S+)$/)
  { $FILE = $1;
  } else
  { $FILE = "";
  }

  if (-e "$FILE")
  {
    print "  SENDMAIL:  FOUND FILE - USE $FILE INSTEAD\n";
    @ARRAY_HEADERS = ();
    open (INFILE, "<$FILE");
    while (<INFILE>) {push (@ARRAY_HEADERS, $_); }
    close (INFILE);
  } else
  {
    print STDERR "ERROR:  Unable to locate $FILE for sending over e-mail\n";
    return (255);
  }

  for (my $i=0; $i <= $#ARRAY_HEADERS; $i++)
  {
    if ($ARRAY_HEADERS[$i] =~ /^To:\s+(.+)/)  { $ADDRESS_TO  = $1; }
    if ($ARRAY_HEADERS[$i] =~ /^Cc:\s+(.+)/)  { $ADDRESS_TO .= " $1"; }  
    if ($ARRAY_HEADERS[$i] =~ /^Subject/i)    { $ARRAY_HEADERS[$i] .= " -- $TIME_LOCAL"; }
  }
  push (@ARRAY_HEADERS, "\n\n$TIME_LOCAL");

  my $MAIL_OUT = "$$.mail.txt";
  if ($FILE)
  { $MAIL_OUT = $FILE;
  } else
  {
    open (OUTFILE, ">$MAIL_OUT");
    foreach (@ARRAY_HEADERS)
    { print OUTFILE "$_\n";
    }
    close (OUTFILE);
  }

  my @ARRAY_EMAILS_NEW = split (/;/,$ADDRESS_TO);
  my @ARRAY_EMAILS =( );
  foreach my $email (@ARRAY_EMAILS_NEW)
  {
    my $FOUND = 0;
  foreach my $current (@ARRAY_EMAILS)
  {
    if ($email eq $current) { $FOUND = 1; last; }
  }
  if (!$FOUND)
  {
    push (@ARRAY_EMAILS, "$email");
  }
  }
  
  my $TARGET_EMAILS = "@ARRAY_EMAILS";
  $TARGET_EMAILS =~ s/;//g;
  $TARGET_EMAILS =~ s/\s+/ /g;

  if (-e "$MAIL_OUT")
  {
    # print `cat $MAIL_OUT`;
    my $cmd_exec = "$CMD_SENDMAIL $TARGET_EMAILS <$MAIL_OUT";
#  my $cmd_exec = "$CMD_SENDMAIL pmrowczynski\@corp.ebay.com <$MAIL_OUT";
    if ($DEBUG) { print "$cmd_exec\n"; }
    print `$cmd_exec`;
    unlink ("$MAIL_OUT");
  }
}