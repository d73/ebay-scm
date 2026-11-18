#!/usr/bin/perl
$| = 1;

###################################################################################################
#
# Fetch the URLs from DB to sync from 
#
# by Patrick Mrowczynski
#
# 22-Oct-2014 : Initial Concept
#
###################################################################################################


my $VERSION          = 0.1414038000;

my $DB_URL_REPO      = "http://crp-scmtools-03.corp.ebay.com/cc2git/?debug=0\&op=read\&table=git_repos";          # Always a read
my $CURL             = "/usr/bin/curl --silent";

my $PWD              = `pwd`; chomp ($PWD);
my $GREP             = "/usr/bin/grep";
my $DIR_LS_REMOTE    = "$PWD/LS-REMOTE";
my $HOST             = "CRP-CCGIT01";

###############################################################################################################################
### PASSED ARGUMENTS
my $args = "@ARGV";

if ($args =~ /-debug/)          { $DEBUG = 1; }
if ($args =~ /-loop/)           { $LOOP = 1; }
if ($args =~ /--time/)          { printf ("%s", time()); exit; }
if ($args =~ /--ver/)           { print "Version:  $VERSION\n"; exit; }

my $PATH_REPO   = "$HOME/BRIDGE/$ORG/$REPO";
my $DIR_CONTROL = "$PWD/CONTROL";
  my @ARRAY_URLS = ();
  my $FILE_BASH = "cmd_file.sh";


  ### GET LIST OF REPOSITORIES
  {
    my $cmd_exec = "$CURL -k -s https://e3d88e84feaaa2f893e23df9efadccd90f08b575\@github.scm.corp.ebay.com/api/v3/orgs/CLEARCASE/repos";
	my $cmd_exec = "$CURL -k -s https://e3d88e84feaaa2f893e23df9efadccd90f08b575\@github.scm.corp.ebay.com/SCM/scm.sync/raw/master/github/repos.txt | $GREP CLEARCASE";
	my $cmd_exec = "$CURL -k -s https://e3d88e84feaaa2f893e23df9efadccd90f08b575\@github.corp.ebay.com/SCM/scm.sync/raw/master/github/repos.txt | $GREP CLEARCASE";
	if ($DEBUG) { print "CMD:  $cmd_exec\n"; }

	my @ARRAY_OUTPUT = `$cmd_exec`;
	
	foreach (@ARRAY_OUTPUT)
	{
	  if ($_ =~ /CLEARCASE\/(\S+)/)

	  {
	    my $REPO = $1;
		if ($REPO)
		{
		  $REPO =~ s/.git$//;
		  if ($REPO_LIST)
		  { 
		    if ($REPO_LIST =~ /$REPO/) 
			{ 
#			  print "$REPO\n";
			  push (@ARRAY_REPOS, $REPO); 
			}
		  } else
		  { 
#		    print "$REPO\n";
		    push (@ARRAY_REPOS, $REPO);
		  }
		}
	  }
	}
  }

  my $cmd_exec = "$CURL \"$DB_URL_REPO\"";
  if ($DEBUG) { print "  CMD:  $cmd_exec\n"; }
  my @ARRAY_OUTPUT = `$cmd_exec 2>&1`;
  
  for (my $i = 0; $i <=$#ARRAY_OUTPUT; $i++)
  {
    my $line = $ARRAY_OUTPUT[$i];
    chomp ($line);
    my $URL_NEW = "";
    if ($line =~ /\"url\": \"(\S+)\"/)
	{
	  $COUNT++;
      $URL_NEW = $1;
	  $URL_NEW =~ s/\\\//\//g;
	  $URL_NEW =~ s/.git$//;
      $URL_NEW =~ s/:/\//;

      @ARRAY_ITEMS = split (/\//,$URL_NEW);
#	  print "LINE:  $line\n";
#	  print "   URL:      $URL_NEW\n";
      my $org  = $ARRAY_ITEMS[$#ARRAY_ITEMS-1];
	  my $repo = $ARRAY_ITEMS[$#ARRAY_ITEMS];

      if ($repo eq "*")
	  {
        foreach my $repo (@ARRAY_REPOS)
		{
		  push (@ARRAY_TEMP_URLS, "$org/$repo");
		}
	  } else
	  {
	    push (@ARRAY_TEMP_URLS, "$org/$repo");
	  }
	  
	  foreach my $URL_NEW (@ARRAY_TEMP_URLS)
      {
	    my $FOUND = 0;
	  
	    foreach my $URL_OLD (@ARRAY_URLS)
	    {
	      if ($URL_OLD eq $URL_NEW)
		  {
		    $FOUND = 1;
		    last;
		  }
	    }
	  
	    if (!$FOUND)
	    {
		  if ($URL_NEW !~ /\@/)
		  {
#	        print "[$COUNT] NEW - PUSHING:  $URL_NEW\n";
	        push (@ARRAY_URLS, "$URL_NEW");
	      }
	    }
	  }
    }
  }
  
  print "Unique URLs:  $#ARRAY_URLS + 1\n";
  
  ### GENERATE COMMAND FILE
  
  open (OUTFILE, ">$FILE_BASH");
  print OUTFILE "#!/bin/bash\n";
  foreach my $url (@ARRAY_URLS)
  {
    my $target = $url;
	$target =~ s/\//\./;
    my $line = "git ls-remote /data/repositories/$url.git 2>/dev/null > /home/admin/git2cc/$target.txt";
	print OUTFILE "echo \"$line\"\n";
	print OUTFILE "$line\n";
  }
  close (OUTFILE);
  
  ### COPY COMMAND FILE TO SERVER
  my $cmd_exec = "scp -P 122 $FILE_BASH admin\@github.corp.ebay.com:/home/admin/git2cc";
  if ($DEBUG) { print "CMD:  $cmd_exec\n"; }
  my $OUT = `$cmd_exec 2>&1`;
  if ($DEBUG) { print "OUT:  $OUT\n"; }
  
  ### EXECUTE COMMAND
  my $cmd_exec = "ssh -p 122 admin\@github.corp.ebay.com \"bash /home/admin/git2cc/$FILE_BASH ; tar -zcvf /home/admin/git2cc/ls-remote.tar.z /home/admin/git2cc/*.txt ; rm /home/admin/git2cc/*.txt\"";
  if ($DEBUG) { print "CMD:  $cmd_exec\n"; }
  my $OUT = `$cmd_exec 2>&1`;
  if ($DEBUG) { print "OUT:  $OUT\n"; }
  
  ### COPY OUTPUT FILE LOCALL
  my $cmd_exec = "scp -P 122 admin\@github.corp.ebay.com:/home/admin/git2cc/ls-remote.tar.z ls-remote.tar.z";
  if ($DEBUG) { print "CMD:  $cmd_exec\n"; }
  my $OUT = `$cmd_exec 2>&1`;
  if ($DEBUG) { print "OUT:  $OUT\n"; }
  
  ### EXTRACT FILES
  my $cmd_exec = "tar -zxf ls-remote.tar.z --strip-components=3 -C $DIR_LS_REMOTE";
  if ($DEBUG) { print "CMD:  $cmd_exec\n"; }
  my $OUT =  `$cmd_exec 2>&1`;
  if ($DEBUG) { print "OUT:  $OUT\n"; }
  