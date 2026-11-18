<?php
$title = "Find Checkins - Scheduled Report by Branch";
$t_lastdate	= date("d-M-Y", time() + (60 * 60 * 24 * 90)); # default to stop emails after 30 days

function getVobList() {
	$outArray = array();
	exec("cleartool lsvob -s", &$outArray);
	natcasesort(&$outArray);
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
	var requiredFields = ['enddate', 'frequency', 'emailto', 'branches', 'vobs'];
	var ret = true;
	for (var fieldname in requiredFields) {
		document.forms["mainForm"][requiredFields[fieldname]].style.backgroundColor = "";
		var val = document.forms["mainForm"][requiredFields[fieldname]].value;
		if (val == null || val == "" || val == "0") {
			document.forms["mainForm"][requiredFields[fieldname]].style.backgroundColor = "yellow";
			document.forms["mainForm"][requiredFields[fieldname]].focus();
			ret = false;
		}
	}
	if (ret == false) {
		alert("ERROR: Please fill in these required fields");
	}
	return ret;
}
</script>
</head>
<body>
<center>
<form name=mainForm method=get action=email_schedule_setup.pl onsubmit="return validateForm()">
<table width=0 border=0>
<tr>
<td colspan=3><h1><?php print $title?></h1></td>
</tr>
<tr valign=top>
<td>
	<table cellpadding=10 cellspacing=0>
	<tr>
		<td valign=top>VOBs</td>
		<td><select name=vobs multiple size=15>
		<option value=ALL selected>&nbsp;All VOBs&nbsp;</option>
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
		<td>Users</td>
		<td><input type="text" name="users"> comma seperated eg jsmith,dlau. Default = all users</td>
	</tr>
	<tr>
		<td>Output Format</td>
		<td><select name="format">
				<option value="html">HTML - human readable table (default)</option>
				<option value="csv">CSV &nbsp;&nbsp;- download and open in Excel</option>
			</select>
		</td>
	</tr>
	<tr>
		<td>Frequency</td>
		<td><input type="number" min=1 max=30 name="frequency" value=1> how often (in days) should this email be sent?</td>
	</tr>
	<tr>
		<td>End Date</td>
		<td><input type="text" name="enddate" value="<?php echo $t_lastdate?>"> stop sending emails after what date? (default = <? echo $t_lastdate?>)</td>
	</tr>
	<tr>
		<td>Email To</td>
		<td><input type="text" name="emailto"> username (eg jsmith) or DL (eg DL-eBay-team-whatever)</td>
	</tr>
	</table>
</td>
</tr>
<tr>
	<td colspan=2></td>
	<td>
		<br><input type="submit" value="&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;SCHEDULE&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;">
	</td>
</tr>
<tr><td colspan=3>
<br><br>
Would you prefer to run a <a href=".">live report</a> or set up a scheduled checkin report <a href="email_schedule_by_path.php">filtered by path</a>?
<br><br><hr>
	<li>Something doesn't work? <a style="text-decoration:none" href="http://scm.corp.ebay.com/cfdocs/scm/support/ebay_submit.cfm">Click here to open an SCM ticket :-)</a>
	<li>Want to make a suggestion for new features? <a style="text-decoration:none" href="http://jirap.corp.ebay.com/secure/CreateIssue.jspa?pid=10088&issuetype=4&Create=Create">Click here to create a new JIRA request</a>
</td>
</table>

</form>
</body>
</html>