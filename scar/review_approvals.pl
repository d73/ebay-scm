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

header("Review Approvals / $currentUser");

print '<script>
function fcolor (thecolor, thename) {
	var len = document.getElementsByName(thename).length;
	for(x=0; x<len; x++) {
		document.getElementsByName(thename)[x].style.color = thecolor;
		if (thecolor == "black") {
			document.getElementsByName(thename)[x].style.fontWeight = "normal";
		} else {
			document.getElementsByName(thename)[x].style.fontWeight = "bold";
		}
	}
}
</script>
';

my $k = param('k');
my %k;
foreach(split(/\,/, $k)) {
	$k{$_}= 1;
}

if (%k) {
	print "<center><div style=\"margin-left: 100px; margin-right:100px; padding: 10px; border:solid blue 4px;\">Changes saved! <img width=16 src=images/green_checkmark.png alt='Updated!'></div></center><br>\n";
}

my $cmd = "$php -f $rootdir/index.php op=get_user_approvals approver=$currentUser completed=1";
my $out = `$cmd`;
my %json = %{decode_json($out)};
my @approved = @{$json{'data'}};
my %managers;

my $userlist;
my $has_approved = 0;
foreach(@approved) {
	my %t = %{$_};
	$userlist .= $t{'requester'} . ',';
	$has_approved++;
}

my $show_all = param('all');
if (!$show_all) {
	if ($userlist) {
		$cmd = "$^X $rootdir/ldap.pl -op getuser -userlist $userlist 2>NUL";
		# print "CMD = $cmd<br>\n" if isScarAdmin($user);
		$out = `$cmd`;
		my @json = @{decode_json($out)};
		foreach (@json) {
			my %obj = %{$_};
			my $id = $obj{'id'};
			my $manager = $obj{'manager'}{'id'};
			$managers{$id} = $manager;
		}
	}

	$has_approved = 0;
	foreach(@approved) {
		my %t = %{$_};
		next if $t{'system'} ne 'github';
		my $req = $t{'requester'};
		next if $managers{$req} ne $currentUser;
		$has_approved++;
	}
}


if ($has_approved) {
	print "<form action=review_approvals_2.pl method=get>\n";
	print "<table border=0 cellpadding=10 cellspacing=0>\n";
	print "<tr><th colspan=2>Requester</th> <th>System</th> <th>Status</th> <th>Approve</th> <th nowrap>Do Nothing</th> <th>Deny</th></tr>\n";
	foreach(@approved) {
		my $isCurrentManager = 0;
		my %temp = %{$_};

		next if $temp{'system'} ne 'github';
		
		my $req = $temp{'requester'};
		if ($managers{$req} eq $currentUser) {
			$isCurrentManager = 1;
		} else {
			next if !$show_all;
		}
		
		# print "$req -> " . $managers{$req} . " -> $currentUser<br>\n" if isScarAdmin($user);
		
		my $timestamp = $temp{'approved'} ? $temp{'approved'}	: $temp{'denied'};
		my $action    = $temp{'approved'} ? "Approved"		: "Denied";
		my $image     = $temp{'approved'} ? "circle_green.png"	: "circle_red.png";
		my $id = $temp{'id'};
		
		print "<tr  class=nowrap>";
		print "<td><img height=16 src=images/$image></td>";
		print "<td name=$id>" . $temp{'requester'} . "</td>";
		print "<td name=$id>" . $systems{$temp{'system'}} . "</td>";
		if ($k{$id}) {
			print "<td name=$id>$action on " . localtime($timestamp) . " <img width=16 src=images/green_checkmark.png title='Updated!'></td>";
		} else {
			print "<td name=$id>$action on " . localtime($timestamp) . "</td>";
		}
		if ($isCurrentManager) {
			print "<td><center><label><input type=radio value='y' name=$id onclick=\"fcolor('green','$id')\">       </center></label></td>";
			print "<td><center><label><input type=radio value=''  name=$id onclick=\"fcolor('black','$id')\"checked></center></label></td>";
			print "<td><center><label><input type=radio value='n' name=$id onclick=\"fcolor('red',  '$id')\">       </center></label></td>";
		} else {
			print "<td colspan=3><center>(not their current manager)</center></td>\n";
		}
		print "</tr>\n";
	}
	print "</table>\n";
	print "<br><button type=submit id=submit>Process Requests</button></form>\n";
	print "<br><h3>Explanations</h3>
	<b>Approve</b> - re-approve this person's access for the next 6 months.<br>
	<b>Deny</b> - remove this person's access effective immediately.<br>
	<b>Do Nothing</b> - do nothing, this person's access will be revoked automatically later.<br><br>\n";
	
	# print "<h3>Questions and Answers</h3>
	# <i>Q) This person does not report to me, why does he show up on my list?</i><br>
	# A) SCAR only shows a historical record of what approvals you previously approved.<br>
	# <br>
	# <i>Q) So what should I do about someone who no longer reports to me?</i><br>
	# A) Simply leave it at 'Do Nothing'.<br>
	# <br>
	# <i>Q) What do I do about someone who no longer works for the company?</i><br>
	# A) Use the 'Deny' option to remove their access.<br>
	# <br>";
} else {
	print "No action required - you have no pending request approval reviews.<br>\n";
}

footer();
exit 0;

