#!/usr/bin/perl
use strict;
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";
my $user = getLogin();

header("SCAR - Home / $user");

print <<__EOM;
<table width="100%" border=0 cellpadding=5 cellspacing=5>
<tr id=mono><th>Manage Your Requests</th></tr>
<tr id=mono>
<td>
	<li><a href="request.pl">Create New Request</a>
	<li><a href="view.pl">View Existing Request</a>
	<li><a href="unsuspend_me.pl">Unsuspend Account</a>
	<li><a href="oauth.pl">Manage Personal OAuth Tokens</a>
	<li><a href="https://github.corp.ebay.com/settings/keys">Manage SSH Keys</a>
</td>
</tr>

<tr id=mono><td><br></td></tr>

<tr id=mono><th>For Managers Only</th></tr>
<tr id=mono>
<td>
	<li><a href="approvals.pl">View Pending Approvals</a>
</td>
</tr>
</table>
__EOM

footer();
exit 0;
