#!/usr/bin/perl
use strict;
use JSON;
use CGI "param";
use HTML::Entities;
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
if (!isScarAdmin($user)) {
	print "ERROR: only for SCM team";
	exit;
}
header("SCM Approval Overrides / $user");

print "<script>
function validate_form(myform) {
	if(myform.system.selectedIndex < 0) {
		alert('Please select at least one system to request access for');
		myform.system.focus();
		return false;
	}
	if(myform.requester.value=='') {
		alert(\"Please enter the person's username\");
		myform.requester.focus();
		return false;
	}
	return true;
}
</script>";

if (param('ok')) {
	my $ok = encode_entities(param('ok'));
	print "<font color=green>OK: Approved <a target='_view' href='/scar/view.pl?u=$ok'>$ok</a> - click the link to verify</font>";
} else {
	print "Use this web form to manually approve users.<br>This overrides the usual approval process.<br>If you are not sure about this, please talk to Derek";
}
print "<br><br>\n";


print "<form action=approve_2.pl method=get onsubmit=\"return validate_form(this)\">\n";
print "<table>\n";
print "<tr id=mono><td>Username</td><td><input type=text name=requester></td></tr>\n";
print "<tr id=mono><td valign=top>System</td><td><select name=system multiple size=" . int(keys %systems) . ">\n";
foreach(sort keys %systems) {
	print "<option name=s value=$_>$systems{$_} &nbsp;&nbsp;</option>\n";
}
print "</select></td></tr>
<tr><td></td><td><br>Hint: Use the CTRL key to select multiple values</td></tr>
</table><br>\n";

print "<button type=submit id=submit>Submit</button>\n";
print "</form>";


footer();
exit 0;
