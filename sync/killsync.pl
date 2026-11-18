#!/usr/atria/bin/Perl
# kill any sync processes that are older than 1 day

use strict;
use Getopt::Long;

my $maxage = 20; # in minutes
my $maxLogLines = 10000;
my $kill = "/bin/kill";

my $rootdir;
if (!$rootdir) {
	$0 =~ /(.*)[\\\/]\S+\.pl/;
	$rootdir = $1 ? $1 : ".";
}
my $logfile = "$rootdir/killsync.log";
	
my $debug = 0;
GetOptions(
	"maxage=s" => \$maxage,
	"debug"	=>	\$debug,
	);

my $output = "Time\t= " . localtime() . "\n";
my $totalKilled = 0;
my $time = time();
my $cmd;
my @pids;
my %targets = (
	"ssh -o LogLevel=FATAL"		=> $maxage*3,
	# "sync/sync.pl -dest CDC"	=> $maxage*3,
	# "sync/sync.pl -dest IT"		=> $maxage,
	# "sync/sync.pl -source IT"	=> $maxage,
	# "sync/checksync.pl"			=> $maxage,
	"cleartool lsvob"			=> 1, # kill any lsvob process over 1 minute old
);

my $tmpfile = "killsync.$$";
system("ps -ef | grep -v grep | grep ccadmin > $tmpfile");

foreach(keys %targets) {
	my $found = 0;
	my $killed = 0;
	my $target = $_;
	my $timeout = $targets{$_};
	my $tmpOutput = "Searching for \"$target\" (timeout $timeout min)\n";
	$cmd = "grep \"$target\" $tmpfile | awk '{print \$2}'";
	@pids = `$cmd`;
	foreach(@pids) {
		chomp;
		$found++;
		my $pid = $_;
		my $age = getPIDAge($pid);
		$tmpOutput .= "  PID = $pid	Age = $age min\n";
		if ($age > $timeout) {
			$killed++;
			$tmpOutput .= "  -> Killing PID $pid\n";
			system("$kill -9 $pid 2>/dev/null");
		}
	}
	if ($killed) {
		$tmpOutput .= "Found $found Killed $killed\n" if $killed;
		$output .= $tmpOutput;
		$totalKilled += $killed;
	}
}

unlink $tmpfile;

if ($totalKilled) {
	$output .= "\n";
	print "$output" if $debug;
	open (LOGFILE, ">> $logfile");
	print LOGFILE $output;
	close LOGFILE;
} else {
	# open (LOGFILE, ">> $logfile");
	# print LOGFILE $output;
	# close LOGFILE;
}

# trim log file
trimFile($logfile, $maxLogLines);


sub getPIDAge() {
	my ($pid) = @_;
	my $filename = "/proc/" . $pid;
	my $age = -M $filename;
	$age = $age * 24 * 60; # convert days to min
	$age = int($age);
	return $age;
}

# trim log file
sub trimFile() {
	my ($filename,$logLines) = @_;
	system("tail -$logLines $filename > tempfile");
	unlink $filename;
	rename("tempfile", $filename);
	
	# my @keepLines;
	# open (LOGFILENAME, "< $filename");
	# while (<LOGFILENAME>) {
		# chomp;
		# push(@keepLines, "$_\n");
		# if (@keepLines > $logLines) {
			# shift @keepLines;
		# }
	# }
	# close LOGFILENAME;
	# open (LOGFILENAME, "> $filename");
	# print LOGFILENAME @keepLines;
	# close LOGFILENAME;
}