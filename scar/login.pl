use strict;
use LWP::Simple;
use Net::LDAPS;
use CGI "param";
use CGI::Cookie;
use Digest::SHA qw(sha1_hex);
use JSON;
$| = 1;

my $github		= "github.corp.ebay.com";
my $client_id		= "393df01d3e7334272960";
my $client_secret	= "db24f84a866164b5b58025cf677415db6f542fdf";
my $redirect_url	= "https://scar.es.ebay.com/scar/login_github.pl";

my $salt	= 'i<3killerbunnies';
my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";

my $username	= param('username');
my $password	= param('password');
my $code	= param('code');
my $state	= param('state');
my $ref		= param('ref') || './';
my $error;

if ($username && $password) {
	$username =~ s/.*[\\\/]//g;
	my $cmd = "$^X $rootdir/ldap.pl -u \"$username\" -p \"$password\" -op login";
	my $login = `$cmd`;
	if ($login ne '1') {
		$error = $login;
		$username = 0;
	}
}

if ($code && $state) {
	my $url = "https://$github/login/oauth/access_token?client_id=$client_id&client_secret=$client_secret&code=$code&redirect_url=$redirect_url&state=$state";
	my $output = `curl -s -X POST -H "Accept: application/json" "$url"`;
	# print "Output =<br>\n$output<br><br>\n";

	my $decoded_json = decode_json $output;
	my %hash = %{$decoded_json};
	my $access_token = $hash{'access_token'};
	# print "Access token = $access_token<br><br>\n";

	# use the access token to run github api commands
	$url = "https://$github/api/v3/user";
	# print "Getting your user credentials using $url<br>";
	$output = `curl -s -X GET -H "Authorization: token $access_token" $url`;
	# print $output;
	$decoded_json = decode_json($output);
	%hash = %{$decoded_json};
	$username = $hash{'login'};
}

if (!$username) {
	my $scope	= "user";
	my $state	= "scargithubintegration"; # this should be some random string
	my $url		= "https://$github/login/oauth/authorize?client_id=$client_id&scope=$scope&state=$state";

	my $cookie = new CGI::Cookie(
		-domain		=> ".es.ebay.com",
		-name		=> "LdapCorpUsername",
		-value		=> '',
		-expires	=> "-1d",
	);
	print "Set-Cookie: $cookie\n";
	print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";
	header("SCAR Login");
	print "<style>
a.ldap {
background-color: LightBlue;
width: 480px;
color: black;
padding: 10px;
text-align: center;
text-decoration: none;
display: inline-block;
}
a.github {
background-color: LightGreen;
width: 480px;
color: black;
padding: 10px;
text-align: center;
text-decoration: none;
display: inline-block;
}
form {
    border: 3px solid #f1f1f1;
}

input[type=text], input[type=password] {
    width: 500px;
    padding: 12px;
    margin: 8px 0;
    display: inline-block;
    border: 1px solid #ccc;
    box-sizing: border-box;
}

.container {
    padding: 16px;
}

span.password {
    float: right;
    padding-top: 16px;
}

</style>";

	if ($error) {
		print "<center><font color=red><b>LOGIN ERROR</b><pre>$error</pre></font></center>";
	}

	print <<_eoHTML;
	<form id=login method=POST action=login.pl>

	<center>
	<div class="container">
		<input type="text" placeholder="CORP Username eg jsmith" name="username" required>
		<input type="password" placeholder="CORP Password" name="password" required>
		<a href=\"javascript:{}\" class=ldap onclick=\"document.getElementById('login').submit(); return false;\">
			Login via CORP
		</a><br>
		<br>or<br><br>
		<a class=github href=$url>
			Login via GitHub
		</a></td>
	</div>
	</center>
	<input type=hidden name=ref value=$ref>
	</form>
_eoHTML
	exit;
}
	
my $time = time();
my $value = generateCookieValue($username, $time, $salt) . $time . $username;
my $cookie = new CGI::Cookie(
	-domain		=> ".es.ebay.com",
	-name		=> "LdapCorpUsername",
	-value		=> $value,
	-expires	=> "+1d",
	-secure		=> 0,
	-httponly	=> 1,
);
print "Set-Cookie: $cookie\n";
print "Cookie = $cookie<br>\n";
print "X-FRAME-OPTIONS: DENY\n";
print "Content-type: text/html\n\n";

if ($ref) {
	my $hostname = $ref;
	$hostname =~ s/http.*:\/\///g;
	$hostname =~ s/[\\\/].*//g;
	if ($ref eq './' || $hostname =~ /^[\w\-]+\.es\.ebay\.com$/) {
		print "<META HTTP-EQUIV=\"Refresh\" CONTENT=\"0;url=$ref\">";
	} else {
		print "ERROR: Unable to login to $ref";
	}
} else {
	print "OK - logged in successfully\n";
}

exit;