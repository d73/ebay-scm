#!/usr/bin/perl

use strict;
use File::Spec;
use LWP::Simple;
use POSIX;
use Getopt::Long;
use CGI 'param';

$0 =~ /^(.+[\\\/])[^\\\/]+[\\\/]*$/;
my $basedir = $1 || ".";
require "$basedir/include.pl";

# =============================================================================
#
#	CONFIG
#
# =============================================================================

my $deleted;
my $debug	= 0;
my $delete	= param("delete");
my $mutt	= "/usr/bin/mutt";
my $dataFile	= "$basedir/schedule.txt";
my $queryURL	= "http://crp-scmtools-03.corp.ebay.com/find/index.pl";
my $logFile	= "$basedir/schedule.log";
my $bodyFile	= File::Spec->tmpdir() . "/find_body_$$.tmp";
my $changesetServiceURL = 'http://crp-scmtools-01.corp.ebay.com:8090/SimpleChangeSet/SCServlet';

my $time	= time();
my $now		= convertTimeParam($time);
my $newSchedule;

GetOptions(
	"debug"		=> \$debug,
	"delete=s"	=> \$delete,
);

# =============================================================================
#
#	DO WORK
#
# =============================================================================

open (LOG, ">> $logFile");
# lock the data file so that we don't accidentally overwrite it
open (LOCK, "> $dataFile.locked");
close LOCK;


print "Current time = $now\n" if $debug;
print LOG localtime() . "\n";

open (DATA, "< $dataFile");
while(<DATA>) {
	chomp;
	my $currentLine = $_;
	s/\#.*//;
	if (!$_) {
		$newSchedule .= $currentLine . "\n";
		next;
	}
	
	my ($id, $branch, $voblist, $paths, $format, $emailto, $freq, $enddate, $users, $last) = split(/\|/, $_);
	print "\nData = $id | $branch | $voblist | $paths | $format | $emailto | $freq | $enddate | $users | $last\n" if $debug;

	if ($delete) {
		if ($delete eq $id) {
			# we don't record the current line in $newSchedule because we are deleting it
			$newSchedule .= "# DELETED # $currentLine\n";
			$deleted .= "Scheduled job deleted:\n";
			$deleted .=  "    VOBs       = $voblist\n" if $voblist;
			$deleted .=  "    Branch     = $branch\n" if $branch;
			$deleted .=  "    Users      = $users\n" if $users;
			$deleted .=  "    Paths      = $paths\n" if $paths;
			print LOG "  deleted id $id - $currentLine\n";
			next;
		} else {
			$newSchedule .= "$currentLine\n";
			next;
		}
	}
	
	# has this report expired?
	if(convertTimeParam($enddate) < $now) {
		$newSchedule .= "# EXPIRED # $currentLine\n";
		print "Skipping expired entry - " . convertTimeParam($enddate) . "\n" if $debug;
		print LOG "  expired id $id - $currentLine\n";
		next;
	}
	
	# skip if no real search criteria
	if (!$branch && !$paths && !$users) {
		print "No branch, paths or user search criteria - skipping\n" if $debug;
		print LOG "  invalid line - $currentLine\n";
		next;
	}
	
	# has this report been sent recently? if so, skip it
	$last = int(convertTimeParam($last));
	my $diffDays = int($now - $last);
	print "Last sent on $last ie $diffDays days ago vs frequency=$freq " if $debug;
	if ($diffDays < $freq) {
		$newSchedule .= $currentLine . "\n";
		print " => Skipping\n" if $debug;
		print LOG "  skipping because last sent on $last ie $diffDays days ago vs frequency=$freq - $currentLine\n";
		next;
	} else {
		print " => Sending\n" if $debug;
		print LOG "  processing line - $currentLine\n";
	}
	

	# download the data via the web service
	# write the content to a file
	my $url = $queryURL . "?start=-$freq+days&end=0&format=$format&details=minimal";
	$url .= "&paths=$paths" if $paths;
	$url .= "&branches=$branch" if $branch;
	$url .= "&vobs=$voblist" if $voblist;
	$url .= "&users=$users" if $users;
	print "URL = $url\n" if $debug;
	
	my $contents = get($url);
	
	# create email subject and body
	my $attachmentFile;
	my $subject = "Checkin Report";
	my $body = "Hello $emailto,<br>\n<br>\n
	<table><tr><td colspan=2>Search Query Parameters</td></tr>\n";
	$body .= "<tr><td>VOBs: &nbsp;&nbsp;</td>	<td>$voblist</td></tr>\n" if $voblist;
	$body .= "<tr><td>Branch: &nbsp;&nbsp;</td>	<td>$branch</td></tr>\n" if $branch;
	$body .= "<tr><td>Users: &nbsp;&nbsp;</td>	<td>$users</td></tr>\n" if $users;
	$body .= "<tr><td>Paths: &nbsp;&nbsp;</td>	<td>$paths</td></tr>\n" if $paths;
	$body .= "<tr><td>Send to: &nbsp;&nbsp;</td>	<td>$emailto\@ebay.com</td></tr>\n" if $emailto;
	$body .= "<tr><td>Frequency: &nbsp;&nbsp;</td><td>every $freq days</td></tr>\n" if $freq;
	$body .= "<tr><td>End date &nbsp;&nbsp;</td><td>$enddate</td></tr>\n" if $enddate;
	$body .= "</table><br>\n";
	
	# if nothing was found, just say it in the body, don't attach anything
	my $nothingFound = 0;
	if (length($contents) < 100 || $contents =~ /No results found/) {
		print "WARNING: No checkins found\n" if $debug;
		$nothingFound = 1;
		print LOG "    nothing found\n";
		# $body .= "No relevant checkins have been found in the last $freq days, therefore no report attached. The next report will be sent to $emailto\@ebay.com in $freq days.<br>\n<br>\n";
	} else {
		if ($format eq 'csv') {
			$attachmentFile = File::Spec->tmpdir() . "/checking_report.$format";
			open (ATT, "> $attachmentFile");
			print ATT $contents;
			close ATT;
			$body .= "Please see attached $format file<br>\n";
		}
		if ($format eq 'html') {
			$contents =~ s/.*\<body\>//s;
			$body .= $contents;
		}
		
		# Footer
		$body .= "<br><br><hr><font size=-1>Delete this scheduled job:<br>\nhttp://crp-scmtools-03.corp.ebay.com/find/send_scheduled_email.pl?delete=$id<br>\n<br>\nView live data here<br>\nhttp://crp-scmtools-03.corp.ebay.com/find<br>\n<br>\nDo not reply - this email is automatically generated.<br>\nPlease contact the SCM Team at http://scm.corp.ebay.com if you have any questions.<br>\n</font>";
		
		# write email body to a temp file
		open (BODY, "> $bodyFile");
		print BODY $body;
		close BODY;
		print LOG "    sent email\n";
	}
	
	# send out the email
	if ($debug) {
		print "Not really sending out email...\n" ;
		$newSchedule .= "$currentLine\n";
	} elsif ($nothingFound) {
		$newSchedule .= "$currentLine\n";
	} else {
		my $cmd	 = "$mutt -e \"set content_type=text/html\" -s \"$subject\" -i $bodyFile ";
		$cmd	.= " -a $attachmentFile -- " if -f $attachmentFile;
		$cmd	.= " $emailto\@ebay.com < /dev/null";
		$ENV{'EMAIL'} = 'ccadmin@ebay.com';
		if (system($cmd)) {
			print "Failed to send out email:\nCMD = $cmd\n";
			print LOG "ERROR: Failed to send out email:\nCMD = $cmd\n";
		}
		
		# update schedule
		$newSchedule .= "$id|$branch|$voblist|$paths|$format|$emailto|$freq|$enddate|$users|" . time() . "\n";
	}
	
	# clean up
	unlink $attachmentFile;
	unlink $bodyFile;
}
close DATA;

open (DATA, "> $dataFile");
print DATA $newSchedule;
close DATA;

close LOG;

if ($delete) {
	print "Content-type: text/plain\n\n";
	if ($deleted) {
		# print out info that we deleted
		print $deleted;
	} else {
		print "No such job id found ($delete)\n";
	}
	exit;
}

# unlock data file so that new jobs can be scheduled
unlink "$dataFile.locked";

# print "Time taken = " . (time() - $time) . " sec\n" if $debug;
