# create a new branch

use strict;
use Getopt::Long;
use JSON;
use LWP::Simple;

my $cc2git_url	= 'http://crp-scmtools-03.corp.ebay.com/cc2git';
my $rootDir		= '/ebay/html/cc2git';
my $repo_root	= '/ebay/repos/cc2git';
my $default_repo = 'v3core';
my $git			= '/usr/local/bin/git';
my $debug;
my $base;
my $cc_branch;
my $git_branch;
my $force;
my $c;
my $out;
GetOptions(
	"base=s"		=> \$base,
	"cc_branch=s"	=> \$cc_branch,
	"git_branch=s"	=> \$git_branch,
	"debug"			=> \$debug,
	"force"			=> \$force,
);

if (!$base || !$cc_branch || !$git_branch) {
	print "ERROR: cc_branch and git_branch and base are required\n";
	exit 1;
}

opendir(DIR1, $repo_root);
my @repos = readdir(DIR1);
closedir DIR1;
foreach(@repos) {
	my $item = $_;
	next if $item eq '.';
	next if $item eq '..';
	next if !-d "$repo_root/$item";
	$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git branch --list $git_branch";
	$out = `$c`;
	chomp $out;
	print "CMD = $c\n$out\n" if ($debug && $out);
	if ($out) {
		if ($force) {
			print "Deleting $git_branch branch in $item repo because -force is enabled\n";
			
			# delete local branch
			$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git branch -D $git_branch 2>&1";
			$out = `$c`;
			print "CMD = $c\n$out\n" if $debug;

			# delete remote branch
			$c = "$git --work-tree=$repo_root/$item --git-dir=$repo_root/$item/.git push origin --delete $git_branch 2>&1";
			$out = `$c`;
			print "CMD = $c\n$out\n" if $debug;
		} else {
			# branch exists - exit and error
			print "branch $git_branch already exists in git repo $item. Please select a git branch that does not yet exist\n";
			exit 1;
		}
	}
}


# if the branch doesn't exist yet, create a placeholder in v3core so that it marks it as "in use"
print "Creating place-holder branch in $default_repo\n" if $debug;
$c = "$git --work-tree=$repo_root/$default_repo --git-dir=$repo_root/$default_repo/.git branch $git_branch $base 2>&1";
$out = `$c`;
print "CMD = $c\n$out\n" if $debug;

# get when the branch was created
print "Getting branch creation time...\n" if $debug;
$c = "cleartool desc -fmt \"%Nd\" brtype:$cc_branch\@/vobs/v3admin 2>/dev/null";
$out = `$c`;
chomp $out;
print "CMD = $c\n$out\n" if $debug;

# get list of files from web service for X branch
my $start = $out ? $out : '20000101.000000';
my $url = "http://crp-scmtools-03.corp.ebay.com/find/index.pl?start=$start&end=NOW&vobs=ALL&branches=$cc_branch&format=json";
print "Getting list of files via $url\n" if $debug;
my $contents = get($url);
if ($contents) {
	my @arrayOfHashes = @{decode_json($contents)};
	my $out;
	foreach(@arrayOfHashes) {
		my %hash = %{$_};
		$out .= $hash{'timestamp'} . '|' . $hash{'op'} . '|' . $hash{'dbid'} . '|' . $hash{'object'} . '|' . $hash{'vob'} . "\n";
	}

	# write out lsh log file
	my $outfile = "$rootDir/tmp/$base" . '___' . $cc_branch . '.txt';
	open(OUT, "> $outfile");
	print OUT $out;
	close OUT;
	print "Output file = $outfile\n" if $debug;
}

exit 0;
