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

my $user = getLogin();
my $currentUser = $user;
if (isScarAdmin($user) && param('u')) {
	$currentUser = param('u');
}

header("Pending Approvals / $currentUser");

print '<script>
function fapprove (theElement) {
	var theForm = theElement.form, z = 0;
	for(z=0; z<theForm.length;z++){
		if(theForm[z].type == \'radio\' && theForm[z].id == \'approve\'){
			theForm[z].checked = theElement.checked;
		}
	}
}

function fdeny (theElement) {
	var theForm = theElement.form, z = 0;
	for(z=0; z<theForm.length;z++){
		if(theForm[z].type == \'radio\' && theForm[z].id == \'deny\'){
			theForm[z].checked = theElement.checked;
		}
	}
}
</script>';

my $cmd = "$php -f $rootdir/index.php op=get_user_approvals approver=$currentUser";
my $out = `$cmd`;
my %json = %{decode_json($out)};
my @temp = @{$json{'data'}};
if (@temp) {
	print "<form action=approvals_2.pl method=get>\n";
	print "<table border=0 cellpadding=10 cellspacing=0>\n";
	print "<tr class=nowrap><th>Requester</th> <th>System</th>
	<th>Status</th>
	<th><input title=\"Approve all\" name=all type=\"radio\" onclick=\"fapprove(this); return false;\"/> Approve</th>
	<th><input title=\"Deny all\"name=all type=\"radio\" onclick=\"fdeny(this); return false;\"/> Deny</th></tr>\n";
	foreach(sort appr_sort @temp) {
		my %temp = %{$_};
		print "<tr class=nowrap><td>" . $temp{'requester'} . "</td> <td>" . $systems{$temp{'system'}} . "</td> <td>" . $temp{'status'} . "</td>";
		print "<td><input type=radio value=1 id=approve name=" . $temp{'id'} . "></td>";
		print "<td><input type=radio value=0 id=deny name=" . $temp{'id'} . "></td>";
		print "</tr>\n";
	}
	print "</table><br><button type=submit id=submit>Process Requests</button></form>\n";
} else {
	print "You have no pending request approvals.<br>";
}

print "<a href=review_approvals.pl>Show previously completed requests</a>";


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

