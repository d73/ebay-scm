#!/usr/bin/perl
use strict;
use CGI "param";
print "Content-type: text/html\n\n";

my $client_id		= '0d044b08a090f0bd687a';
my $client_secret	= 'a81a78c05abe03866e8690243f3db190d9680441';
my $github			= 'githubv3.es.ebay.com';
my $curl			= 'curl';
my $scope			= 'user,repo';
my $code			= param('code');
my $token			= param('token');

if ($code) {
	my $ret = `$curl --silent -L -k -X POST \"https://$github/login/oauth/access_token?client_id=$client_id&client_secret=$client_secret&code=$code\"`;
	$ret =~ /access_token\=([0-9a-f]+)/;
	$token = $1;
}
if (!$token) {
	print "<META HTTP-EQUIV=REFRESH CONTENT=\"0; URL=https://$github/login/oauth/authorize?scope=$scope&client_id=$client_id\">";
	exit;
}

my $username = getUsername();
if (!$username) {
	print "ERROR: unable to get username from token";
	exit;
}

# xxx - only Windows
# xxx - unix on a diff/hidden URL

# <tr>
	# <td>Operating System</td>
	# <td><select name=os>
		# <option value=win>Windows</option>
		# <option value=unix>Unix</option>
	# </td>
# </tr>

print <<EEE;
<h1>ClearCase to Git Source Code Import</h1>
<h2>What does this do?</h2>
<p>
This tool will provide you the commands needed to import your code from ClearCase to Github.<br>
It will attempt to guide you through the process by explaining what each command does. You simply copy/paste the commands as needed.<br>
<br>
For a more in-depth explanation, please see <a href=https://gist.github.corp.ebay.com/dlau/2455b9d2d7f00be929dda60d4c243ba4>this gist</a><br>
For v3mts support, please visit <a href=http://go/v3mts>http://go/v3mts</a>
<hr>
</p>
EEE

print "<form action=walkthru2.pl method=post>";
print "<table>
<tr>
	<td colspan=2><h2>Who are you?</h2></td>
</tr>
<tr>
	<td>Username</td>
	<td><input type=text size=40 readonly name=username value='$username'> (readonly)</td>
</tr>
<tr>
	<td>Personal Token</td>
	<td><input type=text size=40 readonly name=token value='$token'> (readonly)</td>
</tr>

<tr>
	<td colspan=2><br><hr><br></td>
</tr>
<tr>
	<td colspan=2><h2>Where to store your ClearCase view?</h2></td>
</tr>

<tr>
	<td>Hostname</td>
	<td><input type=text size=40 name=host value=\$HOST> eg d-sjc-1234.corp.ebay.com</td>
</tr>
<tr>
	<td>Viewtag</td>
	<td><input type=text size=40 name=viewtag value=\$VIEWTAG> what is your view name</td>
</tr>
<tr>
	<td>Local Pathname</td>
	<td><input type=text size=40 name=hpath value=\$HPATH> local path on the host (eg c:\\viewstore\\myview.vws or /somedir/viewstore/myview.vws)</td>
</tr>
<tr>
	<td>Global Pathname</td>
	<td><input type=text size=40 name=gpath value=\$GPATH> network accessible path (eg \\\\d-sjc-1234.corp.ebay.com\\viewstore\\myview.vws or /net/myhostname/viewstore/myview.vws)</td>
</tr>
<tr>
	<td>Workspace Path</td>
	<td><input type=text size=40 name=snappname value=\$SNAPPNAME> where to store your snapshot view (eg c:\\views\\myview or /somedir/views/myview)</td>
</tr>

<tr>
	<td colspan=2><br><hr><br></td>
</tr>
<tr>
	<td colspan=2><h2>What do you want to import?</h2></td>
</tr>

<tr>
	<td valign=top>Config Spec<br>and Load Rules</td>
	<td><textarea name=cs rows=20 cols=120>element * CHECKEDOUT\nelement * /main/LATEST\n\nload /vob1\nload /vob2</textarea><br>You <b>only</b> need load rules for vobs that you <b>modified</b>! You don't need all the load rules for vobs for unmodified vobs</td>
</tr>

<tr>
	<td colspan=2><br><hr><br></td>
</tr>
<tr>
	<td colspan=2><h2>Where do you want to import to?</h2></td>
</tr>

<tr>
	<td>Github Org</td>
	<td><input type=text size=40 name=org value=\$ORG> IMPORTANT - the org must already exist!</td>
</tr>
<tr>
	<td>Git Branch</td>
	<td><input type=text size=40 name=branch value=\$BRANCH></td>
</tr>
<tr>
	<td>Git Base</td>
	<td><input type=text size=40 name=base value=\$BASE> (optional) if the branch does not exist, create the branch from this base/label</td>
</tr>
<tr>
	<td>Commit Comment</td>
	<td><input type=text size=40 name=comment value=\$COMMENT></td>
</tr>

<tr>
	<td colspan=2><br><hr><br></td>
</tr>
<tr>
	<td colspan=2><h2>Special / Advanced Options</h2></td>
</tr>

<tr>
	<td>Path to curl executable</td>
	<td><input type=text size=40 name=curl value=curl></td>
</tr>
<tr>
	<td>Path to git executable</td>
	<td><input type=text size=40 name=git value=git></td>
</tr>
<tr>
	<td>Path to cleartool executable</td>
	<td><input type=text size=40 name=cleartool value=cleartool></td>
</tr>
<tr>
	<td>Special Options</td>
	<td><input type=text size=40 name=special> leave this blank unless you know what you're doing</td>
</tr>



<tr>
	<td colspan=2><br><hr><br></td>
</tr>
<tr>
	<td>&nbsp</td>
	<td><input type=submit></td>
</tr>
</table>";
print "</form>";

# <tr>
	# <td>Do Not Show Comments</td>
	# <td><input type=checkbox name=nocomments value=\$COMMENT></td>
# </tr>

sub getUsername {
	my $out = `$curl --silent -L -k  -H \"Authorization: token $token\" -X GET \"https://$github/api/v3/user\"`;
	if ($out =~ /\"login\"\: \"(\S+)\"/s) {
		return $1;
	} else {
		print $out;
		return 0;
	}
}

