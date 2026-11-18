# 2/24 ok but index.php not working yet
use strict;
use LWP::Simple;
use HTML::Entities;
use CGI "param";
use JSON;

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";
$CGI::LIST_CONTEXT_WARN = 0;

my $user  = getLogin();
my $system= param('s');
my $svc   = param('svc');
my $agree = param('agree') ? param('agree') : 0;

if (($ENV{'HTTP_REFERER'} !~ /^http.*:\/\/scar\S*\/scar\/request.pl/) && ($ENV{'HTTP_REFERER'} !~ /^http.*:\/\/scar\S*\/scar\/request_2.pl/)) {
	print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/request.pl\">";
	exit 0;
}

if (!$agree && $system eq "github"&& ($user eq "dlau" || $user eq "pmrowczynski")) {
	my $cmd = "$php -f $rootdir/index.php op=has_signed_github_tos requester=$user json=0";
	my $out = `$cmd`;
	if (!$out) {
		header("");
		print getTOS($system);
		print "<form action=request_2.pl method=get>\n";
		print "<br><br><hr><input type=checkbox name=agree value=1> OK I agree... Anything you say!!!<br>\n";
		print "<input type=hidden name=s value=$system>\n";
		print "<input type=hidden name=svc value=$svc>\n" if $svc;
		print "<br><br>\n";
		print "<button type=submit id=submit>Next</button>\n";
		print "</form>";
		footer();
		exit;
	}
}

my $cmd;
my $out;

if ($agree) {
	$cmd = "$php -f $rootdir/index.php op=sign_tos user=$user system=$system sha=" . getTOSCommit($system);
	$out = `$cmd`;
}

my $ret;
my $requester = $user;
my $owner = $user;
if (param('svc')) {
	$requester = param('svc');
	$requester =~ s/\s//g;
	if ($requester !~ /^[a-zA-Z0-9\-\.]+$/) {
		$ret = "ERROR: Invalid characters in '" . encode_entities($requester) . "' - only alphanumeric characterss and dashes are allowed.";
	} else {
	}
}

if (!$ret) {
	open(DATA, "< $rootdir/data/data.txt");
	my $file; { local $/; $file = <DATA>; }
	close DATA;
	my %data = %{decode_json($file)};
	my %systems = %{$data{'systems'}};


	my $cmd = "$^X $rootdir/ldap.pl -op isActiveUser -u $requester";
	if (`$cmd` == 1) {
		foreach(param('s')) {
			my $s = $_;
			if ($systems{$s}) {
				my @managers = `$^X $rootdir/ldap.pl -op getManagers -u $owner`;
				my ($u, $n) = split(/\|/, $managers[0]);
				next if $u eq $user;
				my $c = "$php -f $rootdir/index.php op=new_request approver=$u system=$s requester=$requester owner=$owner json=0";
				$c =~ s/\//\\/g;
				my $o = `$c`;
				# print $out;
			}
		}
	} else {
		$ret = "ERROR: $requester is not a valid LDAP account";
	}
}


if ($ret) {
	print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/request.pl?svc=" . param('svc') . "&message=$ret\">";
} else {
	print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/view.pl\">";
}
exit 0;


