#!/usr/bin/perl

# calling URL http://stg.vip.corp.ebay.com/mergeui/mergeMonitorRebaseTimestampList.do?train=e801
# test URL http://crp-scmtools-03.corp.ebay.com/cc2git/merge/main_timestamp.pl?train=829&timestamp=3-June-13.2:2:8&debug=on

use strict;
use LWP::Simple;
use Switch;
use CGI 'param';
use POSIX qw(mktime);
use JSON;
use File::Copy;
use File::Path;
$|= 1;

print "Content-type: text/plain\n\n";


my $timestamp	= param("timestamp");
my $train		= param("train");
my $debug		= param("debug");

my $perl		= $^X;
my $fork_pl		= '/ebay/html/include/fork.pl';
my $main_ts_pl	= '/ebay/html/cc2git/label_to_tag.pl';



my $log			= '/ebay/html/cc2git/logs/merge/_main_timestamp.log';
my $trainURL	= 'http://crpview02.corp.ebay.com/merge/status.pl';
my $messages	= "OK";
my $startTime	= time();
my $tag;

if (!$timestamp || !$train) {
	tee("ERROR: 'train' and 'timestamp' are required params\n");
	exit 1;
}

if ($train !~ /^\d{3}$/) {
	tee("ERROR: train format must be 3 digits long only and must not start with an E (eg 875)");
	exit 1;
}

if ($timestamp =~ /^(\d+)\-(\w+)\-(\d+)\.(\d+).(\d+).(\d+)$/) {
	$tag = sprintf("%02d", $1) . '-' . uc(substr($2,0,3)) . '-' . sprintf("%02d", $3) . '.' . sprintf("%02d", $4) . sprintf("%02d", $5) . sprintf("%02d", $6);
} else {
	tee("ERROR: timestamp format must be dd-MMM-yy.hh:mm:ss eg 31-Jan-13.21:32:28");
	exit 1;
}

# write to train status service, while also train getting status
dprint("URL = $trainURL?greentimestamp=$timestamp\n");
my $tStatus = get($trainURL);
dprint("Train Status:\n$tStatus\n");


# get latest current timestamp
# get previous timestamp, or label application time, whichever is newer
my $tGreenPrev;
my $tGreen;
my $tLabel;
my $currentLabel;
foreach(split(/\n/, $tStatus)) {
	if (/GREEN_TIMESTAMP_PREVIOUS=(\S+)/) {
		$tGreenPrev = timestampToEpoch($1);
	}
	if (/GREEN_TIMESTAMP=(\S+)/) {
		$tGreen = timestampToEpoch($1);
	}
	if (/LABEL_TIME=(\S+)/) {
		$tLabel = timestampToEpoch($1);
	}
	if (/LABEL=(\S+)/) {
		$currentLabel = $1;
	}
}
dprint("Prev Green Timestamp = $tGreenPrev | Current Green Timestamp = $tGreen | Label = $currentLabel | Label Timestamp = $tLabel\n");

my $tOld = $tGreenPrev > $tLabel ? $tGreenPrev : $tLabel;
$tOld -= 1;
dprint("Time range = $tOld - $tGreen\n");

my $main_ts_cmd = "$perl $main_ts_pl -label $timestamp  ";
$main_ts_cmd .= "-train $train " if $train;
my $fork_cmd = "$perl $fork_pl -log $log -cmd \"$main_ts_cmd\"";
dprint("Forking: $fork_cmd\n");

my $pid = fork();
if ($pid) {
	my $out = "{\"messages\":\"$messages\", \"train\":\"$train\", \"timestamp\":\"$timestamp\",\"tag\":\"$tag\"}";
	tee("$out\n\n\n");
} else {
	system("$fork_cmd");
}
exit 0;
# the end


# =============================================================================
#
#	SUBROUTINES
#
# =============================================================================


sub tee {
	my ($s) = @_;
	chomp $s;
	print "$s\n";
	lprint($s);
}

sub dprint {
	return if !$debug;
	my ($s) = @_;
	chomp $s;
	$s = '[debug] ' . $s . "\n";
	if ($debug) {
		tee($s);
	} else {
		lprint($s);
	}
}

sub lprint {
	my ($s) = @_;
	chomp $s;
	open (LOG, ">> $log");
	print LOG localtime() . " - $s\n";
	close LOG;
}

sub timestampToEpoch {
	my ($ts) = @_;
	my $epoch = -1;
	if    ($ts =~ /^(\d+)\-(\w+)\-(\d+)\.(\d{2})(\d{2})(\d{2})$/) {
		$epoch = mktime($6, $5, $4, $1, mon2num($2), $3 < 100 ? ($3+100) : ($3-1900));
	}
	elsif ($ts =~ /^(\d+)\-(\w+)\-(\d+)\.(\d+)\:(\d+)\:(\d+)$/) {
		$epoch = mktime($6, $5, $4, $1, mon2num($2), $3 < 100 ? ($3+100) : ($3-1900));
	}
	elsif ($ts =~ /^(\d{4})(\d{2})(\d{2})\.(\d{2})(\d{2})(\d{2})$/) {
		$epoch = mktime($6, $5, $4, $3, ($2-1), ($1-1900));
	} elsif ($ts =~ /^(\d+)$/) {
		$epoch = $ts;
	}
	
	if ($epoch < 0) {
		tee("ERROR: Unable to convert timestamp $ts to an epoch time\n");
	}
	# dprint("$ts -> $epoch -> " . localtime($epoch) . "\n");
	return $epoch;
}

sub mon2num {
	my ($m) = @_;
	my %m2n = (
		'jan' => '0',
		'feb' => '1',
		'mar' => '2',
		'apr' => '3',
		'may' => '4',
		'jun' => '5',
		'jul' => '6',
		'aug' => '7',
		'sep' => '8',
		'oct' => '9',
		'nov' => '10',
		'dec' => '11',
	);
	return $m2n{lc(substr($m,0,3))};
}

