# ok 2/23

use strict;
use LWP::Simple;
use JSON;
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $user = getLogin();
if (!isScarAdmin($user)) {
	print "SCM only";
	exit 0;
}

header("SCAR Tools for SCM / $user");

print <<__EEE;
<script>
function validate_form(myform) {
	if(myform.name.value=='') {
		alert("Please enter the person's username");
		myform.name.focus();
		return false;
	}
	return true;
}
</script>
<form action=edit_2.pl method=get onsubmit="return validate_form(this)">
View/Edit Username: <input type=text name=o id=name>
</form>

<li><a href=edit.pl>VIEW/EDIT</a> - View user info, modify user requests, or create new user requests<br>
You can view a user's org chart, approve a user's request, delete a bad request, or even create a new request with a specific management chain.<br>
<br>

<li><a href=suspend.pl>SUSPEND</a> - Suspend a user's account<br>
Suspend a user's account for whatever reason<br>
<br>

<!-- <li><a href=ldap_query.pl>ORG CHART</a> - View a user's orgchart<br>
<br> -->

<li><a href=approve.pl>APPROVE</a> - Manually approve a user<br>
<br>

<li><a href=add.pl>ADD</a> - Bulk add users to be approved<br>
If you have a group of users who cannot access http://scar (eg because of firewalls),
you can use this to add them to the approval list. This does NOT automatically give them access.
It just starts the approval process for them, as if they had logged in and requested approval themselves.<br>
<br>

<li><a href=scar.pl>SCAR</a> - Go to the normal SCAR page that users see when they login<br><br>

<li><a href=/phpMyAdmin>phpMyAdmin</a> - Direct access to the SCAR database<br><br>

<li><a href=https://wiki.vip.corp.ebay.com/display/scmteam/SCAR+troubleshooting+guide>Troubleshooting</a> - Wiki page on how to troubleshoot SCAR/LDAP issues<br>

<br><br>
__EEE

chdir($rootdir);

print "<pre>";
print "Check ghusers info: ";
print `cat data/check_ghusers.txt`;
print "\n\nGit Info\nBRANCH = " . `git rev-parse --abbrev-ref HEAD` . "\n";
print `git remote -v show -n` . "\n";
print `git log -1`;
print "</pre>\n";

footer();
exit 0;
