#!/usr/bin/perl
use strict;
use CGI "Vars";

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $user = getLogin();
if ($ENV{'HTTP_REFERER'} !~ /^http.*:\/\/scar\S*\/scar\/review_approvals.pl/) {
	print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/review_approvals.pl\">";
	exit 0;
}

my %hash = %{Vars()};
my $k;
foreach(sort keys %hash) {
	my $cmd;
	my $key = $_;
	my $val = $hash{$key};
	# print "$key => $val<br>\n";
	
	# do nothing
	next if !$val;
	
	# approve
	if ($val eq 'y') {
		# print "Approve $key <br>\n";
		$cmd = "$php -f $rootdir/index.php op=approve_request id=$key source=review_approvals_2 actor=$user";
		$k .= "$key,";
	}
	
	# deny
	if ($val eq 'n') {
		# print "Deny $key <br>\n";
		$cmd = "$php -f $rootdir/index.php op=deny_request id=$key source=review_approvals_2 actor=$user";
		$k .= "$key,";
	}
	
	# print "CMD = $cmd\n";
	`$cmd`;
}

print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/review_approvals.pl?k=$k\">";
exit 0;
