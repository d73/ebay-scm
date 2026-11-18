#!/usr/bin/perl
use strict;
use warnings;
use LWP::Simple;
use CGI "param";
use HTML::Entities;
use JSON;
$CGI::LIST_CONTEXT_WARN = 0;

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $user = getLogin();
if (!isScarAdmin($user)) {
	print "ERROR: only for SCM team";
	exit;
}

if ($ENV{'HTTP_REFERER'} !~ /^http.*:\/\/scar\S*\/scar\/add.pl/) {
	print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/add.pl\">";
	exit 0;
}

open(DATA, "< $rootdir/data/data.txt");
my $file; { local $/; $file = <DATA>; }
close DATA;
my %data = %{decode_json($file)};
my %systems = %{$data{'systems'}};

header("Bulk Requests Creation / $user");

print "Systems = " . encode_entities(join(' ', param('system'))) . "<br><br>\n";

foreach(split(/[\,\s\n]+/, param('requesters'))) {
	chomp;
	s/\@.*//g;
	my $u = encode_entities($_);
	print "Processing user = <a target='_view' href=edit_2.pl?o=$u>$u</a><br>\n";
	my $out = `$^X $rootdir/ldap.pl -op getuser -u $u`;
	my %userinfo = %{decode_json($out)};
	my $mgr = $userinfo{'manager'}{'id'};

	if ($mgr) {
		print "&nbsp;&nbsp; Manager = $mgr<br>\n";
		foreach(param('system')) {
			chomp;
			my $s = $_;
			if ($systems{$s}) {
				print "&nbsp;&nbsp; System = " . $systems{$s} . "<br>\n";
				`$php -f $rootdir/index.php op=new_request requester=$u owner=$u approver=$mgr system=$s`;
			}
		}
	} else {
		print "ERROR: Unable to find management chain for user '$u'<br>\n";
	}
	print "<br>\n";
}


print "<br><br><a href=add.pl>[ BACK ]</a>";
exit 0;
