<?php
if (!strstr($_SERVER['HTTP_HOST'], 'corp.ebay.com')) {
	header("Location: http://crp-scmtools-03.corp.ebay.com/find");
	exit;
}

$title = "Find Checkins - Live Report";
$t_start = date("d-M-y", time() - (60 * 60 * 24 * 2)); # default to searching for stuff within the last 2 days 

function getVobList() {
	$outArray = array();
	exec("cleartool lsvob -s", $outArray);
	natcasesort($outArray);
	foreach($outArray as &$line) {
		$line = substr($line, 6);
	}
	return $outArray;
}
?>
<html>
<head>
<title><?php print $title?></title>
<script>
function validateForm() {
	var requiredFields = ['vobs', 'start'];
	for (var fieldname in requiredFields) {
		document.forms["mainForm"][requiredFields[fieldname]].style.backgroundColor = "";
		var val = document.forms["mainForm"][requiredFields[fieldname]].value;
		if (val == null || val == "" || val == "0") {
			document.forms["mainForm"][requiredFields[fieldname]].style.backgroundColor = "yellow";
			document.forms["mainForm"][requiredFields[fieldname]].focus();
			alert("ERROR: This is a required field");
			return false;
		}
	}
}
</script>
</head>
<body>
<center>
<form name=mainForm method=get action=index.pl onsubmit="return validateForm()">
<table width=0 border=0>
<tr>
<td colspan=3><h1><?php print $title?></h1></td>
</tr>
<tr valign=top>
<td>
	<table cellpadding=10 cellspacing=0>
	<tr valign=top>
		<td>Time Range</td>
		<td><input type="text" name="start" size=15 value="<?php print $t_start?>"> &mdash; <input type="text" name="end" size=15 value="NOW"><br>* see below for time format strings accepted</td>
	</tr>
	<tr>
		<td valign=top>VOBs</td>
		<td><select name=vobs multiple size=15>
		<option value=ALL>&nbsp;All VOBs&nbsp;</option>
		<option value=TRAIN>&nbsp;V3/V4 Train VOBs&nbsp;</option>
	<?php
		foreach(getVobList() as $item) {
			print "<option value=$item>&nbsp;$item&nbsp;</option>\n";
		}
	?>
		</td>
	</tr>
	</table>
</td>
<td width=20> &nbsp; </td>
<td>
	<table cellpadding=10 cellspacing=0>
	<tr>
		<td>Branches</td>
		<td><input type="text" name="branches"> comma seperated eg main,f1234_myfeature.</td>
	</tr>
	<tr>
		<td>Path</td>
		<td><input type="text" name="paths"> eg /v3core/directoryA, NOT case sensitive </td>
	</tr>
	<tr>
		<td>Users</td>
		<td><input type="text" name="users"> comma seperated eg jsmith,dlau. Default = all users</td>
	</tr>
<!--	<tr>
		<td>Paths</td>
		<td><input type="text" name="paths"> Default = all paths</td>
	</tr> -->
	<tr>
		<td>Output Format</td>
		<td><select name="format">
			<option value="html">HTML - human readable table (default)</option>
			<option value="csv"	>CSV &nbsp;&nbsp;- download and open in Excel</option>
			<option value="json">JSON - for script consumption</option>
			<option value="aggregated">VOB level summary</option>
			</select>
		</td>
	</tr>
	<!--
	<tr>
		<td>CODE REVIEW ID</td>
		<td><input type="text" name="codereviewid">  code review id (eg 12345) or * for any code review id</td>
	</tr>
	<tr>
		<td>CONCISE</td>
		<td><input type="checkbox" name="concise"> enable concise printing without formatting</td>
	</tr>
	<tr>
		<td>Show Files</td>
		<td><input type="checkbox" name="showfiles" checked> show files that were checked in</td>
	</tr>
	<tr>
		<td>Show Directories</td>
		<td><input type="checkbox" name="showdirs" checked> show directories that were checked in</td>
	</tr>
	<tr>
		<td>Hide 0th Version</td>
		<td><input type="checkbox" name="hidezero" checked> do not show version 0</td>
	</tr>
	-->
	
	<tr>
		<td valign=top>Display these fields</td>
		<td><select name=fields multiple size=10>
			<option value="timestamp" selected>&nbsp;timestamp&nbsp;</option>
			<option value="user" selected>&nbsp;user name&nbsp;</option>
			<option value="path" selected>&nbsp;pathname&nbsp;</option>
			<option value="version" selected>&nbsp;version number&nbsp;</option>
			<option value="comment" selected>&nbsp;comment&nbsp;</option>
			<option value="vob">&nbsp;vob&nbsp;</option>
			<option value="branch">&nbsp;branch&nbsp;</option>
			<option value="changeset_number">&nbsp;changeset number&nbsp;</option>
			<option value="bugid">&nbsp;bug id&nbsp;</option>
			<option value="codereviewid">&nbsp;code review id&nbsp;</option>
			<option value="object">&nbsp;object&nbsp;</option>
			<option value="dbid">&nbsp;dbid&nbsp;</option>
			</select>
		</td>
	</tr>

	<tr>
		<td>Sort by</td>
		<td><select name=sortby>
			<option value="timestamp">timestamp</option>
			<option value="user">user</option>
			<option value="path">path</option>
			<option value="version">version</option>
			<option value="vob">vob</option>
			</select>
			
			<select name=sortorder>	
			<option value="asc">ascending</option>
			<option value="desc">descending</option>
			</select>
		</td>
	</tr>

	<tr>
		<td>Debug?</td>
		<td><input type="checkbox" name="debug"> show some extra debug output</td>
	</tr>

	</table>
</td>
</tr>
<tr>
	<td colspan=2></td>
	<td>
		<br><input type="submit" value="&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;SEARCH&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;">
	</td>
</tr>
<tr><td colspan=3><br><br>Time formats accepted:
<li>Merge Monitor style time strings eg <i>02-May-12.09:57:59</i> or <i>02-May-12</i> (ie 2nd May 2012 at midnight)
<li>Relative time formats eg <i><b>-</b>10 min</i> (ie 10 minutes ago), or hours or days or weeks or months. Or even <i>TODAY</i> and <i>YESTERDAY</i>
<li>UNIX epoch time ie number of seconds since January 1, 1970 UTC eg <i>1337215618</i>. If you are using Java, use something like <i>System.currentTimeMillis()/1000</i>
<br>
<br>
Or maybe you prefer to set up a scheduled checkin report on a <a href="email_schedule_by_branch.php">per branch</a> basis or <a href="email_schedule_by_path.php">filtered by path</a>?
</td>
<tr><td colspan=3><br><br><hr>
	<li>Something doesn't work? <a style="text-decoration:none" href="http://scm.corp.ebay.com/cfdocs/scm/support/ebay_submit.cfm">Click here to open an SCM ticket :-)</a>
	<li>Want to make a suggestion for new features? <a style="text-decoration:none" href="http://jirap.corp.ebay.com/secure/CreateIssue.jspa?pid=10088&issuetype=4&Create=Create">Click here to create a new JIRA request</a>
</td>
</table>

</form>
</body>
</html>