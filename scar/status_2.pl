# 2/23 fixed but not checked
use strict;
use LWP::Simple;
use CGI "Vars";
use URI::Escape;

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

if ($ENV{'HTTP_REFERER'} !~ /^http.*:\/\/scar\S*\/scar\/status.pl/) {
	print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/status.pl\">";
	exit 0;
}

my %hash = %{Vars()};
my $s = $hash{'s'} || 0;
foreach(keys %hash) {
	my $k = $_;
	if ($k =~ /^\d+$/) {
		my $val = $hash{$k};
		$val = uri_escape($val);
		`$php -f $rootdir/index.php op=update_status id=$k status=$val`;
	}
}
print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/status.pl?ok=1&s=$s\">";
exit 0;