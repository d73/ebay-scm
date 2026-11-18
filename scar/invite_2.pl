use strict;
use JSON;
use Data::Dumper;
use CGI "param";

my $requester	= param('requester');
my $host	= param('host') ? param('host') : 'github.ebay.com';
my $email	= param('email');
my $rootdir	= 'c:/inetpub/wwwroot/scar';
my $curl	= 'c:/git/mingw64/bin/curl.exe';
my $php		= 'c:/php/php.exe';
my $tokenFile	= "$rootdir/data/github.ebay.com.token";

require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $requester = param('requester');
my $user = getLogin();
if (!isScarAdmin($user)) {
	print "ERROR: only for SCM team";
	exit;
}
header("SCM Invite User / $user");

my $token = getToken($tokenFile);
# print "Inviting $requester $host $email $token";
print "Attempting to invite $requester ($email) to $host<br><br>\n";
my $cmd = $curl . ' -s -X POST -H "Authorization: token ' . $token . '" -d "{\"login\":\"' . $requester . '\",\"email\":\"' . $email . '\"}" "https://' . $host . '/api/v3/admin/users" 2>&1';
my $out = `$cmd`;
my %json = %{decode_json($out)};
if ($json{'html_url'}) {
	print "OK - created user <a href=" . $json{'html_url'} . ">$requester</a><br>\n";
	
	my $g = `$php -f $rootdir/index.php op=send_new_invite_email to=$email host=$host`;
	%json = %{decode_json($g)};
	if ($json{'data'} > 0) {
		print "OK - sent email to $email<br>\n";
	} else {
		print "FAIL - unable to send email to $email<br>\n";
		print "If this is a valid email, ask the user to go to  <a href=https://$host/password_reset>https://$host/password_reset</a> to reset their password and login<br>\n";
	}
} else {
	print "<font color=red>Failed - please see error message below, fix it, and try again<br><br>\n";
	my @errors = @{$json{'errors'}};
	foreach(@errors) {
		my %hash = %{$_};
		print "<li> ERROR: " . $hash{'message'} . "</li>\n"  if $hash{'message'};
	}
	print "</font>\n";
}

footer();
exit 0;
