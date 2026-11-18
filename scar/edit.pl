# ok 2/24
use strict;
use JSON;
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $user = getLogin();
if (!isScarAdmin($user)) {
	print "ERROR: only for SCM team";
	exit;
}
header("SCM Edit User / $user");

print "<script>
function validate_form(myform) {
	if(myform.name.value=='') {
		alert(\"Please enter the person's username\");
		myform.name.focus();
		return false;
	}
	return true;
}
</script>";

print "<form action=edit_2.pl method=get onsubmit=\"return validate_form(this)\">\n";
print "<table>\n";
print "<tr id=mono><td>Username or<br>Service Account Owner</td><td><input id=name type=text name=o></td></tr>\n";
print "</table><br>\n\n<button type=submit id=submit>Submit</button>\n";
print "</form>";


footer();
exit 0;


