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
my $rootDir		= '/pools03/html/cc2git';
my $tmpdir		= "$rootDir/tmp";
my $lsh_fmt		= "%Nd|%e|%On|%Xn";

# config params
my $maxThreads	= 5;
my $ppid		= $$;
my $t			= time();

# other global vars
my $reset;
my $debug;
my $vobs;
my $rollback = 5;
my $hostname = `hostname`; chomp $hostname;
$hostname =~ s/\.corp\.ebay.com//;

GetOptions(
	"reset"		=> \$reset,
	"debug"		=> \$debug,
	"vobs=s"	=> \$vobs,
	"rollback=s" => \$rollback,
);

clearAllMutexes() if $reset;
if (!getMutex($appname)) {
	print "Another lsh process is running - exit\n" if $debug;
	exit 0;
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
while ($threadCounter <= $threads) {
	my $viewtag = $hostname . "_" . $appname . "_" . $threadCounter;
	$threadCounter++;
	if (getMutex($viewtag)) {
		if (!-r "/view/$viewtag") {
			system("cleartool mkview -tag $viewtag -host $hostname.corp.ebay.com -hpath $tmpdir/" . $viewtag . ".vws -gpath $tmpdir/" . $viewtag . ".vws $tmpdir/" . $viewtag . ".vws");
			system("cleartool startview $viewtag");
		}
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
	print $state if $debug;
	sleep $is_running if $is_running;
}

print "Joining threads\n" if $debug;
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

chdir($tmpdir);
system("sort *tmp -o $t.txt 2>/dev/null");
system("rm -f *tmp");

# Track how long it takes to run this thing
clearMutex($appname);
$t = sprintf("%3d", (time() - $t));
if ($t > 2) {
	print "Writing logs\n" if $debug;
	my $s = localtime() . "\t$maxThreads threads\t$t sec";
	open (FILE, ">> $rootDir/$appname.lsh.log");
	print FILE $s . "\n";
	close FILE;
}

exit 0;



# -----------------------------------------------------------------------------
#
# 		SUBROUTINES
#
# -----------------------------------------------------------------------------

sub processItems() {
	my ($viewtag) = @_;
	my $t1 = time();
	my $p = 0;
	my $v = 0;
	my $item = getNextItem();
	$item = sanitizeString($item);
	chomp $item;
	while ($item) {
		unlink "$tmpdir/$item.tmp";
		if (-r "/view/$viewtag/vobs/$item") {
			# do something - the main worker stuff
			{
				lock %processed;
				lock %tstate;
				$tstate{$viewtag} = $item;
				$processed{$item} = 1;
			}

			# get the last time lsh was run for this vob, or assume 24 hours ago
			my $lshT;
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
					my $c = "$cleartool lsh -nco -all -since $lastLSHcctime -fmt \"$lsh_fmt|$item\\n\" /view/$viewtag/vobs/$item >$tmpdir/$item.tmp 2>/dev/null";
					print "  $c\n" if $debug;
					system($c);
					
					open(LSH, "> $tmpdir/$item.time");
					print LSH $t;
					close LSH;
				}
			} else {
				print "$item has not been updated recently since " . localtime($vobUpdateTime) . "\n" if $debug;
			}
		} else {
			lock %processed;
			$processed{$item} = 1;
		}
		clearMutex($item);
		$item = getNextItem();
	}

	{
		# mark this thread as completed (ie tstate = 0)
		lock %tstate;
		$tstate{$viewtag} = 0;
	}
	clearMutex($viewtag);
	# my $t2 = time();
	# my $t3 = $t2 - $t1;
	# print "$viewtag = $t1 -- $t2 == $t3 sec\t$p lines\t$v vobs\n";
	
	return;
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
	return if !$resource;
	$resource = sanitizeString($resource);
	if (sysopen(LOCKFILE, "$tmpdir/$resource.$appname.lock", O_WRONLY | O_EXCL | O_CREAT)) {
		print "Locked $tmpdir/$resource.$appname.lock\n" if $debug;
	} else {
		print "Unable to get lock for $tmpdir/$resource.$appname.lock\n" if $debug;
		removeOldMutex($resource);
		return 0;
	}
	print LOCKFILE "$ppid\n";
	close LOCKFILE;
	return 1;
}

sub clearMutex() {
	my ($resource) = @_;
	$resource = sanitizeString($resource);
	return if !$resource;
	unlink "$tmpdir/$resource.$appname.lock";
	print ("Removed mutex for $resource\n") if $debug;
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
		open(LOCKFILE, "< $tmpdir/$resource.$appname.lock");
		while (<LOCKFILE>) {
			chomp;
			system("kill $_ 2>/dev/null");
		}
		close LOCKFILE;
		unlink "$tmpdir/$resource.$appname.lock";
		return;
	}
	
	# slightly old mutex or possibly invalid pid - check if valid process
	if ($age > 5 || $size < 1) {
		my $isValid = 0;
		open(LOCKFILE, "< $tmpdir/$resource.$appname.lock");
		while (<LOCKFILE>) {
			chomp;
			my $pargs = `/bin/ps eww -p $_ 2>/dev/null`;
			if ($pargs =~ /$appname/) {
				# print "$resource mutex is valid\n";
				$isValid = 1;
			}
		}
		close LOCKFILE;
		if (!$isValid) {
			# print "Invalid mutex for '$resource' was deleted\n";
			unlink "$tmpdir/$resource.$appname.lock";
		}
		return;
	}
}

sub clearAllMutexes() {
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
