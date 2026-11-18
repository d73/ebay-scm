#!/usr/bin/perl
use strict;
use LWP::Simple;
use CGI "Vars";

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $user = getLogin();
if ($ENV{'HTTP_REFERER'} !~ /^http.*:\/\/scar\S*\/scar\/audit.pl/) {
	print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/audit.pl\">";
	exit 0;
}

# print "Processing...<br>\n";
my %hash = %{Vars()};
foreach(sort keys %hash) {
	# print "key = $_\n";
	my $cmd;
	my $k = $_;
	next if $k !~ /^\d+$/;
	if ($hash{$k} == 1) {
		# print "&nbsp;&nbsp; approve $_ <br>\n";
		$cmd = "$php -f $rootdir/index.php op=approve_request id=$k source=audit_2 actor=$user";
	}
	if ($hash{$k} == 0) {
		# print "&nbsp;&nbsp; deny $_ <br>\n";
		$cmd = "$php -f $rootdir/index.php op=deny_request id=$k source=audit_2 actor=$user";
	}
	# print "CMD = $cmd\n";
	`$cmd`;
	# exit;
}
print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/audit.pl\">";
exit 0;
