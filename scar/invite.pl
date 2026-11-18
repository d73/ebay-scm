use strict;
use JSON;
use CGI "param";

my $rootdir		= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $requester = param('requester');
my $user = getLogin();
if (!isScarAdmin($user)) {
	print "ERROR: only for SCM team";
	exit;
}
header("SCM Invite User / $user");

print "<script>
function validate_form(myform) {
	if(myform.requester.value=='') {
		alert(\"Please enter the person's username\");
		myform.requester.focus();
		return false;
	}
	return true;
}
</script>";

print "<form action=invite_2.pl method=get onsubmit=\"return validate_form(this)\">\n";
print "<table>\n";
print "<tr id=mono><td>Invite to</td><td><input id=host type=text name=host value='github.ebay.com' disabled></td></tr>\n";
print "<tr id=mono><td>Username</td><td><input id=requester type=text name=requester value='$requester'></td></tr>\n";
print "<tr id=mono><td>Email</td><td><input id=email type=text name=email value='$requester\@ebay.com'></td></tr>\n";
print "</table><br>\n\n<button type=submit id=submit>Submit</button>\n";
print "</form>";


footer();
exit 0;


