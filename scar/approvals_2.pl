#!/usr/bin/perl
use strict;
use LWP::Simple;
use CGI "Vars";
use JSON;

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

open(DATA, "< $rootdir/data/data.txt");
my $file; { local $/; $file = <DATA>; }
close DATA;

my %data = %{decode_json($file)};
my %systems = %{$data{'systems'}};

my $user = getLogin();
if ($ENV{'HTTP_REFERER'} !~ /^http.*:\/\/scar\S*\/scar\/approvals.pl/) {
	print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/approvals.pl\">";
	exit 0;
}


header("Approvals / $user");

print "<table border=0 cellpadding=10 cellspacing=0>\n";
print "<tr class=nowrap><th>Requester</th> <th>System</th><th>Status</th></tr>\n";
my %hash = %{Vars()};
foreach(sort keys %hash) {
	# print "key = $_\n";
	my $cmd;
	my $k = $_;
	next if $k !~ /^\d+$/;
	if ($hash{$k} == 1) {
		# print "Approve $_ <br>\n";
		$cmd = "$php -f $rootdir/index.php op=approve_request id=$k source=approvals_2 actor=$user";
	}
	if ($hash{$k} == 0) {
		# print "Deny $_ <br>\n";
		$cmd = "$php -f $rootdir/index.php op=deny_request id=$k source=approvals_2 actor=$user";
	}
	# print "CMD = $cmd\n";
	`$cmd`;

	# show status
	$cmd = "$php -f $rootdir/index.php op=read_request id=$k";
	my $out = `$cmd`;
	my %json = %{decode_json($out)};
	my %temp = %{$json{'data'}};
	my $r = $temp{'requester'};
	my $s = $systems{$temp{'system'}};
	my $u = $temp{'status'};
		print "<tr class=nowrap><td>" . $temp{'requester'} . "</td> <td>" . $systems{$temp{'system'}} . "</td> <td>" . $temp{'status'} . "</td></tr>";
}
print "</table><br>\n";

footer();
exit 0;

# print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/approvals.pl\">";
exit 0;
