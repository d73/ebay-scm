#!/usr/bin/perl

##############################################################################
#
# DOING SOMETHING STUPID - GETTING THE RECORDS FROM THE DB AND THEN MODIFYING
# by Patrick Mrowczynski
#
# 09-Apr-2012 : Initial Concept
#
###############################################################################
$| = 1;

###############################################################################
### GLOBALS AND PREDEFINES

my $WGET               = "/usr/bin/wget";
my $CURL               = "/usr/bin/curl";
my $DB_URL_REPO        = "http://crp-scmtools-03.corp.ebay.com/cc2git/?debug=0\&op=read\&table=git_repos";
my $DB_URL_REPO_UPDATE = "http://crp-scmtools-03.corp.ebay.com/cc2git/?debug=0\&op=update\&table=git_repos";
my $DB_URL_SYNC        = "http://crp-scmtools-03.corp.ebay.com/cc2git/?debug=0\&op=read\&table=git_sync_log";

my $DEBUG              = 1;
my $GIT                = "/usr/bin/git";
###############################################################################
### PASSED ARGUMENTS
my $args = "@ARGV";
if ($args =~ /--debug/) { $DEBUG = 1; }

###############################################################################
### START MAIN PROGRAM


{
  ### READ DB
  my $FILE = "$$.db.git_repos.txt";
  my $cmd_exec = "$WGET --quiet -O $FILE \"$DB_URL_REPO\"";
  if ($DEBUG) { print "DEBUG:  CMD:  $cmd_exec\n"; }
  print `$cmd_exec`;
  ### READ FILE
  if (-e "$FILE")
  {
    my $COUNT     = 0;
	my $COUNT_IDS = 0;
    open (INFILE, "<$FILE");
	while (<INFILE>)
	{
	  my $line = $_;
	  chomp ($line);
	  $line =~ s/^\s+//;
	  
	  if ($line =~ /\"(\S+)": \"(\S+)\"/)
	  {
	    push (@ARRAY_KEYS, $1);
		push (@ARRAY_VALUES, $2);
	  }
	  
#	  print "[$COUNT] $line\n";
	  $COUNT++;
   
	  if ($line =~ /}/)
	  {
	    my $ID;
		my $enabled;
		my $epochtime;
		my $CREATOR;
        my $last_update;
		
		my $url;
		my $git_branch;
		my $cc_branch;

        for (my $i=0; $i <= $#ARRAY_KEYS; $i++)
        {  
#		   print "$ARRAY_KEYS[$i] -- $ARRAY_VALUES[$i]\n";
		   if ($ARRAY_KEYS[$i] eq "id")          { $ID = $ARRAY_VALUES[$i]; }
		   if ($ARRAY_KEYS[$i] eq "enabled")     { $enabled = $ARRAY_VALUES[$i]; }
		   if ($ARRAY_KEYS[$i] eq "epochtime")   { $epochtime = $ARRAY_VALUES[$i]; }
		   if ($ARRAY_KEYS[$i] eq "creator")     { $CREATOR = $ARRAY_VALUES[$i]; }
		   if ($ARRAY_KEYS[$i] eq "last_update") { $last_update = $ARRAY_VALUES[$i]; }

		   if ($ARRAY_KEYS[$i] eq "url")         { $url = $ARRAY_VALUES[$i]; }		   
		   if ($ARRAY_KEYS[$i] eq "git_branch")  { $git_branch = $ARRAY_VALUES[$i]; }
		   if ($ARRAY_KEYS[$i] eq "cc_branch")   { $cc_branch = $ARRAY_VALUES[$i]; }
        }
		

		if ($ID)
		{
		  $COUNT_IDS++;
		  ### GET LAST UPDATE FROM LOGS
		  if ($url && $git_branch && $cc_branch)
		  {
            my $local_id = 0;
			my $local_epochtime = 0;
		    $url =~ s/\\//g;
		    print "[ $ID ] $url - $git_branch - $cc_branch";

			my $URL = "$DB_URL_SYNC\&url=$url\&git_branch=$git_branch\&cc_branch=$cc_branch";
			my $cmd_exec = "$CURL -k \"$URL\"";
#			if ($DEBUG) { print "DEBUG:  CMD:  $cmd_exec\n"; }
			open (INSTREAM, "$cmd_exec |");
			while (<INSTREAM>)
			{
			  my $line = $_;
			  chomp ($line);
			  if ($line =~ /"epochtime": "(\S+)"/)
			  { 
			    if ($1 > $local_epochtime)
			    { $local_epochtime = $1;
				}
			  }
		  
			}
			close (INSTREAM);
#			print "Comparing $local_epochtime to $last_update\n";
			if ($local_epochtime > $last_update)
			{
			    my $URL = "$DB_URL_REPO_UPDATE\&id=$ID\&last_update=$local_epochtime";
			    my $cmd_exec = "$WGET --quiet \"$URL\"";			  
		        if ($DEBUG) { print "DEBUG:  CMD:  $cmd_exec\n"; }
                print `$cmd_exec`;
            }
		  }
		  ### CONFIRMING CREATOR
		  if (!$CREATOR)
		  {
		    my $GIT_URL = $url;
			my @ARRAY_ITEMS = split (/\\\//,$url);
            my $API_URL = "https://github.scm.corp.ebay.com/api/v3/users/$ARRAY_ITEMS[3]";
			my $cmd_exec = "$CURL -k $API_URL";
#		    if ($DEBUG) { print "DEBUG:  CMD:  $cmd_exec\n"; }			
			my $OUT = `$cmd_exec 2>&1`;
			if ($OUT =~ /"type": "(\S+)",/)
			{
			  my $TYPE = $1;
#			  print "$ID - CREATOR - $ARRAY_ITEMS[3] - $TYPE\n";
			  if ($TYPE eq "User")
			  {
			    my $URL = "$DB_URL_REPO_UPDATE\&id=$ID\&creator=$ARRAY_ITEMS[3]";
			    my $cmd_exec = "$WGET --quiet \"$URL\"";			  
		        if ($DEBUG) { print "DEBUG:  CMD:  $cmd_exec\n"; }
				print `$cmd_exec`;
			  } else
			  {
                print "$ID - CREATOR - $ARRAY_ITEMS[3] - $TYPE\n";
				if ($OUT =~ /"email": "(\S+)",/)
				{
				  my $EMAIL = $1;
				  print "  E-Mail:  $EMAIL\n";
			      my $URL = "$DB_URL_REPO_UPDATE\&id=$ID\&creator=$EMAIL";
			      my $cmd_exec = "$WGET --quiet \"$URL\"";			  
		          if ($DEBUG) { print "DEBUG:  CMD:  $cmd_exec\n"; }
				  print `$cmd_exec`;				   
				}
			  }
			} else
			{
#              print "$ID - CREATOR - $ARRAY_ITEMS[3] - UNKNOWN\n";
			}
		  }
		
		  ### CONFIRMING URL
		  if ($url =~ /git\@/)
		  {
            $url =~ s/:/\//;
            $url =~ s/git\@/git:\/\//;
			$url =~ s/\\\//\//g;
		    print "$ID - URL - $url\n";
			my $GIT_URL = $url;
			my $URL = "$DB_URL_REPO_UPDATE\&id=$ID\&url=$GIT_URL";
			my $cmd_exec = "$WGET --quiet \"$URL\"";
		    if ($DEBUG) { print "DEBUG:  CMD:  $cmd_exec\n"; }
            print `$cmd_exec`;
		  }
		  
		  ### CONFIRMING ENABLED
		  if (!$enabled) 
		  { print "$ID - ENABLED = $enabled [RESET]\n";
		    my $URL = "$DB_URL_REPO_UPDATE\&id=$ID\&enabled=1";
		    my $cmd_exec = "wget --quiet \"$URL\"";
		    if ($DEBUG) { print "DEBUG:  CMD:  $cmd_exec\n"; }
		    print `$cmd_exec`;
          }
		}
		
        @ARRAY_KEYS   = ();
        @ARRAY_VALUES = ();
		if ($COUNT_IDS > 10) { last; }
		last;
	  }
	}
	close(INFILE);
  }
  
  ### CLEANUP FILE  
  if (-e "$FILE")
  {
    unlink ("$FILE");
  }
}