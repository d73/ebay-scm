use DBI;
use strict;
use Fcntl;
# use Time::HiRes qw(usleep);
use threads;
use threads::shared;
use Getopt::Long;
use LWP::Simple;
use POSIX;
# use URI::Escape;

# paths and stuff
my $cleartool	= '/usr/atria/bin/cleartool';
my $rootDir	= '/pools03/scripts/lsh';
my $curl	= '/usr/bin/curl';
my $tmpdir	= "$rootDir/tmp";
my $viewstore	= '/ebay/viewstore';

# config params
my $maxThreads	= 5;
my $maxRecordAge = 86400 * 730; # ie 2 years in seconds
my $t			= time();
my $ppid		= $$;

# db config and prep work
my $dbhost		= "localhost";
my $dbuser		= "readwrite";
my $dbpass		= "readwrite";
my $dbname		= "defaultdb";
my $dbh;

my $i = 6;
while(!$dbh && $i) {
	$dbh= DBI->connect(
		"DBI:mysql:database=$dbname;host=$dbhost",
		"$dbuser", "$dbpass",
		{'RaiseError' => 0, PrintError => 0}
	);
	$i--;
	sleep 5 if !$dbh;
}
if (!$dbh) {
	# print "ERROR: Unable to get DB handle, exiting\n";
	exit 1;
}

my $insert = $dbh->prepare(q{INSERT INTO checkins (changeset_branch, comment, timestamp, user, changeset_number, attributes, op, type, object, dbid, bugid, codereviewid, vob, branch, path, filename, version) VALUES (?, ?, ?, ? ,? ,? ,? ,? ,? ,? ,? ,? ,? ,? ,? ,? ,?)}) or die $dbh->errstr;

# other global vars
my $updated = 0;
my $reset;
my $debug;
my $vobs;
my $rollback;
my $hostname = `hostname`; chomp $hostname;
$hostname =~ s/\.corp\.ebay.com//;

GetOptions(
	"reset"		=> \$reset,
	"debug"		=> \$debug,
	"vobs=s"	=> \$vobs,
	"rollback=s"=> \$rollback,
);

if (!getMutex('lsh_parallel')) {
	print "WARNING: Another lsh process is running - exit\n" if $debug;
	$dbh->disconnect();
	exit 1;
}

# cleanupOldDBRecords();

# -----------------------------------------------------------------------------
#
#		Start multithreading code
#
# -----------------------------------------------------------------------------

my %tstate :shared;
# my %dbTimestamp :shared;
my %processed :shared;
my @processTheseItems = getVobList();
system("cleartool mount -a >/dev/null 2>/dev/null");
clearAllMutexes() if $reset;

my $threadCounter = 1;
my $threads = $maxThreads;
while ($threadCounter <= $threads) {
	my $viewtag = $hostname . "_lsh_" . $threadCounter;
	$threadCounter++;
	if (getMutex($viewtag)) {
		if (!-r "/view/$viewtag") {
			system("cleartool mkview -tag $viewtag -host $hostname.corp.ebay.com -hpath $viewstore/" . $viewtag . ".vws -gpath $viewstore/" . $viewtag . ".vws $viewstore/" . $viewtag . ".vws");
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

print "INFO: Joining threads\n" if $debug;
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

@processTheseItems = getVobList();
my $vobsUpdated;
foreach(sort @processTheseItems) {
	my $item = $_;
	chomp $item;
	$item = sanitizeString($item);
	my $ts = 0;
	open(TS, "< $tmpdir/$item.timestamp");
	$ts = <TS>;
	close TS;
	# print "ts $item = $ts\n" if $debug;
	if (-s "$tmpdir/$item.log") {
		if ($ts) {
			processLogFile("$tmpdir/$item.log", $ts) if $ts;
		} else {
			print "ERROR: \$ts is empty even though $item had content\n";
		}
		$vobsUpdated .= "$item ";
	} else {
		unlink "$tmpdir/$item.log";
	}
}

# Track how long it takes to run this thing
clearMutex('lsh_parallel');
$t = sprintf("%3d", (time() - $t));
$updated = sprintf("%4d", $updated);
if ($t > 2) {
	print "INFO: Writing logs\n" if $debug;
	my $s = localtime() . "\t$maxThreads threads\t$updated updates\t$t sec";
	$s .= "\tvobs = $vobsUpdated" if $vobsUpdated;
	open (FILE, ">> $rootDir/lsh_parallel.log");
	print FILE $s . "\n";
	close FILE;
}

$dbh->disconnect();
trimFile("$rootDir/lsh_parallel.log", 20000);
print "OK: lsh process completed normally\n" if $debug;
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
		unlink "$tmpdir/$item.log";
		if (-r "/view/$viewtag/vobs/$item") {
			# do something - the main worker stuff
			{
				lock %processed;
				lock %tstate;
				$tstate{$viewtag} = $item;
				$processed{$item} = 1;
			}

			# if there is a -rollback param, use that to determine the timestamp
			# if not, get the last time lsh was run for this vob, or assume 24 hours ago
			my $lshT;
			if ($rollback) {
				$lshT = time() - $rollback;
				print "DEBUG: Using timestamp from -rollback = $lshT\n" if $debug;
			} elsif (-r "$tmpdir/$item.time") {
				open(LSH, "< $tmpdir/$item.time");
				$lshT = <LSH>;
				close LSH;
				$lshT = $lshT - 10;
				print "DEBUG: Using timestamp from $tmpdir/$item.time = $lshT\n" if $debug;
			} else {
				my $get = get("http://crp-scmtools-03.corp.ebay.com/db/?OP=lsh_parallel&VOB=$item");
				if ($get =~ /\"xxx\"\:\s+\"(\d{4})(\d{2})(\d{2})\.(\d{2})(\d{2})(\d{2})\"/s) {
					my $mon  = $2 - 1;
					my $year = $1 - 1900;
					$lshT = mktime($6, $5, $4, $3, $mon, $year, 0, 0);
					print "DEBUG: Using timestamp from db $1$2$3.$4$5$6 = $lshT\n" if $debug;
				} else {
					$lshT = time() - 86400;
					print "DEBUG: Using timestamp from 24 hours ago = $lshT\n" if $debug;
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
					my $c = "$cleartool lsh -nco -all -since $lastLSHcctime -fmt \"%Nd op(%e) user(%u) type(%m) object(%Xn) dbid(%Dn) attr(%Na) comment(%c)\\n\\n\" /view/$viewtag/vobs/$item >$tmpdir/$item.tmp 2>/dev/null";
					print "  $c\n" if $debug;
					system($c);
					if (-s "$tmpdir/$item.tmp" > 10) {
						open(LSH, "> $tmpdir/$item.time");
						print LSH $t;
						close LSH;
					}
					
					rename "$tmpdir/$item.tmp", "$tmpdir/$item.log";
					open (TS, "> $tmpdir/$item.timestamp");
					print TS "$lastLSHtimestamp";
					close TS;
				}
			} else {
				print "DEBUG: $item has not been updated recently since " . localtime($vobUpdateTime) . "\n" if $debug;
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
	if (sysopen(LOCKFILE, "$tmpdir/$resource.lshlock", O_WRONLY | O_EXCL | O_CREAT)) {
		print "DEBUG: Locked $tmpdir/$resource.lshlock\n" if $debug;
		print LOCKFILE "$ppid\n";
		close LOCKFILE;
		return 1;
	} else {
		print "DEBUG: Unable to get lock for $tmpdir/$resource.lshlock\n" if $debug;
		removeOldMutex($resource);
		return 0;
	}
}

sub clearMutex() {
	my ($resource) = @_;
	$resource = sanitizeString($resource);
	return if !$resource;
	unlink "$tmpdir/$resource.lshlock";
	print ("Removed mutex for $resource\n") if $debug;
}

sub removeOldMutex() {
	my ($resource) = @_;
	# print "is old? $resource\n";
	return if !$resource;

	my $age = (-M "$tmpdir/$resource.lshlock") * 24 * 60;
	my $size = -s "$tmpdir/$resource.lshlock";
	# print "mutex for '$resource' (size=$size age=$age mincat )\n";
	
	# really old mutex - kill process and delete mutex
	if ($age > 15) {
		open(LOCKFILE, "< $tmpdir/$resource.lshlock");
		while (<LOCKFILE>) {
			chomp;
			system("kill $_ 2>/dev/null");
		}
		close LOCKFILE;
		unlink "$tmpdir/$resource.lshlock";
		return;
	}
	
	# slightly old mutex or possibly invalid pid - check if valid process
	if ($age > 5 || $size < 1) {
		my $isValid = 0;
		open(LOCKFILE, "< $tmpdir/$resource.lshlock");
		while (<LOCKFILE>) {
			chomp;
			my $pargs = `/bin/ps eww -p $_ 2>/dev/null`;
			if ($pargs =~ /lsh_parallel/) {
				# print "$resource mutex is valid\n";
				$isValid = 1;
			}
		}
		close LOCKFILE;
		if (!$isValid) {
			# print "Invalid mutex for '$resource' was deleted\n";
			unlink "$tmpdir/$resource.lshlock";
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
		if (/\.lshlock$/) {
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

sub processLogFile() {
	my ($f, $ts) = @_;
	my $return;

	if (!-r $f) {
		print "DEBUG: Skipping $f\n" if $debug;
	}

	my $maxTS;
	{
		my ($sec,$min,$hour,$mday,$mon,$year,$wday,$yday,$isdst) = localtime(time()-5);
		$year += 1900;
		$mon = sprintf("%02d", ++$mon);
		$mday = sprintf("%02d", $mday);
		$hour = sprintf("%02d", $hour);
		$min = sprintf("%02d", $min);
		$sec = sprintf("%02d", $sec);
		$maxTS = "$year$mon$mday.$hour$min$sec";
		# print localtime() . " - set t=$maxTS for $f\n" if $f =~ /TeamSCM/;
	}

	open (FILE, "< $f");
	local $/ = ")\n\n";
	while (<FILE>) {
		my $line = $_;
		# print $_;
		chomp $line;
		next if !$line;
		my $original_line = $line;


		# to prevent dupes, we don't log the latest timestamp
		# and then later, we don't log anything that equals the prev timestamp
		if ($line =~ /(\d+\.\d+)/) {
			my $lineTS = $1;
			if ($lineTS > $maxTS) {
				$maxTS = $lineTS;
				# print "reset t=$maxTS for $f\n" if $f =~ /TeamSCM/;
			}
			if ($maxTS <= $lineTS) {
				# print "Skipping $line because $lineTS => $maxTS\n" if $f =~ /TeamSCM/;
				next;
			} else {
				# print "OK $line\n" if $f =~ /TeamSCM/;
			}
		}

		$line =~ s/object\(\/view\/.*?\/vobs\//object\(\/vobs\//;
		$line =~ /(.*) comment\((.*)/s;
		my $l = $1;
		my $c = $2;
		$c =~ s/\s+$//; # strip off trailing whitespace
		$c =~ s/\r//gs; # remove windows style newlines
		$c =~ s/\n/\\n/gs; # convert newline to a literal \ + literal n
	
		# print "L=$l and C=$c\n";
		if ($l) {
			$return .= "$l comment($c)\n";
			# logSQL("$l comment($c)", $ts);
			logSQL_DBI("$l comment($c)", $ts);
		} else {
			print "ERROR: File $f:\nORIGINAL: $original_line\nMODIFIED: $line\n";
		}
		
	}
	close FILE;
}

sub logSQL_DBI() {
	# xxx filename for other ops eg create branch, create file el etc
	my ($string, $ts) = @_;
	my ($changeset_branch, $comment, $timestamp, $user, $changeset_number, $attributes, $op, $type, $object, $dbid, $bugid, $codereviewid, $vob, $branch, $path, $filename, $version);
	if ($string =~ /^(\d+\.\d+) op\((.*)\) user\((.*)\) type\((.*)\) object\((.*)\) dbid\((.*)\) attr\((.*)\) comment\((.*)\)/) {
		$timestamp = $1;
		if ($ts - $timestamp >= 0) {
			print "DEBUG: Skipping $ts vs $timestamp -- $string\n" if $debug;
			return;
		}
		
		$op = $2;
		$user = $3;
		$type = $4;
		$object = $5;
		$dbid = $6;
		$attributes = $7;
		$comment = $8;

		my $version;
		my $branch;
		my $vob;
		if ($op =~ /create.*version/) {
			if ($object =~ /\/vobs\/(\S+?)\/.*\/(\S+)\/(\d+)$/) {
				$vob = $1;
				$branch = $2;
				$version = $3;
				# print "Obj = $object Branch = $branch Version = $version\n";
			} elsif ($op eq "create versioned object base") {
				$object =~ /vob\:(.*)/;
				$vob = $1;
			} else {
				print "ERROR: Parse object fail : op=$op obj=$object\n";
			}
		} elsif ($op eq "create branch") {
			if ($object =~ /\/vobs\/(\S+?)\/.*\/(\S+)$/) {
				$vob = $1;
				$branch = $2;
			}
		} else {
			# no-op
		}

		# try to deduce path from the object
		if ($object=~ /^\/vobs/) {
			$path = $object;
		} elsif ($object =~ /hlink\:\S+\@\d+\@(.*)/) {
			$path = $1;
		} elsif ($object =~ /vob\:(.*)/) {
			$path = $1;
		}
		$path =~ s/\/.\@\@//g;			# remove /.@@
		$path =~ s/\@//g;			# remove @
		$path =~ s/\/vobs\//\//g;		# /vobs/ -> /
		$path =~ s/CHECKEDOUT\.(\d+)/$1/g;	# /main/.../CHECKEDOUT.X -> /
		$path =~ s/\/main\/?.*?\/\d+\//\//g;	# /main/.../X -> /
		$path =~ s/\/main\/?.*?\/\d+$//g;	# remove trailing /main/.../X
		$path =~ s/\/main\/?.*//;		# remove train /main/branchname
		
		# try to deduce filename from the path
		if ($path) {
			$filename = $path;
			$filename =~ s/\/main\/.*//;
			$filename =~ s/.*\///g;
		}

		if ($object =~ /\/vobs\/(\S+)$/) {
			$vob = $1;
			# print "vob1 = $vob\n" if $vob =~ /TeamSCM/;
		}
		$vob =~ s/[\\\/].*//;
		# print "vobX = $vob\n" if $vob =~ /TeamSCM/;

		# get changeset and bug data before escaping $comment
		# print out changeset data
		if ($comment =~ /ChangeSet No: (\d+)/) {
			$changeset_number=$1;
		}
		if ($comment =~ /ChangeSet Branch: (\w+)/) {
			$changeset_branch=$1;
		}
		# print out Jira bug id
		if ($comment =~ /Bug Id: ([\w\_\-\#]+)/) {
			$bugid=$1;
		}
		
		# get code review id before escaping $attr
		if ($attributes =~ /SHA1\=\S+\&REVIEW\=(\d+)/) {
			$codereviewid=$1;
		}
		
		# do it!
		# print "Writing ($changeset_branch,$comment,$timestamp,$user,$changeset_number,$attributes,$op,$type,$object,$dbid,$bugid,$codereviewid,$vob,$branch,$path,$version)\n";
		# $insert->execute($changeset_branch, $comment, $timestamp, $user, $changeset_number, $attributes, $op, $type, $object, $dbid, $bugid, $codereviewid, $vob, $branch, $path, $version) or die $dbh->errstr;
		$insert->execute($changeset_branch, $comment, $timestamp, $user, $changeset_number, $attributes, $op, $type, $object, $dbid, $bugid, $codereviewid, $vob, $branch, $path, $filename, $version) or die $dbh->errstr;
		$updated++;
	} else {
		print "ERROR: Unable to parse string: $string\n";
	}
}


sub trimFile() {
	my ($filename,$lines) = @_;
	return if !-r $filename;
	my $tempFile = $filename . ".temp";
	unlink $tempFile;
	system("tail -$lines $filename > $tempFile");
	unlink $filename;
	rename $tempFile, $filename;
}


# delete stuff older than Z days
sub cleanupOldDBRecords() {
	my ($sec,$min,$hour,$mday,$mon,$year,$wday,$yday,$isdst) = localtime(time() - $maxRecordAge);
	
	return 0 if ($hour || $min);
	
	$year += 1900;
	$mon = sprintf("%02d", ++$mon);
	$mday = sprintf("%02d", $mday);
	$hour = "00";
	$min = "00";
	$sec = "00";
	
	my $data = "OP=sql&SQL=delete+from+checkins+where+timestamp+%3C+$year$mon$mday";
	my $c = "$curl -s -G -d \"$data\" http://crp-scmtools-03.corp.ebay.com/db/index.php 2>&1"; 
	# print localtime() . " - Running $c\n";
	# print `$c`;
	my $delete = `$c`;
	chomp $delete;
	open (FILE, ">> $rootDir/lsh_parallel.log");
	print FILE "Cleaning up records since $year$mon$mday\n$delete\n";
	close FILE;
	
	return $delete;
}
