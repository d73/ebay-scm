# runs every time there is a rebase
# rebases the git branches to the appropriate tag

# optimize - only do repos where the branch and tag exists
# show time taken
# error reporting??

use strict;
use Switch;
use Fcntl; # sysopen
use threads;
use threads::shared;
use Getopt::Long;
use LWP::Simple;
use POSIX;
use JSON;
use File::Copy;
use File::Path;

# paths and stuff
my $appname		= 'cc2git';
my $cleartool	= '/usr/atria/bin/cleartool';
my $git			= '/usr/local/bin/git';
my $rootDir		= '/ebay/html/cc2git';
my $tmpdir		= "$rootDir/tmp";
my $cc2git_url	= 'http://crp-scmtools-03.corp.ebay.com/cc2git';
my $repo_root	= '/ebay/repos/cc2git';
my $logfile		= "$rootDir/logs/cc_rebase.log";

# config params
my $maxThreads	= 5;
my $ppid		= $$;
my $t			= time();
my $null		= '/dev/null';

# other global vars
my $reset;
my $debug;
my $vobs;
my $branch;
my $base;
my %cache_branch_list;
my %cache_ccbranch_label;
my $hostname = `hostname`; chomp $hostname;
$hostname =~ s/\.corp\.ebay.com//;

GetOptions(
	"reset"		=> \$reset,
	"debug"		=> \$debug,
	"branch=s"	=> \$branch,
	"base=s"	=> \$base,
	"vobs=s"	=> \$vobs,
);


if (system("$git check-ref-format refs/tags/" . $base)) {
	print "ERROR: $base is not a valid Git tag";
	exit 1;
}

if (!$branch) {
	print "ERROR: -branch is required\n";
	exit 1;
}

if (!$base) {
	print "ERROR: -base is required\n";
	exit 1;
}

if (!get_cc_git_bridge_dump()) {
	print "ERROR: Unable to get info about CC bridge - exiting\n";
	exit 1;
}

if (!$cache_branch_list{$branch}) {
	# this branch is not synced with git
	exit 0;
}

clearAllMutexes() if $reset;
my $wait = 10;
while(!getMutex($appname) && $wait) {
	$wait--;
	if ($wait) {
		print "WARNING: Another $appname process is running - waiting\n" if $debug;
	} else {
		print "ERROR: Unable to get a lock - exiting\n" if $debug;
		myExit(0);
	}
	sleep 5;
}

# -----------------------------------------------------------------------------
#
#		Start multithreading code
#
# -----------------------------------------------------------------------------

my %tstate :shared;
my %processed :shared;
my @processTheseItems = getToDoList();
my %synced_branches :shared;

my $threadCounter = 1;
my $threads = $maxThreads;
while ($threadCounter <= $threads) {
	my $viewtag = $hostname . "_" . $appname . "_" . $threadCounter;
	$threadCounter++;
	if (getMutex($viewtag)) {
		if (!-r "/view/$viewtag") {
			system("$cleartool mkview -tag $viewtag -host $hostname.corp.ebay.com -hpath $tmpdir/" . $viewtag . ".vws -gpath $tmpdir/" . $viewtag . ".vws $tmpdir/" . $viewtag . ".vws");
			system("$cleartool startview $viewtag");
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

# print "Joining threads\n" if $debug;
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

# Track how long it takes to run this thing
myExit(0);


# -----------------------------------------------------------------------------
#
# 		SUBROUTINES
#
# -----------------------------------------------------------------------------

sub processItems() {
	my ($viewtag) = @_;
	setcs($viewtag, $branch, $base);

	my $item = getNextItem();
	$item = sanitizeString($item);
	chomp $item;
	while ($item) {
		# print "Using view $viewtag to rebase $item\n" if $debug;
		{
			lock %processed;
			lock %tstate;
			$tstate{$viewtag} = $item;
			$processed{$item} = 1;
		}

		if (-r "$repo_root/$item") {
			my $c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git checkout $branch 2>&1";
			my $rebase_output = `$c`;
			if ($rebase_output =~ /error\:/s || $rebase_output =~ /fatal\:/s) {
				# Unable to checkout the branch, so let's skip this
				print "CHECKOUT OUTPUT:\n$c\n$rebase_output";
			} else {
				$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git rebase $base 2>&1";
				$rebase_output = `$c`;
				print "REBASE OUTPUT:\n$c\n$rebase_output\n\n--END_REBASE_OUTPUT\n" if $debug;
				
				my $i = 0;
				while ($i<1000 && $rebase_output =~ /Patch failed at/s) {
					$i++;
					print "Running diff\n" if $debug;
					my @diff = `$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git status 2>&1`;
					print "STATUS OUTPUT:\n@diff\n\n" if $debug;
					foreach(@diff) {
						if (/both added\:\s*(\S.*\S)/) {
							my $file = $1;
							my $source_file = "/view/$viewtag/vobs/$item/$file";
							my $target_file  = "$repo_root/$item/$file";
							print "Copy $source_file -> $target_file\n" if $debug;
							copy($source_file , $target_file);
							print "git add\n" if $debug;
							system("$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git add $target_file");
							print "end git add\n" if $debug;
						}
					}
					my $c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git rebase --continue 2>&1";
					$rebase_output = `$c`;
					print "$c\n$rebase_output\n" if $debug;
				}
				
				print "git config\n" if $debug;
				system("$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git config user.email \"ccadmin\@crp-scmtools-03.corp.ebay.com\"");
				system("$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git config user.name \"ccadmin\"");
				print "end git config\n" if $debug;
				
				my $comment = "rebase $branch to $base";
				my $c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git commit -am \"$comment\" 2>&1";
				print "git commit\n$c\n" if $debug;
				system($c);
				print "end git commit\n" if $debug;
				push_to_git($viewtag, $branch, $item, $comment);
						
				{
					lock %synced_branches;
					$synced_branches{$branch} = 1;
				}
			}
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
			print "$resource is locked\n" if $debug;
			next;
		}
		return $resource;
	}
	return 0;
}

sub myExit() {
	my ($exit) = @_;
	clearMutex($appname);
	if ((time() - $t) > 2) {
		# print "Writing logs\n" if $debug;
		my $s = localtime($t) . " - " . localtime() . "\t";
		$t = sprintf("%3d", (time() - $t));
		$s .= "$maxThreads threads\t$t sec\tbranch=$branch\tbase=$base\tvobs=$vobs";
		open (FILE, ">> $logfile");
		print FILE $s . "\n";
		close FILE;
	}
	exit $exit;
}

sub getMutex() {
	my ($resource) = @_;
	return if !$resource;
	$resource = sanitizeString($resource);
	if (sysopen(LOCKFILE, "$tmpdir/$resource.$appname.lock", O_WRONLY | O_EXCL | O_CREAT)) {
		# print "Locked $tmpdir/$resource.$appname.lock\n" if $debug;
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
	# print ("Removed mutex for $resource\n") if $debug;
}

sub removeOldMutex() {
	my ($resource) = @_;
	# print "is old? $resource\n";
	return if !$resource;

	my $age = (-M "$tmpdir/$resource.$appname.lock") * 24 * 60;
	my $size = -s "$tmpdir/$resource.$appname.lock";
	# print "mutex for '$resource' (size=$size age=$age)\n";
	
	# really old mutex (ie older than 15 minutes) 
	# kill process and delete mutex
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

sub getToDoList() {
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


sub setcs() {
	my ($viewtag, $branch, $base) = @_;
	$base = 'main' if !$base;
	my $csfile = "$tmpdir/$viewtag.$branch.$base.cs";
	my $cs;
	if ($base eq 'main') {
		$cs = "element * CHECKEDOUT\nelement * /main/LATEST\n";
	} else {
		$cs = "element * CHECKEDOUT
element * .../$branch/LATEST
mkbranch $branch
element * $base
element * /main/0
end mkbranch\n";
	}
	open(CS, "> $csfile");
	print CS $cs;
	close CS;
	my $c = "cd /view/$viewtag && $cleartool setcs -tag $viewtag $csfile"; 
	# print "CMD = $c\n" if $debug;
	system($c);
	unlink $csfile;
}


sub push_to_git() {
	my ($viewtag, $branch, $item, $comment) = @_;
	print "push_to_git($viewtag, $branch, $item, $comment)\n" if $debug;
	
	# cd to repo, git branch, git checkout, git add, git commit
	if (-r "$repo_root/$item") {
		my $git_output;
		if ($debug) {
			$git_output .= "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git pull origin $branch 2>&1\n";
			$git_output .= `$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git pull origin $branch 2>&1`;
			$git_output .= "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git  origin $branch 2>&1\n";
			$git_output .= `$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git push origin $branch 2>&1`;
			print "Git Output =\n$git_output\n";
		} else {
			# does branch exist in git? if not, create it
			$git_output .= `$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git pull origin $branch 2>&1`;
			$git_output .= `$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git push -q origin $branch 2>&1 >$null`;
			print "Git Output =\n$git_output\n" if $git_output;
		}
	} else {
		print "Unable to cd to $repo_root/$item - $!\n\n" if $debug; 
	}
}

sub get_cc_git_bridge_dump {
	my $url = "$cc2git_url" . '?OP=list_cc_branches&enabled=1';
	my $i = 3;
	my $contents;
	while($i--) {
		$contents = get($url);
		if ($contents) {
			my $arrayRef = ${decode_json($contents)}{'data'};
			if ($arrayRef) {
				my @arrayOfHashes = @{$arrayRef};
				foreach(@arrayOfHashes) {
					my %hash = %{$_};
					next if ($hash{'enabled'} == 0);
					$cache_branch_list{$hash{'cc_branch'}} = $hash{'git_branch'};
					$cache_ccbranch_label{$hash{'cc_branch'}} = $hash{'base'};
				}
				if (%cache_branch_list) {
					return 1;
				} else {
					print "WARNING: Unable to get list of ClearCase branches from $url:\n$contents\n\n";
				}
			}
		}
		sleep 5;
	}
	print "ERROR: Unable to read CC branches from $url even after 3 tries\n";
	return 0;
}