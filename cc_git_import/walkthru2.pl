#!/usr/bin/perl
use strict;
use CGI "param";
print "Content-type: text/html\n\n";

my $debug			= 0;
my $client_id		= '0d044b08a090f0bd687a';
my $github			= 'githubv3.es.ebay.com';
my $scope			= 'user,repo';

my $token	= param('token');
if (!$token) {
	print "<META HTTP-EQUIV=REFRESH CONTENT=\"0; URL=https://$github/login/oauth/authorize?scope=$scope&client_id=$client_id\">";
	exit;
}

my $username	= param('username');
my $token		= param('token');
my $os			= param('os') || 'win';
my $host		= param('host');
my $viewtag		= param('viewtag');
my $hpath		= param('hpath');
my $gpath		= param('gpath');
my $snappname	= param('snappname');
my $cs			= param('cs');
my $org			= param('org');
my $branch		= param('branch');
my $base		= param('base');
my $comment		= param('comment');
my $emails		= param('emails');
my $nocomments	= param('nocomments');
my $git			= param('git');
my $cleartool	= param('cleartool');
my $curl		= param('curl');
my $special		= param('special');
foreach (split(/\s*,\s*/, $special)) {
	$os = 'unix' if $_ eq 'unix';
}

# OS specific stuff
my ($slash, $mv, $vobprefix);
if ($os eq 'win') {
	$slash	= "\\";
	$mv		= "move";
	$vobprefix = "\\";
} else {
	$slash	= "/";
	$mv		= "mv";
	$vobprefix = "/vobs/";
}

# process config spec
# split into selection rules vs load rules
my $configspec;
my $number_loadrules = 0;
my $number_cslines = 0;
my %vobs;
foreach(split(/\n/, $cs)) {
	s/^\s+//;
	s/\s+$//;
	next if !$_;
	
	if (/\s*load\s+(\S+)/) {
		my $v = $1;
		$v =~ s/[\\\/]vobs[\\\/]//;
		$v =~ s/^[\\\/]//;
		$v =~ s/[\\\/].*//;
		$vobs{$v} = 1;
	} else {
		if ($os eq 'win') {
			s/^\s*element [\\\/]vobs/element \\/;
		} else {
			s/^\s*element [\\\/]vobs/element \//;
			s/^\s*element [\\\/](\S+)/element \/vobs\/$1/;
		}
		$configspec .= "$_\n";
		$number_cslines++;
	}
}

foreach(sort keys %vobs) {
	$configspec .= "load $vobprefix$_\n";
	$number_loadrules++;
}

my $rows = 0;

# ClearCase stuff

if ($nocomments) {
	$rows = 9;
} else {
	$rows = 17 + $number_cslines + $number_loadrules;
}
print "<p>Setup ClearCase view<br><br>\n";
print "<textarea rows=$rows cols=200>";
print "# create your view\n" unless $nocomments;
print "$cleartool mkview -snapshot -tag $viewtag -vws $gpath -host $host -hpath $hpath -gpath $gpath $snappname\n";
print "cd $snappname\n";
if ($nocomments) {
	print "$cleartool edcs\n";
} else {
	print "# open a temp file, and paste in this config spec\n" unless $nocomments;
	print "$configspec\n";
	print "$cleartool setcs -force \$TEMPFILE\n";
}
print "# ClearCase will start loading your view at $snappname\n" unless $nocomments;
print "# ... wait ... wait ... wait ...\n" unless $nocomments;
print "# This will take a while\n" unless $nocomments;
print "# Setup a space to store your Git clones\n" unless $nocomments;
print "mkdir tempdir\n";
print "cd tempdir\n";
print "\n# One-time setup for this computer's Git environment\n" unless $nocomments;
print "$git config --global core.autocrlf false\n";
print "$git config --global user.name $username\n";
print "$git config --global user.email $username\@ebay.com\n";
print "</textarea></p>\n";



# Git stuff
foreach (sort keys %vobs) {
	if ($nocomments) {
		$rows = 14;
	} else {
		$rows = 30;
	}
	my $repo = $_;
	print "<p>Setup $org/$repo & Initial Sync<br><br>\n";
	print "<textarea rows=$rows cols=200>";
	
	# is this a user or an org?
	my $out = `$curl -s -k -X GET -H "Authorization: token $token" "https://$github/api/v3/users/$org"`;
	if ($org eq '$ORG' || $out =~ /\"type\"\: \"Organization\"/s) {
		# this is an org
		print "# Fork $repo from MAIN org --> $org org\n# This step will not do anything if the repos have already been forked\n" unless $nocomments;
		print "$curl -s -k -X POST -H \"Authorization: token $token\" -d \"{\\\"organization\\\":\\\"$org\\\"}\" \"https://$github/api/v3/repos/MAIN/$repo/forks\"\n";
	} elsif ($out =~ /\"type\": \"User\"/) {
		# this is a user
		if (lc($org) eq lc($username)) {
			print "# Fork $repo from MAIN org --> $org user\n# This step will not do anything if the repos have already been forked\n" unless $nocomments;
			print "$curl -s -k -X POST -H \"Authorization: token $token\" \"https://$github/api/v3/repos/MAIN/$repo/forks\"\n";
		} else {
			print "# ERROR: you ($username) are trying to fork into the '$org' user space. Only $org can fork into $org.\n";
			exit;
		}
	} else {
		print "# Fork $repo from MAIN org --> $org org\n# This step will not do anything if the repos have already been forked\n" unless $nocomments;
		print "# WARNING: the $org does not exist - please create it on Github before running the following step\n";
		print "$curl -s -k -X POST -H \"Authorization: token $token\" -d \"{\\\"organization\\\":\\\"$org\\\"}\" \"https://$github/api/v3/repos/MAIN/$repo/forks\"\n";
	}
	

	print "\n# Clone repos, checkout the $branch branch\n" unless $nocomments;
	print "$git clone https://$username:$token\@$github/$org/$repo.git $repo\n";
	print "cd $repo\n";
	
	print "\n# If the branch exists in your org/repo, checkout the $branch branch\n" unless $nocomments;
	print "$git checkout $branch\n";
	
	if ($base && $base ne '$BASE') {
		print "\n# If the branch does not exist, create it from the $base base\n" unless $nocomments;
		print "$git checkout -f -b $branch $base\n";
	} else {
		print "\n# If the branch does not exist, and you don't know the base, create it from very first commit\n" unless $nocomments;
		print "    # First, let's find the absolute first commit\n" unless $nocomments;
		print "    # This command will return a SHA1, eg 5c71e...\n" unless $nocomments;
		print "    cd $repo\n";
		print "    $git rev-list --max-parents=0 HEAD\n";
		print "\n    # Now create a branch from the output of the previous command\n" unless $nocomments;
		print "    $git checkout -f -b $branch \$OUTPUT\n";
		print "# End If\n";
	}

	print "\n# Move the .git dirs into the correct location in your snapshot view\n" unless $nocomments;
	print "$mv $snappname" . $slash . "tempdir" . $vobprefix . $repo . $slash . ".git $snappname" . $vobprefix . $repo . $slash . ".git\n";

	print "cd $snappname" . $vobprefix . $repo . "\n";

	print "\n# Add/Commit changes to Git\n" unless $nocomments;
	print "$git add --all\n";
	print "$git commit -am \"$comment\"\n";
	print "$git push -f origin $branch\n\n";
	print "</textarea></p>\n";
}

if ($nocomments) {
	$rows = 3 + 4 * ($number_loadrules);
} else {
	$rows = 4 + 6 * ($number_loadrules);
}
print "<p>Subsequent Syncs<br>Repeat this step as needed to sync ClearCase to Git<br><br>\n";
print "<textarea rows=$rows cols=200>";
print "# Pull to update Git repo\n" unless $nocomments;
foreach (sort keys %vobs) {
	my $repo = $_;
	print "cd " . $snappname . $vobprefix . $repo . "\n";
	print "$git pull\n";
}

print "\n# Update ClearCase view\n" unless $nocomments;
print "$cleartool update -f\n";
foreach (sort keys %vobs) {
	my $repo = $_;
	print "\n# Commit/push changes to $org/$repo\n" unless $nocomments;
	print "cd " . $snappname . $vobprefix . $repo . "\n";
	print "$git add --all\n";
	print "$git commit -am \"$comment\"\n";
	print "$git push -f origin $branch\n";
}
print "</textarea></p>";
