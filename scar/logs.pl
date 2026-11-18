#!/usr/bin/perl
use strict;
use CGI "param";
my $rootdir	= 'c:/inetpub/wwwroot/scar';
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $user = getLogin();
if (!isScarAdmin($user)) {
	print "SCM only";
	exit 0;
}

my $lines = param('lines') ? param('lines') : 50;
my $textrows = $lines < 80 ? ($lines+2) : 80;
my $logfile = "$rootdir/logs/log.txt";

header("Logs for SCM - Not Really Working :-(");


print "<form method=get action=logs.pl>Filter by string: <input type=number name=lines value=\"$lines\"></form>";

print "<textarea wrap=off cols=90 rows=$textrows>";
print `tail -$lines $logfile`; # no more tial! :(
print "</textarea>";

footer();
exit 0;
