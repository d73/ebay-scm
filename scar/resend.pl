#!/usr/bin/perl
use strict;
use LWP::Simple;
use HTML::Entities;
use CGI "param";
use JSON;

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $user = getLogin();
if ($ENV{'HTTP_REFERER'} !~ /^http.*:\/\/scar\S*\/scar\/view.pl/) {
	print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/view.pl\">";
	exit 0;
}

my $requester = $user;
my $owner = $user;
if (param('svc')) {
	$requester = param('svc');
	$requester =~ s/\s//g;
	if ($requester !~ /^[\w\-\.\_]+$/) {
		print "ERROR: Invalid service request name - '" . encode_entities($requester) . "'";
		exit 0;
	}
}

if (param('owner') ne $user && !isScarAdmin($user)) {
	print "ERROR: you can only re-request for yourself ($user) not on behalf of other people (" . param('owner') . ")";
	exit;
}


open(DATA, "< $rootdir/data/data.txt");
my $file; { local $/; $file = <DATA>; }
close DATA;
my %data = %{decode_json($file)};
my %systems = %{$data{'systems'}};

my $ret;
if (`$^X $rootdir/ldap.pl -op isActiveUser -u $requester`) {
	my $cmd = "$php -f $rootdir/index.php op=resend_new_request_email approver=" . param('approver') . " system=" . param('system') . " requester=" . param('requester') . " owner=" . param('owner');
	my $out = `$cmd`;
}

print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/view.pl\">";
exit 0;
