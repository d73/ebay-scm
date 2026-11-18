use strict;
use CGI "param";

my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $system= param('s') || "github";
header("");
print getTOS($system);
print "<br><br><hr><input type=checkbox name=agree value=1> OK I agree... Anything you say!!!<br>\n";
print "<br><br><hr>(INFO) last changed in commit " . getTOSCommit($system) . "\n";
footer();
