#!/usr/bin/perl

# calling URL http://stg.vip.corp.ebay.com/mergeui/mergeMonitorRebaseTimestampList.do?train=e801
# test URL http://crp-scmtools-03.corp.ebay.com/cc2git/merge/main_timestamp.pl?train=829&timestamp=3-June-13.2:2:8&debug=on

use strict;
use threads;
use threads::shared;
use Getopt::Long;
use LWP::Simple;
use Switch;
use POSIX qw(mktime);
use JSON;
use File::Copy;
use File::Path;
use Data::Dumper;

$|= 1;

my $maxThreads	= 5;
my $timestamp;
my $oldtimestamp;
my $train;
my $debug = 1;
GetOptions(
	"oldtimestamp=s"	=> \$oldtimestamp,
	"timestamp=s"		=> \$timestamp,
	"train=s"			=> \$train,
	"threads=s"			=> \$maxThreads,
);


my $greenTag	= 'GREEN';
my $logdir		= '/ebay/html/cc2git/logs/merge';
my $log			= "$logdir/_main_timestamp.log";
my $trainURL	= 'http://crpview02.corp.ebay.com/merge/status.pl';
my $findURL		= 'http://crp-scmtools-03.corp.ebay.com/find/index.pl';
my $git			= '/usr/local/bin/git';
my $cleartool	= '/usr/atria/bin/cleartool';
my $repo_root	= '/ebay/repos/label2tag';
my $messages	= "OK";
my $keepTagsDays= 3;
my $targetOrg	= 'BRIDGE';
my $startTime	= time();
my $tag;
my $mutt		= "/usr/bin/mutt";
my $tmpdir		= '/var/tmp';
my $ChunkSize_repos	= 5;
my $ChunkSize_files	= 300;
my $csfile		= "$tmpdir/cs.$$";

my @handledOps = (
	# dir diff ops
	'added',
	'deleted',
	'renamed to',
	'Object changed from',	# file is rmnamed, new element with same name is added

	# lsh ops
	'create version',				# checkin file
	'create directory version',		# checkin dir
	'destroy version on branch',	# rmver file
	'import file element',			# checkin via clearfsimport
);

my @ignoredOps = (
	# no equivalent in Git
	'unlock ',
	'lock ',
	'create replica',
	'create branch',
	'create branch type',
	'destroy type',
	'destroy sub-branch',
	'create label type',
	
	# creating/removing links is covered when a new dir version is checked in
	'create hyperlink',
	'destroy hyperlink',
	'create symbolic link',
	
	# new elements doesn't need to be synced cos Git doesn't store empty files/dirs
	'create directory element',
	'create file element',
	
	# when a new VOB is created
	'create attribute type',
	'create trigger type',
	'create element type',
	'create pool',
	'create versioned object base',
	
	# rmreplica
	'destroy replica in versioned object base',
	
	# UCM ops that unfortunately show up in automation_pvob
	'make folder',
	'make project',
	'remove stream',
);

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
	if (!-r "$logdir/green_timestamp/$train") {
		mkdir("$logdir/green_timestamp");
		mkdir("$logdir/green_timestamp/$train");
	}
	$log = "$logdir/green_timestamp/$train/$tag" . '.log';
	unlink $log;
} else {
	tee("ERROR: invalid timestamp '$timestamp' - format must be dd-MMM-yy.hh:mm:ss eg 31-Jan-13.21:32:28");
	exit 1;
}


# write to train status service, while also train getting status
my $tStatus = get($trainURL . "?greentimestamp=$timestamp");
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

my $tOld;
if ($oldtimestamp) {
	$tOld = $oldtimestamp;
} else {
	$tOld = $tLabel < $tGreenPrev ? $tGreenPrev : $tLabel;
}
$tOld -= 1;
dprint("Time range = $tOld - $tGreen\n");

if (!$tOld || !$tGreen) {
	tee("ERROR: Unable to get timestamps for start/end times\n");
	exit 1;
}

# =============================================================================
# get list of files checked in, and a list of vobs that were changed
# =============================================================================

my @changedFiles;
my %vobs;
my $url = $findURL . "?vobs=TRAIN&branches=main&format=json&fields=path,vob&start=$tOld&end=$tGreen";
dprint("URL = $url\n");

my $json = get($url);
my @objArray;
@objArray = @{decode_json($json)} if $json;

foreach(@objArray) {
	my %hash = %{$_};
	push(@changedFiles, $hash{'path'});
	my $vob = $hash{'vob'};
	$vobs{$vob} = 1;
}

my @changedVobs = sort keys %vobs;
my $totalChangedVobs = @changedVobs;
my $printThis;
$printThis .= "Changed VOBs = $totalChangedVobs\n";
foreach(@changedVobs) {
	chomp;
	$printThis .= "  $_\n";
}

my $totalChanges = @changedFiles;
$printThis .= "Changed Files = $totalChanges\n";
@changedFiles = sort @changedFiles;
foreach(@changedFiles) {
	chomp;
	$printThis .= "  $_\n";
}
dprint($printThis);


my %tstate :shared;
my $fail :shared;
my $targetGitBranch = "main_$train"; # eg main_831
if (@changedFiles) {
	# =============================================================================
	# refresh all the repos
	# =============================================================================


	# how many threads should we use?

	# my $numThreads = $maxThreads;
	my $numThreads = int(0.5 + $totalChangedVobs/$ChunkSize_repos);
	$numThreads = $numThreads > $maxThreads ? $maxThreads : $numThreads;
	$numThreads = 1 if !$numThreads;
	dprint("Starting refresh_repos - using $numThreads threads for $totalChangedVobs repos\n");



	# copy files to git repo
	# checked in dirs need to be diff'ed
	my @syncThis;
	my $offset = 0;
	my $chunk = $totalChangedVobs/$numThreads;
	$chunk = $chunk == int($chunk) ? $chunk : int($chunk + 1);
	dprint("Spawning $numThreads refresh_repos threads, each processing $chunk repos\n");
	while($offset < $totalChangedVobs) {
		my @syncThis;
		@syncThis = @{[ @changedVobs[$offset..$offset+$chunk-1] ]};
		$offset += $chunk;
		threads->create("refresh_repos", @syncThis);
		sleep 1;
	}
	dprint("Completed spawning refresh_repos threads\n");

	my $is_running = 1;
	while($is_running) {
		$is_running = 0;
		foreach(sort keys %tstate) {
			if ($tstate{$_}) {
				$is_running++;
			}
		}
		sleep $is_running if $is_running;
	}
	my @threadsList = threads->list();
	foreach(@threadsList) {
		$_->join();
	}

	if ($fail) {
		tee("ERROR: Failed to checkout to the $targetGitBranch branch for repo $fail. Aborting.");
		tee("-------------------------------------------------------------------------------\n\n");
		email("Failed to checkout to the $targetGitBranch branch for repo $fail");
		exit 1;
	}

	# =============================================================================
	# copy files from CC to Git as needed
	# =============================================================================

	# set up the config spec
	my $cs = "element * CHECKEDOUT
	element * /main/LATEST -time $timestamp\n";
	open (CS, "> $csfile");
	print CS $cs;
	close CS;
	dprint("Config spec:\n$cs\n");

	$numThreads = int(0.5 + $totalChanges/$ChunkSize_files);
	$numThreads = $numThreads > $maxThreads ? $maxThreads : $numThreads;
	$numThreads = 1 if !$numThreads;
	dprint("Starting sync_stuff - using $numThreads threads for $totalChanges files\n");


	# copy files to git repo
	# checked in dirs need to be diff'ed
	{
		lock %tstate;
		lock $fail;
		%tstate = ();
		$fail = "";
	}
	@syncThis = ();
	$offset = 0;
	$chunk = $totalChanges/$numThreads;
	$chunk = $chunk == int($chunk) ? $chunk : int($chunk + 1);
	dprint("Spawning $numThreads views, each processing $chunk files\n");
	my $i = 0;
	while($offset < $totalChanges) {
		$i++;
		my @syncThis;
		@syncThis = @{[ @changedFiles[$offset..$offset+$chunk-1] ]};
		$offset += $chunk;

		my $viewtag		= "crp-scmtools-03_main_timestamp_$i";
		threads->create("sync_stuff", $viewtag, @syncThis);
		sleep 1;
	}
	dprint("Completed spawning sync_stuff threads\n");

	$is_running = 1;
	while($is_running) {
		$is_running = 0;
		foreach(sort keys %tstate) {
			if ($tstate{$_}) {
				$is_running++;
			}
		}
		sleep $is_running if $is_running;
	}

	@threadsList = threads->list();
	foreach(@threadsList) {
		$_->join();
	}

	# clean up config spec file
	unlink $csfile;

	# =============================================================================
	# git add commit tag push
	# =============================================================================

	$numThreads = int(0.5 + $totalChangedVobs/$ChunkSize_repos);
	$numThreads = $numThreads > $maxThreads ? $maxThreads : $numThreads;
	$numThreads = 1 if !$numThreads;
	dprint("Starting save_repos - using $numThreads threads for $totalChangedVobs repos\n");


	{
		lock %tstate;
		lock $fail;
		%tstate = ();
		$fail = "";
	}
	@syncThis = ();
	$offset = 0;
	$chunk = $totalChangedVobs/$numThreads;
	$chunk = $chunk == int($chunk) ? $chunk : int($chunk + 1);
	dprint("Spawning $numThreads save_repos threads, each processing $chunk repos\n");
	while($offset < $totalChangedVobs) {
		my @syncThis;
		@syncThis = @{[ @changedVobs[$offset..$offset+$chunk-1] ]};
		$offset += $chunk;

		threads->create("save_repos", @syncThis);
		sleep 1;
	}
	dprint("Completed spawning save_repos threads\n");

	$is_running = 1;
	while($is_running) {
		$is_running = 0;
		foreach(sort keys %tstate) {
			if ($tstate{$_}) {
				$is_running++;
			}
		}
		sleep $is_running if $is_running;
	}

	@threadsList = threads->list();
	foreach(@threadsList) {
		$_->join();
	}
}

 
# =============================================================================
# the end
# =============================================================================


my $timeTaken = time() - $startTime;
my $out = "{\"messages\":\"$messages\", \"train\":\"$train\", \"timestamp\":\"$timestamp\",\"tag\":\"$tag\",\"changes\":\"$totalChanges\",\"time\":\"$timeTaken\"}";
tee("$out\n\n\n");
email($out);
tee("-------------------------------------------------------------------------------\n\n");
exit 0;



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
	my $epoch = 0;
	if    ($ts =~ /^(\d+)\-(\w+)\-(\d+)\.(\d{2})(\d{2})(\d{2})$/) {
		$epoch = mktime($6, $5, $4, $1, mon2num($2), $3 < 100 ? ($3+100) : ($3-1900));
	}
	elsif ($ts =~ /^(\d+)\-(\w+)\-(\d+)\.(\d+)\:(\d+)\:(\d+)$/) {
		$epoch = mktime($6, $5, $4, $1, mon2num($2), $3 < 100 ? ($3+100) : ($3-1900));
	}
	elsif ($ts =~ /^(\d{4})(\d{2})(\d{2})\.(\d{2})(\d{2})(\d{2})$/) {
		$epoch = mktime($6, $5, $4, $3, ($2-1), ($1-1900));
	}
	if (!$epoch) {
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

sub sync_stuff {
	my ($viewtag, @stuff) = @_;
	dprint("sync_stuff($viewtag)\n");
	my $printThis = "View = $viewtag\n";
	foreach(@stuff) {
		$printThis .= "       $_\n";
	}
	dprint("$printThis\n");
	
	my $ret = mkview($viewtag) if !-r "/view/$viewtag";
	return 0 if !$ret;
	
	foreach(@stuff) {
		chomp;
		next if !$_;
		my $path = "/view/$viewtag/vobs" . $_;
		{
			lock %tstate;
			$tstate{$viewtag} = $path;
		}
		$ret = $ret && sync_path($path);
	}
	
	rmview($viewtag);
	{
		lock %tstate;
		$tstate{$viewtag} = 0;
	}
	
	dprint("sync_stuff($viewtag) = $ret\n");
	return $ret;
}

sub refresh_repos {
	my $printThis = "refresh_repos:";
	foreach(@_) {
		$printThis .= " $_";
	}
	dprint("$printThis\n");
	
	foreach(@_) {
		next if !$_;
		my $item = $_;
		my $c;
		
		# ===========================================
		# if it doesn't exist, attempt to clone
		# ===========================================

		if (!-r "$repo_root/$item") {
			chdir($repo_root);
			$c = "$git clone git\@github.scm.corp.ebay.com:CLEARCASE/$item";
			dsystem($c);
		}
		if (!-r "$repo_root/$item") {
			tee("ERROR: Unable to clone git\@github.scm.corp.ebay.com:CLEARCASE/$item");
			{
				lock $fail;
				$fail .= " $item";
			}
			next;
		}
		
		$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git pull --force git\@github.scm.corp.ebay.com:$targetOrg/$item.git master";
		dsystem($c);

		$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git fetch --tags git\@github.scm.corp.ebay.com:$targetOrg/$item.git";
		dsystem($c);
		
		# =================================
		# create and set to the train branch
		# =================================

		my $checkoutBranchExitStatus = 0;
		if (!does_git_branch_exist($targetGitBranch, $item)) {
			dprint("Branch '$targetGitBranch' does not exist in git - creating");
			$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git checkout -f -B $targetGitBranch master";
			dsystem($c);
			$checkoutBranchExitStatus = $?;
			

			# if we need to create a new branch. we should also clean up the old tags/branches
			
			# ===========================================
			# trim old tags
			# ===========================================
			
			my %deleteTags;
			$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git tag";
			foreach(split(/\n/, dsystem($c))) {
				my $currentTag = $_;
				chomp $currentTag;
				# dprint("Checking tag $currentTag\n");
				if ($currentTag =~ /^(\d+)\-(\w+)\-(\d+)\.(\d{2})(\d{2})(\d{2})$/) {
					my $age = ($startTime - timestampToEpoch($currentTag))/86400;
					# dprint("Yes $currentTag matches regex, age = $age\n");
					if ($age > $keepTagsDays) {
						dprint("Deleting old tag:$currentTag\n");
						$deleteTags{$currentTag} = 1;
					}
				}
			}
			
			my $deleteTagString;
			foreach(sort keys %deleteTags) {
				chomp;
				$deleteTagString .= " $_";
			}
			
			if ($deleteTagString) {
				$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git tag --delete $deleteTagString";
				dsystem($c);				
				
				$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git push --delete git\@github.scm.corp.ebay.com:BRIDGE/$item.git $deleteTagString";
				dsystem($c);

				$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git push --delete git\@github.scm.corp.ebay.com:CLEARCASE/$item.git $deleteTagString";
				dsystem($c);
			} else {
				dprint("Not deleting any tags from $item repo");
			}

			# ===========================================
			# trim old branches
			# ===========================================
			
			my %deleteBranches;
			$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git branch";
			foreach(split(/\n/, dsystem($c))) {
				if (/\smain_(\d+)$/) {
					if ($1 < $train) {
						my $curBranch = "main_$1";
						dprint("Deleting old branch:$curBranch\n");
						$deleteBranches{$curBranch} = 1;
					}
				}
			}
			
			my $deleteBranchString;
			foreach(sort keys %deleteBranches) {
				chomp;
				$deleteBranchString .= " $_";
			}
			
			if ($deleteBranchString) {
				$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git branch -D $deleteBranchString";
				dsystem($c);
				
				$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git push --delete git\@github.scm.corp.ebay.com:BRIDGE/$item.git $deleteBranchString";
				dsystem($c);

				$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git push --delete git\@github.scm.corp.ebay.com:CLEARCASE/$item.git $deleteBranchString";
				dsystem($c);
			} else {
				dprint("Not deleting any branches from $item repo");
			}
			
		} else {
			$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git checkout -f $targetGitBranch";
			dsystem($c);
			$checkoutBranchExitStatus = $?;

		}

		if ($checkoutBranchExitStatus) {
			dprint("ERROR: Unable to checkout $targetGitBranch in $item");
			lock $fail;
			$fail.= " $item" if $?;
		}
	}
	$printThis = "completed $printThis";
	dprint("$printThis\n");
	return;
}


sub save_repos {
	my $printThis = "save_repos:";
	foreach(@_) {
		$printThis .= " $_";
	}
	dprint("$printThis\n");
	
	foreach(@_) {
		chomp;
		next if !$_;
		my $item = $_;
		my $c;
		
		my $comment = "TAG=$tag";
		
		$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git add --ignore-errors . 2>&1";
		dsystem($c);

		$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git commit -am \"$comment\" 2>&1";
		my $out = dsystem($c);

		if ($out =~ /Please tell me who you are/s) {
			dprint("Fixing config...");
			$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git config --add user.name ccadmin && $git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git config --add user.email ccadmin\@ebay.com";
			dsystem($c);

			dprint("Trying commit again");
			$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git commit -am \"$comment\" 2>&1";
			$out = dsystem($c);
		}
		
		if ($?) {
			if ($out =~ /\[.*\s(\S+)\]/) {
				my $commit_id;
				$commit_id = $1;
				dprint("Commit id = $commit_id");
			} elsif ($out =~ /nothing to commit/s) {
				dprint("Nothing to commit");
			} else {
				tee("WARNING: Unable to parse commit output:\n$out\n");
			}
		}
		
		$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git tag --force $greenTag";
		dsystem($c);
		
		$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git tag --force $tag";
		dsystem($c);		
		
		$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git push --force git\@github.scm.corp.ebay.com:$targetOrg/$item.git $targetGitBranch";
		dsystem($c);

		$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git push --force --tags git\@github.scm.corp.ebay.com:$targetOrg/$item.git";
		dsystem($c);
	}
	$printThis = "completed $printThis";
	dprint("$printThis\n");
}

sub sync_path {
	my ($path) = @_;
	$path =~ s/\/\//\//g;
	dprint("sync_path($path)");

	# sym links have a different format, so check for that first
	if ($path =~ /(.*) \-\> (.*)/) {
		return sync_symlink($1, $2);
	}

	# not a symlink? so what is it? file? dir?
	my $type = `$cleartool desc -fmt "%m" "$path" 2>&1`;
	chomp $type;
	if ($type eq 'version' || $type eq 'file element') {
		return sync_file($path);
	}
	if ($type eq 'directory version') {
		return sync_dir($path);
	}
	
	# if we reach here, we don't know what it is
	tee("ERROR: sync_path($path): Unhandled type='$type' for path '$path'\n");
	return 0;

	sub sync_symlink {
		my ($from, $to) = @_;
		dprint("sync_path($from -> $to)");
		$from = map_path_to_git($from);
		unlink $from;
		if (symlink($to, $from)) {
			return 1;
		} else {
			tee("ERROR: unable to create symlink $from -> $to : $!\n");
			return 0;
		}
		dprint("sync_path($from -> $to) = 1");
	}

	sub sync_dir {
		my ($dir) = @_;
		my $has_errors = 0;
		dprint("sync_dir($dir)");
		
		my $c = "$cleartool diff -diff_format -pred $dir 2>&1";
		dprint("CMD = $c");

		my @diff = `$c`;
		if ($debug && @diff) {
			my $p = "Diff=\n";
			foreach(@diff) {
				chomp;
				$p .= "$_\n";
			}
			dprint($p);
		}

		my $op;
		my $file_1;
		my $file_2;
		my $lineNumber = 0;
		foreach(@diff) {
			$lineNumber++;
			dprint("Processing line $lineNumber\n");
			if (/\[ (\S.*\S) \]/) { # "added" or "deleted" or "renamed to"
				# if we see an operation line, that means we need to reset the op and associated params
				# but if the op should already have been reset when it was executed, so this means that something went wrong!
				if ($op) {
					tee("ERROR: Unhandled op '$op' in line $lineNumber with params f1=$file_1 f2=$file_2 in sync_dir($dir)\n\n");
					$has_errors ++;
				} else {
					$op = $1;
					$file_1 = '';
					$file_2 = '';
					dprint("Setting op to '$op'\n");
					if (!verify_op($op)) {
						tee("ERROR: Unhandled op '$op' in diff dir output\n\n");
					}
				}
				next;
			}
			
			if (/[\<\>]\s+(\S.*\S)\s+\-\-/ || /[\<\>]\s+(\S.*\S)\s+\d{4}\-\d{2}\-\d{2}/) {
				my $foundfile = $1;
				if ($file_1) {
					$file_2 = $foundfile;
					dprint("Setting f2 to $file_2\n");
				} else {
					$file_1 = $foundfile;
					dprint("Setting f1 to $file_1\n");
				}
			}
			
			if (/---/) {
				# this is just a line separator, so ignore it
			}
			
			if (($op eq 'added' && $file_1)
					|| ($op eq 'deleted' && $file_1)
					|| ($op eq 'renamed to' && $file_1 && $file_2)
					|| ($op eq 'Object changed from' && $file_1 && $file_2)
				) {
				dprint("processing op='$op' f1='$file_1' f2='$file_2'\n");
				switch($op) {
					case 'added' {
						dprint("sync_path($dir/$file_1)");
						if (!sync_path("$dir/$file_1")) {
							tee("ERROR: sync_path(\"$dir/$file_1\")\n");
							$has_errors++;
						}
					}
					
					case 'deleted' {
						dprint("delete_from_git($dir/$file_1)");
						if (!delete_from_git("$dir/$file_1")) {
							tee("ERROR: delete_from_git(\"$dir/$file_1\")\n");
							$has_errors++;
						}
					}
					
					case 'renamed to' {
						dprint("rename_git($dir, $file_1, $file_2)");
						if (!rename_git($dir, $file_1, $file_2)) {
							tee("ERROR: rename_git($dir, $file_1, $file_2)\n");
							$has_errors++;
						}
					}
					
					case 'Object changed from' {
						dprint("sync_path($dir/$file_1)");
						if (!sync_path("$dir/$file_1")) {
							tee("ERROR: sync_path(\"$dir/$file_1\")\n");
							$has_errors++;
						}
					}
					
					else {
						tee("ERROR: unknown op '$op' in diff output\n\n");
						$has_errors++;
					}
				}
				
				$op = '';
				$file_1 = '';
				$file_2 = '';
			}
		}
		if ($has_errors) {
			my $p = "ERROR: sync_dir($dir)\n";
			foreach(@diff) {
				chomp;
				$p .= "\t$_\n";
			}
			tee($p);
			dprint("sync_dir($dir) = 0");
			return 0;
		} else {
			dprint("sync_dir($dir) = 1");
			return 1;
		}
	}

	sub sync_file {
		my ($file) = @_;
		dprint("sync_file($file)");
		
		my $git_path = map_path_to_git($file);
		dprint("Copy $file -> $git_path");
		
		# create parent directory if needed, then copy the file
		$git_path =~ /(.*)\//;
		File::Path::make_path($1) if !-d $1;
		
		# create the file if it doesn't already exist
		if (!-x $git_path) {
			open(TMP, "> $git_path");
			close TMP;
		}
		
		chmod(0777, $git_path);
		if (!File::Copy::copy($file, $git_path)) {
			tee("ERROR: Unable to copy $file to $git_path - $!\n\n");
			return 0;
		}
		dprint("sync_file($file) = 1");
		return 1;
	}

	sub delete_from_git {
		my ($path) = @_;
		my $git_path = map_path_to_git($path);
		dprint("delete_from_git($git_path)");
		if (-e $git_path) {
			if (!File::Path::remove_tree($git_path)) {
				tee("ERROR: Unable to remove_tree($git_path) - $!\n");
				return 0;
			}
		}
		dprint("delete_from_git($git_path) = 1");
		return 1;
	}

	sub map_path_to_git {
		my ($path) = @_;
		$path =~ s/\\/\//g;
		$path =~ s/^\/view\/.*\/vobs\//$repo_root\//;
		$path =~ s/^\/vobs\//$repo_root\//;
		return $path;
	}

	sub verify_op {
		my ($op) = @_;
		foreach(@handledOps) {
			return 1 if (index($op,$_) != -1);
		}
		foreach(@ignoredOps) {
			return -1 if (index($op,$_) != -1);
		}
		return 0;
	}

	sub rename_git {
		my ($dir, $file_1, $file_2) = @_;
		my $git_dir = map_path_to_git($dir);
		lprint("Rename $dir/$file_1 to $dir/$file_2");
		my $success = 0;
		
		$success += delete_from_git("$dir/$file_1");
		$success += sync_path("$dir/$file_2");
		if ($success !=2) {
			tee("ERROR: Unable to rename_git($dir, $file_1, $file_2)\n");
			return 0;
		} else {
			return 1;
		}
	}
}

sub does_git_branch_exist {
	my ($branch, $repo) = @_;
	my $ret;
	lprint("does_git_branch_exist($branch, $repo)");
	if (`$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git show-ref $branch 2>/dev/null`) {
		$ret = 1;
	} else {
		$ret = 0
	}
	lprint("does_git_branch_exist($branch, $repo) = $ret");
	return $ret;
}

sub email {
	my ($stuff) = @_;
	chomp $stuff;
	
	my $bodyFile = "$tmpdir/$$.txt";
	open (TMP, "> $bodyFile");
	print TMP "$stuff\n\nTimestamp = $timestamp\nTag       = $tag\n";
	close TMP;
	
	my $cmd	 = "$mutt -s \"Main timestamp update\" -i $bodyFile -a $log -- dlau\@ebay.com < /dev/null";
	$ENV{'EMAIL'} = 'ccadmin@ebay.com';
	system($cmd);
	
	unlink $bodyFile;
}

sub mkview {
	my ($v) = @_;
	my $hostname = `hostname -f`;
	chomp $hostname;
	my $ret = 1;
	$ret = $ret && !system("$cleartool mkview -tag $v -host $hostname -hpath $tmpdir/" . $v . ".vws -gpath $tmpdir/" . $v . ".vws $tmpdir/" . $v . ".vws");
	$ret = $ret && !system("$cleartool startview $v");
	$ret = $ret && !system("$cleartool setcs -tag $v $csfile");
	$ret = int($ret);
	dprint("mkview($v) = $ret\n");
	return $ret;
}

sub rmview {
	my ($v) = @_;
	my $ret = 1;
	$ret = $ret && !system("$cleartool rmview -tag $v");
	$ret = int($ret);
	dprint("rmview($v) = $ret\n");
	return $ret;
}

sub dsystem {
	my ($s) = @_;
	dprint("CMD: $s");
	
	my $ret_string = `$s 2>&1`;
	my $ret_value = $?;
	if ($ret_value) {
		if ($ret_string =~ /error\:/is) {
			# ignore these errors
			if ($ret_string =~ /Repository not found/s) {
				return 0;
			}
		} else {
			# ignore these non-errors
			if ($ret_string =~ /nothing to commit/s || $ret_string =~ /new tag/s) {
				return 0;
			}
		}
	}
	dprint("$ret_string" . "[exit $ret_value]");
	$? = $ret_value;
	return $ret_string;
}
