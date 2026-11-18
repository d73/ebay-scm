#!/usr/bin/perl

# import a vob from CC into Git
# usage
# perl import_vob.pl -debug -label E795_CABOOSE_BASE,E795_DEV_BASE -vob v3affiliates

# xxx
# 1. real time "is it syncing"
# 2. main error in email body as well

use strict;
use File::Copy;
use File::Path;
use File::Basename;
use Cwd 'abs_path';

my $debug		= 1;
my $curl		= 'curl';
my $cleartool	= '/usr/atria/bin/cleartool';
my $vws_root	= '/ebay/html/cc2git/tmp';
my $repo_root	= '/ebay/repos/imported';
my $tmpdir		= '/var/tmp';
my $git			= '/usr/local/bin/git';
my $mutt		= "/usr/bin/mutt";
my $find		= '/bin/find';
my $admin		= 'dlau';
my $logfile		= '/ebay/html/cc2git/logs/import/_main.log';
my $hostname	= `hostname`; chomp $hostname;
my $out			= "IMPORT OPTIONS = " . join(" ", @ARGV) . "\n";
my $gitbranch	= 'master';
my $org			= 'CLEARCASE,BRIDGE';
my $gfail		= 0;
my $largeFileSize 	= "100M";
my $largeFileStore	= "/pools04/bridge_filer";
my $largeFileURL	= "http://crp-scmtools-03/filer";
my $largeFileMsg	= "Your file is too large and has been moved to a filer. If you need this file, please copy it from the filer and place it back in the Git repo manually.";
my $fail;
my $vob;
my $repo;
my $cspec;
my $label;
my $force;
my $viewtag;
my $csfile;
my %labels;
my $email;
my $since;
my $tag;
my $comment;
my $getmain;
my $error;
my $hasMainLatest;
my $gh;
my %isSetup;

# require timestamp or label on main
use Getopt::Long;
GetOptions(
	"debug"		=> \$debug,
	"getmain"	=> \$getmain,
	"force"		=> \$force,
	"vobs=s"	=> \$vob,
	"repo=s"	=> \$repo,
	"label=s"	=> \$label,
	"cspec=s"	=> \$cspec,
	"email=s"	=> \$email,
	"tag=s"		=> \$tag,
	"since=s"	=> \$since,
	"comment=s"	=> \$comment,
	"org=s"		=> \$org,
	"gitbranch=s"	=> \$gitbranch,
	"github=s"	=> \$gh,
);
my $token		= 	getOauth($gh);
my $curl_opts	= "--silent -L -k -H \"Authorization: token $token\"";

$cspec =~ s/\r\n/\n/g;
chdir($repo_root);
if ($since && $label) {
	$error = "ERROR: -since and -label are mutually exclusive options\n";
	$out .= $error;
	dexit(1);
}

if (!$since && !$label && !$cspec) {
	$error = "ERROR: either -since or -label or -cspec must be specified\n";
	$out .= $error;
	dexit(1);
}

if ($tag && system("$git check-ref-format refs/tags/$tag")) {
	$error = "ERROR: $tag is not a valid Git tag\n";
	$out .= $error;
	dexit(1);
}

if ($label && system("$git check-ref-format refs/tags/$label")) {
	$error = "ERROR: $label is not a valid Git tag\n";
	$out .= $error;
	dexit(1);
}

if (!$repo) {
	$repo = $vob;
}

if (!$vob) {
	$error = "ERROR: -vob is required\n";
	$out .= $error;
	dexit(1);
}

if (!isVOB($vob)) {
	$error = "ERROR: vob:$vob not found\n";
	$out .= $error;
	dexit(1);
}

setMutex($repo);
my @orgs = split(/,/, $org);

$logfile		= "/ebay/html/cc2git/logs/import/$vob.log";

# get list of labels to import
# either from -since or -label
my @labels;
my %labelDate;
if ($since) {
	%labelDate = getLabelList($vob);
	@labels = keys(%labelDate);
	if ($getmain) {
		$labelDate{'main/LATEST'} = 999999999999;
		$hasMainLatest = 1;
		push @labels, 'main/LATEST';
	}
}
if ($label) {
	if ($label =~ /^(\d+)\-(\d+)$/) {
		my $a = $1;
		my $b = $2;
		$label = '';
		my $i;
		for ($i = $a; $i <= $b; $i+=2) {
			$label .= "$i,";
		}
	}

	# timestamp style 25-September-12.18:11:15
	@labels = split(/\s*,\s*/, $label);
}
if ($cspec) {
	push @labels, "custom config spec";
}

my $sizeOfArray = @labels;
if ($sizeOfArray >1 && $tag) {
	$out .= "ERROR: -tag cannot be used when you specify multiple labels ($label) to import\n";
	dexit(1);
}

if (!@labels) {
	$out .= "ERROR: No labels found to import\n";
	dexit(1);
}

# expand numbers (eg E375 or 375) into labels (eg 375 -> E375_DEV_BASE,E375_CABOOSE_BASE)
foreach my $lb (@labels) {
	chomp;
	if ($lb =~ /^E?(\d+)$/) {
		$lb = 'E' . $1 . '_CABOOSE_BASE';
		push(@labels, 'E' . $1 . '_DEV_BASE');
	}
}

# verify that all labels appear as expected
if ($label || $since) {
	$out .= "Processing these labels:\n";
	foreach my $lb (sort sortLabel @labels) {
		chomp;
		$out .= "	$lb\n";
		if ($label) {
			if (!`$cleartool desc -local lbtype:$lb@/vobs/$vob 2>/dev/null`) {
				$out .= "ERROR: label '$lb' does not exist in $vob\nQuitting...\n";
				dexit(1);
			}
		}
	}
}

# verify that this repo is set up in Github CLEARCASE org, else exit
foreach(@orgs) {
	if (!isRepo($repo,$_)) {
		$out .= "ERROR: $_:$repo is not set up as a repo in Github yet. Please contact the SCM team to set up this repo before you attempt to import data into it.";
		dexit(1);
	}
}

foreach(sort sortLabel @labels) {
	chomp;
	my $lb = $_;

	# make sure we don't import TMP_* labels
	if ($lb =~ /^TMP\_/) {
		$out .= "Skipping temp label $lb\n\n";
		next;
	} else {
		$out .= "Processing $lb\@$vob created on " . $labelDate{$lb} . "\n\n";
	}
	
	# if (hasPreviousLabels($lb, $vob)) {
		# $out .= "$lb has previous labels\n";
		# dexit(1);
	# }

	
	# create config spec
	$viewtag	= "cc2git_imp_" . time() . "_" . $$;
	$csfile		= "$tmpdir/cs.$viewtag";
	my $configspec	= createConfigSpec($cspec, $lb);

	# create snapshot view
	# setcs/load snapshot view
	# if (1) {
	if (mkview($configspec)) {
		setupRepo($repo) if !$isSetup{$repo};
		
		# change to whatever branch, create it if needed
		if (dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git show-branch $gitbranch")) {
			$out .= "Git branch $gitbranch does not exist, creating it\n\n";
			# branch doesn't exist - create it off the first commit id
			my @revlist = `$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git rev-list --date-order --reverse HEAD`;
			my $firstCommit = $revlist[0];
			chomp $firstCommit;
			if ($firstCommit) {
				$fail++ if dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git checkout $firstCommit");
			} else {
				$fail++;
				print "ERROR: Unable to find first commit to create branch off";
				next;
			}
			$fail++ if dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git branch $gitbranch");
			$fail++ if dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git push --force --set-upstream git\@$gh:$org/$repo.git $gitbranch");
		} else {
			$out .= "Using existing branch $gitbranch\n\n" if $debug;
		}
		$fail++ if dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git checkout $gitbranch");
		dexit($fail) if $fail;
		
		# $fail++ if dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git pull git\@$gh:$org/$repo.git $gitbranch");
		# dexit($fail) if $fail;

		# ensure this is a clean directory and fully overwrite it with whatever is in ClearCase
		dsystem("rm -rf $repo_root/$repo/*");
		dsystem("mv $vws_root/$viewtag/vobs/$vob/* $repo_root/$repo");
		
		if ($largeFileSize) {
			# replace large files and "illegal" files with markers
			my $findCmd = "$find $repo_root/$repo -size +$largeFileSize -print";
			lprint($findCmd);
			
			my @largeFiles = `$findCmd`;
			foreach(@largeFiles) {
				chomp;
				next if /\/\.git\//;
				
				my $source = $_;
				my $target = $source;
				$target =~ s/$repo_root/$largeFileStore/;
				my $targetURL = $source;
				$targetURL =~ s/$repo_root/$largeFileURL/;
			
				lprint("Moving: $source\n\t-> $target URL\n\t-> $targetURL");

				my $parentDir = $target;
				$parentDir =~ s/(.*)\/.*/$1/;
				lprint("mkpath($parentDir)");
				if (mkpath($parentDir)) {
					if (move($source, $target)) {
						open(S2, "> $source");
						print S2 "DELETED";
						close S2;

						open(S2, "> $source.DELETED.txt");
						print S2 "$largeFileMsg\n\nORIGINAL PATH: $source\nNEW LOCATION : $targetURL\n";
						close S2;
					}
				} else {
					print "ERROR: mkpath($parentDir): $!\n";
				}
				
			}
			# end of moving large files
		}
		
		$fail++ if dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git add --all $repo_root/$repo");
		if ($comment) {
			$fail++ if dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git commit --allow-empty -am \"$comment\"");
		} else {
			$fail++ if dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git commit --allow-empty -am \"importing $lb\"");
		}
		dexit($fail) if $fail;		# create tag if this is not a main/LATEST import
		
		my $currentTag = $tag ? $tag : $lb;
		$currentTag = uc($currentTag);
		$currentTag =~ s/\W/\-/g;
		$currentTag .= '-' . time() if $lb eq 'main/LATEST';
		$fail++ if dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git tag --force $currentTag");
		dexit($fail) if $fail;		
		
		# push changes to org
		$fail++ if dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git push origin $gitbranch");
		$fail++ if dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git push --force --tags");
	} else {
		$fail++;
	}
	dexit($fail) if $fail;		

	# cleanup
	rmview();
	unlink $csfile;
	$out .= localtime() . " : Completed $lb ";
	if ($fail) {
		$out .= "with $fail failures\n\n";
	} else {
		$out .= "successfully\n\n";
	}
	$gfail += $fail;
	$fail = 0;
}

# push changes to BRIDGE org
$out .= "Attempting to push to $org/$repo...\n\n";
if (dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git push --force --all git\@$gh:$org/$repo")
	|| dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git push --force --tags git\@$gh:$org/$repo")) {
	$out .= "WARNING: Non fatal error - $org/$repo repo may not exist in Github. Please contact SCM team to do this.\n\n";
}

# cleanup
if (-d "$repo_root/$repo/.git") {
	dsystem("rm -rf $repo_root/$repo");
}

dexit($gfail);

sub isVOB {
	my ($vob) = @_;
	return `$cleartool lsvob -s /vobs/$vob 2>/dev/null`;
}

sub isRepo {
	my ($repo, $org) = @_;
	my $json = time() . 'json';
	open (JSON, "> $json");
	print JSON "{\"name\": \"$repo\", \"auto_init\":\"true\"}";
	close JSON;
	$fail++ if dsystem("$curl $curl_opts -X POST -d \@$json \"https://$gh/api/v3/orgs/$org/repos\" 2>&1");
	unlink $json;
}


sub setupRepo {
	my ($repo) = @_;
	# if it doesn't exist, attempt to git clone
	# if clone fails, return 0;
	if (!-d "$repo_root/$repo") {
		$out .= "Attempting to clone $repo\n";
		dsystem("cd $repo_root && $git clone git\@$gh:$org/$repo.git 2>&1");
		dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git config --add user.name ccadmin");
		dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git config --add user.email ccadmin\@ebay.com");
	}
	
	if (-d "$repo_root/$repo") {
		# set up config
		# dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git init");
		dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git remote add origin git\@$gh:$org/$repo.git");
		dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git fetch --prune --tags --all");
		dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git fetch origin refs/notes/*:refs/notes/*");
		dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git config --add user.name ccadmin");
		dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git config --add user.email ccadmin\@ebay.com");

		# if no readme file, create one
		createREADME();
		$isSetup{$repo} = 1;
		return 1;
	} else {
		$out .= "ERROR: Unable to clone $repo_root/$repo\n";
		return 0;
	}
}

sub createREADME {
	# create readme file if it does not exist
	my $readme = "$repo_root/$repo/README.md";
	$out .= "Attempting to create $readme\n";
	dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git checkout $gitbranch");
	if (-f $readme) {
		$out .= "Skipping because $readme already exists\n";
	} else {
		open(README, "> $readme");
		if ($comment) {
			print README $comment;
		} else {
			print README "Repo imported by import_vob.pl script on " . localtime() . " -- SCM";
		}
		close README;
		dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git add --all $repo_root/$repo");
		dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git commit -am \"initial README file\"");
		dsystem("$git --work-tree=$repo_root/$repo --git-dir=$repo_root/$repo/.git push git\@$gh:$org/$repo.git $gitbranch");
	}
}

sub dexit {
	my ($exit) = @_;
	rmview();
	
	$out .= "\n" . localtime() . " : Completed with $exit errors\n";
	my $time = time();
	if ($email) {
		my $attachmentFile = "$tmpdir/$repo.$email.$time.txt";
		open (TMP, "> $attachmentFile");
		print TMP $out;
		close TMP;
		
		my $bodyFile = "$tmpdir/$repo.$email.$$";
		open (TMP, "> $bodyFile");
		if ($exit) {
			print TMP "vob:$vob to $org/$repo import completed with $exit errors.\nPlease see attached log file.\n";
		} else {
			print TMP "vob:$vob to $org/$repo import completed.\nYou can view the imported repo here:\nhttps://$gh/$org/$repo\n\nThe repo will be automatically cleaned up (ie deleted) after 7 days.";
		}
		close TMP;

		$ENV{'EMAIL'} = 'ccadmin@ebay.com';
		foreach (split(/,/, $email)) {
			my $e = $_;
			my $cmd	 = "$mutt -s \"CC2Git: $vob vob import\" -i $bodyFile -a $attachmentFile -- $e\@ebay.com $admin\@ebay.com< /dev/null";
			$out .= "Sending email to $e, result = " . !system($cmd) . "\n\n";
		}
		
		unlink $attachmentFile;
		unlink $bodyFile;
	} else {
		print $out;
	}
	lprint($out);
	clearMutex($repo);
	exit $exit;
}

sub setMutex {
	my ($mutex) = @_;
	my $mutexFile = "$tmpdir/$mutex.mutex";
	if (-f $mutexFile) {
		$out .= "ERROR: Unable to set mutex - mutex file $mutexFile exists\n";
		return 0;
	}
	my $ret = open (MUTEX, "> $mutexFile");
	close MUTEX;
	return $ret;
}

sub clearMutex {
	my ($mutex) = @_;
	my $mutexFile = "$tmpdir/$mutex.mutex";
	return unlink $mutexFile;
}

sub getLabelList {
	my ($v) = @_;
	return %labels if %labels;
	my %temp;
	my @out = `$cleartool lstype -fmt "%n|%Nd\n" -invob /vobs/$v -kind lbtype`;
	foreach(@out) {
		chomp;
		($a, $b) = split(/\|/, $_);
		next if ($a !~ /DEV_BASE/ && $a !~ /CABOOSE_BASE/); # xxx only for today...
		$temp{$a} = $b if $b >= $since;
	}
	return %temp;
}

# sub hasPreviousLabels {
	# my ($lb, $v) = @_;
	# return 0 if ($force);
	# my $ctime = `$cleartool desc -fmt "%Nd" lbtype:$lb\@/vobs/$v`;
	# %labels = getLabelList($v);
	# foreach(keys %labels) {
		# return $_ if ($labels{$_} < $ctime);
	# }
	# return 0;
# }

sub createConfigSpec {
	my ($cs, $l) = @_;
	
	# element selection rules
	if (!$cs) {
		$cs = "element * CHECKEDOUT\nelement lost+found -none\nelement * $l\nelement * /main/0\n" if $l;
	}
	
	if ($l eq 'main/LATEST') {
		$cs = "element * CHECKEDOUT\nelement lost+found -none\nelement * /main/LATEST\n" if $l;
	}
	
	# load rules
	my @cs = split(/\n/, $cs);
	my $finalCS;
	foreach(@cs) {
		chomp;
		next if !$_;
		next if /^\s*load/;
		if (/element\s+[\\\/]/) { # only unix style element selection rules, ie /vobs/XXX
			s/element\s+[\\\/]/element \/vobs\//;
			s/\/vobs\/vobs\//\/vobs\//;
			$finalCS .= "$_\n";
			next;
		}
		$finalCS .= "$_\n";
	}
	
	$finalCS .= "\nload ";
	if (-r "c:\\") {
		$finalCS .= "\\";
	} else {
		$finalCS .= "/vobs/";
	}
	$finalCS .= "$vob\n";
	
	$out .= "Config spec =\n$finalCS\n" if $debug;
	return $finalCS;
}

sub mkview {
	my ($cs) = @_;
	my $c = "$cleartool mkview -snapshot -tag $viewtag -vws $vws_root/$viewtag.vws -host $hostname -hpath $vws_root/$viewtag.vws -gpath $vws_root/$viewtag.vws $vws_root/$viewtag";
	return 0 if dsystem($c);
	
	open(CS, "> $csfile");
	print CS $cs;
	close CS;
	
	$c = "cd $vws_root/$viewtag && $cleartool setcs -tag $viewtag $csfile";
	return !dsystem($c);
}

sub rmview {
	return if (!$viewtag || !$vws_root);
	if (-d "$vws_root/$viewtag") {
		my $c = "$cleartool rmview -force $vws_root/$viewtag";
		dsystem($c);
	}
}

sub getOauth {
	my ($g) = @_;
	open(FF, "< /pools03/html/cc2git/$g.token");
	my $oauth = <FF>;
	chomp $oauth;
	close FF;
	return $oauth;
}

# sort using explicit subroutine name
sub sortLabel {
	$labelDate{$a} <=> $labelDate{$b};  # presuming numeric
}

sub dsystem {
	my ($c) = @_;
	if ($debug) {
		print "$c\n";
		$out .= localtime() . " : CMD = $c\n";
		my $cout = `$c 2>&1`;
		chomp $cout;
		$out .= "$cout\n" if $cout =~ /\S/;
		$out .= "exit code = $?\n" if $?;
		print "$cout\n";
	} else {
		system("$c 2>&1");
	}
	return $?;
}

sub lprint() {
	my ($string) = @_;
	chomp $string;
	return if !$string;
	open (LOGFILE, ">> $logfile");
	print LOGFILE localtime() . " $string\n";
	close LOGFILE;
	print "$string\n" if $debug;
}
