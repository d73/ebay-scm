use strict;
use JSON;
use CGI "param";

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
my $requester	= param('requester');
my $reason	= param('reason');

require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $requester = param('requester');
my $user = getLogin();
if (!isScarAdmin($user)) {
	print "ERROR: only for SCM team";
	exit;
}
header("SCM Suspend User / $user");

my $j = `$php -f $rootdir/index.php op=remove_scm_approval force=1 reason="$reason" requester=$requester`;
my %j = %{decode_json($j)};
if ($j{'data'} == 1) {
	print "<a href=edit_2.pl?o=$requester>$requester</a> suspended successfully";
} else {
	print "ERROR: " . $j{'data'};
}

footer();
exit 0;


