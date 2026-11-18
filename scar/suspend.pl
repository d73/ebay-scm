use strict;
use JSON;
use CGI "param";

my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $requester = param('requester');
my $user = getLogin();
if (!isScarAdmin($user)) {
	print "ERROR: only for SCM team";
	exit;
}
header("SCM Suspend User / $user");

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

print "<form action=suspend_2.pl method=get onsubmit=\"return validate_form(this)\">\n";
print "<table>\n";
print "<tr id=mono><td>Username</td><td><input id=requester type=text name=requester value='$requester'></td></tr>\n";
print "<tr id=mono><td>Reason</td><td><input id=reason type=text name=reason value=\"no 2FA\"> (optional, default = 'no 2FA')</td></tr>\n";
print "</table><br>\n\n<button type=submit id=submit>Submit</button>\n";
print "<input type=hidden name=op value=remove_scm_approval>";
print "<input type=hidden name=force value=1>";
print "</form>";


footer();
exit 0;


