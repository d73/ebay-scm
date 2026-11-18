###############################################################################################################################
#
# FIND BASE
#
# by Patrick Mrowczynski
#
# Description:  Find the ClearCase base of a reference using either straight
#               line approach (no-parents) or all commits we can track via
#               rev-list.
#
# 30-Jul-2013 : Initial Concept
# 10-Sep-2013 : Updating for change in user name
# 18-Nov-2013 : Adding method to find 'original' base which can become lost in a multiple merge scenario
#
###############################################################################################################################

###############################
# GLOBALS AND PREDEFINES
my $VERSION = 0.1378851500;
my $GIT     = "/usr/bin/git";
my $PWD     = `pwd`; chomp ($PWD);

###############################################################################
### PASSED ARGUMENTS
my $args = "@ARGV";
if ($args =~ /-repo (\S+)/  )  { $REPO = $1; }
if ($args =~ /-ref (\S+)/)     { $REF = $1; }
if ($args =~ /--first-parent/) { $FIRST_PARENT = 1; }
if ($args =~ /--debug/)        { $DEBUG = 1; }  
if ($args =~ /--time/)         { printf ("%s", time()); exit; }
if ($args =~ /--version/)      { print "Version:  $VERSION\n"; exit; }
if ($args =~ /--original/)     { $ORIGINAL = 1; }

###############################################################################
### START MAIN PROGRAM
if ($DEBUG) { print "----- MAIN() -----\n"; }

{
  ### VALIDATE REPO
  if (!-e "$REPO")
  {
    if ($DEBUG) { print STDERR "ERROR:  Unable to locate REPO:  $REPO\n"; }
	print STDERR "000000";
    exit (255);
  } else
  {
    chdir ($REPO);
    ### VALIDATE REFERENCE
    if ($DEBUG) { print "Checking $REF\n"; }
    my $cmd_exec = "$GIT log -1 $REF";
	if ($DEBUG) { print "CMD:  $cmd_exec\n"; }
    my $OUT = `$cmd_exec`;
    if (($?) || (!$OUT))
    {
      if ($DEBUG) { print STDERR "ERROR:  Unable to locate REF:  $REF\n"; }
	  print STDERR "000000";
      chdir ($PWD);
      exit;(255)
    } else
    {
      ### GET HISTORY LIST
      my $cmd_exec;
      my $BASE    = "";
	  my $BASE_ID = "";
	  if ($FIRST_PARENT)
      {
        $cmd_exec = "$GIT log --first-parent --oneline --pretty=format:\"%h %aE\" $REF";
      } else
      {
        $cmd_exec = "$GIT log --oneline --pretty=format:\"%h %aE\" $REF";
      }
      if ($DEBUG) { print "CMD:  $cmd_exec\n"; }
      my @ARRAY_COMMITS = `$cmd_exec 2>&1`;
	  if ($ORIGINAL) { @ARRAY_COMMITS = reverse (@ARRAY_COMMITS) }
      for (my $i = 0; $i <= $#ARRAY_COMMITS; $i++)
      {
        chomp ($ARRAY_COMMITS[$i]);
        my $LINE = $ARRAY_COMMITS[$i];
        $LINE =~ /^(\S+)\s+(\S+)/;
        my $COMMIT = $1;
        my $USER = $2;
        $USER =~ s/\@.+//g;
        if ($DEBUG) { print "[$i] $COMMIT -- $USER ... "; }
        if (($USER !~ /ccadmin/) && ($USER !~ /Mrowczynski/i) && ($USER !~ /Clearcase Administrator/))
        {
          if ($DEBUG) { print "SKIPPING\n"; }
		  if ($BASE_ID) 
		  { last; 
		  }
          next;
        } else
        {
          if ($DEBUG) { print "PROCESSING\n"; }
          my $cmd_exec = "$GIT log -1 $COMMIT";
		  if ($DEBUG) { print "CMD:  $cmd_exec\n"; }
          my $OUTPUT = `$cmd_exec 2>&1`;
		  if ($OUTPUT !~ /E.+_BASE/) { next; }
          if ($OUTPUT =~ /TAG=(\S+)/)              { $BASE = $1; }
          if ($OUTPUT =~ /(E\d\d\d_DEV_BASE)/)     { $BASE = $1; }
          if ($OUTPUT =~ /(E\d\d\d_CABOOSE_BASE)/) { $BASE = $1; }
          if ($BASE)		  
		  { $BASE_ID = $COMMIT;
		    if (!$ORIGINAL) { last; }
		  }
        }
      }
	  
	  ### PRINT BASE
      if (!$BASE)
      {
        if ($DEBUG) { print STDERR "ERROR:  Unable to locate base\n"; }
		if ($DEBUG) { print STDERR "ERROR:  "; }
		print "000000";
        exit (0);
      } else
      {
	    if ($DEBUG) { print "BASE:  "; }
        print "$BASE_ID $BASE";
		exit(0);
      }
    }
  }
}