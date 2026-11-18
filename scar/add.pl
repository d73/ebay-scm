# OK - 2/23

use strict;
use JSON;
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

open(DATA, "< $rootdir/data/data.txt");
my $file; { local $/; $file = <DATA>; }
close DATA;
my %data = %{decode_json($file)};
my %systems = %{$data{'systems'}};

my $user = getLogin();
if (!isScarAdmin($user)) {
	print "ERROR: only for SCM team";
	exit;
}
header("Bulk Approval Requests / $user");

print "<script>
function validate_form(myform) {
	if(myform.system.selectedIndex < 0) {
		alert('Please select at least one system to request access for');
		myform.system.focus();
		return false;
	}
	if(myform.requesters.value=='') {
		alert(\"Please enter usernames\");
		myform.requesters.focus();
		return false;
	}
	return true;
}
</script>\n";

print "<form action=add_2.pl method=get onsubmit=\"return validate_form(this)\">\n";
print "<table>\n";
print "<tr id=mono><td valign=top>System</td><td><select name=system multiple size=" . int(keys %systems) . ">\n";
foreach(sort keys %systems) {
	print "<option name=s value=$_>$systems{$_} &nbsp;&nbsp;</option>\n";
}
print "</select><br>Hint: Use the CTRL key to select multiple values<br><br></td></tr>";

print "<tr id=mono><td valign=top>Usernames</td><td><textarea name=requesters cols=40 rows=20></textarea><br>
Seperate usernames by newlines or commas or spaces<br>
Formats examples: qcong or qcong\@ebay.com
</td></tr>\n";

print "</table><br>\n";

print "<button type=submit id=submit>Submit</button>\n";
print "</form>";


footer();
exit 0;

