# replicates file data from ClearCase to Git
# runs as a cron job every minute

$| = 1;
use strict;
use Switch;
use Fcntl qw(:flock);
use threads;
use threads::shared;
use Getopt::Long;
use LWP::Simple;
use POSIX;
use JSON;
use File::Copy;
use File::Path;
# use Data::Dumper;


# paths and stuff
my $home	= '/home/ccadmin';
my $appname	= 'cc2git';
my $grep	= '/bin/grep';
my $cleartool	= '/usr/atria/bin/cleartool';
my $git		= '/usr/local/bin/git';
my $ln		= '/bin/ln';
my $rootDir	= '/ebay/html/cc2git';
my $tmpdir	= "$rootDir/tmp";
my $viewstore	= '/ebay/viewstore';
my $cc2git_url	= 'http://crp-scmtools-03.corp.ebay.com/cc2git';
my $resyncURL	= $cc2git_url . '/rollback.pl';

my $appLogFile;
{
	my ($sec,$min,$hour,$mday,$mon,$year,$wday,$yday,$isdst) = localtime();
	$year += 1900;
	$mon = sprintf("%02d", ++$mon);
	$mday = sprintf("%02d", $mday);
	$appLogFile = "$rootDir/logs/copy_to_git/$year$mon$mday.log";
}

# config params
# my $maxLogLines	= 100000;
my $maxThreads	= 10;
my $ppid		= sprintf("%5d", $$);
my $t			= time();
my $maxCommentLength	= 600;
my $maxCommentLines		= 10;
my $timeFormat	= "%Y%m%d.%H%M%S";
my $is_tty = isatty();

# don't know how to handle this op yet:
# destroy version on branch
# destroy element
# create symbolic link

my @handledOps = (
	# dir diff ops
	'added',
	'deleted',
	'renamed to',
	'Object changed from',	# file is rmnamed, new element with same name is added
	'Link text changed from', # symlink changes target

	# lsh ops
	'create version',				# checkin file
	'create directory version',		# checkin dir
	'destroy version on branch',	# rmver file
	'import file element',			# checkin file via clearfsimport
	'import directory element',		# checkin dir via clearfsimport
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
	'destroy element in versioned object base',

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

# global vars used for caching
my @cache_lsh_data_files;
my %cache_branch_list;
my %cache_ccbranch_label;
my %cache_dirmap;
my @modified_files;
my %modifiedVobs;

# other global vars
my $logoutput :shared;
my $force;
my $org = 'BRIDGE';
my $resetCCBranch;
my $prevLabel;
my $targetCCBranch;
my $targetGitBranch;
my $debug;
my $vobs;
my $threads = 1;
my $nostate;
my $branch;
my $clean;
my $hostname = `hostname`; chomp $hostname;
$hostname =~ s/\.corp\.ebay.com//;

GetOptions(
	"debug"		=> \$debug,
	"vobs=s"	=> \$vobs,
	"force"		=> \$force,
	"nostate"	=> \$nostate, # do not print out periodic state info
	"reset=s"	=> \$resetCCBranch,
	"org=s"		=> \$org,
	"branch=s"	=> \$branch,
	"clean"		=> \$clean,
);

if ($resetCCBranch) {
	$targetCCBranch = $resetCCBranch;
}

$org = uc($org);
my $repo_root	= "/pools04/repos/$org";

if (!getMutex($appname)) {
	my $s = strftime($timeFormat, localtime()) . " -         \tpid:$ppid\texit - another lsh process is running\n";
	open (FILE, ">> $appLogFile");
	print FILE $s;
	close FILE;
	exit 0; # don't use myExit cos we don't want to clear a mutex that we haven't gotten
} else {
	my $s = strftime($timeFormat, localtime()) . " -         \tpid:$ppid\tstarted\n";
	open (FILE, ">> $appLogFile");
	print FILE $s;
	close FILE;
}

# logit("Querying if github is online?");
my $isGithubDead = isGithubDead();
if ($isGithubDead) {
	submitKPI('crp-scmtools-03.corp.ebay.com', 'Github_Service_Status', '0', time());
	my $i = 30;
	while(isGithubDead() && $i) {
		sleep 1;
		$i--;
	}
	if (!$i) {
		logit("WARNING: Github seems to be offline - $isGithubDead\n");
		# myExit(11);
		myExit(0);
	}
} else {
	submitKPI('crp-scmtools-03.corp.ebay.com', 'Github_Service_Status', '1', time());
}

# read the data files, if any
# logit("Reading lsh data files");
if (!process_lsh_data_files()) {
	logit("WARNING: No lsh data to process - exiting");
	myExit(0);
}


# get data from db and fill the caches
# logit("Dumping bridge info");
if (!get_cc_git_bridge_dump()) {
	print "ERROR: Unable to get info about CC bridge - exiting\n\n";
	# logit("ERROR: Unable to get info about CC bridge - exiting\n\n");
	myExit(15);
}

# -----------------------------------------------------------------------------
#
#		Start multithreading code
#
# -----------------------------------------------------------------------------

my %tstate :shared;
my %processed :shared;
my @processTheseItems = getToDoList();
my %synced_cc_branches :shared;

# dynamically set number of threads based on how many vobs were modified
my @data = @cache_lsh_data_files;
foreach(@data) {
	chomp;
	my ($timestamp, $op, $uuid, $ver, $vob) = split(/\|/, $_);
	$modifiedVobs{$vob} = 1;
}
my $numberModifiedVobs = scalar (keys %modifiedVobs);
$threads = $maxThreads < $numberModifiedVobs ? $maxThreads : $numberModifiedVobs;
logit("Number of modified vobs = $numberModifiedVobs vs max threads = $maxThreads => using $threads threads");

# spawn threads and mkview as needed
my $threadCounter = 1;
while ($threadCounter <= $threads) {
	my $viewtag = $hostname . "_" . $appname . "_" . $threadCounter;
	$threadCounter++;
	if (getMutex($viewtag)) {
		if (!-r "/view/$viewtag") {
			dcmd("$cleartool startview $viewtag");
		}
		if (!-r "/view/$viewtag") {
			dcmd("$cleartool mkview -tag $viewtag -host $hostname.corp.ebay.com -hpath $viewstore/" . $viewtag . ".vws -gpath $viewstore/" . $viewtag . ".vws $viewstore/" . $viewtag . ".vws");
			dcmd("$cleartool startview $viewtag");
		}
		threads->create("processItems", $viewtag);
	}
	sleep 1 if $threadCounter < $threads;
}
logit("Completed spawning views");

my $is_running = 1;
while($is_running) {
	my $state = "STATE:\n";
	$is_running = 0;
	foreach(sort keys %tstate) {
		if ($tstate{$_}) {
			$is_running++;
		}
		$state .= "  $_ = " . $tstate{$_} . "\n";
	}
	logitnow($state);
	print $state if $debug && !$nostate;
	sleep $is_running if $is_running;
}

# -----------------------------------------------------------------------------
#
# 		End multithreading code
#
# -----------------------------------------------------------------------------

foreach(sort keys %tstate) {
	clearMutex($_);
}
my @threadsList = threads->list();
foreach(@threadsList) {
	$_->join();
}

# Mark branches as synced
foreach(keys %synced_cc_branches) {
	get($cc2git_url . "?OP=cc_sync&cc_branch=$_");
}

# Track how long it takes to run this thing
myExit(0);


# -----------------------------------------------------------------------------
#
# 		SUBROUTINES
#
# -----------------------------------------------------------------------------

sub processItems {
	my ($viewtag) = @_;
	my $t1 = time();
	my $p = 0;
	my $v = 0;
	my $c;
	my $out;
	my $ccVob = getNextItem();
	my $mapSource;
	my $gitRepo;
	my %seen;

	# logit("Processing $ccVob in $viewtag");

	while ($ccVob) {
		{
			lock %processed;
			lock %tstate;
			$tstate{$viewtag} = $ccVob;
			$processed{$ccVob} = 1;
		}

		$ccVob = sanitizeString($ccVob);
		chomp $ccVob;
		my @targetRepos = ($ccVob);
		if ($ccVob ne mapVob2Repo($ccVob)) {
			push(@targetRepos, mapVob2Repo($ccVob));
		}
		# logit("vob:$ccVob maps to repo:" . mapVob2Repo($ccVob));

		foreach(@targetRepos) {
			%seen = ();
			my $targetRepo = $_;
			# logit("Testing for target repo $targetRepo");
			# print Dumper(%cache_dirmap);
			my @mapSources = grep { $cache_dirmap{$_} =~ /$targetRepo/ } keys %cache_dirmap;
			if (@mapSources) {
				$mapSource = $mapSources[0];
				$gitRepo = mapVob2Repo($ccVob);
			} else {
				$mapSource = $ccVob;
				$gitRepo = $ccVob;
			}
			# logit("Using mapping $mapSource -> $gitRepo");

			# get list of branches that are present in the data file
			# cross check to get the 'short-list'
			# only process those branches, if any
			my $relevant = 0;
			my $relevants;
			my @data = @cache_lsh_data_files;
			foreach(@data) {
				chomp;
				my $line = $_;
				next if !$line;

				my ($timestamp, $op, $uuid, $ver, $vob) = split(/\|/, $line);
				# skip these events
				if ($ver =~ /.*\/(\S+)\/\d+$/) {
					# print "$ver matches $1\n" if $debug;
					if (!$cache_branch_list{$1}) {
						# print "Nope not in branch list - $line\n" if $debug;
						next;
					}
				}
				if ($ver =~ /\/0$/) {
					# print "Skipping version 0 - $line\n" if $debug;
					next;
				}
				if ($vob ne $ccVob) {
					# print "Skipping cos $vob not related to current vob ($ccVob) - $line\n" if $debug;
					next;
				}
				# print "Yep, $line is relevant, relevant = $relevant\n" if $debug;
				$relevants .= "  $line\n" if $line;
				$relevant++;
			}
			# print "Relevants = $relevant\n";

			if ($relevant) {
				logit("There are $relevant relevant lines for $ccVob");
				if ($clean && $gitRepo && -d "$repo_root/$gitRepo") {
					logit("Cleaning (ie deleting) repo $gitRepo");
					system("rm -rf $repo_root/$gitRepo");
				}

				if (!-d "$repo_root/$gitRepo") {
					my $lsremote = dcmd("$git ls-remote git\@github.corp.ebay.com:$org/$gitRepo");
					if (`$git ls-remote git\@github.corp.ebay.com:$org/$gitRepo 2>/dev/null`) {
						chdir($repo_root);
						my $c = "$git clone git\@github.corp.ebay.com:$org/$gitRepo";
						logit("Cloning $gitRepo cos it doesn't exist at $repo_root/$gitRepo\n$c\n");
						my $out = `$c`;
						logit($out);

						# remove the working directory stuff
						if (chdir("$repo_root/$gitRepo")) {
							logit("Deleting $repo_root/$gitRepo");
							$c = "ls -A | grep -v .git | xargs rm -rf";
							logit("$c\n" . `$c`);
							chdir($repo_root);
						} else {
							logit("Unable to chdir to $repo_root/$gitRepo");
						}

						# double check that the clone worked
						if (!-x "$repo_root/$gitRepo") {
							logit("ERROR: something went wrong trying to clone $gitRepo from github");
							$relevant = 0;
						}
					} else {
						# logit("Skipping $gitRepo because it doesn't exist and cannot be cloned from github");
						$relevant = 0;
					}
				} else {
					# logit("OK, $gitRepo has already been cloned");
				}
			}


			# if there are no relevant lines in the data file, then we can skip processing this vob/branch
			if ($relevant) {
				# refresh relevant tags
				logit("There are $relevant relevant lines for $ccVob using view $viewtag\n$relevants");

				# if this is a reset branch scenario, remove the branch and refs
				if ($resetCCBranch && $targetCCBranch) {
					$targetGitBranch = $cache_branch_list{$targetCCBranch};
					logit("Resetting branch $targetCCBranch -> $targetGitBranch");

					$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git branch -D $targetGitBranch 2>&1";
					dcmd($c);

					$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git push --delete origin $targetGitBranch 2>&1";
					dcmd($c);

					$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git update-ref -d refs/heads/$targetGitBranch 2>&1";
					dcmd($c);
				}

				# remove stuff from the working directory
				chdir("$repo_root/$gitRepo");
				dcmd("ls -A $repo_root/$gitRepo | grep -v .git | xargs rm -rf");
				chdir($repo_root);

				$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git fetch --prune --tags --all 2>&1";
				dcmd($c);

				foreach(keys %cache_branch_list) {
					my %comments;
					my $cc_branch = $_;
					my $number_of_changes = 0;
					my @data = @cache_lsh_data_files;
					my $is_relevant_branch = 0;
					foreach(@data) {
						if (/[\\\/]$cc_branch[\\\/]\d+/ && /\|$ccVob/) {
							$is_relevant_branch = 1;
							print "$cc_branch is a relevant branch for $ccVob because of line: $_\n" if $debug;
							last;
						}
					}

					IS_RELEVANT: {
						{ lock %tstate; $tstate{$viewtag} = "is_relevant $ccVob"; }

						if ($is_relevant_branch) {
							logitnow("Processing $cc_branch\@$ccVob");
							{ lock %tstate; $tstate{$viewtag} = "Processing $cc_branch\@$ccVob"; }

							my $git_branch = $cache_branch_list{$cc_branch};
							my $cc_label = $cache_ccbranch_label{$cc_branch};
							if (!setcs($viewtag, $cc_branch, $cc_label)) {
								logit("ERROR: Unable to setcs for view=$viewtag, branch=$cc_branch, base=$cc_label");
							}

							logitnow("Checking branch git $git_branch\@$gitRepo");
							{ lock %tstate; $tstate{$viewtag} = "Checking branch git $git_branch\@$gitRepo"; }

							if (!does_git_branch_exist($git_branch, $gitRepo)) {
								# xxx where to branch from?
								# 1. existing remote branch, 2. base, 3. fail
								if(dcmd("$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git show-ref refs/remotes/origin/$git_branch")) {
									logit("Creating branch from refs/remotes/origin/$git_branch");
									dcmd("$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git branch $git_branch refs/remotes/origin/$git_branch");

								} elsif (dcmd("$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git show-ref refs/tags/$cc_label")) {
									logit("Creating branch from $git_branch refs/tags/$cc_label");
									dcmd("$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git branch $git_branch refs/tags/$cc_label");

								} elsif (dcmd("$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git show-ref refs/remotes/origin/master")) {
									logit("Creating branch from $git_branch refs/remotes/origin/master");
									dcmd("$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git branch $git_branch refs/remotes/origin/master");

								} else {
									logitnow("ERROR: Unable to determine where to branch off for repo=$gitRepo branch=$cc_branch base=$cc_label");
									last IS_RELEVANT;
								}
							}

							if(dcmd("$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git show-ref refs/remotes/origin/$git_branch")) {
								$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git reset --quiet --mixed refs/remotes/origin/$git_branch";
								dcmd($c);
							}

							# prepare git tree
							logitnow("Preparing git tree $git_branch\@$gitRepo");
							{ lock %tstate; $tstate{$viewtag} = "Preparing git tree $git_branch\@$gitRepo"; }

							$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git show-ref refs/heads/$git_branch";
							$out = dcmd($c);
							my $parentSha1;
							if ($out =~ /(\S+) refs/) {
								$parentSha1 = $1;
							}
							if (!$parentSha1) {
								logitnow("ERROR: Unable to get parent SHA-1 for refs/heads/$git_branch in $gitRepo:\n$out");
								last IS_RELEVANT;
							}
							$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git cat-file -p refs/heads/$git_branch";
							$out = dcmd($c);
							if ($out !~ /tree (\S+)/) {
								logitnow("ERROR: Unable to get tree for refs/heads/$git_branch in $gitRepo:\n$out\n");
								last IS_RELEVANT;
							}
							my $tree = $1;

							logitnow("Processing lsh data for $git_branch\@$gitRepo");
							{ lock %tstate; $tstate{$viewtag} = "Processing lsh data for $git_branch\@$gitRepo"; }
							
							#xxx debugging why main@au always hangs
							my $vv = 0;
							if ($git_branch eq 'main' && $gitRepo eq 'au') {
								$vv = 1;
								logitnow("#main\@au - debugging enabled") if $vv;
							}

							@data = @cache_lsh_data_files;
							foreach(@data) {
								chomp;
								my $vob;
								my $line = $_;
								logitnow("#main\@au - line = $line") if $vv;
								my ($timestamp, $op, $uuid, $ver, $vob) = split(/\|/, $line);
								my $has_errors = 0;

								# skip these events
								if ($vob ne $ccVob) {
									# print "Skipping cos not related to current vob ($ccVob) - $line\n" if $debug;
									next;
								}
								if ($ver !~ /\/$cc_branch\/\d+$/) {
									# print "Skipping because not related to brtype:$cc_branch - $line\n" if $debug;
									next;
								}
								if ($ver =~ /\/0$/) {
									# print "Skipping version 0\n" if $debug;
									next;
								}
								if ($ver =~ /CHECKEDOUT/) {
									# print "Skipping checked out version\n" if $debug;
									next;
								}
								if (!verify_op($op)) {
									logitnow("ERROR: Unhandled op '$op' found in lshistory output for vob $vob\n\n");
									$has_errors++;
								} else {
									switch($op) {
										case ['create version' , 'destroy version on branch' , 'import file element'] {
											logitnow("#main\@au - uuid_to_pn_file($uuid, $vob, $viewtag)") if $vv;
											my @aliases = uuid_to_pn_file($uuid, $vob, $viewtag);
											foreach(@aliases) {
												chomp;
												next if !$_;
												if (!/$mapSource/) {
													logit("Skipping $_ because it does not match $mapSource");
													next;
												}
												# print "Alias = $_\n";
												logitnow("\t  +f " . $_);
												if (sync_path("/view/$viewtag" . $_)) {
													$comments{$_} = 1;
													$number_of_changes++;
												} else {
													$has_errors++;
												}
											}
										}

										case ['create directory version' , 'import directory element'] {
											logitnow("#main\@au - uuid_to_pn_dir($uuid, $vob, $viewtag)") if $vv;
											my @aliases = uuid_to_pn_dir($uuid, $vob, $viewtag);
											foreach(@aliases) {
												chomp;
												next if !$_;
												if (!/$mapSource/) {
													logit("Skipping $_ because it does not match $mapSource");
													next;
												}
												logitnow("\t  +d " . $_);
												my ($pn, $xpn) = split(/\|/, $_);
												if (sync_dir($pn, $xpn)) {
													$comments{"$pn"} = 1;
													$number_of_changes++;
												} else {
													$has_errors++;
												}
											}
										}

										else {
											logitnow("ERROR: Unhandled lsh op '$op' found in switch statement\n\n");
											$has_errors++;
										}
									}
								}
								if ($has_errors) {
									print "ERROR: Unable to process lsh line: $line\n";
								}
							}

							# collate comments
							my $comment;
							my $commentLines = 0;
							foreach(keys %comments) {
								$commentLines++;
								if (($commentLines > $maxCommentLines) || (length($comment) > $maxCommentLength)) {
									$comment .= '....';
									last;
								} else {
									s/.*\/vobs\//\//;
									$comment .= "$_\n";
								}
							}
							$comment = localtime() . " - $comment";
							chomp $comment;

							logitnow("#main\@au - changes=$number_of_changes force=$force") if $vv;
							# save changes to git, commit, push
							if ($number_of_changes || $force) {
								$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git write-tree";
								my $treeHash = dcmd($c);

								$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git commit-tree  $treeHash -p $parentSha1 -m \"$comment\"";
								my $commitID = dcmd($c);

								if ($commitID =~ /Please tell me who you are/s) {
									logit("Fixing config...");
									$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git config --add user.name ccadmin && $git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git config --add user.email ccadmin\@ebay.com";
									dcmd($c);

									logit("Trying commit again");
									$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git commit-tree  $treeHash -p $parentSha1 -m \"$comment\"";
									$commitID = dcmd($c);
								}

								# are there any differences between the new and old commits?
								$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git diff --name-status $commitID $parentSha1";
								$out = dcmd($c);
								if (!$out) {
									logit("No changes - reverting head to previous commit");
									$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git reset --quiet --mixed refs/remotes/origin/$git_branch";
									dcmd($c);
								} else {
									$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git update-ref refs/heads/$git_branch $commitID";
									dcmd($c);

									$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git reset --quiet --mixed HEAD";
									dcmd($c);

								}
								push_to_git($viewtag, $git_branch, $gitRepo);
							} else {
								logit("No changes found in '$cc_branch' cc branch");
							}
							$number_of_changes = 0;


							# mark that this branch was synced
							{
								lock %synced_cc_branches;
								$synced_cc_branches{$cc_branch} = 1;
							}
							logitnow("Completed $cc_branch\@$ccVob");
						}
						{ lock %tstate; $tstate{$viewtag} = "after is_relevant $ccVob"; }
					}
				}
				# logit("End Processing '$ccVob' vob/repo");

				# record the lsh time if needed
				open(LSH, "< $tmpdir/$ccVob.time");
				my $lshTime = <LSH>;
				close LSH;
				chomp $lshTime;

				my $commitTime = dcmd("$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git log --all --format=\"\%at\" -1");
				if ($commitTime < $lshTime) {
					$lshTime = $commitTime;
					logit("LSH Time = $lshTime  Commit Time = $commitTime  =>  Rolling back lsh time to $lshTime - " . localtime($lshTime));
					open(LSH, "> $tmpdir/$ccVob.time");
					print LSH $lshTime;
					close LSH;
				} else {
					logit("LSH Time = $lshTime  Commit Time = $commitTime  =>  Leaving lsh time at $lshTime - " . localtime($lshTime));
				}
			}
		}




		clearMutex($ccVob);
		$ccVob = getNextItem();
	}

	{
		# mark this thread as completed (ie tstate = 0)
		lock %tstate;
		$tstate{$viewtag} = 0;
	}
	clearMutex($viewtag);
	return;


	# =============================================================================
	#
	# subroutines for syncing a file or a dir
	#
	# =============================================================================

	sub sync_path {
		my ($path) = @_;
		$path =~ s/\/\.\//\//;
		$path =~ s/\/\//\//g;
		logit("sync_path($path)");

		if ($seen{$path}) {
			logit("Already synced $path - skipping");
			return 1;
		}

		# sym links have a different format, so check for that first
		if ($path =~ /(.*) \-\> (.*)/) {
			return sync_symlink($1, $2);
		}

		# not a symlink? so what is it? file? dir?
		my $type = `$cleartool desc -fmt "%m" "$path"`;
		chomp $type;
		if ($type eq 'version' || $type eq 'file element') {
			return sync_file($path);
		}
		if ($type eq 'directory version') {
			return sync_dir($path);
		}

		# if we reach here, we don't know what it is
		print "ERROR: sync_path($path): Unhandled type='$type' for path '$path'\n";
		return 0;
	}

	sub sync_symlink {
		my ($from, $to) = @_;
		$from = map_path_to_git($from);
		logit("Symlink $from -> $to");

		$from =~ s/$repo_root\/$gitRepo\///;

		my $tmpfile = $to;
		$tmpfile =~ s/\W/\_/g;
		$tmpfile = "$tmpdir/$tmpfile";
		open (SYMLINK, "> $tmpfile");
		print SYMLINK $to;
		close SYMLINK;

		if (-f $tmpfile) {
			$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git hash-object -w $tmpfile";
			my $hashObject = dcmd($c);

			my $mode = 120000; # mode = 100644 or 100755 or 120000 (symlink)
			$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git update-index --verbose --add --cacheinfo $mode $hashObject \"$from\"";
			dcmd($c);
		}

		unlink $tmpfile;
	}

	sub sync_file {
		my ($file) = @_;
		logit("sync_file($file)");

		if ($seen{$file}) {
			logit("Already synced $file - skipping");
			return 1;
		}
		$seen{$file} = 1;

		# do not sync files >50MB
		my $filesize = -s $file;
		$filesize = $filesize/1000000;
		if ($filesize >= 50) {
			logit("File $file is $filesize MB - skipping large file");
		} else {
			my $git_path = map_path_to_git($file);
			logit("Copy $file -> $git_path");
			$git_path =~ s/$repo_root\/$gitRepo\///;

			if (-f $file) {
				$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git hash-object -w \"$file\"";
				my $hashObject = dcmd($c);

				my $mode = 100755; # mode = 100644 or 100755 or 120000 (symlink)
				$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git update-index --verbose --add --cacheinfo $mode $hashObject \"$git_path\"";
				dcmd($c);
			}
		}

		return 1;
	}

	sub sync_rename {
		my ($dir, $file_1, $file_2) = @_;
		# my $git_dir = map_path_to_git($dir);
		logit("Rename $dir/$file_1 to $dir/$file_2");
		my $success = 0;

		$success += sync_delete("$dir/$file_1");
		$success += sync_path("$dir/$file_2");
		if ($success !=2) {
			print "ERROR: Unable to sync_rename($dir, $file_1, $file_2)\n";
			return 0;
		} else {
			return 1;
		}
	}

	sub sync_delete {
		my ($path) = @_;
		my $git_path = map_path_to_git($path);
		logit("Delete $git_path");
		$git_path =~ s/$repo_root\/$gitRepo\///;

		$c = "$git --work-tree=$repo_root/$gitRepo --git-dir=$repo_root/$gitRepo/.git update-index --verbose --force-remove \"$git_path\"";
		dcmd($c);

		return 1;
	}

	sub sync_dir {
		my ($dir, $xdir) = @_;
		my $has_errors = 0;
		logit("sync_dir($dir, $xdir)");

		# my $git_path = map_path_to_git($dir);
		$xdir = $dir if !$xdir;

		$c = "$cleartool diff -diff_format -pred \"$xdir\" 2>&1";
		my @diff = split(/\n/, dcmd($c));
		my $op;
		my $file_1;
		my $file_2;
		my $lineNumber = 0;
		foreach(@diff) {
			$lineNumber++;
			print "Processing line $lineNumber: $_\n" if $debug;
			if (/\[ (\S.*\S) \]/) { # "added" or "deleted" or "renamed to"
				# if we see an operation line, that means we need to reset the op and associated params
				# but if the op should already have been reset when it was executed, so this means that something went wrong!
				if ($op) {
					print "ERROR: Unhandled op '$op' in line $lineNumber with params f1=$file_1 f2=$file_2 in sync_dir($dir,$xdir)\n\n";
					$has_errors ++;
				} else {
					$op = $1;
					$file_1 = '';
					$file_2 = '';
					print "Setting op to '$op'\n" if $debug;
					if (!verify_op($op)) {
						print "ERROR: Unhandled op '$op' in diff dir output\n\n";
					}
				}
				next;
			}

			if (/[\<\>]\s+(\S.*\S)\s+\-\-/ || /[\<\>]\s+(\S.*\S)\s+\d{4}\-\d{2}\-\d{2}/) {
				my $foundfile = $1;
				print "Found file $foundfile\n" if $debug;
				if ($file_1) {
					$file_2 = $foundfile;
					print "Setting f2 to $file_2\n" if $debug;
				} else {
					$file_1 = $foundfile;
					print "Setting f1 to $file_1\n" if $debug;
				}
			} else {
				print "Didn't file f1 or f2 from line = $_\n"  if $debug;
			}

			if (/---/) {
				# this is just a line separator, so ignore it
			}

			if (($op eq 'added' && $file_1)
					|| ($op eq 'deleted' && $file_1)
					|| ($op eq 'renamed to' && $file_1 && $file_2)
					|| ($op eq 'Link text changed from' && $file_1 && $file_2)
					|| ($op eq 'Object changed from' && $file_1 && $file_2)
				) {
				print "processing op='$op' f1='$file_1' f2='$file_2'\n" if $debug;
				switch($op) {
					case 'added' {
						logit("sync_path($dir/$file_1)");
						if (!sync_path("$dir/$file_1")) {
							print "ERROR: sync_path(\"$dir/$file_1\")\n";
							$has_errors++;
						}
					}

					case 'deleted' {
						logit("sync_delete($dir/$file_1)");
						if (!sync_delete("$dir/$file_1")) {
							print "ERROR: sync_delete(\"$dir/$file_1\")\n";
							$has_errors++;
						}
					}

					case 'renamed to' {
						logit("sync_rename($dir, $file_1, $file_2)");
						if (!sync_rename($dir, $file_1, $file_2)) {
							print "ERROR: sync_rename($dir, $file_1, $file_2)\n";
							$has_errors++;
						}
					}

					case 'Object changed from' {
						# print "sync_file($dir/$file_1)\n" if $debug;
						# sync_file("$dir/$file_1");
						logit("sync_path($dir/$file_1)");
						if (!sync_path("$dir/$file_1")) {
							print "ERROR: sync_path(\"$dir/$file_1\")\n";
							$has_errors++;
						}
					}

					case 'Link text changed from' {
						if ($file_2 =~ /(.*) \-\> (.*)/) {
							my $link = $1;
							my $target = $2;
							logit("sync_delete(\"$dir/$link\")");
							sync_delete("$dir/$link");

							logit("sync_symlink(\"$dir/$link\", \"$target\")");
							if (!sync_symlink("$dir/$link", "$target")) {
								print "ERROR: sync_symlink(\"$dir/$link\", \"$target\")\n";
								$has_errors++;
							}
						}
					}

					else {
						print "ERROR: unknown op '$op' in diff output\n\n";
						$has_errors++;
					}
				}

				# print "Resetting op, f1 and f2 to null\n" if $debug;
				$op = '';
				$file_1 = '';
				$file_2 = '';
			}
		}
		if ($has_errors) {
			print "ERROR: sync_dir($dir,$xdir)\n";
			foreach(@diff) {
				chomp;
				print "\t$_\n";
			}
			logit("sync_dir($dir,$xdir) = 0");
			return 0;
		} else {
			logit("sync_dir($dir,$xdir) = 1");
			return 1;
		}
	}

	# given a vob, map it to a git repo path (eg v3core -> /whatever/repos/v3core)
	sub map_path_to_git {
		my ($path) = @_;
		my $original = $path;
		$path =~ s/\\/\//g; # all forward slashes only
		$path =~ s/^\/view\/.*\/vobs\//$repo_root\//; # /view/blah/vobs/ -> /pools04/repos/blah/
		$path =~ s/^\/vobs\//$repo_root\//; # /vobs/ -> /pools04/repos/blah/
		if ($cache_dirmap{$mapSource}) {
			my $mapTarget = $cache_dirmap{$mapSource};
			$path =~ s/\/$mapSource\//\/$mapTarget\//;
			logit("Mapping $original --> $path");
		}
		return $path;
	}

	sub mapVob2Repo {
		my $vob = shift;
		get_cc_git_bridge_custom_dir_maps();
		foreach(keys %cache_dirmap) {
			my $key = $_;
			if (($vob eq $key) || ($key =~ /$vob\//)) {
				my $ret = $cache_dirmap{$key};
				# print "xxx: mapping $vob to $ret because of $key\n";
				return $ret;
			}
		}
		return $vob;
	}
}

sub getNextItem {
	foreach(@processTheseItems) {
		chomp;
		next if /TeamSCM/;
		my $resource = sanitizeString($_);
		next if $processed{$resource};
		{
			lock %processed;
			$processed{$resource} = 1;
		}
		if (!getMutex($resource)) {
			print "$resource is locked\n" if $debug;
			next;
		}
		return $resource;
	}
	return 0;
}

sub getToDoList {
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

sub process_lsh_data_files {
	if (!@cache_lsh_data_files) {
		opendir(DIRH, $tmpdir);
		my @dir = readdir(DIRH);
		closedir DIRH;

		foreach(@dir) {
			chomp;
			next unless /\.txt$/;

			my $f = "$tmpdir/$_";
			print "Reading $f\n" if $debug;
			open(DATA, "< $f");
			while(<DATA>) {
				chomp;
				my $line = $_;
				$line =~ s/^\s*//g;
				$line =~ s/\s*$//g;
				my ($timestamp, $op, $uuid, $ver, $vob) = split(/\|/, $line);

				if (!($timestamp && $op && $uuid && $ver && $vob)) {
					# print "x ignore bad data - $line\n";
					next;
				}

				# don't process stuff that hasn't been checked in yet
				if ($ver =~ /CHECKEDOUT/) {
					# print "x ignore CHECKEDOUT - $line\n";
					next;
				}

				my $is_verified = verify_op($op);
				if ($is_verified == 0) {
					# if we hit this, I need to decide whether or not to support this op
					print "WARNING: Don't know how to handle this op '$op': $line\n";
				}
				if ($is_verified < 0) {
					# ignored ops
					# print "x ignore op - $line\n";
					next;
				}
				if ($is_verified > 0) {
					# supported op
					print "+ $line\n" if $debug;
					push @cache_lsh_data_files, $line;
					next;
				}
			}
			close DATA;

			# delete the lsh file if it is processed with no errors
			unlink $f;
		}
	}
	return @cache_lsh_data_files;
}

sub get_cc_git_bridge_dump {
	my $url = "$cc2git_url" . '?OP=list_cc_branches&COMPACT=1&enabled=1';
	my $i = 3;
	my $contents;
	my $log_this;
	while($i--) {
		$contents = get($url);
		if ($contents) {
			if (${decode_json($contents)}{'data'}) {
				my @arrayOfHashes = @{${decode_json($contents)}{'data'}};

				my $longest_cc = 0;
				my $longest_git = 0;
				foreach(@arrayOfHashes) {
					my %hash = %{$_};
					next if ($hash{'enabled'} == 0);
					$longest_cc	 = length($hash{'cc_branch'})	> $longest_cc  ? length($hash{'cc_branch'})	 : $longest_cc;
					$longest_git = length($hash{'git_branch'})	> $longest_git ? length($hash{'git_branch'}) : $longest_git;
				}

				foreach(@arrayOfHashes) {
					my %hash = %{$_};
					next if ($hash{'enabled'} == 0);
					if ($targetCCBranch) {
						$cache_branch_list{$hash{'cc_branch'}} = $hash{'git_branch'} if $hash{'cc_branch'} eq $targetCCBranch;
					} else {
						$cache_branch_list{$hash{'cc_branch'}} = $hash{'git_branch'};
					}
					$cache_ccbranch_label{$hash{'cc_branch'}} = $hash{'base'};
					$log_this .= "	" . sprintf("%-" . ($longest_cc + 3) . "s", "cc:" . $hash{'cc_branch'}) . " -> " . sprintf("%-" . ($longest_git + 4) . "s", "git:" . $hash{'git_branch'}) . " base:" . $hash{'base'} . "\n";
				}
				logit("$url\n$log_this");

				if (%cache_branch_list) {
					return 1;
				} else {
					print "WARNING: Unable to get list of ClearCase branches from $url:\n$contents\n\n";
				}
			} else {
				print "WARNING: Got a null response from $url:\n$contents\n";
			}
		}
		sleep 5;
	}
	print "ERROR: Unable to read CC branches from $url even after 3 tries\n";
	return 0;
}

sub get_cc_git_bridge_custom_dir_maps {
	my $url = "$cc2git_url" . '?OP=list_cc2git_dirmaps';
	my $contents = get($url);
	if ($contents) {
		if (${decode_json($contents)}{'data'}) {
			my @arrayOfHashes = @{${decode_json($contents)}{'data'}};
			foreach(@arrayOfHashes) {
				my %hash = %{$_};
				next if ($hash{'enabled'} == 0);
				$cache_dirmap{$hash{'source'}} = $hash{'target'};
			}
			if (%cache_dirmap) {
				return 1;
			} else {
				print "WARNING: Unable to get list of ClearCase branches from $url:\n$contents\n\n";
				return 0;
			}
		}
	}
}

sub setcs {
	my ($viewtag, $br, $base) = @_;
	logit("setcs($viewtag, $br, $base)");

	$base = 'main' if !$base;
	my $csfile = "$tmpdir/$viewtag.$br.cs";
	my $cs;
	my $timerule = "20120629T13:01:59";
	my ($sec,$min,$hour,$mday,$mon,$year,$wday,$yday,$isdst) = localtime($t);
	$year += 1900;
	$mon = sprintf("%02d", ++$mon);
	$mday = sprintf("%02d", $mday);
	$hour = sprintf("%02d", $hour);
	$min = sprintf("%02d", $min);
	$sec = sprintf("%02d", $sec);
	my $timerule = "$year$mon$mday" . 'T' . $hour . ':' . $min . ':' . $sec;


	if ($br eq 'main' && $base eq 'main') {
		$cs = "	element * CHECKEDOUT\n"
			. " element * /main/LATEST -time $timerule\n";
	} elsif ($base eq 'main') {
		$cs = "	element * CHECKEDOUT\n"
			. "	element lost+found -none\n"
			. "	element * .../$br/LATEST -time $timerule\n"
			. "	element * /main/LATEST -time $timerule\n";
	} else {
		$cs = "	element * CHECKEDOUT\n"
			. "	element lost+found -none\n"
			. "	element * .../$br/LATEST -time $timerule\n"
			. "	element * $base\n"
			. "	element * /main/0\n";
	}
	logit("configspec =\n$cs");

	open(CS, "> $csfile");
	print CS $cs;
	close CS;
	my $c = "cd /view/$viewtag && $cleartool setcs -tag $viewtag $csfile";
	my $ret = system($c);
	unlink $csfile;
	if ($ret) {
		print "ERROR: Unable to setcs for $viewtag:\n$cs\n";
		logit("setcs($viewtag, $br, $base) = 0");
		return 0;
	} else {
		logit("setcs($viewtag, $br, $base) = 1");
		return 1;
	}
}



# =============================================================================
#
# subroutines for copying files from CC to Git
#
# =============================================================================

sub isGithubDead {
	my $url1 = "https://github.corp.ebay.com/status";
	logit("Querying github status via $url1");

	my $content = `wget -q -O - "$@" $url1`;
	# my $content = get($url1);

	chomp $content;
	if (!$content) {
		$content = "No response from $url1";
	}

	logit("Querying github status via $url1 = '$content'");
	if ($content =~ /GitHub lives/) {
		return 0;
	} else {
		return $content;
	}
}

sub uuid_to_pn_file {
	my ($dbid, $vob, $viewtag) = @_;
	my $c = "cd /view/$viewtag && $cleartool desc -fmt \"%[aliases]QCp\" dbid:$dbid\@/vobs/$vob 2>&1";
	my @out = split(/\"\,\s/, dcmd($c));
	if (!@out) {
		$c = "cd /view/$viewtag && $cleartool desc -fmt \"%En\" dbid:$dbid\@/vobs/$vob 2>&1";
		@out = split(/\,\s/, dcmd($c));
	}
	my @ret;
	if (@out) {
		foreach(@out) {
			s/\"//g; # remove quotes around filename
			if (/\@\@/) {
				logit("WARNING: uuid_to_pn_file(): Ignoring extended pathname $_");
				$_ = undef;
			}
			push(@ret, $_) if $_;
		}
	}
	if (@ret) {
		if ($debug) {
			print "Aliases =\n";
			foreach(@ret) {
				print "  *  $_\n";
			}
		}
	} else {
		logit("uuid_to_pn(): Unable to determine pathname for dbid:$dbid\@/vobs/$vob");
	}
	return @ret;
}

sub uuid_to_pn_dir {
	my ($dbid, $vob, $viewtag) = @_;
	my $c = "cd /view/$viewtag && $cleartool desc -fmt \"%En|%Xn\" dbid:$dbid\@/vobs/$vob";
	my $ret = dcmd($c);
	chomp $ret;
	if ($ret =~ /\@\@.*\|/) {
		logit("WARNING: uuid_to_pn_dir(): Ignoring extended pathname $ret");
		$ret = undef;
	}
	if (!$ret) {
		logit("WARNING: uuid_to_pn_dir(): Unable to get path for dbid:$dbid in $vob");
		$ret = undef;
	}
	return $ret;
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

# =============================================================================
#
# subroutines for git operations
#
# =============================================================================

sub does_git_branch_exist {
	my ($br, $repo) = @_;
	my $ret;
	logit("does_git_branch_exist($br, $repo)");
	my $c = "$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git show-ref refs/heads/$br";
	logit($c);
	my $out = `$c`;
	logit($out);
	if ($out) {
		$ret = 1;
	} else {
		$ret = 0
	}
	logit("does_git_branch_exist($br, $repo) = $ret");
	return $ret;
}


sub push_to_git {
	my ($viewtag, $br, $item) = @_;
	logit("push_to_git($viewtag, $br, $item,)");
	my $c;
	my $out;
	my $ret = 0;
	if (-d "$repo_root/$item") {
		$ENV{'HOME'} = $home;

		my $c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git config --unset-all user.name";
		dcmd($c);

		$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git config --add user.name ccadmin\@ebay.com";
		dcmd($c);

		# $c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git config --global --unset user.name";
		# dcmd($c);

		# $c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git config --global --add user.name ccadmin\@ebay.com";
		# dcmd($c);

		# my $c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git push --quiet origin $br 2>&1";
		$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git push origin $br 2>&1";
		$out = dcmd($c);
		print "Git Output =\n$c\n$out\n" if $?;

		# always push main to CLEARCASE/entities
		if ($br eq 'main' && $item eq 'entities') {
			print "Pushing $item/$br to CLEARCASE org also\n" if $?;
			$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git push git\@github.scm.corp.ebay.com:CLEARCASE/entities $br 2>&1";
			$out = dcmd($c);
			print "Git Output =\n$c\n$out\n" if $?;
		}
		$ret = 1;
	} else {
		print "Unable to cd to $repo_root/$item - $!\n\n" if $debug;
		$ret = 0;
	}
	logit("push_to_git($viewtag, $br, $item) = $ret");
	return $ret;
}


# =============================================================================
#
# subroutines for mutex manipulations
#
# =============================================================================

sub myExit {
	my ($exit) = @_;
	clearMutex($appname);
	my $starttime = $t;
	$t = sprintf("%3d", (time() - $t));
	$threads = sprintf("%2d", $threads);
	logit("Time taken = $t sec using $threads threads");

	my $s;
	$s .= $logoutput if %modifiedVobs;
	$s .= strftime($timeFormat, localtime($starttime)) . ' - ' . strftime("%R:%S", localtime()) . "\tpid:$ppid\tthreads:$threads\ttimetaken:$t sec\texit:$exit\n\n";

	open (FILE, ">> $appLogFile");
	print FILE $s;
	close FILE;

	# this portion should only be seen by STDOUT (ie crontab's mail function, or screen output), not logged
	if ($s =~ /fatal\:/is || $s =~ /\[rejected\]\:/is || $s =~ /ERROR\:/is) {
		print "$s\n\nPotential errors detected. You could try to resync this vob/branch:\n$resyncURL\nERRORS:\n";
		my $line = 1;
		foreach(split(/\n/,$s)) {
			chomp;
			if (/fatal\:/i || /ERROR\:/i || /\[rejected\]/i) {
				print "  Line $line: $_\n";
			}
			$line++;
		}
	}

	exit $exit;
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

sub logitnow {
	my ($s) = @_;
	$s =~ s/\s*$//g; # trim trailing spaces
	chomp $s;
	return if !$s;

	$s = "\t" . strftime("%H%M%S", localtime()) . " - $s\n";
	open (FILE, ">> $appLogFile");
	print FILE $s;
	close FILE;
}

sub logit {
	my ($s) = @_;
	chomp $s;

	# strip "Checking out files:..." message
	$s =~ s/Checking out files: .*, done.\s*//s;

	# re-word unimportant errors so that they don't get flagged
	$s =~ s/fatal\: empty ident   not allowed/empty ident   not allowed/;
	$s =~ s/fatal\: Couldn\'t find remote ref/fatal-ignored\: Couldn\'t find remote ref/;
	$s =~ s/fatal\: The remote end hung up unexpectedly/fatal-ignored\: The remote end hung up unexpectedly/;
	$s =~ s/cleartool: Error: There is no predecessor for this version/There is no predecessor for this version/;

	$s =~ s/\s*$//g; # trim trailing spaces
	return if !$s;

	$s = "\t" . strftime("%H%M%S", localtime()) . " - $s\n";
	print $s if ($debug || $is_tty);
	lock $logoutput;
	$logoutput .= $s;
}

sub submitKPI {
	my ($h, $n, $v, $t) = @_;
	my $kpiURL	= "http://crpview02.corp.ebay.com/kpi/put.pl";
	$kpiURL .= "?h=$h&n=$n&v=$v&t=$t";
	my $g = get($kpiURL);
	print "$kpiURL -> $g\n" if $debug;
	chomp $g;
	return $g;
}



sub dcmd {
	my ($s) = @_;
	my $retries = 3;
	my $ret = 1;
	my $out;
	do {
		logit("CMD = $s");

		$out = `$s 2>&1`;
		$ret = $?;
		chomp $out;
		# xxx ignored error messages
		logit($out) if $out;
		$? = $ret;
		$retries--;
		sleep 5;
	} while ($retries && $ret);

	return $out;
}

# http://stackoverflow.com/questions/6955191/how-do-i-check-if-a-perl-script-is-running-in-a-terminal
sub isatty() { no autodie; my $isatty = open(my $tty, '+<', '/dev/tty'); return $isatty; }
