# ok 2/23 
use strict;
use JSON;
use LWP::Simple;
use CGI "param";

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

open(DATA, "< $rootdir/data/data.txt");
my $file; { local $/; $file = <DATA>; }
close DATA;

my %data = %{decode_json($file)};
my %systems = %{$data{'systems'}};

my $user = getLogin();

header("Update Request Status");
if (!isScarAdmin($user)) {
	print "ERROR: Only SCM users have access to this page";
	exit 1;
}

if (param('ok')) {
	print "<font color=green>" . localtime() . " - changes have been saved</font>";
}

# my $show_errors = 'checked';
# if (param('errors')) {
	# $show_errors = '';
# }
# print "Errors = $show_errors";

my $userlist = param('s');
if ($userlist) {
	# print "<form action=status.pl method=get>\n
	# <input type=checkbox $show_errors name=errors onclick='submit(this);'> Show Errors Only 
	# <input type=hidden name=s value=\"$userlist\">
	# </form>\n";

	my $phpout = `$php -f $rootdir/index.php op=get_users s=$userlist`;
	my %json = %{decode_json($phpout)};
	my @temp = @{$json{'data'}};
	if (@temp) {
		my $s = $_;
		my $found = 0;
		my $out = "<br><br>\n";
		$out .= "<form action=status_2.pl method=post>\n";
		$out .= "<input type=hidden name=s value=$userlist>\n";
		$out .= "<input type=hidden name=scm value=$user>\n";
		$out .= "<table border=0 cellpadding=10 cellspacing=0>\n";
		$out .= "<tr class=nowrap><th>User ID</th><th>System</th><th>Status</th></tr>\n";
		foreach(sort appr_sort @temp) {
			my %temp = %{$_};
			$found = 1;
			if ($temp{'status'} !~ /error/i) {
				$out .= "<tr class=nowrap><td>" . $temp{'requester'} . "</td><td>" . $systems{$temp{'system'}} . "</td><td><input type=text name=" . $temp{'id'} . " value='" . $temp{'status'} . "' size=60></td></tr>\n";
			}
		}
		$out .= "</table><br><button type=submit id=submit>Update Requests</button></form>\n";
		print $out if $found;
	} else {
		print "No access requests found<br>\n";
	}
} else {
	print "ERROR: usage: status.pl?s=user1,user2,user3,...<br>\n";
}

footer();
exit 0;

sub appr_sort {
	my %a = %{$a};
	my %b = %{$b};
	return 0
		|| $a{'requester'} cmp $b{'requester'}
		|| $a{'system'}    cmp $b{'system'}
		|| $a{'approver'}  cmp $b{'approver'}
		|| $a{'status'}    cmp $b{'status'}
		;
}
