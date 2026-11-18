# ok 2/25
use strict;
use LWP::Simple;
use CGI "param";
use JSON;

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

open(DATA, "< $rootdir/data/data.txt");
my $file; { local $/; $file = <DATA>; }
close DATA;

my %data = %{decode_json($file)};
my %systems = %{$data{'systems'}};
my %sysactive = %{$data{'active'}};
my %userLdapStateCache;

my $user = getLogin();
my $currentUser = $user;
if (isScarAdmin($user) && param('u')) {
	$currentUser = param('u');
}

header("Approval Audit / $currentUser");

print '<script>
function unhidesubmit() {
	document.getElementById("changed").style.display = "";
	document.getElementById("unchanged").style.display = "none";
}
</script>';

my $cmd = "$php -f $rootdir/index.php op=get_user_approvals approver=$currentUser completed=1";
my $out = `$cmd`;
my %json = %{decode_json($out)};
my @temp = @{$json{'data'}};
if (@temp) {
	print "<form action=audit_2.pl method=get>\n";
	print "<table border=0 cellpadding=10 cellspacing=0>\n";
	print "<tr class=nowrap><th>Requester</th> <th>System</th>
	<th>Status</th>
	<th>Approve</th>
	<th>Deny</th></tr>\n";
	foreach(sort appr_sort @temp) {
			my %temp = %{$_};
			
			print "<tr class=nowrap><td>";
			my $isAlive = isAlive($temp{'requester'});
			if ($isAlive) {
				print $temp{'requester'};
			} else {
				print "<s>" . $temp{'requester'} . "</s>";
			}
			print "</td>";
			
			print "<td>";
			if ($sysactive{$temp{'system'}}) {
				print $systems{$temp{'system'}};
			} else {
				print "<s>" . $systems{$temp{'system'}} . "</s>";
			}
			print "</td>";
			
			print "<td>" . $temp{'status'} . "</td>";

			print "<td><input type=radio ";
			print $temp{'approved'} ? "checked" : "";
			print " value=1 id=approve name=" . $temp{'id'} . "></td>";

			print "<td><input type=radio ";
			if ($temp{'denied'} || !$isAlive || !$sysactive{$temp{'system'}}) {
				print "checked";
			}
			print " value=0 id=deny name=" . $temp{'id'} . "></td>";

			print "</tr>\n";
	}
	print "</table><br>";
	print "<button type=submit class=submit id=changed >Save Changes and Complete Audit</button>";
	# print "<button type=submit class=submit id=unchanged onclick=\"window.location.href='audit_2.pl?unchanged=1'; return false\">Complete Audit</button>";
	print "</form>\n";
	print "Note: <s>strikethrough</s> means disabled, eg the person has left the company or we no longer use this system";
} else {
	print "You have no previously completed request approvals to audit.";
}

footer();
exit 0;

sub appr_sort {
	my %a = %{$a};
	my %b = %{$b};
	return 0
		|| $a{'requester'} cmp $b{'requester'}
		|| $a{'system'} cmp $b{'system'}
		|| $a{'approver'} cmp $b{'approver'}
		|| $a{'status'} cmp $b{'status'}
		;
}

sub isAlive {
	my ($u) = @_;
	if (!defined $userLdapStateCache{$u}) {
		my $cmd = "$^X $rootdir/ldap.pl -op isvaliduser -u $u";
		my $ret = `$cmd`;
		chomp $ret;
		$userLdapStateCache{$u} = $ret;
	}
	return $userLdapStateCache{$u};
}