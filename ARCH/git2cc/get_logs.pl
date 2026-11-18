#!/usr/bin/perl

##############################################################################
#
# DOING SOMETHING STUPID - GETTING THE RECORDS FROM THE DB AND THEN MODIFYING
# by Patrick Mrowczynski
#
# 10-Apr-2012 : Initial Concept
#
###############################################################################
$| = 1;

###############################################################################
### GLOBALS AND PREDEFINES

my $WGET               = "/usr/bin/wget";
my $CURL               = "/usr/bin/curl";
my $DB_URL_REPO        = "http://crp-scmtools-03.corp.ebay.com/cc2git/?debug=0\&op=read\&table=git_sync_log";
my $DB_URL_REPO_UPDATE = "http://crp-scmtools-03.corp.ebay.com/cc2git/?debug=0\&op=update\&table=git_sync_log";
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
    my $COUNT = 0;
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
		my $url;
		my $time;
		my $TIME_CURRENT = time();
        for (my $i=0; $i <= $#ARRAY_KEYS; $i++)
        {  
#		   print "$ARRAY_KEYS[$i] -- $ARRAY_VALUES[$i]\n";
		   if ($ARRAY_KEYS[$i] eq "id")         { $ID = $ARRAY_VALUES[$i]; }
		   if ($ARRAY_KEYS[$i] eq "enabled")    { $enabled = $ARRAY_VALUES[$i]; }
		   if ($ARRAY_KEYS[$i] eq "url")        { $url = $ARRAY_VALUES[$i]; }
		   if ($ARRAY_KEYS[$i] eq "time")       { $time = $ARRAY_VALUES[$i]; }
		   if ($ARRAY_KEYS[$i] eq "epochtime")  { $epochtime = $ARRAY_VALUES[$i]; }
		   if ($ARRAY_KEYS[$i] eq "git_branch") { $git_branch = $ARRAY_VALUES[$i]; }
		   if ($ARRAY_KEYS[$i] eq "cc_branch")  { $cc_branch = $ARRAY_VALUES[$i]; }

		   
        }
		

		if ($ID)
		{
		  ### CONFIRMING URL
		  # EWPS
		  if ($url =~ /\\\\/)
		  { 
		    $url =~ s/\\//g;
		    print "$ID - URL - $url\n";	
			my $GIT_URL = $url;
			my $URL = "$DB_URL_REPO_UPDATE\&id=$ID\&url=$GIT_URL";
			my $cmd_exec = "$WGET --quiet \"$URL\"";
		    if ($DEBUG) { print "DEBUG:  CMD:  $cmd_exec\n"; }
            print `$cmd_exec`;	
		  }
		  
		  # CONVERT HTTPS to GIT PROTOCOL
		  if ($url =~ /^https:/)
		  {
		    $url =~ s/^https:/git:/;
			$url =~ s/\\\//\//g;			
		    print "$ID - URL - $url\n";
			my $GIT_URL = $url;
			my $URL = "$DB_URL_REPO_UPDATE\&id=$ID\&url=$GIT_URL";
			my $cmd_exec = "$WGET --quiet \"$URL\"";
		    if ($DEBUG) { print "DEBUG:  CMD:  $cmd_exec\n"; }
            print `$cmd_exec`;		    
		  }
		  
		  # CONVERT SSH to GIT PROTOCOL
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
		  } else
		  {
#		    print "$ID - URL - $url\n";
		    
		  }
		  
		}
		
        @ARRAY_KEYS   = ();
        @ARRAY_VALUES = ();
#		last;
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