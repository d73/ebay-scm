# obsolete???

use strict;

my $git			= '/usr/local/bin/git';
my $repoRoot	= '/ebay/repos/cc2git';
my $cleartool	= '/usr/atria/bin/cleartool';

chdir($repoRoot);
my @vobs = `$cleartool lsvob -s`;
foreach(@vobs) {
	my $vob = $_;
	$vob =~ s/\/vobs\///;
	if (!-d "$repoRoot/$vob") {
	
		my $cmd = "$git clone git\@github.corp.ebay.com:BRIDGE/$vob.git 2>/dev/null";
		print "Cloning $vob\n";
		print "CMD: $cmd\n";
		system($cmd);
		print "\n";
	}
}
