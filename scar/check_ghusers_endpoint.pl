# OK - 2/23

use strict;
use CGI "param";
my $count = param('c');
my $users = param('u');

my $rootdir	= 'c:/inetpub/wwwroot/scar';

my $out = localtime();
if ($count) {
	$out .= " - suspended $count users $users\n";
}
print "X-FRAME-OPTIONS: DENY\nContent-type: text/plain\n\n";
print $out;

open CG, "> $rootdir/data/check_ghusers.txt";
print CG $out;
close CG;

exit;