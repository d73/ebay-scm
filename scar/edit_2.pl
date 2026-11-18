# ok 2/24
use strict;
use JSON;
use LWP::Simple;
use HTML::Entities;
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
my %active = %{$data{'active'}};

my $user = getLogin();
if (!isScarAdmin($user)) {
	print "ERROR: only for SCM team";
	exit;
}

my $o = encode_entities(param('o'));
if (!$o) {
	print "<META http-equiv=\"refresh\" content=\"0;URL=edit.pl\">";
	exit;
}

my $out = `$php -f $rootdir/index.php op=get_user_requests requester=$o`;
# print $out;
my %json = %{decode_json($out)};
my @temp = @{$json{'data'}};

my $owner = $o;
if ($temp[0]) {
	my %owner = %{$temp[0]};
	if ($owner{'owner'}) {
		$owner = $owner{'owner'};
	}
}


if ($owner eq $o) {
	header("View/Edit User Info for $o");
} else {
	header("View/Edit User Info for $o ($owner)");
}

if (param('m')) {
	print "<font color=green>";
	foreach(split(/\|/, encode_entities(param('m')))) {
		chomp;
		print "<li>$_</li>\n" if $_;
	}
	print "</font><br><br>";
	print "<META http-equiv=\"refresh\" content=\"60;URL=edit_2.pl?o=$o\">";
}

my $s = $_;
my $found = 0;
print "<form action=edit_3.pl method=get>";
print "<input type=hidden name=o value=$o>";

my $out = "<font size=+2><b>Existing Requests</b></font>\n";
$out .= "<br>\n";
$out .= "<table border=0 cellpadding=10 cellspacing=0>\n";
$out .= "<tr class=nowrap><th>Requester</th><th>System</th><th>Approver</th><th>Status</th><th>Approve</th><th>Delete</th></tr>\n";
foreach(sort appr_sort @temp) {
	my %temp = %{$_};
	$found = 1;
	my $summary = '#' . $temp{'id'};
	my $lockouts = get_lockout_count($temp{'requester'});
	$out .= "<tr valign=top class='nowrap' title='$summary'><td>" . $temp{'requester'} . "</td><td>" . $temp{'system'} . "</td><td>";
	if ($temp{'approver'} eq 'SCM') {
		$out .= $temp{'approver'};
	} else {
		$out .= "<a href=edit_2.pl?o=" . $temp{'approver'} . ">$temp{'approver'}<a>";
}
	$out .= "</td><td>";
	if ($temp{'status'} =~ /account locked/i) {
		$out .= "<font color=red>" . $temp{'status'} . "<br>Locked out $lockouts times</font>";
	} else {
		$out .= $temp{'status'};
	}
	$out .= "</td>";
	$out .= "<td><input type=radio name='state_" . $temp{'id'} . "' value=approve></td>";
	$out .= "<td><input type=radio name='state_" . $temp{'id'} . "' value=delete></td>";
	$out .= "</tr>\n";
}
$out .= "</table>\n";
print $out if $found;
print "<br><button type=submit id=submit>Submit Changes</button>";
print "</form><br><hr><br>";


print "<form action=edit_3.pl method=get>";
print "<font size=+2><b>Create New Requests for $o</b></font>\n";
print "<table border=0 cellpadding=10 cellspacing=0>\n";
print "<tr valign=top><td rowspan=4>\n";
print "<input type=hidden name=o value=$o>";
print "<select name=s multiple size=" . int (keys %systems) . ">";
foreach(sort keys %systems) {
	print "<option value=$_>$systems{$_} &nbsp;&nbsp;</option>\n" if ($active{$_});
}
print "</select></td>";
print "<tr><td>Approver</td><td><input type=text name=a></td></tr>";
print "<tr><td>Service Account (if any)</td><td><input type=text name=r></td></tr>";
print "</tr></table>";
print "<br><button type=submit id=submit>Create Requests</button>";
print "</form><br><hr><br>";


print "<font size=+2><b>Misc Links</b></font><br><br>
<table border=0 cellspacing=0 cellpadding=5>
<tr>
	<td> See what $o sees</td>
	<td><a href=request.pl?u=$owner>new request</a></td>
	<td><a href=view.pl?u=$owner>view requests</a></td>
</tr>
<tr>
	<td>Github links</td>
	<td><a href=https://github.corp.ebay.com/stafftools/users/$owner/admin>user admin</a></td>
	<td><a href=https://github.corp.ebay.com/stafftools/users/$owner/security>security</a></td>
</tr>
<tr>
	<td>Misc</td>
	<td><a href=https://hub.corp.ebay.com/profile/$owner>TheHub user profile</a></td>
	<td><a href=./logs/$owner.txt>user log</a></td>
</tr>
<tr>
	<td>&nbsp;</td>
	<td><a href=./suspend.pl?requester=$o>Suspend $o</a></td>
	<td><a href=./invite.pl?requester=$o>Invite $o to github.ebay.com</a></td>
</tr>
</table>
<br><br>\n";


print "<font size=+2><b>Search for Different User</b></font><br>";
print "<script>
function validate_form(myform) {
	if(myform.name.value=='') {
		alert(\"Please enter the person's username\");
		myform.name.focus();
		return false;
	}
	return true;
}
</script>
<form action=edit_2.pl method=get onsubmit=\"return validate_form(this)\">
Username <input type=text name=o id=name value=$o> <input type=submit value='>'>
</form>";

print "<br><hr><br><font size=+2><b>Account Info</b></font><br>\n";
if ($owner ne $o) {
	print "Service Account = $o<br>Owner = $owner<br>\n";
}

# my $ldap = `$^X $rootdir/ldap.pl -op getuser -u $o -nocache`;
my $ldap = `$^X $rootdir/ldap.pl -op getuser -u $o 2>&1`;
$ldap =~ s/\\(\'|\"|\\)/$1/g;

if ($ldap =~ /ERROR/) {
	print "<font color=red><b>Something went wrong with LDAP - please try again</b></font><br>\n";
} elsif ($ldap =~/\"invalid\"\s+\:\s+1/s) {
	print "<font color=red><b>WARNING: account is invalid or not found</b></font><br>\n";
} elsif ($ldap !~ /\"disabled\"\s+\:\s+0/s) {
	print "<font color=red><b>WARNING: account is permanently disabled</b></font><br>\n";
} elsif ($ldap !~ /\"lockedout\"\s+\:\s+0/s) {
	print "<font color=red><b>WARNING: account is temporarily locked out</b></font><br>\n";
}
print "<pre>$ldap</pre>\n";

footer();
exit 0;


sub appr_sort {
	my %a = %{$a};
	my %b = %{$b};
	return 0
		|| $a{'requester'}	cmp $b{'requester'}
		|| $a{'system'}		cmp $b{'system'}
		|| $a{'approver'}	cmp $b{'approver'}
		|| $a{'status'}		cmp $b{'status'}
		;
}

sub get_lockout_count {
	my ($x) = @_;
	my $count = 0;
	my $logfile = "$rootdir/logs/$x.txt";
	open(LOGFILE, "< $logfile");
	while(<LOGFILE>) {
		$count++ if /no 2FA/i;
	}
	close LOGFILE;
	return $count;
}