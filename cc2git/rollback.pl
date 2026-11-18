#!/usr/bin/perl

use strict;
use CGI "param";
use Fcntl qw(:flock);
require "../include/include.pl";
$| = 1;

print "Content-type: text/html\n\n";

my $title	= 'cc2git: Rollback';
my $appname = 'cc2git';
my $perl	= '/usr/bin/perl';
my $lsh		= '/ebay/html/cc2git/lsh.pl';
my $copy	= '/ebay/html/cc2git/copy_to_git.pl';
my $logfile	= '/ebay/html/cc2git/logs/rollback.log';
my $tmpdir	= "/pools03/html/cc2git/tmp";

my $user	= getLogin();
doLogin() if (!$user);

my $isSCM	= isSCM($user);
my $debug	= param('debug');
my $vob		= param('vob');
my $since	= param('since');
my $branch	= param('branch');
my $path	= param('path');
my $clean	= param('clean');


print "<head><title>$title</title>
<script>
function validateForm() {";
if ($isSCM) {
	print "	var requiredFields = ['since'];";
} else {
	print " var requiredFields = ['branch', 'since'];";
}
print "for (var fieldname in requiredFields) {
		document.forms['mainForm'][requiredFields[fieldname]].style.backgroundColor = '';
		var val = document.forms['mainForm'][requiredFields[fieldname]].value;
		if (val == null || val == '' || val == '0') {
			document.forms['mainForm'][requiredFields[fieldname]].style.backgroundColor = 'yellow';
			document.forms['mainForm'][requiredFields[fieldname]].focus();
			alert('ERROR: This is a required field');
			return false;
		}
	}
}
</script>
</head><h1>$title</h1>\n";

print localtime() . " - Logged in as $user";
print " -- SCM team member" if $isSCM;
print "<br><br>\n";

if (!$since) {
	my ($sec,$min,$hour,$mday,$mon,$year,$wday,$yday,$isdst) = localtime(time() - 3600);
	$year += 1900;
	$mon = sprintf("%02d", ++$mon);
	$mday = sprintf("%02d", $mday);
	$hour = sprintf("%02d", $hour);
	$min = sprintf("%02d", $min);
	$sec = sprintf("%02d", $sec);
	$since = "$year$mon$mday.$hour$min$sec";
	
	print "<form name='mainForm' action=rollback.pl method=get onsubmit='return validateForm()'>
	<table border=0 cellpadding=5 cellspacing=5>
	<tr valign=top>
		<td>Since what date/time?</td>
		<td><input type=text name=since value=$since></td>
		<td>eg 20130305 for March 5th 2013, or 20130305.134502 for 1:45:02pm</td>
	</tr>
	<tr valign=top>
		<td>VOB / Repo name</td>
		<td><input type=text name=vob value=$vob></td>
		<td>eg v3core (optional, default=all vobs)</td>
	</tr>
	<tr valign=top>
		<td>Which ClearCase branch?</td>
		<td><input type=text name=branch value=$branch></td>
		<td>eg m_1234 (optional for SCM team)</td>
	</tr>
	";
	
	if ($isSCM) {
		print "	<tr valign=top>
			<td>Path</td>
			<td><input type=text name=path value=$path></td>
			<td>eg v3core/somedir (optional)</td>
		</tr>
		<tr valign=top>
			<td>Recreate Repo</td>
			<td><input type=checkbox name=clean></td>
			<td>if there is something wrong with the cache, use this option to wipe it out and recreate it</td>
		</tr>";
	}
	
	print "<tr valign=top> <td colspan=3><input type=submit value=\"Rollback!\"> </tr>
	</table></form><br>NOTE: use the keyword <i>RESET</i> in the timestamp field to reset a branch (ie delete it, recreate it). Use this with caution since it is an expensive operation.<br><br>\n";
	
	if ($isSCM) {
		print "<hr>
		Most sync issues can be resolved on this page.<br>
		<br>
		1. Figure out the last time the branch was synced<br>
			<li> find out which file(s) are missing<br>
			<li> check ClearCase to see when those missing files were checked in<br>
			<li> use the <a href=http://crp-scmtools-03.corp.ebay.com/find>checkin report tool</a> to see which other files were checked in on that branch<br>
			<li> see if those files were synced to Git<br>
			<li> based on all that info, guess a time :)<br>
		<br>
		2. If you need to resync the entire branch from scratch, just enter \"RESET\" in the time field.<br>
		   Use this with caution, this is an expensive operation!<br>
		<br>
		3. If you know exactly what file was not synced, enter the parent directory path to the file in the \"Path\" field<br>
		<br>
		Some other important CC/Git bridge links are here (including support email DL)<br>
		<a href=http://crp-scmtools-03.corp.ebay.com/cc2git>http://crp-scmtools-03.corp.ebay.com/cc2git</a><br>\n";
	}

} else {
	if (!getMutex('bridge')) {
		print "<br>\n<hr><p style='background-color:yellow; color:red'>ERROR: Unable to get mutex for rollback - will retry again in 10 seconds</p>\n";
		print "<meta http-equiv=\"refresh\" content=\"10\">";
		exit;
	}

	if ($clean && !$vob) {
		print "<br>\n<hr><p style='background-color:red; color:white'>ERROR: Must specify a vob if you use the 'clean' option</p>\n";
		exit 0;
	}

	if ($path) {
		$path =~ s/\\/\//g;
		$path =~ s/^\///;
		if ($path !~ /^$vob/) {
			print "<br>\n<hr><p style='background-color:red; color:white'>ERROR: The vob ($vob) does not match the path ($path)</p>\n";
			exit 0;
		}
	}
	my $lsh_ret = 'ERROR';
	my $cp_ret = 'ERROR';
	my $start_time = localtime() . '';
	
	print "<p style='background-color:palegreen;'>OK: Finding changes for vob=$vob since=$since branch=$branch</p>\n";
	my $cmd = "$perl $lsh -debug -since $since ";
	$cmd .= "-branch $branch " if $branch;
	$cmd .= "-vob $vob " if $vob;
	$cmd .= "-path $path " if $path;
	print "CMD = $cmd<br><hr><pre>\n";
	$lsh_ret = system("$cmd 2>&1");
	print "</pre>\n";
	
	if ($lsh_ret) {
		$lsh_ret = 'ERROR';
		print "<br>\n<hr><p style='background-color:red; color:white'>ERROR: Something went wrong. Fix the errors shown above and try again.</p>\n";
	} else {
		$lsh_ret = 'OK';
		print "<br>\n<hr><p style='background-color:palegreen;'>OK: Attempting to copy data from ClearCase to Git.</p>\n";
		$cmd = "$perl $copy -debug -nostate ";
		$cmd .= "-vob $vob " if $vob;
		$cmd .= "-reset $branch " if ($since eq 'RESET' && $branch);
		$cmd .= "-clean " if $clean;
		print "CMD = $cmd<br><hr><pre>\n";
		$cp_ret = system("$cmd 2>&1");
		print "</pre>\n";
		
		if ($cp_ret) {
			$cp_ret = 'ERROR';
			print "<br>\n<hr><p style='background-color:red; color:white'>ERROR: Something went wrong. Fix the errors shown above and try again.</p>\n";
		} else {
			$cp_ret = 'OK';
			print "<br>\n<hr><p style='background-color:palegreen;'>OK: Data has been successfully copied from ClearCase to Git.</p>";
		}
	}
	my $end_time = localtime() . '';

	open(LOG, ">> $logfile");
	print LOG "$start_time - $end_time\t\tuser:$user  vob:$vob  since:$since  branch:$branch  lsh:$lsh_ret  cp:$cp_ret\n";
	close LOG;
	
	clearMutex('bridge');
}

exit 0;



sub getMutex {
	my ($resource) = @_;
	return if !$resource;
	open(MUTEX, '>', resource2mutex($resource)) or return 0;
	flock(MUTEX, LOCK_EX|LOCK_NB) or return 0;
	return 1;
}

sub clearMutex {
	my ($resource) = @_;
	return if !$resource;
	flock(MUTEX, LOCK_UN) or return 0;
	unlink resource2mutex($resource);
	return 1;
}

sub resource2mutex {
	my ($resource) = @_;
	$resource = sanitizeString($resource);
	return "$tmpdir/$resource.$appname.lock";
}


sub sanitizeString {
	my ($r) = @_;
	$r =~ s/[^\w]/_/g;
	$r =~ s/\_vobs\_//g;
	return $r;
}