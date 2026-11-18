#!/usr/bin/perl

# usage /usr/bin/perl /ebay/html/cc2git/label_to_tag.pl -label 19-August-13.15:47:52 -train 839 [-vob v3bes] [-clean] [-debug]

use strict;
use Fcntl; # sysopen
use POSIX qw(mktime);
use Getopt::Long;

my $vob;
my $label;
my $train;
my $clean;
my $force;
my $debug = 1;

my $git		= '/usr/local/bin/git';
my $ccview	= 'crp-scmtools-03_ccadmin';
my $logdir	= '/ebay/html/cc2git/logs/label_to_tag';
my $tmpdir	= '/pools04/viewstore/label2tag/tmp';
my $hostname	= 'crp-scmtools-03.corp.ebay.com';
my $repoRoot	= '/pools04/repos/CLEARCASE';
my $viewRoot	= '/pools04/viewstore/label2tag';
my $cleartool	= '/usr/atria/bin/cleartool';
my $ps		= '/bin/ps';
my $viewPrefix	= 'crp-scmtools-03_label2tag_';
my $mutt	= '/usr/bin/mutt';
my $email	= 'dlau';
my $v3VobList	= "/view/$ccview/vobs/TeamSCM/ClearCase/Tools/train_stations/v3.vobs.txt";
my $maxForks	= 20;
my $webappURL	= 'http://crp-scmtools-03.corp.ebay.com/cc2git/label_to_tag_web.pl';
my $isTTY	= isatty();
my $branch	= 'master';
my $errors;

GetOptions(
	"label=s"	=> \$label,
	"vob|repo=s"	=> \$vob,
	"debug"		=> \$debug,
	"train=s"	=> \$train,
	"threads=s"	=> \$maxForks,
	"clean"		=> \$clean,
	"force"		=> \$force,
	"email=s"	=> \$email,
	"branch=s"	=> \$branch,
);

if (!$label) {
	print "ERROR: -label is required\n";
	exit 1;
}

if ($label =~ /\-/) {
	print "Tagging of timestamps disabled - dlau\n";
	exit;
}

my $targetGitBranch;
if ($train) {
	$targetGitBranch = "main_$train"; # eg main_831
}
if ($branch) {
	$targetGitBranch = $branch;
}

my $tag;
if ($label =~ /^(\d+)\-(\w+)\-(\d+)\.(\d+)\:(\d+)\:(\d+)$/) {
	$tag = sprintf("%02d", $1) . '-' . uc(substr($2,0,3)) . '-' . sprintf("%02d", $3) . '.' . sprintf("%02d", $4) . sprintf("%02d", $5) . sprintf("%02d", $6);
} elsif ($label =~ /E\d+.*BASE/) {
	$tag = $label;
} else {
	print "bad format '$label'\n";
	lprint("ERROR: -label must be in this format: E843_DEV_BASE");
	exit 1;
}

my $commitMessage = "TAG=$tag";
my $logfile = $tag;
# $logfile =~ s/\W/\_/g;
$logfile = "$logdir/$logfile.txt";


while(!getMutex('label_to_tag')) {
	sleep 60;
	if ((time() - $^T) > 7200) {
		lprint("ERROR: Unable to get mutex even afer waiting for 2 hours - exit");
		exit 1;
	}
}

my @vobs = getSortedListOfVobs();
my $totalVobs = @vobs;
my $currentCount = 1;
if ($totalVobs > 0) {
	for (1..$maxForks) {
		my $i = shift(@vobs);
		myFork($i) if $i;

	}
} else {
	$errors .= "Unable to get list of vobs: $!\n";
}

my $t = time();
my $w = wait();
$errors .= "$? : ${^CHILD_ERROR_NATIVE} : $!\n" if $?>0;
chomp $errors;
while($w != -1) {
	my $i = shift(@vobs);
	myFork($i) if $i;
	$w = wait();
	if ($?>0) {
		$errors .= "$? : ${^CHILD_ERROR_NATIVE} : $!\n";
		lprint("ERROR: pid:$w : $? : ${^CHILD_ERROR_NATIVE} : $!")
	}
}


# send email summary
my $emailMessage;
my $emailSubject = "Label2Tag: $tag";
if ($errors) {
	lprint("ERROR: $errors") if $errors;
	$emailSubject .= " [ERRORS]";
	$emailMessage = "TAG  = $tag

HOST = $hostname
LOG  = \\\\$hostname\\pools03\\html\\cc2git\\logs\\label_to_tag\\$tag.txt

Errors found attempting to apply tag $tag. Please check the log file. You can do a search for '[error]' to find the error string. Reapply the tag as needed.

URL: $webappURL?label=$label&email=$email";
	foreach(@ARGV) {
		$emailMessage .= " $_";
	}
	$emailMessage .= "\n\nIf only one vob is the problem (eg corrupted) you can use the '-vob VOBNAME -clean' params to recreate the snapshot view and git repo. Eg -vob v3core -clean\n";
} else {
	$emailSubject .= " [OK]";
	$emailMessage = "TAG  = $tag

HOST = $hostname
LOG  = \\\\$hostname\\pools03\\html\\cc2git\\logs\\label_to_tag\\$tag.txt

No errors found while applying tag $tag.\n";
}
email($email, $emailSubject, $emailMessage);

clearMutex('label_to_tag');
$t = time() - $t;
lprint("INFO: Completed in $t sec\n\n");




# =============================================================================
#
#	SUBROUTINES
#
# =============================================================================

sub myFork {
	my $item = shift;
	dprint("Processing $item # $currentCount/$totalVobs");
	$currentCount++;
	my $pid = fork();
	die "fork() failed: $!" unless defined $pid;
	if ($pid) {
		# parent
		return $pid;
	} else {
		# child
		dprint("PID:$$ Item $item");
		my $exit = 0;
		my $t = time();
		if ($clean) {
			lprint("Deleting $item because -clean");
			dcmd("$cleartool rmview $viewRoot/$viewPrefix$item");
			dcmd("rm -rf $repoRoot/$item");
		}

		cloneRepo($item);
		if (verifyLastTag($item)) {
			unMoveDotGit($item); # just in case the previous one failed for whatever reason

			$exit = 2 if (!$exit && !initGitRepo($item));
			$exit = 3 if (!$exit && !createLabelView($item));
			$exit = 4 if (!$exit && !moveDotGit($item));
			$exit = 5 if (!$exit && !saveGitRepo($item)); # add/commit/tag

			# if this is entities then also save to main branch? xxx

			$exit = 6 if !pushGitRepo($item);
			$exit = 7 if !unMoveDotGit($item);
		}

		$t = time() - $t;
		my $exitMessage = $exit ? "[ERROR]" : "[OK   ]";
		dprint($exitMessage . " Completed $item in $t sec (exit $exit)");

		exit $exit;
	}
}

sub verifyLastTag {
	return 1 if $force;
	return 1 if $tag =~ /E\d+\_\S+\_BASE/;
	my $repo = shift;
	if (!chdir("$repoRoot/$repo")) {
		lprint("ERROR: chdir($repoRoot/$repo) = $!");
		dprint("verifyLastTag($repo) = 0");
		return 0;
	}

	my $timestampOfTag = timestampToEpoch($tag);
	my $cmd = "$git -c repo=$repo tag 2>/dev/null";
	foreach(split(/\n/, `$cmd`)) {
		my $currentTag = $_;
		chomp $currentTag;
		if ($currentTag =~ /^(\d+)\-(\w+)\-(\d+)\.(\d{2})(\d{2})(\d{2})$/) {
			my $timestampOfCurrentTag = timestampToEpoch($currentTag);
			if ($timestampOfTag < $timestampOfCurrentTag) {
				dprint("Skipping $tag\@$repo because it is older than existing tag $currentTag");
				dprint("verifyLastTag($repo) = 0");
				return 0;
			}
		}
	}
	dprint("verifyLastTag($repo) = 1");
	return 1;
}

sub pushGitRepo {
	my $repo = shift;
	my $cmd;
	my $out;
	dprint("pushGitRepo($repo)");

	if (!chdir("$viewRoot/$viewPrefix$repo/vobs/$repo")) {
		lprint("ERROR: chdir($viewRoot/$viewPrefix$repo/vobs/$repo) = $!");
		dprint("pushGitRepo($repo) = 0");
		return 0;
	}

	# system("git for-each-ref --format=\"%(refname:short)\" refs/tags/*-* | xargs git tag -d 2>/dev/null");
	# system("git for-each-ref --format=\"%(refname)\" refs/pull | xargs -n 1 git update-ref -d 2>/dev/null");
	# system("git for-each-ref --format=\"%(refname)\" refs/heads/*_* | xargs -n 1 git update-ref -d 2>/dev/null");

	# CLEARCASE org
	$cmd = "$git -c repo=$repo push --force git\@github.corp.ebay.com:CLEARCASE/$repo.git $targetGitBranch";
	$out = dcmd($cmd);
	if ($?) {
		lprint("ERROR: CMD = $cmd\n$out");
		dprint("pushGitRepo($repo) = 0");
		return 0;
	}

	$cmd = "$git -c repo=$repo push --force --tags git\@github.corp.ebay.com:CLEARCASE/$repo.git $targetGitBranch";
	$out = dcmd($cmd);
	if ($?) {
		lprint("ERROR: CMD = $cmd\n$out");
		dprint("pushGitRepo($repo) = 0");
		return 0;
	}

	# BRIDGE org
	$cmd = "$git -c repo=$repo push --force git\@github.corp.ebay.com:BRIDGE/$repo.git $targetGitBranch";
	$out = dcmd($cmd);
	if ($?) {
		lprint("ERROR: CMD = $cmd\n$out");
		dprint("pushGitRepo($repo) = 0");
		return 0;
	}

	$cmd = "$git -c repo=$repo push --force --tags git\@github.corp.ebay.com:BRIDGE/$repo.git $targetGitBranch";
	$out = dcmd($cmd);
	if ($?) {
		lprint("ERROR: CMD = $cmd\n$out");
		dprint("pushGitRepo($repo) = 0");
		return 0;
	}

	# githubv3 MAIN org
	$cmd = "$git -c repo=$repo push --force git\@githubv3.es.ebay.com:MAIN/$repo.git $targetGitBranch";
	$out = dcmd($cmd);
	if ($?) {
		lprint("ERROR: CMD = $cmd\n$out");
		dprint("pushGitRepo($repo) = 0");
		return 0;
	}

	$cmd = "$git -c repo=$repo push --force --tags git\@githubv3.es.ebay.com:MAIN/$repo.git $targetGitBranch";
	$out = dcmd($cmd);
	if ($?) {
		lprint("ERROR: CMD = $cmd\n$out");
		dprint("pushGitRepo($repo) = 0");
		return 0;
	}

	dprint("pushGitRepo($repo) = 1");
	return 1;
}

sub saveGitRepo {
	my $repo = shift;
	my $cmd;
	my $out;
	dprint("saveGitRepo($repo)");

	if (!chdir("$viewRoot/$viewPrefix$repo/vobs/$repo")) {
		lprint("ERROR: chdir($viewRoot/$viewPrefix$repo/vobs/$repo) = $!");
		dprint("saveGitRepo($repo) = 0");
		return 0;
	}

	# $cmd = "pwd";
	# $out = dcmd($cmd);
	# print $out;

	# $cmd = "$git -c repo=$repo status";
	# $out = dcmd($cmd);
	# print $out;

	$cmd = "$git -c repo=$repo add --all";
	$out = dcmd($cmd);
	if ($?) {
		lprint("ERROR: CMD = $cmd\n$out");
		dprint("saveGitRepo($repo) = 0");
		return 0;
	}

	# $cmd = "$git -c repo=$repo diff --quiet --exit-code --cached";
	# dprint("CMD [     ] = $cmd");
	# system($cmd); # in this case, I don't want to report a diff "error" so just use system and get the exit status
	# if ($?) {
	# if there's a diff, then we commit and tag
	$cmd = "$git -c repo=$repo commit --allow-empty --all --message=\"$commitMessage\"";
	$out = dcmd($cmd);
	if ($? || $out =~ /Please tell me who you are/s) {
		dprint("Fixing config...");
		$cmd = "$git -c repo=$repo config --add user.name ccadmin && $git -c repo=$repo config --add user.email ccadmin\@ebay.com";
		dcmd($cmd);

		dprint("Trying commit again");
		$cmd = "$git -c repo=$repo commit --all --message=\"$commitMessage\"";
		$out = dcmd($cmd);

		if ($?) {
			lprint("ERROR: CMD = $cmd\n$out");
			dprint("saveGitRepo($repo) = 0");
			return 0;
		}
	}
	# } else {
	#	dprint("No changes detected in $repo - skipping commit");
	# }

	$cmd = "$git -c repo=$repo tag --force $tag";
	$out = dcmd($cmd);
	if ($?) {
		lprint("ERROR: CMD = $cmd\n$out");
		dprint("saveGitRepo($repo) = 0");
		return 0;
	}

	$cmd = "$git -c repo=$repo tag --force GREEN";
	$out = dcmd($cmd);
	if ($?) {
		lprint("ERROR: CMD = $cmd\n$out");
		dprint("saveGitRepo($repo) = 0");
		return 0;
	}

	# for entities, main always points to master
	if ($repo =~ /entities/) {
		$cmd = "$git -c repo=$repo update-ref refs/heads/main $tag";
		$out = dcmd($cmd);
		if ($?) {
			lprint("ERROR: CMD = $cmd\n$out");
			dprint("saveGitRepo($repo) = 0");
			return 0;
		}
	}

	dprint("saveGitRepo($repo) = 1");
	return 1;
}

sub moveDotGit {
	# /pools04/repos/CLEARCASE/v4catalog/.git -> /pools04/viewstore/label2tag/crp-scmtools-03_label2tag_v4catalog/vobs/v4catalog
	my $item = shift;
	dprint("moveDotGit($item)");

	my $dotGit = "$repoRoot/$item/.git";
	my $ccWorkspace = "$viewRoot/$viewPrefix$item/vobs/$item";
	if (!-r $dotGit && -r $ccWorkspace) {
		dprint("No need to move .git for $item - skipping");
	} else {
		dprint("$dotGit -> $ccWorkspace");
		my $cmd = "mv -f $dotGit $ccWorkspace";
		my $out = dcmd($cmd);
		if ($?) {
			lprint("ERROR: CMD = $cmd\n$out");
			dprint("moveDotGit($item) = 0");
			return 0;
		}
	}

	dprint("moveDotGit($item) = 1");
	return 1;

}

sub unMoveDotGit {
	# /pools04/repos/CLEARCASE/v4catalog/.git -> /pools04/viewstore/label2tag/crp-scmtools-03_label2tag_v4catalog/vobs/v4catalog
	my $item = shift;
	dprint("unMoveDotGit($item)");

	my $gitWorkspace = "$repoRoot/$item";
	my $dotGit = "$viewRoot/$viewPrefix$item/vobs/$item/.git";

	if (!-r $dotGit && -r $gitWorkspace) {
		# for whatever reason, it has already been "unmoved" so just skip this step
		dprint("No need to unmove .git for $item - skipping");
		dprint("unMoveDotGit($item) = 1");
		return 1;
	}

	if (!-r $dotGit && !-r "$gitWorkspace/.git") {
		# for whatever reason, it has already been "unmoved" so just skip this step
		lprint("ERROR: .git not found in either $dotGit or $gitWorkspace/.git");
		dprint("unMoveDotGit($item) = 0");
		return 0;
	}

	if (-r $dotGit && !-r "$gitWorkspace/.git") {
		dprint("$dotGit -> $gitWorkspace");
		my $cmd = "mv -f $dotGit $gitWorkspace";
		my $out = dcmd($cmd);
		if ($?) {
			lprint("ERROR: CMD = $cmd\n$out");
			dprint("unMoveDotGit($item) = 0");
			return 0;
		}
		dprint("unMoveDotGit($item) = 1");
		return 1;
	}

	# if we get here, it is an unexpected situation
	my $aa = 0;
	my $bb = 0;
	if (-r $dotGit) {
		$aa = 1;
	}
	if (-r "$gitWorkspace/.git") {
		$bb = 1;
	}
	lprint("WARNING: Unexpected situation: $dotGit = $aa and $gitWorkspace/.git = $bb");
	dprint("unMoveDotGit($item) = 0");
	return 0;

}


sub cloneRepo {
	my $repo = shift;
	my $cmd;
	my $out;
	if (!-d "$repoRoot/$repo") {
		dprint("cloneRepo($repo)");
		if (!chdir($repoRoot)) {
			lprint("ERROR: chdir($repoRoot) = $!");
			dprint("cloneRepo($repo) = 0");
			return 0;
		}

		$cmd = "$git clone git\@github.corp.ebay.com:CLEARCASE/$repo";
		$out = dcmd($cmd);
		if ($?) {
			lprint("ERROR: CMD = $cmd\n$out");
			dprint("cloneRepo($repo) = 0");
			return 0;
		}
		dprint("cloneRepo($repo) = 1");
	}
	return 1;
}

sub initGitRepo {
	my $repo = shift;
	my $cmd;
	my $out;
	dprint("initGitRepo($repo)");
	if (!-d "$repoRoot/$repo") {
		if (!chdir($repoRoot)) {
			lprint("ERROR: chdir($repoRoot) = $!");
			dprint("initGitRepo($repo) = 0");
			return 0;
		}

		$cmd = "$git clone git\@github.corp.ebay.com:CLEARCASE/$repo";
		$out = dcmd($cmd);
		if ($?) {
			lprint("ERROR: CMD = $cmd\n$out");
			dprint("initGitRepo($repo) = 0");
			return 0;
		}
	}

	if (!chdir("$repoRoot/$repo")) {
		lprint("ERROR: chdir($repoRoot/$repo) = $!");
		dprint("initGitRepo($repo) = 0");
		return 0;
	}

	$cmd = "$git -c repo=$repo fetch --all --prune --quiet";
	$out = dcmd($cmd);
	if ($?) {
		lprint("ERROR: CMD = $cmd\n$out");
		dprint("initGitRepo($repo) = 0");
		return 0;
	}

	$cmd = "$git -c repo=$repo fetch --quiet --prune origin +refs/tags/*:refs/tags/*";
	$out = dcmd($cmd);
	if ($?) {
		lprint("ERROR: CMD = $cmd\n$out");
		dprint("initGitRepo($repo) = 0");
		return 0;
	}
	
	if (!does_git_branch_exist($targetGitBranch, $repo)) {
		dprint("Branch '$targetGitBranch' does not exist in git - creating");
		$cmd = "$git -c repo=$repo checkout --force --quiet -B $targetGitBranch master";
		$out = dcmd($cmd);
		if ($?) {
			lprint("ERROR: CMD = $cmd\n$out");
			dprint("initGitRepo($repo) = 0");
			return 0;
		}

		# if we need to create a new branch. we should also clean up the old tags/branches
		# these are non-critical operations, so don't fail if they don't work

		# ===========================================
		# trim old tags
		# ===========================================

		my %deleteTags;
		$cmd = "$git -c repo=$repo tag";
		foreach(split(/\n/, `$cmd`)) {
			my $currentTag = $_;
			chomp $currentTag;
			# dprint("Checking tag $currentTag\n");
			if ($currentTag =~ /^(\d+)\-(\w+)\-(\d+)\.(\d{2})(\d{2})(\d{2})$/) {
				my $age = ($^T - timestampToEpoch($currentTag))/86400;
				# dprint("Yes $currentTag matches regex, age = $age\n");
				if ($age > 14) {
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
			$cmd = "$git -c repo=$repo tag --delete $deleteTagString";
			dcmd($cmd);

			$cmd = "$git -c repo=$repo push --delete git\@github.corp.ebay.com:BRIDGE/$repo.git $deleteTagString";
			dcmd($cmd);

			$cmd = "$git -c repo=$repo push --delete git\@github.corp.ebay.com:CLEARCASE/$repo.git $deleteTagString";
			dcmd($cmd);
		} else {
			dprint("Not deleting any tags from $repo repo");
		}

		# ===========================================
		# trim old branches
		# ===========================================

		my %deleteBranches;
		$cmd = "$git branch";
		foreach(split(/\n/, dcmd($cmd))) {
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
			$cmd = "$git -c repo=$repo branch -D $deleteBranchString";
			dcmd($cmd);

			$cmd = "$git -c repo=$repo push --delete git\@github.corp.ebay.com:BRIDGE/$repo.git $deleteBranchString";
			dcmd($cmd);

			$cmd = "$git -c repo=$repo push --delete git\@github.corp.ebay.com:CLEARCASE/$repo.git $deleteBranchString";
			dcmd($cmd);
		} else {
			dprint("Not deleting any branches from $repo repo");
		}
	} else {
		$cmd = "$git -c repo=$repo checkout --quiet --force $targetGitBranch";
		$out = dcmd($cmd);
		if ($?) {
			lprint("ERROR: CMD = $cmd\n$out");
			dprint("initGitRepo($repo) = 0");
			return 0;
		}
	}

	dprint("initGitRepo($repo) = 1");
	return 1;
}

sub createLabelView {
	my $v = shift;
	my $viewtag = $viewPrefix . $v;
	my $cmd;

	dprint("createLabelView($v)");
	if (!-d "$viewRoot/$viewtag") {
		$cmd = "$cleartool mkview -snapshot -tag $viewtag -colocated_server -host $hostname -hpath $viewRoot/$viewtag -gpath $viewRoot/$viewtag $viewRoot/$viewtag";
		my $out = dcmd($cmd);
		if ($? || $out =~ /error\:/) {
			lprint("ERROR: CMD = $cmd\n$out");
			dprint("createLabelView($v) = 0");
			return 0;
		}
	}

	my $cs = createConfigSpec($v);
	my $csfile = $v . '_' . $label;
	$csfile =~ s/\W//g;
	$csfile = "$tmpdir/$csfile";
	open (CS, "> $csfile");
	print CS $cs;
	close CS;
	if (!chdir("$viewRoot/$viewtag")) {
		lprint("ERROR: chdir($viewRoot/$viewtag) = $!");
		dprint("createLabelView($v) = 0");
		return 0;
	}

	$cmd = "$cleartool setcs -tag $viewtag $csfile 2>&1 1>/dev/null";
	my $out = dcmd($cmd);
	if ($? || $out =~ /error\:/) {
		lprint("ERROR: CMD = $cmd\n$out");
		dprint("createLabelView($v) = 0");
		return 0;
	}

	unlink $csfile;
	dprint("createLabelView($v) = 1");
	return 1;
}

sub createConfigSpec {
	my $v = shift;
	my $cs;
	$cs = "element * CHECKEDOUT\nelement lost+found -none\n";
	if ($label =~ /^E\d+\_.*\_BASE$/) {
		my $t = dcmd("$cleartool desc -fmt \"%d\" lbtype:$label@/vobs/$v 2>/dev/null");
		$cs .= "element * $label\nelement * /main/LATEST -time $t\n" if $t;
	} elsif ($label =~ /^(\d+)\-(\w+)\-(\d+)\.(\d+).(\d+).(\d+)$/) {
		$cs .= "element * /main/LATEST -time $label\n";
	} else {
		$cs .= "element * $label\n";
	}

	$cs .= "element * /main/0\nload /vobs/$v\n";
	return $cs;
}

sub does_git_branch_exist {
	my ($branch, $repo) = @_;
	my $ret;
	dprint("does_git_branch_exist($branch, $repo)");
	if (`$git --work-tree=$repoRoot/$repo --git-dir=$repoRoot/$repo/.git show-ref $branch 2>/dev/null`) {
		$ret = 1;
	} else {
		$ret = 0
	}
	dprint("does_git_branch_exist($branch, $repo) = $ret");
	return $ret;
}


sub getSortedListOfVobs {
	my %tt;
	my $timeRecord	= "/clearcase/ccase04/pools01/logs/codegov/reports/time.txt";
	if (open(TR, "< $timeRecord")) {
		while(<TR>) {
			if (/(.*)\=(\d+)/) {
				if ($2 > 0) {
					$tt{$1} = $2;
				}
			}
		}
		close TR;
	} else {
		dprint("Unable to read $timeRecord: $!\n");
	}

	my %final;
	my @voblist;
	if ($vob) {
		@voblist = split(/,/, $vob);
	} else {
		system("cleartool startview $ccview");
		open(VLIST, "< $v3VobList");
		while(<VLIST>) {
			chomp;
			s/\\//;
			s/\\.*//;
			push(@voblist, $_);
		}
		close VLIST;
		if (!@voblist) {
			dprint("ERROR: Unable to get list of vobs from $v3VobList, possibly the '$ccview' view on host $hostname is not working");
		}
	}

	foreach(@voblist) {
		chomp;
		s/\/vobs\///g;
		$final{$_} = 0 + $tt{$_};
		$final{$_} = 9999 if $_ eq 'v3core';
	}

	my @return;
	foreach (sort { ($final{$b} <=> $final{$a}) } keys %final) { # sort largest first
	# foreach (sort { ($final{$a} <=> $final{$b}) } keys %final) { # sort smallest first
		push @return, $_;
	}

	if ($debug) {
		my $d = "List of VOBs:\n";
		foreach(@return) {
			chomp;
			$d .= "  $_  (weight = $final{$_})\n";
		}
		dprint($d);
	}
	return @return;
}

sub dcmd {
	my $cmd = shift;
	my $retries = 3;

	if ($cmd !~ /2\>/) {
		$cmd = $cmd . " 2>&1";
	}

	my $out;
	my $status = 1;
	while($retries && $status) {
		dprint("CMD [     ] = $cmd");
		$out = `$cmd`;
		$status = $?;
		my $english = $status ? "ERROR" : "OK   ";
		dprint("CMD [$english] = $cmd");
		lprint($out) if (length($out) > 10 && length($out) < 1024);
		if ($status) {
			sleep 5;
			$retries--;
		}
	}
	$? = $status;
	return $out;
}


sub dprint {
	return if !$debug;
	my $s = shift;
	chomp $s;
	lprint(localtime() . " - $s [debug]\n");
	print localtime() . " - $s [debug]\n" if $isTTY;
}

sub lprint {
	return if !$logfile;
	open (LOG, ">> $logfile");
	my $s = shift;
	chomp $s;
	print LOG "$s\n";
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
	} else {
		lprint("ERROR: Unable to convert timestamp $ts to an epoch time\n");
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


sub getMutex {
	my ($resource) = @_;
	return if !$resource;
	$resource = sanitizeString($resource);
	if (!isValidMutex($resource, "label_to_tag")) {
		unlink "$tmpdir/$resource.lock";
		dprint("Removing invalid mutex $tmpdir/$resource.lock");
	}

	if (-e "$tmpdir/$resource.lock") {
		dprint("Unable to get lock for $tmpdir/$resource.lock - file exists");
		return 0;
	}

	if (sysopen(LOCKFILE, "$tmpdir/$resource.lock", O_WRONLY | O_EXCL | O_CREAT)) {
		print LOCKFILE "$$\nlabel_to_tag\n";
		close LOCKFILE;
		dprint("Locked $tmpdir/$resource.lock");
		return 1;
	} else {
		dprint("Unable to get lock for $tmpdir/$resource.lock - unable to get exclusive create/write lock");
		return 0;
	}

	dprint("Unable to get mutex for $resource");
	return 0;
}

sub clearMutex {
	my ($resource) = @_;
	$resource = sanitizeString($resource);
	return if !$resource;
	dprint("Unlocked $tmpdir/$resource.lock");
	return unlink "$tmpdir/$resource.lock";
}

sub isValidMutex() {
	my ($resource, $appname) = @_;

	my $pid;
	my $isValid = 0;
	if (open(LOCKFILE, "< $tmpdir/$resource.lock")) {
		while (<LOCKFILE>) {
			chomp;
			$pid = $_;
			if ($pid && $pid !~ /\D/) {
				my $pargs = `$ps --no-heading -p $pid 2>/dev/null`;
				if ($pargs) {
					$isValid = 1;
				} else {
					lprint("invalid mutex $pid detected for resource $resource - file=$tmpdir/$resource.lock pid=$pid pargs = '$pargs'");
				}
			}
		}
		close LOCKFILE;
	} else {
		lprint("WARNING: Unable to open mutex file $tmpdir/$resource.lock: $!");
	}

	return $isValid;
}

sub sanitizeString {
	my ($r) = @_;
	$r =~ s/[^\w]/_/g;
	$r =~ s/\_vobs\_//g;
	return $r;
}

sub email {
	my ($to, $subject, $message) = @_;
	my $bodyFile = "$tmpdir/$$.tmp";
	open (TMP, "> $bodyFile");
	print TMP $message;
	close TMP;

	my $cmd	 = "$mutt -s \"$subject\" -i $bodyFile -- $to\@ebay.com < /dev/null";
	$ENV{'EMAIL'} = 'ccadmin@ebay.com';
	dcmd($cmd);
	unlink $bodyFile;
}

# http://stackoverflow.com/questions/6955191/how-do-i-check-if-a-perl-script-is-running-in-a-terminal
sub isatty() { no autodie; my $isatty = open(my $tty, '+<', '/dev/tty'); return $isatty; }
