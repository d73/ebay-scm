#!/usr/bin/perl
use strict;
use LWP::Simple;
use CGI "param";
use HTML::Entities;
use JSON;

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $user = getLogin();
if (!isScarAdmin($user)) {
	print "ERROR: only for SCM team";
	exit;
}

if ($ENV{'HTTP_REFERER'} !~ /^http.*:\/\/scar\S*\/scar\/approve.pl/) {
	print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/approve.pl\">";
	exit 0;
}

open(DATA, "< $rootdir/data/data.txt");
my $file; { local $/; $file = <DATA>; }
close DATA;
my %data = %{decode_json($file)};
my %systems = %{$data{'systems'}};


my $status = "Approved by $user at " . localtime();
my $requester = encode_entities(param('requester'));
my @systems = param('system');
foreach(@systems) {
	my $s = $_;
	if ($systems{$s}) {
		# print "$requester -> $s<br>";
		`$php -f $rootdir/index.php op=new_scm_approval system=$s requester=$requester status="$status"`;
	}
}

print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/approve.pl?ok=$requester\">";
exit 0;
