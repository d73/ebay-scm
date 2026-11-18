use strict;
use CGI "param";

my $rootdir	= 'c:/inetpub/wwwroot/scar';
my $prefill	= param('qq');
my $username	= param('username');
my $cache	= param('cache');
if ($username) {
	my $opts = "-op getuser -u $username";
	if (!$cache) {
		$opts .=  " -nocache";
	}
	print "Content-type:text/plain\n\n";
	print `$^X $rootdir/ldap.pl $opts`;
} else {
	print "Content-type:text/html\n\n";
	print "<h1>Orgchart Query</h1>
	<form action=ldap_query.pl method=get>
	<table border=0 cellpadding=5>
	<tr><td>Username</td>		<td><input type=text name=username value=$prefill></td></tr>
	<tr><td>&nbsp;</td>		<td><input type=submit></td></tr>
	</table>
	</form>"
}