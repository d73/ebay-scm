#!/usr/bin/perl

# calling URL http://stg.vip.corp.ebay.com/mergeui/mergeMonitorRebaseTimestampList.do?train=e801
# test URL http://crp-scmtools-03.corp.ebay.com/cc2git/merge/main_timestamp.pl?train=829&timestamp=2-June-13.21:32:28

use strict;
use LWP::Simple;
use Switch;
use CGI 'param';
use POSIX qw(mktime);
use JSON;
use File::Copy;
use File::Path;
$|= 1;

print "Content-type: text/plain\n\n";


my $timestamp	= param("timestamp");
my $train		= param("train");
my $debug		= param("debug");

my $log			= '/ebay/html/cc2git/logs/merge/_main_timestamp.log';
my $trainURL	= 'http://crpview02.corp.ebay.com/merge/status.pl';
my $findURL		= 'http://crp-scmtools-03.corp.ebay.com/find/index.pl';
my $git			= '/usr/local/bin/git';
my $cleartool	= '/usr/atria/bin/cleartool';
my $repo_root	= '/ebay/repos/test';
my $messages	= "OK";
my $viewtag		= 'crp-scmtools-03_ccadmin';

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


# git pull (DLAU org for now, CLEARCASE org in real life)

# xxx
# copy files to git repo
# checked in dirs need to be diff'ed
foreach(@changedFiles) {
	sync_path("/view/$viewtag/vobs" . $_);
}

# git add commit tag push
my $tag = $timestamp;
$tag =~ s/\:/\./g;
$tag = uc($tag);

foreach(@changedVobs) {
	my $item = $_;
	my $out;
	my $c;
	
	my $comment = "green timestamp = $timestamp";
	
	$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git add --ignore-errors . 2>&1";
	$out = `$c 2>&1`;
	dprint("CMD = $c\n$out\n");

	$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git commit -am \"$comment\" 2>&1";
	$out = `$c 2>&1`;
	dprint("CMD = $c\n$out\n");

	if ($out =~ /Please tell me who you are/s) {
		dprint("Fixing config...");
		$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git config --add user.name ccadmin && $git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git config --add user.email ccadmin\@ebay.com";
		$out = `$c`;
		dprint("CMD = $c\n$out\n");

		dprint("Trying commit again");
		$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git commit -am \"$comment\" 2>&1";
		$out = `$c`;
		dprint("CMD = $c\n$out\n");
	}
	
	if ($?) {
		if ($out =~ /\[.*\s(\S+)\]/) {
			my $commit_id;
			$commit_id = $1;
			dprint("Commit id = $commit_id");
		} elsif ($out =~ /nothing to commit/s) {
			dprint("Nothing to commit");
		} else {
			tee("ERROR: Unable to parse commit output:\n$out\n");
		}
	}
	
	$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git tag --force $tag";
	$out = `$c 2>&1`;
	dprint("CMD = $c\n$out\n");
	
	$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git push --quiet --force git\@github.corp.ebay.com:DLAU/$item.git master"; # xxx
	$out = `$c 2>&1`;
	dprint("CMD = $c\n$out\n");

	$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git push --quiet --force --tags git\@github.corp.ebay.com:DLAU/$item.git master"; # xxx
	$out = `$c 2>&1`;
	dprint("CMD = $c\n$out\n");

}


my $out = "{\"messages\":\"$messages\", \"train\":\"$train\", \"timestamp\":\"$timestamp\"}";
tee("$out\n\n\n");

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
	if ($ts =~ /^(\d+)\-(\w+)\-(\d+)\.(\d+):(\d+):(\d+)$/) {
		if ($1 < 2000) {
		} else {
		}
		$epoch = mktime($6, $5, $4, $1, mon2num($2), $3 < 100 ? ($3+100) : ($3-1900));
	}
	if ($ts =~ /^(\d{4})(\d{2})(\d{2})\.(\d{2})(\d{2})(\d{2})$/) {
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

sub sync_path {
	my ($path) = @_;
	dprint("sync_path($path)");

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
	tee("ERROR: sync_path($path): Unhandled type='$type' for path '$path'\n");
	return 0;
}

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
}

sub sync_dir {
	my ($dir) = @_;
	my $has_errors = 0;
	dprint("sync_dir($dir)");
	
	# my $git_path = map_path_to_git($dir);
	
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

sub getTrainStatus {
	# write to train status service, while also train getting status
	my @trainStatus = split(/\n/, get($trainURL . "?greentimestamp=$timestamp"));

	# get latest current timestamp
	# get previous timestamp, or label application time, whichever is newer
	my $tGreenPrev;
	my $tGreen;
	my $tLabel;
	my $currentLabel;
	foreach(@trainStatus) {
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
	#xxx return something here
}

sub gitClone {
}

sub gitPull {
	my ($path, $branch, $remote) = @_;
	$remote = 'origin' if !$remote;
	$branch = 'master' if !$branch;
	my $out;
	my $ret;
	
	# if it doesn't exist, attempt to clone
	if (!-r "$repo_root/$item") {
		chdir($repo_root);
		($ret, $out) = dsystem("$git clone git\@github.corp.ebay.com:CLEARCASE/$item");
	}

	($ret, $out) = dsystem("$git --work-tree=$path --git-dir=$path/.git pull --force --quiet $remote $branch");

	($ret, $out) = dsystem("$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git fetch --tags");
	
	return !$ret;
}

sub dsystem {
	my ($c) = @_;
	my $out = `$c 2>&1`;
	my $ret = $?;
	return ($ret, $out);
}
