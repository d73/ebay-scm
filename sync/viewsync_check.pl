use strict;
use Getopt::Long;
use LWP::Simple;

$0 =~ /(.*)[\\\/]\S+\.pl/;
my $basedir = $1 ? $1 : ".";
my $time = time();
my $maxDiff;
my $maxVob;
my $debug = 0;
my $file;
my $oneVob;

GetOptions(
	"debug"	=> \$debug,
	"vob=s"	=> \$oneVob,
);

my @sites = (
	'PHX',
);

foreach(@sites) {
	my $site = $_;
	my $out;

	print "\nSite = $site\n" if $debug;
	
	opendir(SYNCDIR, "$basedir/$site/SYNCTILL");
	my @entries = readdir(SYNCDIR);
	closedir SYNCDIR;
	foreach(@entries) {
		chomp;
		next if $_ eq ".";
		next if $_ eq "..";
		
		my $syncfile = "$basedir/$site/SYNCTILL/$_";
		if (-f $syncfile) {
			my ($timediff, $vob) = getLatestSyncTimeFromFile($syncfile);
			print "  $vob => $timediff\n" if ($debug && ($timediff>60 || $vob =~ /$oneVob/));
			$out .= "$site.$vob => $timediff\n" if $timediff > 60;
			if ($timediff > $maxDiff) {
				$maxDiff = $timediff;
				$maxVob = $vob;
			}
		}
	}

	# if something not synced for too long, what should we do?! xxx
	# - kill pid? no... risk of looping around rm pid

	
	if ($debug) {
		print "Longest unsynced vob in $site is $maxVob ($maxDiff sec)\n";
	}
	
	if ($maxDiff > 3600) {
		print "Throttling max diff from $maxDiff to 3600 for kpi display reasons\n" if $debug;
		$maxDiff = 3600;
	}
	
	if (!$debug) {
		# Submit to KPI
		my $submitURL	= "http://crpview02.corp.ebay.com/kpi/put.pl";
		my $URL = $submitURL
			. "?h=crp-scmtools-03.corp.ebay.com"
			. "&n=sync_delay_" . $site
			. "&v=$maxDiff";
		get($URL);
	}
	
	# if diff > 180, then log this to a file so that I can review
	if ($maxDiff > 180) {
		open(LOG, ">> $basedir/viewsync_check.log") || die $!;
		print LOG "Time = " . localtime() . "\n";
		print LOG "$out\n\n";
		close LOG;
	}

	$maxDiff = 0;
	$maxVob = "";
}
trimFile("$basedir/viewsync_check.log", 1000000);


sub getLatestSyncTimeFromFile() {
	my ($f) = @_;
	my $diff = 0;
	my $vob = 0;
	print "Reading $f\n" if $debug;
	my $maxDiff, $maxVob;
	if ($f =~ /txt$/) {
		open(SYNCF, "< $f");
		my @lines = <SYNCF>;
		close SYNCF;
		foreach(@lines) {
			chomp;
			if (/(\S+) \= (\d+)/) {
				my $v = $1;
				my $t = $2;
				print "v=$1 t=$2\n" if $debug;
				my $timediff = $time - $t;
				if ($timediff > $maxDiff) {
					$maxVob = $v;
					$maxDiff = $timediff;
				}
			}
		}
		# print "Reading $f -> $maxDiff $maxVob\n";
		$diff = $maxDiff;
		$vob = $maxVob;
	} else {
		open(S, "< $f");
		my $synctime = <S>;
		close S;
		if ($synctime) {
			print "t=$synctime\n" if $debug;
			$diff = $time - $synctime;
		} else {
			$diff = 0;
		}
		$vob = $f;
	}
	
	$vob =~ s/.*[\\\/]//;
	return ($diff, $vob);
}



sub trimFile() {
	my ($filename,$lines) = @_;
	return if !-r $filename;
	my $tempFile = $filename . ".temp";
	unlink $tempFile;
	system("tail -$lines $filename > $tempFile");
	unlink $filename;
	rename $tempFile, $filename;
	chmod 0777, $filename;
}
