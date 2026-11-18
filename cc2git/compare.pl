use strict;
use Getopt::Long;

my $cc_branch	= 'f2350_e833_ecas_release';
my $git_branch	= 'f2350_e833_ecas_release_git_read';
my $vob			= 'v3trading';
my $rootDir		= '/ebay/html/cc2git';
my $tmpdir		= "$rootDir/tmp";
my $cleartool	= '/usr/atria/bin/cleartool';
my $viewtag		= 'crp-scmtools-03_cc2git_compare';

GetOptions(
	"cc_branch=s"	=> \$cc_branch,
	"vob=s"		=> \$vob,
);

my $configspec = createConfigSpec($cc_branch);
system("$cleartool startview $viewtag");
if (!-r "/view/$viewtag") {
	system("$cleartool mkview -tag $viewtag -host crp-scmtools-03.corp.ebay.com -hpath $tmpdir/" . $viewtag . ".vws -gpath $tmpdir/" . $viewtag . ".vws $tmpdir/" . $viewtag . ".vws");
	system("$cleartool startview $viewtag");
}
setcs($viewtag, $configspec);

my %ccHash;
my %gitHash;

my $dir;
my $filename;
my $size;

# get hash for cc
foreach(getRecursiveLS()) {
	chomp;
	# print "LINE: $_\n";
	
	if (/\/view\/$viewtag\/vobs(\/$vob.*)\:/) {
		$dir = $1;
		# print "DIR = $dir\n";
		next;
	}
	
	# drwxrwxrwx  4      37809 ccusers  133 Jan 24  2012 AddressBookService
	# drwxrwxrwx  4      60196 ccusers  124 Jul 25 12:59 EbayCheckoutRulesEngine
	# -r--r--r-- 1 62119 ccusers 1152 Apr  8  2011 TypeDependencies.xml
	if (/\S+\s+\d+\s+\S+\s+\S+\s+(\d+)\s+\S+\s+\d+\s+\S+\s+(\S.*\S)\s*$/) {
		$size = $1;
		$filename = $2;
		$ccHash{"$dir/$filename"} = $size;
		# print "$dir/$filename = $size\n";
		next;
	}
	
	# print "Skipping...\n";
}

# foreach(sort keys %ccHash) {
	# print "$_ = " . $ccHash{$_} . "\n";
# }

# get hash for git
my $sha1;
foreach(getGitLSTree()) {
	chomp;
	# print "LINE: $_\n";
	
	if (/\S+\s\S+\s+(\S+)\s+(\d+)\s+(\S.*\S)/) {
		# $sha1 = $1;
		# $size = $2;
		$gitHash{"/$vob/$3"} = $2;
		next;
	}
}

my %notInCC;
my %notInGit;
my %diffSize;
foreach(keys %gitHash) {
	if (!$gitHash{$_} && !$ccHash{$_}) {
		# OK
		next;
	}

	if ($gitHash{$_} && !$ccHash{$_}) {
		$notInCC{$_} = "git=$gitHash{$_} cc=$ccHash{$_}";
		next;
	}
	
	if ($gitHash{$_} && $ccHash{$_} && $gitHash{$_} ne $ccHash{$_}) {
		$diffSize{$_} = "git=$gitHash{$_} cc=$ccHash{$_}";
		next;
	}
	
	if ($gitHash{$_} && $ccHash{$_} && $gitHash{$_} eq $ccHash{$_}) {
		# good :)
		next;
	}

	print "ERROR 1: Key=$_ git=" . $gitHash{$_} . " cc=" . $ccHash{$_} . "\n";
}

foreach(keys %ccHash) {
	if (!$gitHash{$_} && !$ccHash{$_}) {
		# OK
		next;
	}

	if ($ccHash{$_} && !$gitHash{$_}) {
		$notInGit{$_} = 1;
		next;
	}
	
	if ($gitHash{$_} && $ccHash{$_} && $gitHash{$_} ne $ccHash{$_}) {
		$diffSize{$_} = 1;
		next;
	}
	
	if ($gitHash{$_} && $ccHash{$_} && $gitHash{$_} eq $ccHash{$_}) {
		# good
		next;
	}
	
	print "ERROR 2: Key=$_ git=" . $gitHash{$_} . " cc=" . $ccHash{$_} . "\n";
}

if (%notInCC) {
	print "These files exist in Git but not in CC:\n";
	foreach(sort keys %notInCC) {
		chomp;
		print "$_ => $notInCC{$_}\n";
	}
}

if (%notInGit) {
	print "These files exist in CC but not in Git:\n";
	foreach(sort keys %notInGit) {
		chomp;
		print "$_\n";
	}
}


if (%diffSize) {
	print "These files have different size in CC vs Git:\n";
	foreach(sort keys %diffSize) {
		chomp;
		print "$_\n";
	}
}




sub createConfigSpec {
	my ($branch) = @_;
	my $cs = "element * CHECKEDOUT
element lost+found -none
element * .../f2350_e833_ecas_release/LATEST -time 20130731T15:32:17
mkbranch f2350_e833_ecas_release
element * E833_DEV_BASE
element * /main/0
end mkbranch";
	return $cs;
}

sub setcs {
	my ($viewtag, $cs) = @_;
	my $csfile = "$tmpdir/$viewtag.cs";

	open(CS, "> $csfile");
	print CS $cs;
	close CS;
	my $c = "cd /view/$viewtag && $cleartool setcs -tag $viewtag $csfile"; 
	my $ret = system($c);
	unlink $csfile;
	if ($ret) {
		print "ERROR: Unable to setcs for $viewtag:\n$cs\n";
		return 0;
	} else {
		return 1;
	}
}

sub getRecursiveLS {
	# `ls -lR /view/$viewtag/vobs/$vob 2>&1`
	my @ret;
	open (LS, "< /var/tmp/lslr2");
	while(<LS>) {
		chomp;
		push(@ret, $_);
	}
	close LS;
	return @ret;
}


sub getGitLSTree {
	# git ls-tree -r -l refs/heads/f2350_e833_ecas_release_git_read
	my @ret;
	open (LS, "< /var/tmp/ls-tree");
	while(<LS>) {
		chomp;
		push(@ret, $_);
	}
	close LS;
	return @ret;
}