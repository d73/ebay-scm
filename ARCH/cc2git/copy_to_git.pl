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
my $rootDir		= '/pools03/html/cc2git';
my $tmpdir		= "$rootDir/tmp";
my $cc2git_url	= 'http://crp-scmtools-03.corp.ebay.com/cc2git';
my $repo_root	= "$rootDir/repos";
my $git_organization = 'dlau';

# config params
my $maxThreads	= 5;
my $ppid		= $$;
my $t			= time();
my $null		= '/dev/null';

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

	# lsh ops
	'create version',				# checkin file
	'create directory version',		# checkin dir
	'destroy version on branch',	# rmver file
);
my @ignoredOps = (
	'unlock ',
	'lock ',
	'create replica',
	'create branch',
	'create branch type',
	'destroy type',
	'destroy sub-branch',
	'create file element',
	'create label type',
	'create hyperlink',
	'destroy hyperlink',
	'create directory element',
	'create attribute type',
	'create trigger type',
);

# global vars used for caching
my @cache_lsh_data_files;
my @cache_branch_list;
my %cache_ccbranch_label;
my @modified_files;

# other global vars
my $reset;
my $debug;
my $vobs;
my $hostname = `hostname`; chomp $hostname;
$hostname =~ s/\.corp\.ebay.com//;

GetOptions(
	"reset"		=> \$reset,
	"debug"		=> \$debug,
	"vobs=s"	=> \$vobs,
);


clearAllMutexes() if $reset;
if (!getMutex($appname)) {
	print "WARNING: Another $appname process is running - exiting\n" if $debug;
	myExit(0);
}

# get data from db and fill the caches
if (!get_cc_git_bridge_dump()) {
	print "ERROR: Unable to get info about CC bridge - exiting\n\n";
	myExit(1);
}
if (!process_lsh_data_files()) {
	print "WARNING: No lsh data to process - exiting\n\n" if $debug;
	myExit(0);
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

# Mark branches as synced
foreach(keys %synced_branches) {
	get($cc2git_url . "?OP=cc_sync&cc_branch=$_");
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
	my $t1 = time();
	my $p = 0;
	my $v = 0;
	my $item = getNextItem();
	$item = sanitizeString($item);
	chomp $item;
	while ($item) {
		# print "View $viewtag processing $item\n" if $debug;
		{
			lock %processed;
			lock %tstate;
			$tstate{$viewtag} = $item;
			$processed{$item} = 1;
		}

		# get list of branches that are present in the data file
		# cross check to get the 'short-list'
		# only process those branches, if any
		my $relevant_lines = 0;
		my @list_of_cc_branches = @cache_branch_list;

		if (-x "$repo_root/$item") {
			my %branchHash;
			foreach(@list_of_cc_branches) {
				$branchHash{$_}++;
				# print "branch = $_\n" if $debug;
			}

			my @data = @cache_lsh_data_files;
			foreach(@data) {
				chomp;
				my $line = $_;
				my ($timestamp, $op, $uuid, $ver, $vob) = split(/\|/, $line);
				# skip these events
				if ($ver =~ /.*\/(\S+)\/\d+$/) {
					next if (!$branchHash{$1});
				}
				if ($ver =~ /\/0$/) {
					# print "Skipping version 0\n" if $debug;
					next;
				}
				if ($vob ne $item) {
					# print "Skipping cos not related to current vob ($item) - $line\n" if $debug;
					next;
				}
				$relevant_lines++;
			}
			print "There are $relevant_lines relevant lines for $item using view $viewtag\n" if ($debug && $relevant_lines);
		} else {
			# print "Skipping $item because repo doesn't exist\n" if $debug;
		}

		# if there are no relevant lines in the data file, then we can skip processing this vob/branch
		if ($relevant_lines) {
			chdir("/view/$viewtag");
			foreach(@list_of_cc_branches) {
				my $comment;
				my $branch = $_;
				my $number_of_changes = 0;
				
				setcs($viewtag, $branch, $cache_ccbranch_label{$branch});
				my @data = @cache_lsh_data_files;
				foreach(@data) {
					chomp;
					my $vob;
					my $line = $_;
					my ($timestamp, $op, $uuid, $ver, $vob) = split(/\|/, $line);

					# skip these events
					if ($vob ne $item) {
						# print "Skipping cos not related to current vob ($item) - $line\n" if $debug;
						next;
					}
					if ($ver !~ /\/$branch\/\d+$/) {
						# print "Skipping because not related to brtype:$branch - $line\n" if $debug;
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
						print "ERROR: Unhandled op '$op' found in lshistory output\n\n";
						next;
					}
					
					
					switch($op) {
						case ['create version' , 'destroy version on branch'] {
							my @aliases = uuid_to_pn_file($uuid, $vob);
							foreach(@aliases) {
								chomp;
								copy_file_to_git("/view/$viewtag" . $_);
								$comment .= "modified file $_\n";
								$number_of_changes++;
							}
						}
						
						case 'create directory version' {
							my @aliases = uuid_to_pn_dir($uuid, $vob);
							foreach(@aliases) {
								chomp;
								sync_dir($_);
								$comment .= "modified dir $_\n";
								$number_of_changes++;
							}
						}
						
						else {
							print "ERROR: Unhandled lsh op '$op' found in switch statement\n\n";
							next;
						}
					}
				}

				# save changes to git, commit, push
				if ($number_of_changes) {
					save_to_git($viewtag, $branch, $item, $comment);
					push_to_git($viewtag, $branch, $item, $comment);
					$number_of_changes = 0;
				}
				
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
	$t = sprintf("%3d", (time() - $t));
	if ($t > 2) {
		# print "Writing logs\n" if $debug;
		my $s = localtime() . "\t$maxThreads threads\t$t sec";
		open (FILE, ">> $rootDir/$appname.copy.log");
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


sub sync_dir() {
	my ($dir) = @_;
	print "sync_dir($dir)\n" if $debug;
	# my $git_path = map_path_to_git($dir);
	
	my $c = "$cleartool diff -diff_format -pred $dir 2>&1";
	print "CMD = $c\n" if $debug;

	my @diff = `$c`;
	if (!@diff) {
		next;
	}

	if ($debug) {
		print "Diff=\n";
		print @diff;
		print "\n";
	}
	
	my $op;
	my $file_1;
	my $file_2;
	foreach(@diff) {
		if (/\[ (\S.*\S) \]/) { # "added" or "deleted" or "renamed to"
			# if we see an operation line, that means we need to finish up the previous op
			$op = $1;
			if (!verify_op($op)) {
				print "ERROR: Unhandled op '$op' in diff dir output\n\n";
			}
			next;
		}
		
		if (/[\<\>] (\S.*\S)\s*\-\-/) {
			if ($file_1) {
				$file_2 = $1;
			} else {
				$file_1 = $1;
			}
		}
		
		if (($op eq 'added' && $file_1)
				|| ($op eq 'deleted' && $file_1)
				|| ($op eq 'renamed to' && $file_1 && $file_2)
				|| ($op eq 'Object changed from' && $file_1 && $file_2)
			) {
			switch($op) {
				case 'added' {
					if (-d "$dir/$file_1") {
						# print "Recursive sync_dir($dir/$file_1)\n";
						sync_dir("$dir/$file_1");
					} elsif (-f "$dir/$file_1") {
						copy_file_to_git("$dir/$file_1");
					} else {
						print "ERROR: Unable to determine if this is a file or a dir? '$dir/$file_1'\n\n";
					}
				}
				
				case 'deleted' {
					delete_from_git("$dir/$file_1");
				}
				
				case 'renamed to' {
					rename_git($dir, $file_1, $file_2);
				}
				
				case 'Object changed from' {
					copy_file_to_git("$dir/$file_1");
				}
				
				else {
					print "ERROR: unknown op '$op' in diff output\n\n";
				}
			}
			$op = 0;
			$file_1 = 0;
			$file_2 = 0;
		} else {
			print "ERROR: Unhandled op '$op' with params f1=$file_1 f2=$file_2 in sync_dir()\n\n";
		}
	}
}

sub process_lsh_data_files() {
	if (!@cache_lsh_data_files) {
		opendir(DIRH, $tmpdir);
		my @dir = readdir(DIRH);
		closedir DIRH;
		
		foreach(@dir) {
			chomp;
			next unless /\.txt$/;
			
			my $f = "$tmpdir/$_";
			open(DATA, "< $f");
			while(<DATA>) {
				chomp;
				my $line = $_;
				my ($timestamp, $op, $uuid, $ver, $vob) = split(/\|/, $line);
				
				if (!($timestamp && $op && $uuid && $ver && $vob)) {
					next;
				}

				# don't process stuff that hasn't been checked in yet
				if ($ver =~ /CHECKEDOUT/) {
					next;
				}

				my $is_verified = verify_op($op);
				if ($is_verified == 0) {
					# if we hit this, I need to decide whether or not to support this op
					print "WARNING: Don't know how to handle this op '$op': $line\n";
				}
				if ($is_verified < 0) {
					next;
				}
				if ($is_verified > 0) {
					push @cache_lsh_data_files, $line;
					next;
				}
			}
			close DATA;
			unlink $f if !$debug;
		}
	}
	return @cache_lsh_data_files;
}

sub get_cc_git_bridge_dump() {
	my $url = "$cc2git_url" . '?OP=list_cc_branches';
	my $contents = get($url);
	if (!$contents) {
		print "ERROR: Unable to read url $url\n\n";
	} else {
		my @arrayOfHashes = @{${decode_json($contents)}{'data'}};
		foreach(@arrayOfHashes) {
			my %hash = %{$_};
			my $cc_b = $hash{'cc_branch'};
			my $git_b = $hash{'git_branch'};
			my $base = $hash{'base'};
			
			push @cache_branch_list, $cc_b;
			$cache_ccbranch_label{$cc_b} = $base;
		}
		if (!@cache_branch_list) {
			print "ERROR: Unable to get list of ClearCase branches from $url:\n$contents\n\n";
		}
	}
	return 1;
}

sub uuid_to_pn_file() {
	my ($uuid, $vob) = @_;
	my $c = "$cleartool desc -fmt \"%[aliases]Cp\" oid:$uuid\@/vobs/$vob";
	print "CMD = $c\n" if $debug;
	my @ret = split(/\,\s/, `$c`);
	if ($debug) {
		print "Aliases =\n";
		foreach(@ret) {
			print "  $_\n";
		}
	}
	return @ret;
}

sub uuid_to_pn_dir() {
	my ($uuid, $vob) = @_;
	my $c = "$cleartool desc -fmt \"%En\" oid:$uuid\@/vobs/$vob";
	print "CMD = $c\n" if $debug;
	my $ret = `$c`;
	chomp $ret;
	return $ret;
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
	my $c = "$cleartool setcs -tag $viewtag $csfile"; 
	# print "CMD = $c\n" if $debug;
	system($c);
	unlink $csfile;
}

sub rename_git() {
	my ($dir, $file_1, $file_2) = @_;
	my $git_dir = map_path_to_git($dir);
	print "Rename $dir/$file_1 to $dir/$file_2\n" if $debug;
	delete_from_git("$dir/$file_1");
	copy_file_to_git("$dir/$file_2");
}

sub delete_from_git() {
	my ($path) = @_;
	my $git_path = map_path_to_git($path);
	print "Delete $git_path\n" if $debug;
	File::Path::remove_tree($git_path);
}

sub copy_file_to_git() {
	my ($file) = @_;
	my $git_path = map_path_to_git($file);
	print "Copy $file\n  -> $git_path\n\n" if $debug;
	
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
		print "ERROR: Unable to copy $file to $git_path - $!\n\n";
		return 0;
	}
	return 1;
}

# given a vob, map it to a git repo path (eg v3core -> /whatever/repos/v3core)
sub map_path_to_git() {
	my ($path) = @_;
	$path =~ s/\\/\//g;
	$path =~ s/^\/view\/.*\/vobs\//$repo_root\//;
	$path =~ s/^\/vobs\//$repo_root\//;
	return $path;
}

sub verify_op() {
	my ($op) = @_;
	foreach(@handledOps) {
		return 1 if (index($op,$_) != -1);
	}
	foreach(@ignoredOps) {
		return -1 if (index($op,$_) != -1);
	}
	return 0;
}

sub save_to_git() {
	my ($viewtag, $branch, $item, $comment) = @_;
	# cd to repo, git branch, git checkout, git add, git commit
	if (chdir("$repo_root/$item")) {
		my $git_output;
		if ($debug) {
			# does branch exist in git? if not, create it
			$git_output .= "$git branch $branch 2>&1" if (!`$git show-ref $branch`);
			$git_output .= `$git branch $branch 2>&1` if (!`$git show-ref $branch`);
			$git_output .= "$git checkout $branch 2>&1";
			$git_output .= `$git checkout $branch 2>&1`;
			$git_output .= "$git add . 2>&1";
			$git_output .= `$git add . 2>&1`;
			$git_output .= "$git commit -am \"$comment\" 2>&1";
			$git_output .= `$git commit -am \"$comment\" 2>&1`;
			print "Git Output =\n$git_output\n";
		} else {
			# does branch exist in git? if not, create it
			$git_output .= `$git branch $branch 2>&1 >$null` if (!`$git show-ref $branch`);
			$git_output .= `$git checkout -q $branch 2>&1 >$null`;
			$git_output .= `$git add . 2>&1 >$null`;
			$git_output .= `$git commit -q -am \"$comment\" 2>&1 >$null`;
			print "Git Output =\n$git_output\n" if $git_output;
		}
	} else {
		print "Unable to cd to $repo_root/$item - $!\n\n" if $debug; 
	}
	chdir("/view/$viewtag");
}

sub push_to_git() {
	my ($viewtag, $branch, $item, $comment) = @_;
	# cd to repo, git branch, git checkout, git add, git commit
	if (chdir("$repo_root/$item")) {
		my $git_output;
		if ($debug) {
			$git_output .= "$git push origin $branch 2>&1";
			$git_output .= `$git push origin $branch 2>&1`;
			print "Git Output =\n$git_output\n";
		} else {
			# does branch exist in git? if not, create it
			$git_output .= `$git push -q origin $branch 2>&1 >$null`;
			print "Git Output =\n$git_output\n" if $git_output;
		}
	} else {
		print "Unable to cd to $repo_root/$item - $!\n\n" if $debug; 
	}
	chdir("/view/$viewtag");
}
