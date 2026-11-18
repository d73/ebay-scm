my $version = 20100418.1900;

use strict;
use Getopt::Long;
use Fcntl;
use Fcntl qw(:flock);
use POSIX qw(setsid);
use threads;
use threads::shared;
use LWP::Simple;

$| = 1;

# =============================================================================
#
# GLOBALS AND PREDEFINES
#
# =============================================================================

my $synctill_base_filename = 'ice_synctill.txt';
my %synctill_locations = (
	'SANBUILDS'	=> 'qacase10.vip.qa.ebay.com:/clearcase/qacase10/vobstore01/' . $synctill_base_filename,
	'PHX'		=> 'qacase20.vip.qa.ebay.com:/clearcase/qacase20/vobstore01/' . $synctill_base_filename,
);

# ssh login user, and ssh options
my $user				= "ccadmin";
my $sshOptions			= "-o LogLevel=FATAL -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null";
my $sshQueueWarningTime	= 60; # if it takes >60 sec to queue for a remote SSH, pop a warning

# path to various tools
my $multitool	= "/usr/atria/bin/multitool";
my $cleartool	= "/usr/atria/bin/cleartool";
my $ssh		= "/usr/bin/ssh";
my $scp		= "/usr/bin/scp";

# how many epoch numbers off can a vob be? If it is too high, don't sync it,
# let it go out of sync (it's already screwed anyway) and then let the
# checksync job catch it and manually sync it
# set to 0 to disable
my $maxDiffVal = 0;

# how old can the lsvob and lsreplica caches be before they are rewritten?
# age is in minutes
my $maxCacheAge = 360;

# if $daemon is enabled, sync.pl will not exit after syncing
# instead, it will sleep for $daemon seconds, and then re-poll all the vobs for syncs
# in that way, we can sync more frequently than once every minute (which is cron's limitation)
my $maxThreadID = 5000;

# =============================================================================
#
# INITIALIZE VARS
# These are just general global vars that need to be used later
#
# =============================================================================

my $localHostname = `hostname`;
chomp $localHostname;

# thread-shared timing and statistics variables
my $countPacketSize :shared = 0;
my $countRefresh	:shared;
my $countSSH		:shared;
my $countCCOps		:shared;
my $messages		:shared;
my %sshLock			:shared;
my %activeThreads	:shared;

# misc global variables
my %synctill;
my @vobtags;
my $daemon;
my $vobtag;
my $currentTID;
my $stdoutNull;
my $stderrNull;
my $logdir;
my $iteration;
my $source	= "SANCORP"; # defaults to SANCORP
my $dest	= "SANBUILDS"; # defaults to SANBUILDS
my $debug	= 0; # defaults to no debugging
my $persist = 0;
my $fix		= 0;
my $syncRequester;

# read the command line used to spawn this process so that we can print out the variables later in the log
my $perl = $^X;
my $argv = join(' ', @ARGV);

# get options specified from the command line
GetOptions(
	"debug"		=> \$debug,
	"req=s"		=> \$syncRequester,
	"source=s"	=> \$source, # source replica eg -source SANCORP
	"dest=s"	=> \$dest, # destination replica eg -dest SANBUILDS
	"vob=s"		=> \$vobtag, # which vobs to sync eg -vob /vobs/v3core,/vobs/v3dal
	"fix"		=> \$fix, # actually sync the vob instead of just report the problem
	"persist"	=> \$persist, # enable this when the vob is very out of sync. This prevents checksync from killing long-lived sync processes
	"daemon=s"	=> \$daemon, # enable daemon mode, sync.pl doesn't exit, it just keeps polling for changes every $daemon seconds
	);


# daemon mode should only be enabled for SANCORP syncs
$daemon = 0 if $source ne "SANCORP";

# if $debug, then don't pipe error to null
$stderrNull = "2>&1";
if ($debug) {
	$stdoutNull = "";
} else {
	$stdoutNull = "> /dev/null";
}

# assume log dir is based off the directory where this script lives
$0 =~ /(.*)[\\\/]\S+\.pl/;
$logdir = $1 ? $1 : ".";
$logdir = "$logdir/$dest";

# validate that all required dirs exist, else create them
validateDirectory("$logdir");
validateDirectory("$logdir/LOCKS");
validateDirectory("$logdir/CACHE");
validateDirectory("$logdir/SYNCTILL");
my $pidFile = "$logdir/pid";

# daemon mode starts here
&daemonize if ($daemon);


# =============================================================================
#
# DO REAL WORK
#
# =============================================================================

do {
	dprint("Start $source -> $dest");

	# reset timing and statistics
	{
		lock $countPacketSize;
		$countPacketSize = 0;
		lock $countSSH;
		$countSSH = 0;
		lock $countCCOps;
		$countCCOps = 0;
		lock $countRefresh;
		$countRefresh = 0;
		lock $messages;
		$messages = "";
	}

	my $timeStart = time();
	my $timeTotal;

	# determine which vobs to sync
	if ($vobtag) {
		@vobtags = split(/[,;]/,$vobtag);
	} else {
		@vobtags = cachedLsVob_S();
	}

	if (!@vobtags) {
		{
			lock $messages;
			$messages .= "ERROR_No_Vobtags_Found ";
		}
	} else {
		foreach (@vobtags) {
			chomp;
			next if /ebayv3core/;
			
			# make sure that the vobtag is in the form of /vobs/xxx
			my $loopVobtag = $_;
			if ($loopVobtag !~ /\/vobs\//) {
				$loopVobtag = "/vobs/$loopVobtag";
			}
			dprint("Processing $loopVobtag");
			
			if (!$iteration) {
				my $timeDiff = time() - checkSyncTime($loopVobtag, $dest);
				if ($timeDiff > 12000000000 && $timeDiff < 604800) {
					print "WARNING: $loopVobtag not synced for $timeDiff sec\n";
				} else {
					if (!isVobUpdated($loopVobtag)) {
						dprint("$loopVobtag has not been updated");
						recordSyncTime($loopVobtag, time());
						next;
					} else {
						dprint("$loopVobtag has been updated");
					}
				}
			}

			# for this vob, where are we syncing to?
			my @dests;
			if ($dest) {
				@dests = split(/[,;]/,$dest);
			} else {
				@dests = cachedLsReplica($loopVobtag);
			}
			
			if (!@dests) {
				print "WARNING: Unable to get sync destination sites for $loopVobtag\n";
				next;
			}
			
			# sync current vob to every destination specified
			foreach (@dests) {
				chomp;
				# if there is no destination host => no sync required
				my $dest = $_;
				my $destHost;
				my $sourceHost;
				$destHost = cachedReplicaHostname($dest, $loopVobtag);
				$sourceHost = cachedReplicaHostname($source, $loopVobtag);
				if ($destHost && $sourceHost) {
					dprint("$loopVobtag : $source\@$sourceHost -> $dest\@$destHost");
					if ($source ne $dest) {
						if (!vobBeingSynced($loopVobtag, $dest)) {
							threads->create("sync", $loopVobtag, $source, $sourceHost, $dest, $destHost);
						}
					} else {
						print "WARNING: source == dest == $source ?!\n";
					}
				} else {
					# print "WARNING: Unable to get source/dest host for $loopVobtag s=$sourceHost d=$destHost\n";
				}
			}
		}

		# Waiting for child view processes to complete
		dprint("Waiting for child threads to complete");
		
		foreach(threads->list()) {
			$currentTID = $_->tid; # tid is an always incrementing integer. I am worried. See below...
			if ($daemon) {
				$_->detach();
				dprint("Detached " . $_->tid . "\n");
			} else {
				dprint("Joining " . $_->tid . "\n");
				$_->join();
				dprint("Joined " . $_->tid . "\n");
			}
		}
		dprint("Finished waiting, proceeding...");

		# I am worried that if thread id > MAXINT, it will crash
		# so take an arbitrarily large number and respawn if TID approaches that number
		if ($currentTID >= $maxThreadID) {
			print localtime() . " : Current thread id=$currentTID > $maxThreadID --> Restarting daemon\n";
			unlink $pidFile;
		}
	}

	my $localSyncFile = "$logdir/SYNCTILL/$synctill_base_filename";
	
	my $remoteSyncFile = $synctill_locations{$dest};
	if ($remoteSyncFile =~ /(\S+)\:(\S+)\/$synctill_base_filename/) {
		my $remoteSyncServer = $1;
		my $remoteSyncDir = $2;

		# copy the synctill file to QA
		dprint("Creating synctill file $remoteSyncFile");
		# print "File = $remoteSyncFile server = $remoteSyncServer dir = $remoteSyncDir\n";

		my @v = cachedLsVob_S();
		foreach(@v) {
			chomp;
			my $shortVobtag = $_;
			$shortVobtag =~ s/[\\\/]vobs[\\\/]//g;
			my $c = checkSyncTime($_, $dest);
			$synctill{$shortVobtag} = $c if $c;
		}

		# print out synctill chart for ICE
		# then copy it over to QA via SCP
		open (FILE1, "> $localSyncFile");
		foreach(sort keys(%synctill)) {
			print FILE1 "$_ = " . $synctill{$_} . "\n";
		}
		close FILE1;
		my $cmd = "$scp -q $sshOptions $localSyncFile $remoteSyncServer:$remoteSyncDir";
		dprint($cmd);
		system($cmd);
	} else {
		print "ERROR: Unable to figure out qa server and dir from $remoteSyncFile\n";
	}
	
	# print out final stats
	$timeTotal = time() - $timeStart;

	my $numberActiveThreads = 0;
	foreach(keys %activeThreads) {
		$numberActiveThreads += $activeThreads{$_};
	}

	my $summaryLine = "    " . localtime() . " : Time taken = $timeTotal seconds, threads = $numberActiveThreads";
	$summaryLine .= ", messages => $messages" if $messages;
	$summaryLine .= "\n";
	print $summaryLine;
	if ($debug) {
		print localtime() . "\n";
		print "Packets = $countPacketSize kB\n";
		print "SSH Ops = $countSSH\n";
		print "CC Ops  = $countCCOps\n";
		print "Refreshed $countRefresh cache files\n";
		print "Messages: $messages\n" if $messages;
	}

	dprint("Completed");
	
	if ($daemon) {
		close STDERR;
		close STDOUT;
		open STDOUT, ">> $logdir/syncd.log";
		open STDERR, ">> $logdir/syncd.log";

		my $sleep = $daemon;
		$sleep -= $timeTotal;
		if ($sleep < 5) {
			$sleep = 5;
		}
		dprint("Sleeping $sleep seconds");
		sleep $sleep;
	}

	my $r = lc("/clearcase/multisite/sync/$source-$dest/script");
	get("http://crpview02.corp.ebay.com/scmstatus/index.pl?action=update&resource=$r");
	
	# after the first run, we disable forced syncing
	$iteration++;
} while (isValidDaemon());

if (!-r $pidFile) {
	print localtime() . " : PID file ($pidFile) was deleted. Stopping daemon after $iteration iterations.\n";
	undaemonize();
	print localtime() . " : Successfully shut down pid $$\n\n";
	trimFile("$logdir/syncd.log", 100000);
	close STDERR;
	close STDOUT;
	exit 0;
}

# print localtime() . " : ERROR: If you get here, you either have some sort of logic error in your script (daemon=$daemon) or you ran the syncd script manually  :-) \n";
exit 1;

# =============================================================================
#
# subroutines
#
# =============================================================================

sub isValidDaemon() {
	return 0 if !$daemon;
	if (-r $pidFile) {
		my $ret = 0;
		open (PID, "< $pidFile");
		while(<PID>) {
			chomp;
			if (/^(\d+)/) {
				my $pid = $1;
				if ($pid == $$) {
					$ret = 1;
				}
			}
		}
		close PID;
		return $ret;
	} else {
		return 0;
	}
}

sub daemonize() {
	# simple error checking before we daemonize this process
	if (-f $pidFile) {
		my $pidContents;
		open (PID, "< $pidFile");
		while(<PID>) {
			chomp;
			s/\#.*//;
			next if !$_;
			$pidContents .= "$_";
		}
		close PID;
		
		my $attemptRestart = 0;
		if ($pidContents =~ /^(\d+)/) {
			my $pid = $1;
			my $procDetails = `ps -p $pid -o pid,user,stime,args`;
			if ($procDetails =~ /syncd/s) {
				dprint("WARNING: Another syncd process is already running\n$procDetails\nIf you feel this is an error, please kill the process (if applicable) and delete $pidFile");
			} else {
				print localtime() . " : ERROR: PID file $pidFile exists, but has an invalid PID $pid\n$pidContents\nAttempting to clean up pid file and restart daemon\n";
				$attemptRestart = 1;
			}
		} else {
			chomp $pidContents;
			print localtime() . " : ERROR: PID file $pidFile exists, but is in unknown/invalid format.\n$pidContents\nAttempting to clean up pid file and restart daemon\n";
			$attemptRestart = 1;
		}
		
		if ($attemptRestart) {
			dprint("Deleting $pidFile in order to attempt restart");
			unlink $pidFile;
		}
		exit 1;
	}

	defined(my $pid = fork) or die "ERROR: Unable to fork: $!";

	# exit the parent
	if ($pid) {
		exit 0;
	}

	my $s = setsid();
	if (!$s) {
		close DAEMON;
		print localtime() . " : ERROR: Unable to start new session - $!";
		exit 1;
	}
	
	if (!open(DAEMON, "> $pidFile")) {
		close DAEMON;
		print localtime() . " : ERROR: Unable to open $pidFile - $!";
		exit 1;
	}
	
	if (!flock(DAEMON, LOCK_EX|LOCK_NB)) {
		close DAEMON;
		print localtime() . " : ERROR: Unable to lock $pidFile - $!";
		exit 1;
	}
	
	# flush the caches
	flushCache();
	
	# redirect IO streams to log file since this is running in a headless mode
	open STDOUT, ">> $logdir/syncd.log";
	open STDERR, ">> $logdir/syncd.log";

	# write the PID file so that we know we are active
	print DAEMON "$$\n";
	print DAEMON "# this is the pid file for the syncd.pl daemon. Delete this file to restart the daemon automatically\n";
	print DAEMON "# the syncd daemon process is automatically restarted by the checksync.pl cron job\n";
	print DAEMON "# sync daemon logs are in $logdir/syncd.log\n";
	print DAEMON "# Command = $perl $0 $argv\n";

	# log something to the log files to say we have started
	print localtime() . " : Started pid $$\n";
	print "  Command = $perl $0 $argv\n";
	print "  Sync frequency = $daemon sec\n";
	print "  Max thread id = $maxThreadID\n";
}

sub undaemonize() {
	print localtime() . " : Waiting to shut down pid $$\n";
	# check that all active threads are terminated before we move on
	# this is important only when we are terminating the daemon
	my $remainingThreads;
	my $waitTime = 0;
	my $tWaitStart = time();
	my $maxWaitTime = 300; # at most, wait 5 minutes to terminate this daemon
	do {
		sleep 5 if $waitTime;
		$remainingThreads = "";
		foreach(keys %activeThreads) {
			$remainingThreads .= "$_ " if $activeThreads{$_};
		}
		if ($remainingThreads) {
			$waitTime = time() - $tWaitStart + 1;
			print localtime() . " : Waited $waitTime sec,  remaining threads = $remainingThreads\n";
		}
	} while ($remainingThreads && $waitTime <= $maxWaitTime);

	# was this a timeout?
	if ($waitTime >= $maxWaitTime) {
		print localtime() . " : WARNING: Timed out after waiting for vobs [ $remainingThreads] after $waitTime seconds. Killing daemon anyway...\n";
	}
	
	flock(DAEMON, LOCK_UN);
	close DAEMON;
	unlink $pidFile;
	$daemon = 0;
}


# return 1 if sync is OK
# return 0 if sync fails
sub sync() {
	my ($vobtag, $source, $sourceHost, $dest, $destHost) = @_;
	my $sourceVal;
	my $destVal = "";
	my $output;
	my $cmd;
	my $return;
	my $synctime = time();
	my $shortVobtag = $vobtag;
	$shortVobtag =~ s/[\\\/]vobs[\\\/]//g;

	dprint("$vobtag = TID " . threads->tid() . "\n");
	{
		lock %activeThreads;
		$activeThreads{$shortVobtag}++;
	}
	
	dprint("Checking $vobtag between $source (\@ $sourceHost) and $dest (\@ $destHost)");
	###############################################################################
	# GET OPLOGS FROM HOST
	###############################################################################
	
	$cmd = "$multitool lsepoch $source\@$vobtag $stderrNull | grep -v .deleted";
	if ($source eq "SANCORP") {
		dprint("CMD: $cmd");
		$output = `$cmd`;
		dprint("$output");
	} else {
		$output = ssh($sourceHost, $cmd);
	}
	dprint("\n");
	{
		lock $countCCOps;
		$countCCOps++;
	}
	$sourceVal = $1 if $output =~ /oid:\S+=(\d+)\s+\($source\)/;

	$cmd = "$multitool lsepoch $source\@$vobtag | grep -v .deleted";
	$output = ssh($destHost, $cmd);
	chomp $output;
	{
		lock $countCCOps;
		$countCCOps++;
	}
	if ($output =~ /oid:\S+=(\d+)\s+\($source\)/) {
		$destVal = $1 ;
		# print "OK SSH ($vobtag\@$destHost)\n";
	} else {
		print "SSH ERROR 1 ($vobtag\@$destHost) : $output (trying again)\n";
		
		# wait a while, try again
		sleep 3;
		$output = ssh($destHost, $cmd);
		chomp $output;
		{
			lock $countCCOps;
			$countCCOps++;
		}
		if ($output =~ /oid:\S+=(\d+)\s+\($source\)/) {
			$destVal = $1 ;
		} else {
			print "SSH ERROR 2 ($vobtag\@$destHost) : $output (fatal)\n";
		}
	}
	
	# If source and dest are 0 then move along
	if (!$sourceVal && !$destVal) {
		{
			lock %activeThreads;
			$activeThreads{$shortVobtag}--;
			lock $messages;
			$messages .= "$shortVobtag=ERROR_NoSourceOrDest ";
		}
		clearSyncLock($vobtag,$dest);
		return;
	}
	
	# If dest is blank (not zero) then there is an error
	if ($destVal eq "") {
		{
			lock %activeThreads;
			$activeThreads{$shortVobtag}--;
			lock $messages;
			$messages .= "$shortVobtag=ERROR_DestIsEmpty ";
		}
		clearSyncLock($vobtag,$dest);
		return;
	}

	###############################################################################
	# WRITE EPOCH NUMBER TO LOG FILE
	###############################################################################

	# validateDirectory("$logdir/$dest");
	my $shortVobtag = $vobtag;
	$shortVobtag =~ s/[\\\/]vobs[\\\/]//g;
	my $time = 0;
	{
		my ($sec,$min,$hour,$mday,$mon,$year,$wday,$yday,$isdst) = localtime(time());
		$year += 1900;
		$mon = sprintf("%02d", ++$mon);
		$mday = sprintf("%02d", $mday);
		$hour = sprintf("%02d", $hour);
		$min = sprintf("%02d", $min);
		$sec = sprintf("%02d", $sec);
		$time = "$year$mon$mday.$hour$min$sec";
	}
	# my $dburl = "http://crp-scmtools-03.corp.ebay.com/db/?OP=insert&TABLE=syncs"
		# . "&timestamp=" . localtime()
		# . "&time=$time"
		# . "&vob=$shortVobtag"
		# . "&source=$source"
		# . "&dest=$dest"
		# . "&source_epoch=$sourceVal"
		# . "&dest_epoch=$destVal";
	# get($dburl);
	# print "db $dburl\n";

	###############################################################################
	# DETERMINE IF SYNC'D
	###############################################################################

	my $success = 1;
	my $diffVal = 0;
	if ($sourceVal == $destVal) {
		# lock $messages;
		# $messages .= "$shortVobtag=0 ";
		dprint("$vobtag is sync'd ($source=$sourceVal  $dest=$destVal)");
	} else {
		$diffVal = abs($sourceVal - $destVal);
		dprint("$vobtag is off by $diffVal packets ($source=$sourceVal  $dest=$destVal)");

		# do we fix it?
		if ($fix && $diffVal && (!$maxDiffVal || $diffVal<$maxDiffVal)) {
			my $epochVal = $destVal < $sourceVal ? $destVal : $sourceVal;
			$success = 0 if fixSync($vobtag, $source, $dest, $sourceHost, $destHost, $epochVal, $diffVal) =~ /error/i;
		} else {
			lock $messages;
			$messages .= "$shortVobtag=donotfix ";
		}
	}
	
	# if ($success) {
		# recordSyncTime($vobtag, $synctime) if $dest eq "SANBUILDS";
	# }
	recordSyncTime($vobtag, $synctime) if $success;
	
	$synctime = time() - $synctime;
	if ($synctime > 180) {
		print localtime() . " : WARNING: $vobtag took $synctime sec to sync\n";
	}
	
	{
		lock %activeThreads;
		$activeThreads{$shortVobtag}--;
	}

	# remove the sync mutex
	clearSyncLock($vobtag,$dest);
	# print "      Thread lifespan=$synctime sec\n";
	dprint("$vobtag completed\n");
	return;
}


# return 1 if the fix is OK
# return 0 if unable to generate sync packet
sub fixSync() {
	my ($vobtag, $source, $dest, $sourceHost, $destHost, $destVal, $diffVal) = @_;
	my $cmd;
	my $ret;
	my $shortVobtag = $vobtag;
	$shortVobtag =~ s/[\\\/]vobs[\\\/]//g;

	my $packetName = "~/sync_" . $dest . "_" . $shortVobtag . "_" . $$ . ".packet";
	# SOURCE HOST -- Rollback epoch table, create packet, scp packet to dest host; cleanup packet
	
	# capture sync time just before you start syncing
	my $synctime = time();

	$cmd  = "$multitool chepoch -force $dest\@$vobtag $source=$destVal $stdoutNull $stderrNull";
	$cmd .= "; $multitool syncreplica -export -out $packetName -compress -maxsize 100m $dest\@$vobtag $stdoutNull $stderrNull";
	$cmd .= "; du -sk " . $packetName . "*";
	$cmd .= "; $scp $sshOptions $packetName\* $destHost:~ $stdoutNull $stderrNull";
	$cmd .= "; rm -f $packetName\* $stdoutNull $stderrNull";
	{
		lock $countCCOps;
		$countCCOps+=2;
	}
	my $sshOut = ssh($sourceHost, $cmd);
	chomp $sshOut;
	
	if ($sshOut =~ /^0/) {
		dprint("Nothing to apply");
		return 1;
	} else {
		# print out data transfer stats
		my $totalSizeKB = 0;
		my @sshOutputLines = split(/\n/, $sshOut);
		# my $timeLine = "      <time>" . time() . "</time><source>$sourceHost</source><dest>$destHost</dest><packets>";
		my $timeLine = "        { \"time\" : " . time() . " , \"source\" : \"$sourceHost\" , \"dest\" : \"$destHost\" , \"packets\" : { ";
		foreach (@sshOutputLines) {
			if (/(\d+)\s+\S+$dest\_(\S+)\_\d+/) { # sync_SANBUILDS_v3trading_18130
				$totalSizeKB += $1;
				$timeLine .= "\"$2\" : $1 , ";
			}
		}
		$timeLine =~ s/ , $//; # trim trailing space
		$timeLine .= " } , \"totalsizekb\" : $totalSizeKB }\n";
		print $timeLine;
	}
	
	# DESTINATION HOST -- Apply packet
	if ($dest eq "DONOTAPPLY") {
		dprint("Not applying packet at $destHost because \$dest is set to $dest");
		$ret = "ERROR_donotapply";
	} else {
		$cmd  = "$multitool syncreplica -import *" . $shortVobtag . "*.packet*";
		# $cmd .= "; rm -f *" . $shortVobtag . "*.packet*";
		
		# $cmd  = "$multitool syncreplica -import $packetName\*";
		# $cmd .= "; rm -f $packetName\*";
		{
			lock $countCCOps;
			$countCCOps++;
		}
		my $sshOutput = ssh($destHost, $cmd);
		chomp $sshOutput;

		if ($sshOutput =~ /Applied sync. packet/) {
			# packet was applied successfully. YAY! :)
		} elsif ($sshOutput =~ /packet depends on changes not yet received/i) {
			# Check for "packet depends on changes not yet received" error. Eg:
			# Packet requires changes up to 872; VOB has only 756 from replica: SANCORP 
			# Packet requires changes up to 605; VOB has only 500 from replica: CDC
			$cmd = "";
			print localtime() . " : $vobtag\@$destHost: Found missing oplogs... Attempting to reset oplogs and re-sync\n";
			my @error = split(/\n/, $sshOutput);
			foreach(@error) {
				if (/VOB has only (\d+) from replica. (\S+)/) {
					$cmd .= "$multitool chepoch -force $dest\@$vobtag $2=$1 $stdoutNull $stderrNull; ";
					{
						lock $countCCOps;
						$countCCOps++;
					}
				}
			}
			ssh($sourceHost, $cmd);
			dprint("Epoch table reset. Please run the sync tool one more time to send out the packets.");
			$ret = "ERROR_MissingOplogs";
		} elsif ($sshOutput) {
			# we got some other weird error. Report it and move on with life.
			print localtime() . " : $vobtag\@$destHost: Unhandled SSH error:\n$sshOutput\n";
			$ret = "ERROR_UnhandledSyncError";
		} else {
			# possibly weird if we don't get any response at all
			$ret = "ERROR_NoOutputSyncError";
		}
	}

	if ($ret) {
		lock $messages;
		$messages .= "$shortVobtag=$ret ";
		return $ret;
	}

	return 1;
}


sub recordSyncTime() {
	my ($vobtag, $synctime) = @_;
	dprint("Recording sync time $vobtag = $synctime");
	my $shortVobtag = $vobtag;
	$shortVobtag =~ s/[\\\/]vobs[\\\/]//g;
	open(S, "> $logdir/SYNCTILL/$shortVobtag");
	print S $synctime;
	close S;
	return $synctime;
}

# returns the STDOUT of the SSH command
sub ssh() {
	my ($host, $cmd) = @_;
	my $return;
	chomp $host;
	if (!$host || $host=~/\s/) {
		dprint("Skipping SSH because invalid \$host = $host");
		return;
	}
	if ($host =~ /$localHostname/i) {
		# don't ssh to run command
		dprint("CMD: $cmd");
	} else {
		$cmd = "$ssh $sshOptions -l $user $host \"$cmd\" 2>&1";
		dprint("SSH: $cmd");
	}
	
	# Wait till nobody else is SSHing to this host
	# my $sshTime = time();
	if($sshLock{$host}) {
		# print "Waited $waiting sec to ssh to $host. Current ssh time = " . $sshLock{$host} . "\n";
		sleep 1 + int(rand(10));
		# $waiting = time() - $sshLock{$host};
	}

	{
		lock $countSSH;
		$countSSH++;
		lock %sshLock;
		$sshLock{$host} = time();
	}
	
	# $sshTime = time() - $sshTime;
	# if ($sshTime >= $sshQueueWarningTime) {
		# print "      WARNING: Took $sshTime seconds to queue for ssh to $host\n";
	# }
	
	$return = `$cmd $stderrNull`;
	my $waiting = 0;
	while ($waiting < 5 && $return =~ /ssh_exchange_identification/) {
		sleep 1 + int(rand(10));
		$waiting ++;
		$return = `$cmd $stderrNull`;
	}
	{
		lock %sshLock;
		$sshLock{$host} = 0;
	}
	dprint("$return");
	return $return;
}


# check if a vob is currently being synced
# return 0 if the vob is not being sycned
# return error message if the vob is being synced
sub vobBeingSynced() {
	my ($vobtag, $dest) = @_;
	my $lockfile = getLockFileName($vobtag, $dest);
	my $syncPID;
	if (-e $lockfile) {
		open(LOCKFILE, "< $lockfile");
		while(<LOCKFILE>) {
			chomp;
			if (/\d+/) {
				$syncPID = $_;
				last;
			}
		}
		close LOCKFILE;
		
		# is this a real sync process?
		if ($syncPID) {
			my $ps = `ps -fp $syncPID`;
			if ($ps =~ /(sync.*)/) {
				my $lockfileAge = -M $lockfile; # -M gives age of the file in days
				$lockfileAge = $lockfileAge * 24 * 60; # convert it to minutes
				if ($lockfileAge > 2) {
					$lockfileAge = int(0.5 + $lockfileAge) . " minutes";
				} else {
					$lockfileAge = int(0.5 + $lockfileAge * 60) . " seconds";
				}
				dprint("WARNING: VOB $vobtag is being synced by PID:$syncPID ($1) for $lockfileAge sec");
				return 1;
			} else {
				dprint("WARNING: Ignoring lockfile ($lockfile) for invalid PID:$syncPID");
				unlink $lockfile;
			}
		} else {
			print "Possibly screwed up lock $lockfile:";
			system("cat $lockfile");
		}
	}
	if (!setSyncLock($vobtag, $dest)) {
		return 1;
	}
	return 0;
}

sub setSyncLock() {
	my ($vobtag, $dest) = @_;
	my $lockfile = getLockFileName($vobtag, $dest);
	my $error = "";
	dprint("Setting sync mutex for $vobtag ($lockfile)");
	sysopen(LOCKFILE, $lockfile, O_WRONLY | O_EXCL | O_CREAT) or $error .= $!;
	if ($persist) {
		print LOCKFILE "PERSISTENT\n" or $error .= "$! ";
	}
	print LOCKFILE "$$\n" or $error .= "$! ";
	close LOCKFILE or $error .= "$! ";
	dprint("WARNING: Unable to create sync mutex for $vobtag ($lockfile) - $error") if $error;
	return !$error;
}

sub clearSyncLock() {
	my ($vobtag, $dest) = @_;
	my $lockfile = getLockFileName($vobtag, $dest);
	dprint("Clearing sync mutex for $vobtag ($lockfile)");
	if (! unlink($lockfile)) {
		dprint("Unable to remove mutex ($lockfile) - $!\n");
	}
}

sub getLockFileName() {
	my ($vobtag, $dest) = @_;
	my $shortVobtag = $vobtag;
	$shortVobtag =~ s/[\\\/]vobs[\\\/]//g;
	my $lockfile = "$logdir/LOCKS/$dest.$shortVobtag.lock";
	return $lockfile;
}

# make sure the directory exists and is writable
# Used to make sure that the cache files, lock files and various csv files can be created
sub validateDirectory() {
	my ($dir) = @_;
	return if -w $dir;

	if (!-e $dir) {
		mkdir($dir, 0775) || print localtime() . " : ERROR: Unable to create $dir\n";
	}
	
	if (!-w $dir) {
		chmod(0775, $dir) || print localtime() . " : ERROR: Unable to make $dir writable\n";
	}
}

# The objective of these cached* subroutines is to cache clearcase output that does not change often
# Eg: lsvob, lsreplica etc
# The cache is checked to see if it is valid (ie age < maxAge)
# If it is invalid, the cache is recreated
# Either way, read from the (possibly refreshed) cache and return the outpu

sub isVobUpdated() {
	my $vobUpdateMargin = 30;
	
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

	open (S, "< $logdir/SYNCTILL/$shortVobtag");
	my $synctime += <S>;
	close S;
	# dprint("Using $synctime for $shortVobtag\n");
	# return 1 if !$synctime;
	
	foreach (@dbFiles) {
		my $dbfile = "$vbs/db/$_";
		my ($dev,$ino,$mode,$nlink,$uid,$gid,$rdev,$size,$atime,$mtime,$ctime,$blksize,$blocks) = stat($dbfile);
		if ($synctime - $mtime < $vobUpdateMargin) { # give an error allowance of X seconds in case db files were modified but not synced for whatever reason
			# print "dbfile=$dbfile sync=$synctime mtime=$mtime\n";
			return $dbfile;
		}
	}

	return 0;
}


sub checkSyncTime() {
	my ($vobtag, $dest) = @_;
	my $shortVobtag = $vobtag;
	$shortVobtag =~ s/[\\\/]vobs[\\\/]//g;

	# this is the time read from the SYNCTILL folder
	my $time1 = 0; 
	my $syncfile = "$logdir/SYNCTILL/$shortVobtag";
	# dprint("Reading $syncfile");
	if (-r $syncfile) {
		open(S, "< $syncfile");
		$time1 = <S>;
		close S;
	} else {
		return 0;
	}
	return $time1;
}


# cache output of "cleartool lsvob -s" command
sub cachedLsVob_S() {
	my $cache = "$logdir/CACHE/lsvob_s.cache";
	my $cacheAge = -M $cache;
	$cacheAge = int(0.5 + $cacheAge * 24 * 60);
	my $refresh;
	
	# dprint("Cache $cache is $cacheAge min old");
	if ($cacheAge > getMaxCacheAge()) {
		dprint("Refresh cachedLsVob_S file");
		$refresh = 1;
	}
	
	if (!-e $cache || $refresh) {
		# dprint("Creating cache file");
		system("$cleartool lsvob -s > $cache");
		{
			lock $countCCOps;
			$countCCOps++;
			lock $countRefresh;
			$countRefresh++;
		}
	}
	
	my @cachedLsvob;
	open(CACHE, "< $cache");
	@cachedLsvob = <CACHE>;
	close CACHE;

	my %ret;
	foreach(@cachedLsvob) {
		chomp;
		s/\/vobs\///;
		$ret{$_} = 9999999999;
	}

	opendir(SYNCDIR, "$logdir/SYNCTILL");
	my @entries = readdir(SYNCDIR);
    closedir SYNCDIR;
	
	foreach(@entries) {
		chomp;
		next if $_ eq ".";
		next if $_ eq "..";
		next if $_ eq $synctill_base_filename;
		my $syncfile = "$logdir/SYNCTILL/$_";
		# dprint("Reading $syncfile");
		if (-f $syncfile) {
			chomp;
			open(S, "< $syncfile");
			$ret{$_} = <S>;
			close S;
		}
	}
	
	my @finalArray;
	foreach my $vob (sort {$ret{$a} cmp $ret{$b} } keys %ret) {
		if ($refresh) {
			push(@finalArray, "/vobs/$vob");
		} else {
			push(@finalArray, "/vobs/$vob") if $ret{$vob} != 9999999999;
		}
	}
	
	if (@finalArray) {
		return @finalArray;
	} else {
		return `$cleartool lsvob -s`;
	}
}

sub cachedLsVob() {
	my $cache = "$logdir/CACHE/lsvob.cache";
	my $cacheAge = -M $cache; 
	$cacheAge = int(0.5 + $cacheAge * 24 * 60);;
	my @return;
	my $refresh;
	
	# dprint("Cache $cache is $cacheAge min old");
	if ($cacheAge > getMaxCacheAge()) {
		dprint("Refresh cachedLsVob file");
		$refresh = 1;
	}
	
	if (!-e $cache || $refresh) {
		# dprint("Creating cache file");
		system("$cleartool lsvob > $cache");
		{
			lock $countCCOps;
			$countCCOps++;
			lock $countRefresh;
			$countRefresh++;
		}
	}
	
	open(CACHE, "< $cache");
	@return = <CACHE>;
	close CACHE;

	return `$cleartool lsvob` if !@return;
	return sort @return;
}

# cache the current replica name for a given vob
sub cachedSourceReplicaName() {
	my ($vobtag) = @_;
	my $cache = "$logdir/CACHE/replica_name.$vobtag.cache";
	$cache =~ s/\/vobs\///; # strip off the "/vobs/..." from the cache file name
	my $cacheAge = -M $cache;
	$cacheAge = int(0.5 + $cacheAge * 24 * 60);
	my $return;
	my $refresh;

	# dprint("Cache $cache is $cacheAge min old");
	if ($syncRequester || $cacheAge > getMaxCacheAge()) {
		dprint("Refresh cachedSourceReplicaName file for $vobtag");
		$refresh = 1;
	}
	
	if (!-e $cache || $refresh) {
		# dprint("Creating cache file");
		system("$cleartool desc -fmt \"%[replica_name]p\" vob:$vobtag > $cache");
		{
			lock $countCCOps;
			$countCCOps++;
			lock $countRefresh;
			$countRefresh++;
		}
	}
	
	{
		local $/;
		open(CACHE, "< $cache");
		$return = <CACHE>;
		close CACHE;
	}
	return $return;
}

# cache the output of "multitool lsreplica -s -invob ..." for a given vob
sub cachedLsReplica() {
	my ($vobtag) = @_;
	my $cache = "$logdir/CACHE/lsreplica.$vobtag.cache";
	$cache =~ s/\/vobs\///; # strip off the "/vobs/..." from the cache file name
	my $cacheAge = -M $cache;
	$cacheAge = int(0.5 + $cacheAge * 24 * 60);
	my @return;
	my $refresh;
	
	# dprint("Cache $cache is $cacheAge min old");
	if ($syncRequester || $cacheAge > getMaxCacheAge()) {
		dprint("Refresh cachedLsReplica file for $vobtag");
		$refresh = 1;
	}
	
	if (!-e $cache || $refresh) {
		# dprint("Creating cache file");
		system("$multitool lsreplica -s -invob $vobtag > $cache");
		{
			lock $countCCOps;
			$countCCOps++;
			lock $countRefresh;
			$countRefresh++;
		}
	}
	
	open(CACHE, "< $cache");
	@return = <CACHE>;
	close CACHE;
	return @return;
}

# cache the hostname of a given replica of a given vob
sub cachedReplicaHostname() {
	my ($replica, $vob) = @_;
	my $cache = "$logdir/CACHE/replica_hostname.$replica.$vob.cache";
	$cache =~ s/\/vobs\///; # strip off the "/vobs/..." from the cache file name
	dprint("Replica Hostname cache file = $cache");
	my $cacheAge = -M $cache;
	$cacheAge = int(0.5 + $cacheAge * 24 * 60);
	my $return;
	my $refresh;
	
	# dprint("Cache $cache is $cacheAge min old");
	if ($syncRequester || $cacheAge > getMaxCacheAge()) {
		dprint("Refresh cachedReplicaHostname file for $replica\@$vob");
		$refresh = 1;
	}
	
	my $hostname;
	my $i = 0;
	if (!-e $cache || $refresh) {
		dprint("Refreshing replica hostname cache for $vob");
		do {
			my $c = "$multitool desc -fmt \"%[replica_host]p\" replica:$replica\@$vob 2>/dev/null";
			$hostname = `$c`;
			{
				lock $countCCOps;
				$countCCOps++;
				lock $countRefresh;
				$countRefresh++;
			}
			$i++;
		} while (!$hostname && $i<2);
		open(CACHE, "> $cache");
		print CACHE $hostname;
		close CACHE;
	}
	
	
	{
		local $/;
		open(CACHE, "< $cache");
		$return = <CACHE>;
		close CACHE;
	}
	return $return;
}

sub getMaxCacheAge() {
	return int($maxCacheAge/2 + rand($maxCacheAge/2));
}

sub flushCache() {
	system("rm -rf $logdir/CACHE 2>/dev/null");
	mkdir("$logdir/CACHE", 0775);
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

# Print debug message
sub dprint() {
	return if !$debug;
	my ($s) = @_;
	chomp $s;
	print localtime() . " : $s\n";
}
