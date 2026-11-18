#!/usr/bin/perl
use strict;
use CGI 'param';
use Time::HiRes qw ( time );
require "./include.pl";
print "Content-type: text/html\n\n";

# =============================================================================
#
#	CONFIG
#
# =============================================================================

my $datafile = "schedule.txt";

# =============================================================================
#
#	READ OPTIONS
#
# =============================================================================

my $paths	= param("paths");
my $users	= param("users");	$users =~ s/\s//g;
my $branch	= param("branches"); $branch =~ s/\s//g;
my @vobs	= param("vobs");
my $format	= param("format") ? param("format")	: "json";
my $emailto	= param("emailto");
my $freq	= param("frequency");
my $enddate	= param("enddate");
my $debug	= param("debug");

$emailto =~ s/\@.*//;
if (!$emailto) {
	print "ERROR: email required";
	exit 1;
}

$branch = lc($branch);
$paths =~ s/\s+/\,/g;
$paths =~ s/\\/\//g;

my $voblist;
# attempt to optimize query by short listing only vobs that are in the path
if (!@vobs && $paths) {
	my %voblist;
	my @paths = split(/,/, $paths);
	foreach(@paths) {
		if (/^\/vobs\/(\S+?)\// || /^\/(\S+?)\//) {
			my $v = $1;
			$voblist{$v} = isValidVob($v);
		}
	}

	if (%voblist) {
		@vobs = sort keys %voblist;
	}
}
$voblist	= join(',', @vobs);

my $line = time() . "|$branch|$voblist|$paths|$format|$emailto|$freq|$enddate|$users|0\n";

my $waited = 0;
while ($waited<15 && -f "$datafile.locked") {
	$waited++;
	sleep 1;
}

open(DATA, ">> $datafile");
print DATA $line;
close DATA;

print "<font color=green><h1>Success!</h1></font><br>
An email with a <b>$format</b> attachment will be sent to <b>$emailto\@ebay.com</b> every <b>$freq</b> days around midnight PST until <b>$enddate</b> using these search parameters:<br>
<br>";

print "Branch = $branch<br>" if $branch;
print "VOBs = $voblist<br>" if $voblist;
print "Users = $users<br>" if $users;
print "Paths = $paths<br>" if $paths;

print "<br>DEBUG:<br>$line<br>\n" if $debug;

sub isValidVob {
	my ($v) = @_;
	my @vobs = `cleartool lsvob -s`;
	foreach(@vobs) {
		chomp;
		return 1 if ($v eq $_ || $v eq "/vobs/$v");
	}
	return 0;
}