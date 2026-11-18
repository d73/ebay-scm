#!/usr/bin/perl

# config section
my $successString	= "1";
my $lshURL			= 'http://crp-scmtools-03.corp.ebay.com/find/index.pl';
my $log				= '/ebay/html/cc2git/logs/merge/_branchaccess.log';

# make sure we can access the branch access module
BEGIN {
	my $viewtag = "crp-scmtools-03_ccadmin";
	my $branchAccessPath = "/view/$viewtag/vobs/TeamSCM/ClearCase/Tools/BranchAccess/src";

	print "Content-type: text/plain\n\n";
	if (!-d $branchAccessPath) {
		system("cleartool startview $viewtag");
		system("cleartool mount /vobs/TeamSCM > /dev/null");
		if (!-d $branchAccessPath) {
			tee("ERROR: Unable to read BranchAccess module path $branchAccessPath");
			exit 1;
		}
	}
	push @INC, $branchAccessPath;
};

use JSON;
use strict;
use CGI 'param';
use LWP::Simple;
use Ebay::SCM::Triggers::BranchAccess;

my $username	= param('user');
my $source		= lc(param('source'));
my $target		= lc(param('target'));
my $debug		= param('debug') + 0;
my $since		= param('time') + 0;
my $vob			= param('vob');
my $t			= time();
lprint(localtime() . " - user=$username source=$source target=$target vob=$vob since=$since debug=$debug");

# quick errors
if (!$username) {
	tee("ERROR: 'user' param required");
	exit 1;
}
if (!$source) {
	tee("ERROR: 'source' param required");
	exit 1;
}
if (!$target) {
	tee("ERROR: 'target' param required");
	exit 1;
}
if ($since && $since !~ /^\d{10}$/) {
	tee("ERROR: 'time' param must be a UNIX-style epoch time, eg 1366234445");
	exit 1;
}
if ($source eq 'main') {
	tee("ERROR: source branch cannot be 'main'");
	exit 1;
}

# xxx hard coding this stuff
if ($target ne 'pmrowczy_test_working' && $target !~ /t_\d+_last_car/ && $target !~ /^e(\d+)_caboose$/) {
	tee("ERROR: you can only merge directly to a caboose branch (eg e123_caboose), not $target");
	exit 1;
}

# reformat
$vob =~ s/[\\\/]//g;

# create branch access object
my $ba;
if (-d 'c:/') {
	$ba = new Ebay::SCM::Triggers::BranchAccess("windows");
} else {
	$ba = new Ebay::SCM::Triggers::BranchAccess("unix");
}

# get list of files on a given branch, and get their access type
my $url = $lshURL . "?format=json&fields=path&branches=$source";
$url .= "&start=$since&end=NOW" if $since;
$url .= "&vobs=$vob" if $vob;
dprint("Querying web service: $url");


dprint("Getting file list and associated access type from source branch $source");
my %accessTypesRequired;
my $content = get($url);
dprint("$url =>\n$content");

my $errors;
if ($content) {
	my @json_sql_results = @{decode_json($content)};
	dprint("X");
	foreach (@json_sql_results) {
		my %temp = %{$_};
		$temp{'path'} =~ /(\w+)\/(.*)/;
		my $vob = $1;
		my $path = $2;
		
		my $type = $ba->lookupAccess($vob, $path);
		dprint("  /$vob/$path => $type");
		if ($type ne 'undefined!') {
			$accessTypesRequired{$type} .= "/$vob/$path|";
		}
	}

	if ($debug) {
		dprint("Checking user access for '$username' for each required access type: ");
		foreach(sort keys %accessTypesRequired) {
			dprint("  $_");
		}
	}


	foreach(sort keys %accessTypesRequired) {
		my $type = $_;
		if ($ba->hasUserAccess($type, $target, $username)) {
			dprint("OK: User $username has $type access\n");
		} else {
			dprint("ERROR: User $username does not have $type access\n");
			$errors .= "Type=$type\nFiles=\n";
			foreach(split(/\|/, $accessTypesRequired{$type})) {
				$errors .= "  $_\n" if $_;;
			}
			$errors .= "\n";
		}
	}
} else {
	dprint("No files found on branch:$source");
	$errors = "No files were found on the $source branch. Unable to determine if user $username has access to $target branch.";
}


if ($errors) {
	tee("ERROR: User $username does not have the required access types:\n$errors");
} else {
	tee($successString);
}
exit 0;


sub dprint {
	return if !$debug;
	my ($s) = @_;
	chomp $s;
	tee("[debug] $s");
}

sub lprint {
	my ($s) = @_;
	open (LOG, ">> $log");
	print LOG "$s\n";
	close LOG;
}

sub tee {
	my ($s) = @_;
	chomp $s;
	return if !$s;
	print "$s\n";
	lprint("$s\n");
}