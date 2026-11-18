#!c:/cygwin/bin/perl.exe

$| = 1;
use CGI "param";

#############################################################################
#
# METRIC OUTPUT SCRIPT FOR CONSUMPTION OF REAL TIME CHARTS
#
# by Patrick Mrowczynski
#
#  8-Oct-2012 : Initial concept
# 10-Oct-2012 : Update with hyperlinks
#
#############################################################################

#######################################
# GLOBALS AND PREDEFINES

my $LOG_DIR  = "/git/repos/arch.git/git2cc/LOGS";
my $CURL     = "/usr/bin/curl";
my $LS       = "/usr/bin/ls";
my $TAIL     = "/usr/bin/tail";
my $GREP     = "/usr/bin/grep";
my $CAT      = "/usr/bin/cat";
my $HEAD     = "/usr/bin/head";

my $LT_RED   = "FFCCCC";
my $LT_GREEN = "CCFFCC";

my $HOSTNAME = `hostname`; chomp ($HOSTNAME);
my $SCRIPT_URL = "http://$HOSTNAME/cgi-bin/ARCH.git/scripts/metrics/fetch_data.pl";

my $TIME_START = time();

#######################################
# PASSED PARAMETERS
my $REPO = param ("REPO");
my $AGO  = param ("AGO");

print "Content-type: text/html\n\n";

if (!-e "$LOG_DIR")
{
  print "ERROR:  UNABLE TO LOCATE LOG DIRECTORY<br>";
  print "ERROR:  PLEASE CHECK SERVER CONFIGURATION<br>";
  print "ERROR:  $LOG_DIR<br>";
  
  exit (255);
} else
{

  print "<head>\n";
  print "  <script type=\"text/javascript\" src=\"http://crp-ccgit01.corp.ebay.com/smoothie.js\"></script>\n";
  print "  <script type=\"text/javascript\" src=\"http://crp-ccgit01.corp.ebay.com/server-load.js\"></script>\n";
  print "</head>\n";


  


  my @ARRAY_REPOS = ();
  ### GET LIST OF REPOSITORIES
  {
    my $cmd_exec = "$CURL -k -s https://github.scm.corp.ebay.com/api/v3/orgs/CLEARCASE/repos";
    my @ARRAY_OUTPUT = `$cmd_exec`;
	foreach (@ARRAY_OUTPUT)
	{
	  if ($_ =~ /\"name\": \"(\S+)\"/)
	  {
	    my $REPOSITORY = $1;
		if ($REPOSITORY)
		{
		  if ($REPO)
		  {
		    if ($REPOSITORY eq $REPO)
			{ push (@ARRAY_REPOS, $REPOSITORY);
			}
		  } else
		  { push (@ARRAY_REPOS, $REPOSITORY);
		  }
		}
	  }
	}
  }

  if (@ARRAY_REPOS)
  {
    if (!$AGO)
	{
      print "<table border=1>";
	  print "<tr bgcolor = 999999>";
	  print "  <th> # </th><th>REPO</th><th>LOGS</th><th>AGO</th><th>CHANGE TIME</th>";
	  print "  <th>LAST LOG</th>";
	  print "  <th>FIRST LOG</th>";
	  print "<tr>";
	}
    for (my $i=0; $i <= $#ARRAY_REPOS; $i++)
    {
	  my $LOG;
	  my $REPO = $ARRAY_REPOS[$i];
	  
	  ### LOG FILE STATUS
	  if (-e "$LOG_DIR/$REPO.txt")
	  { $LOG = 1;
	  } else
	  { $LOG = 0;
	  }

	  ### FIRST LINE
	  my $cmd_exec = "$HEAD -1 $LOG_DIR/$REPO.txt";
	  my $FIRST_LINE = `$cmd_exec`;
      $FIRST_LINE =~ s/\d+ : //;
      $FIRST_LINE =~ s/ \] .+/ \]/;	  
 	  
	  ### TIME SINCE LAST LOG
	  my $cmd_exec = "$TAIL -1 $LOG_DIR/$REPO.txt";
	  my $LAST_LINE = `$cmd_exec`;
	  $LAST_LINE =~ / (\d+) /;
	  my $LAST_TIME = $1;
	  my $DURATION = time() - $LAST_TIME;
      $LAST_LINE =~ s/\d+ : //;	  
	  if ($AGO) { print "$DURATION"; exit; }
	  
      ### CHANGES
      my $cmd_exec = "$CAT $LOG_DIR/$REPO.txt | grep TIME";
      my @ARRAY_CHANGES = `$cmd_exec`;

	  if (!$LOG)
	  { print "<tr bgcolor=$LT_RED>";
	  } else
	  { print "<tr bgcolor=$LT_GREEN>";
	  }
	  print "<td><font size=1>$i</td>";
	  print "<td><font size=1>&nbsp;<a href=\"$SCRIPT_URL?REPO=$REPO\">$REPO</a></td>";
	  if ($LOG) 
	  { print "<td align=center><font size=1><a href=\"file://$HOSTNAME/LOGS/$REPO.TXT\">YES</a></td>"; 
	  } else 
	  { print "<td align=center><font size=1>NO</td>"; }
	  print "<td align=center><font size=1><a href=\"$SCRIPT_URL\?REPO=$REPO\&AGO=1\">$DURATION</td>";
	  print "<td><font size=1>";
	  foreach (@ARRAY_CHANGES)
	  { $_ =~ s/\d+ : //;
	    $_ =~ s/TIME FOR CHANGES:/CHANGES \/ SECOND \=/;
	    print "$_<br>"; 
	  }
	  
	  print "</td>";
	  
      print "<td><font size=1>$LAST_LINE</td>";
      print "<td><font size=1>$FIRST_LINE</td>";

	  print "</font></tr>";
	}
    print "</table>";
  }
}

if (!$REPO)
{
  print "<body onload=\"init()\">\n";
  print "  <h4>Time since last sync</h4>\n";
  print "  <canvas id=\"host1Cpu\" width=\"800\" height=\"100\"></canvas>\n";
  print "    <em><br>Going to be how long since the last sync, real time update for 'AGO' column.</em>\n";
  print "  <h4>Time to sync</h4>\n";
  print "  <canvas id=\"host2Cpu\" width=\"800\" height=\"100\"></canvas>\n";
  print "    <em><br>Going to be the amount of time to sync, the elapsed time for each run for repos.</em>\n";  
  print "</body>\n";
}
my $TIME_ELAPSED = time() - $TIME_START;
print "<br>Elapsed time:  $TIME_ELAPSED seconds<br>";