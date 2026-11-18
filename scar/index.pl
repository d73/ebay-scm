use strict;
my $rootdir		= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $user = getLogin();
my $baseURL = 'https://scar.es.ebay.com/scar';
if (isScarAdmin($user)) {
	print "<meta http-equiv=\"refresh\" content=\"0; url=$baseURL/scm.pl\">";
} else {
	print "<meta http-equiv=\"refresh\" content=\"0; url=$baseURL/scar.pl\">";
}