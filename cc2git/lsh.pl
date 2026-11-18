# see what has changed in CC
# copy_to_git will replicate the changes
# runs every minute

use strict;
use Fcntl; # for sysopen O_WRONLY O_EXCL O_CREAT
use threads;
use threads::shared;
use Getopt::Long;
use LWP::Simple;
use POSIX;
# use URI::Escape;

# paths and stuff
my $appname		= 'cc2git';
my $cleartool	= '/usr/atria/bin/cleartool';
my $rootDir		= '/ebay/html/cc2git';
my $tmpdir		= "$rootDir/tmp";
my $lsh_fmt		= "\\t\\t%Nd|%e|%Dn|%Xn";
my $viewstore	= '/ebay/viewstore';

my $logfile;
{
	my ($sec,$min,$hour,$mday,$mon,$year,$wday,$yday,$isdst) = localtime();
	$year += 1900;
	$mon = sprintf("%02d", ++$mon);
	$mday = sprintf("%02d", $mday);
	$logfile = "$rootDir/logs/lsh/$year$mon$mday.log";
}

# config params
my $maxThreads	= 9;
my $ppid		= sprintf("%5d", $$);
my $t			= time();
my $maxLogLines = 100000;

# other global vars
my $reset;
my $debug;
my $vobs;
my $path;
my $branch;
my $since;
my $rollback;
my $is_tty = isatty();
my $hostname = `hostname`; chomp $hostname;
$hostname =~ s/\.corp\.ebay.com//i;
my $logoutput :shared;
my $start_another_thread :shared = 1;
my $exit :shared = 0;

GetOptions(
	"reset"			=> \$reset,
	"debug"			=> \$debug,
	"vobs=s"		=> \$vobs,
	"rollback=s"	=> \$rollback,
	"branch=s"		=> \$branch,
	"since=s"		=> \$since,
	"paths=s"		=> \$path,
);

print localtime() . " - START\n" if ($debug || $is_tty);

clearAllMutexes() if $reset;
unlink "$tmpdir/$appname.$appname.lock" if !isValidMutex($appname);

if ($rollback && $since) {
	print "ERROR: -rollback and -since are mutually exclusive\n";
	exit 1;
}

if ($since) {
	if ($since =~ /^(\d{4})(\d{2})(\d{2})\.(\d{2})(\d{2})(\d{2})$/) {
		$since = mktime ($6, $5, $4, $3, ($2 - 1), ($1 - 1900), 0, 0);
	} elsif ($since =~ /^(\d{4})(\d{2})(\d{2})$/) {
		$since = mktime (0, 0, 0, $3, ($2 - 1), ($1 - 1900), 0, 0);
	} elsif ($since =~ /^\d{10}$/) {
		# no-op
	} elsif ($since eq 'RESET') {
		if ($branch) {
			print "Resetting branch $branch\n" if ($debug || $is_tty);
		} else {
			print "ERROR: Cannot use -since $since if you do not specify a branch\n";
			exit 1;
		}
		# no-op
	} else {
		print "ERROR: Unrecognized format for -since $since\n";
		exit 1;
	}
	print "Using -since $since => " . localtime($since) . "\n" if ($debug || $is_tty);
}

if ($rollback && $rollback =~ /(\d+)d/) {
	print "Converting rollback from $1 days to " if ($debug || $is_tty);
	$rollback = $1 * 86400;
	print "$rollback sec\n" if ($debug || $is_tty);
}

my $tries = 5;
while(!getMutex($appname) && $tries) {
	$tries--;
	print "Another lsh process is running - waiting for $tries more times...\n" if ($debug || $is_tty);
	sleep 5;
}

if (!$tries) {
	print "Another lsh process is running - exit\n" if ($debug || $is_tty);
	my $s = strftime("%Y-%b-%d  %R:%S", localtime($t)) . " -         \t$ppid\texit - another lsh process is running\n";
	open (FILE, ">> $logfile");
	print FILE $s;
	close FILE;
	exit 0;
} else {
	my $s = strftime("%Y-%b-%d  %R:%S", localtime($t)) . " -         \t$ppid\tstarted\n";
	open (FILE, ">> $logfile");
	print FILE $s;
	close FILE;
}

# -----------------------------------------------------------------------------
#
#		Start multithreading code
#
# -----------------------------------------------------------------------------

my %tstate :shared;
my %processed :shared;
my @processTheseItems = getVobList();
system("cleartool mount -a >/dev/null 2>/dev/null");

my $threadCounter = 1;
my $threads = $maxThreads;
while ($threadCounter == 1 || ($start_another_thread && $threadCounter <= $threads)) {
	my $viewtag = $hostname . "_" . $appname . "_" . $threadCounter;
	$threadCounter++;
	if (getMutex($viewtag)) {
		if (!-r "/view/$viewtag") {
			system("cleartool mkview -tag $viewtag -host $hostname.corp.ebay.com -hpath $viewstore/" . $viewtag . ".vws -gpath $viewstore/" . $viewtag . ".vws $viewstore/" . $viewtag . ".vws");
			print "Starting view $viewtag\n" if $debug;
			system("cleartool startview $viewtag");
		}
		print "Starting thread for $viewtag\n" if ($debug || $is_tty);
		threads->create("processItems", $viewtag);
	}
	sleep 1;
}
	
my $is_running = 1;
while($is_running) {
	my $state = "STATE:\n";;
	$is_running = 0;
	foreach(sort keys %tstate) {
		if ($tstate{$_}) {
			$is_running++;
		}
		$state .= "  $_ = " . $tstate{$_} . "\n";
	}
	# print $state if $debug;
	sleep $is_running if $is_running;
}

print "Joining threads\n" if ($debug || $is_tty);
foreach(sort keys %tstate) {
	clearMutex($_);
}
my @threadsList = threads->list();
foreach(@threadsList) {
	$_->join();
}

# -----------------------------------------------------------------------------
#
# 		End multithreading code
#
# -----------------------------------------------------------------------------

my $sort_cmd = "sort $tmpdir/*tmp -o $tmpdir/$t.txt 2>/dev/null && rm -f $tmpdir/*.tmp";
print "$sort_cmd\n" if $debug;
system($sort_cmd);
if (-s "$tmpdir/$t.txt") {
	if ($debug || $is_tty) {
		print "Output file = $tmpdir/$t.txt\n" ;
		print "File size = " . (-s "$tmpdir/$t.txt") . " bytes\n";
	}
} else {
	print "nothing found\n" if $debug;
	unlink "$tmpdir/$t.txt";
}

# Track how long it takes to run this thing
my $starttime = $t;
$t = sprintf("%3d", (time() - $t));
# if ($t > 2) {
	$t = sprintf("%3d", $t);
	print "Writing logs\n" if $debug;
	my $s;
	$s .= $logoutput;
	$s .= strftime("%Y-%b-%d  %R:%S", localtime($starttime)) . ' - ' . strftime("%R:%S", localtime()) . "\t$ppid\t$threadCounter threads\t$t sec\n\n";
	open (FILE, ">> $logfile");
	print FILE $s;
	close FILE;
	# print $s if ($debug || $is_tty);
# }

clearMutex($appname);
# trimFile($logfile, $maxLogLines);
print localtime() . " - COMPLETED\n" if ($debug || $is_tty);
exit $exit;



# -----------------------------------------------------------------------------
#
# 		SUBROUTINES
#
# -----------------------------------------------------------------------------

sub processItems() {
	my ($viewtag) = @_;
	my $return = 1;
	my $t1 = time();
	my $p = 0;
	my $v = 0;
	my $c;
	my $item = getNextItem();
	my $branchCTime;
	$item = sanitizeString($item);
	chomp $item;
	while ($item) {
		{
			lock %processed;
			$processed{$item} = 1;
		}
		
		if ($branch) {
			$branchCTime = `$cleartool desc -local -fmt "%Nd" brtype:$branch@/vobs/$item 2>/dev/null`;
			if (!$branchCTime) {
				# print "Skipping vob:$item because brtype:$branch does not exist in that vob\n" if $debug;
				clearMutex($item);
				$item = getNextItem();
				next;
			}
		}
		
		if (-r "/view/$viewtag/vobs/$item") {
			# do something - the main worker stuff
			{
				lock %tstate;
				$tstate{$viewtag} = $item;
			}

			my $lshT;
			if ($since) {
				if ($since eq 'RESET' && $branch && $branchCTime) {
					if ($branchCTime =~ /^(\d{4})(\d{2})(\d{2})\.(\d{2})(\d{2})(\d{2})$/) {
						$lshT = mktime ($6, $5, $4, $3, ($2 - 1), ($1 - 1900), 0, 0);
						print "Using branch creation time $branchCTime = $lshT\n" if $debug;
					} else {
						print "ERROR: Unable to process branchCTime=$branchCTime\n";
						next;
					}
				} else {
					$lshT = $since;
				}
			} else {
				# get the last time lsh was run for this vob, or assume 24 hours ago
				if (-r "$tmpdir/$item.time") {
					open(LSH, "< $tmpdir/$item.time");
					$lshT = <LSH>;
					close LSH;
					$lshT = $lshT - $rollback;
					print "Using timestamp from $tmpdir/$item.time = $lshT\n" if $debug;
				} else {
					$lshT = time() - 86400;
					print "Using timestamp from 24 hours ago = $lshT\n" if $debug;
				}
			}
			# print "lshT = $lshT\n";
			
			# if the vob has not been updated since the last lsh, then we can skip this vob
			my $vobUpdateTime = lastVobUpdateTime($item);
			if ($vobUpdateTime > $lshT) {
				my $lastLSHtimestamp = 0;
				my $lastLSHcctime = 0;
				{
					my ($sec,$min,$hour,$mday,$mon,$year,$wday,$yday,$isdst) = localtime($lshT);
					$year += 1900;
					$mon = sprintf("%02d", ++$mon);
					$mday = sprintf("%02d", $mday);
					$hour = sprintf("%02d", $hour);
					$min = sprintf("%02d", $min);
					$sec = sprintf("%02d", $sec);
					$lastLSHtimestamp = "$year$mon$mday.$hour$min$sec";

					my %num2mon = qw(01 Jan 02 Feb 03 Mar 04 Apr 05 May 06 Jun 07 Jul 08 Aug 09 Sep 10 Oct 11 Nov 12 Dec);
					my $monthName = $num2mon{$mon};
					$lastLSHcctime = "$mday-$monthName-$year.$hour:$min:$sec";
				}
				
				if ($lastLSHcctime) {
					$c = "$cleartool lsh";
					if ($branch) {
						$c .= " -branch $branch";
					}
					$c .= " -nco -since $lastLSHcctime -fmt \"$lsh_fmt|$item\\n\"";
					if ($path) {
						$c .= " -recurse /view/$viewtag/vobs/$path";
					} else {
						$c .= " -all /view/$viewtag/vobs/$item";
					}
					$c .= "  2>&1";
					print localtime() . " - CMD: $c\n" if ($debug || $is_tty);
					my $out = `$c`;
					print localtime() . " - $out\n" if ($debug || $is_tty);
					logit("\t$c\n$out") if ($out || $?);
					
					if ($?) {
						print "ERROR: lsh() exit $?:\n$c\n$out\n";
						$return = 0;
						lock $exit;
						$exit++;
					} else {
						open(LSH, "> $tmpdir/$item.time");
						print LSH $t;
						close LSH;
					}
					if ($out) {
						open(LSHOUT, ">$tmpdir/$item.tmp");
						print LSHOUT $out;
						close LSHOUT;
					}
					# if ($debug) {
						# print "File output: $tmpdir/$item.tmp\n";
						# system("cat $tmpdir/$item.tmp") if -r "$tmpdir/$item.tmp";
					# }
				}
			} else {
				print "$item has not been updated since " . localtime($vobUpdateTime) . "\n" if $debug;
				open(LSH, "> $tmpdir/$item.time");
				print LSH $t;
				close LSH;
			}
		}
		clearMutex($item);
		$item = getNextItem();
	}

	{
		# mark this thread as completed (ie tstate = 0)
		# don't start any more threads cos everything completed already
		lock %tstate;
		$tstate{$viewtag} = 0;
		lock $start_another_thread;
		$start_another_thread = 0;
	}
	clearMutex($viewtag);
	return $return;
}

sub getNextItem() {
	foreach(@processTheseItems) {
		chomp;
		my $resource = sanitizeString($_);
		next if $processed{$resource};
		{
			lock %processed;
			$processed{$resource} = 1;
		}
		if (!getMutex($resource)) {
			next;
		}
		return $resource;
	}
	return 0;
}

sub getMutex() {
	my ($resource) = @_;
	return 0 if !$resource;
	$resource = sanitizeString($resource);
	unlink "$tmpdir/$resource.$appname.lock" if !isValidMutex($resource);
	if (sysopen(LOCKFILE, "$tmpdir/$resource.$appname.lock", O_WRONLY | O_EXCL | O_CREAT)) {
		# print "Locked $tmpdir/$resource.$appname.lock\n" if $debug;
		print LOCKFILE "$ppid\nlsh\n";
		close LOCKFILE;
		return 1;
	} else {
		print "Unable to get lock for $tmpdir/$resource.$appname.lock\n" if $debug;
		return 0;
	}
}

sub clearMutex() {
	my ($resource) = @_;
	$resource = sanitizeString($resource);
	return if !$resource;
	unlink "$tmpdir/$resource.$appname.lock";
	# print ("Removed mutex for $resource\n") if $debug;
}

sub removeOldMutex() {
	my ($resource) = @_;
	# print "is old? $resource\n";
	return if !$resource;

	my $age = (-M "$tmpdir/$resource.$appname.lock") * 24 * 60;
	my $size = -s "$tmpdir/$resource.$appname.lock";
	# print "mutex for '$resource' (size=$size age=$age)\n";
	
	# really old mutex - kill process and delete mutex
	if ($age > 15) {
		print "Removing (old? invalid?) mutex $tmpdir/$resource.$appname.lock that is $age min old\n";
		open(LOCKFILE, "< $tmpdir/$resource.$appname.lock");
		while (<LOCKFILE>) {
			print "=> kill $_\n";
			system("kill -s INT $_ 2>&1");
			# system("kill -s INT $_ 2>/dev/null");
		}
		close LOCKFILE;
		unlink "$tmpdir/$resource.$appname.lock";
		return;
	}
	
	# slightly old mutex or possibly invalid pid - check if valid process
	if ($age > 5 || $size < 1) {
		unlink "$tmpdir/$resource.$appname.lock" if !isValidMutex($resource);
		return;
	}
}

sub isValidMutex() {
	my ($resource) = @_;
	my $pid='?';
	my $isValid = 0;
	open(LOCKFILE, "< $tmpdir/$resource.$appname.lock");
	while (<LOCKFILE>) {
		chomp;
		$pid = $_;
		my $pargs = `/bin/ps eww -p $pid 2>/dev/null`;
		if ($pargs =~ /$appname/s) {
			$isValid = 1;
			return 1;
		} else {
			print "pid $pid for $resource is invalid because file=$tmpdir/$resource.$appname.lock pid=$pid pargs = '$pargs'\n" if $debug;
		}
	}
	close LOCKFILE;
	return 0;
}

sub clearAllMutexes() {
	print "Clearing all mutexes in $tmpdir\n" if $debug;
	opendir(WSDIR, $tmpdir);
	my @locks = readdir(WSDIR);
	closedir WSDIR;
	foreach(@locks) {
		chomp;
		if (/\.$appname.lock$/) {
			unlink "$tmpdir/$_";
		}
	}
}

sub sanitizeString() {
	my ($r) = @_;
	$r =~ s/[^\w]/_/g;
	$r =~ s/\_vobs\_//g;
	return $r;
}

sub getVobList() {
	my @return;
	if ($vobs) {
		@return = split(/\s*,\s*/, $vobs);
	} else {
		do {
			my $cmd = "$cleartool lsvob -s";
			@return = `$cmd`;
			sleep 5 if !@return;
		} while (!@return);
	}
	return sort @return;
}

sub cachedLsVob() {
	my $cache = "$tmpdir/lsvob.cache";
	my $cacheAge = -M $cache; 
	$cacheAge = int(0.5 + $cacheAge * 24 * 60);
	my @return;
	my $refresh;
	
	if ($cacheAge > 360) {
		$refresh = 1;
	}
	
	if (!-e $cache || $refresh) {
		system("$cleartool lsvob > $cache");
	}
	
	open(CACHE, "< $cache");
	@return = <CACHE>;
	close CACHE;

	return sort @return;
}

sub lastVobUpdateTime() {
	my ($vob) = @_;
	my @lsvob = cachedLsVob();
	my @dbFiles = (
		"vob_db.k01",
		"vista.taf",
		"vob_db.k02",
		"vista.tcf",
		"vista.tjf",
		"vob_db.d01",
		"vob_db.str_file",
		"vob_db.k03",
		"vob_db.k04",
		"vob_db.d02",
		"vob_db.d03",
	);
	my $shortVobtag = $vob;
	$shortVobtag =~ s/[\\\/]vobs[\\\/]//g;
	my $vbs;
	foreach(@lsvob) {
		chomp;
		if (/[\\\/]$shortVobtag\s+(\S+$shortVobtag.vbs)/) {
			$vbs = $1;
		}
	}

	if (!-r $vbs) {
		return 0;
	}

	my $ret = 0;
	foreach (@dbFiles) {
		my $dbfile = "$vbs/db/$_";
		my ($dev,$ino,$mode,$nlink,$uid,$gid,$rdev,$size,$atime,$mtime,$ctime,$blksize,$blocks) = stat($dbfile);
		$ret = $mtime > $ret ? $mtime : $ret;
	}

	return $ret;
}

# sub trimFile() {
	# my ($filename,$lines) = @_;
	# return if !-r $filename;
	# my $tempFile = $filename . ".temp";
	# unlink $tempFile;
	# system("tail -$lines $filename > $tempFile");
	# unlink $filename;
	# rename $tempFile, $filename;
# }

sub logit {
	my ($s) = @_;
	chomp $s;
	$s =~ s/\s*$//g;
	return if !$s;
	lock $logoutput;
	$logoutput .= "$s\n";
}

# http://stackoverflow.com/questions/6955191/how-do-i-check-if-a-perl-script-is-running-in-a-terminal
sub isatty() { no autodie; my $isatty = open(my $tty, '+<', '/dev/tty'); return $isatty; }