#!/usr/bin/perl
use strict;
use JSON;
use LWP::Simple;
use CGI "param";

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

open(DATA, "< $rootdir/data/data.txt");
my $file; { local $/; $file = <DATA>; }
close DATA;

my %data = %{decode_json($file)};
my %systems = %{$data{'systems'}};

my $cmd;
my $user = getLogin();
my $action = param('action');
my $sha1 = param('id');


header("Approvals via Email");

if (!$sha1 || !$action) {
	print "ERROR: invalid URL.<br>Please forward the email you clicked on to the SCM team";
	footer();
	exit;
}

if ($action eq 'approve') {
	# print "Approving request $sha1 <br>\n";
	$cmd = "$php -f $rootdir/index.php op=approve_request sha1=$sha1 source=email actor=email($user)";
}
if ($action eq 'deny') {
	# print "Denying request $sha1 <br>\n";
	$cmd = "$php -f $rootdir/index.php op=deny_request sha1=$sha1 source=email actor=email($user)";
}
my $ret;
if ($cmd) {
	# print "CMD = $cmd\n";
	$ret = `$cmd`;
}

my $out = `$php $rootdir/index.php op=read_request id=$sha1`;
my %hash = %{decode_json($out)};
my $s = $hash{'data'}{'system'};
print "<table width=\"100%\" border=0 cellpadding=10 cellspacing=0>\n";
print "<tr><td>Requester ID</td><td>" . $hash{'data'}{'requester'} . "</td></tr>\n";
print "<tr><td>System</td><td>" . $systems{$s} . "</td></tr>\n";
print "<tr><td>Assigned Approver</td><td>" . $hash{'data'}{'approver'} . "</td></tr>\n";
print "<tr><td>Your User ID</td><td>" . $user . "</td></tr>\n";
print "<tr><td>Status</td><td>" . $hash{'data'}{'status'} . "</td></tr>\n";
print "</table>\n";


footer();
exit 0;
