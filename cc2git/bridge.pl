# the overall bridge cron job

# exit 0;

$| = 1;
use strict;
use Getopt::Long;
use Fcntl qw(:flock);

my $debug	= 0;
my $appname	= 'cc2git';
my $perl	= "/usr/bin/perl";
my $lsh_pl	= "/pools03/html/cc2git/lsh.pl";
my $cp_pl	= "/pools03/html/cc2git/copy_to_git.pl";
my $tmpdir	= "/pools03/html/cc2git/tmp";

my $mklabel;
my $prevLabel;
my $mklabelBr;
my $since;
my $vob;
GetOptions(
	"debug"		=> \$debug,
	"mklabel=s"	=> \$mklabel,
	"mklabelbr=s" => \$mklabelBr,
	"vob=s"		=> \$vob,
);

# exit 0 unless $debug;

if (!getMutex('bridge')) {
	print "UNable to get mutex\n" if $debug;
	exit 0;
}

if ($mklabel) {
	if ($mklabel =~ /E(\d+)\_DEV\_BASE/) {
		$prevLabel = "E$1_CABOOSE_BASE";
	} elsif ($mklabel =~ /E(\d+)\_CABOOSE\_BASE/) {
		$prevLabel = "E" . ($1 - 2) . "_DEV_BASE";
	} else {
		print "ERROR: -mklabel only works with _DEV_BASE and _CABOOSE_BASE labels, not $mklabel\n";
		exit 1;
	}
	$since = `cleartool desc -fmt \"%Nd\" lbtype:$prevLabel\@/vobs/v3admin`;
}

my $out;
my $exit;
my $c;

# run lsh to find changed files
$c = "$perl $lsh_pl";
$c .= " -debug" if $debug;
$c .= " -since $since" if $since;
$c .= " -vobs $vob" if $vob;
$out = dcmd($c);
chomp $out;
$exit = ($? >> 8);
print localtime() . " - ERROR: Error in lsh - exit $exit\nCMD = $c\nSTDOUT:\n$out\n" if ($out || $exit);

# even if there was an lsh error, try to process whatever results we can
$c = "$perl $cp_pl";
$c .= " -debug" if $debug;
$c .= " -mklabel $mklabel" if $mklabel;
$c .= " -branch $mklabelBr" if $mklabelBr;
$c .= " -vobs $vob" if $vob;
$out = dcmd($c);
chomp $out;
$exit = ($? >> 8);
print localtime() . " - ERROR: Error in copy_to_git - exit $exit\nCMD = $c\nSTDOUT:\n$out" if ($out || $exit);


# remove old logs if needed once every day
if (!-r "/pools03/html/cc2git/logs/cleanup.log" || -M "/pools03/html/cc2git/logs/cleanup.log" > 1) {
	open (CLOG, ">> /pools03/html/cc2git/logs/cleanup.log");
	print CLOG localtime() . "\n";
	close CLOG;
	removeOldLogFiles("/pools03/html/cc2git/logs/copy_to_git", 7);
	removeOldLogFiles("/pools03/html/cc2git/logs/import", 30);
	removeOldLogFiles("/pools03/html/cc2git/logs/label_to_tag", 90);
	removeOldLogFiles("/pools03/html/cc2git/logs/lsh", 7);
}

clearMutex('bridge');
exit $exit;

sub removeOldLogFiles {
	my ($path, $days) = @_;
	opendir(LOGDIR, $path);
	my @files = readdir(LOGDIR);
	closedir LOGDIR;

	foreach(@files) {
		my $file = $_;
		next if $file eq '.';
		next if $file eq '..';
		my $age = int(-M "$path/$file");
		if ($age > $days) {
			# print "Deleting $path/$file age=$age\n";
			unlink "$path/$file";
		}
	}
}


sub dcmd {
	my ($c) = @_;
	dprint("CMD = $c");
	my $out = `$c 2>&1`;
	return $out;
}

sub dprint {
	return if !$debug;
	my ($s) = @_;
	chomp $s;
	print localtime() . " - $s\n";
}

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
