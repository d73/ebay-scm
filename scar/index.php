<?php
# =====================================
#	User config
# =====================================

# read command line arguments into $_GET
if (isset($argv)) {
	parse_str(implode('&', array_slice($argv, 1)), $_GET);
}
setdebug(1);

$githubs = array(
	"github.corp.ebay.com",
	"githubv3.es.ebay.com"
);
$maxSelectRows = 999999; # max number of rows to return on a SELECT statement
$bcc = 0;
$expiration_max_days = 30; # approvals expire in X days
$expiration_warn_days = 14; # warn users X days before expiration
$no_remove_limit = 48; # number of hours, before which you can't remove an SCM approval
// $authkey	= '2bf707c9fd37d23b9045b9f3662f9ce17a37c1a3'; # change oauth key

# path to stuff
$curl		= 'C:\\Git\\mingw64\\bin\\curl.exe';
$perl		= "c:\\perl\\bin\\perl.exe";
$rootdir	= "c:\\inetpub\\wwwroot\\scar";
$sha1sum	= "c:\Git\\usr\bin\\sha1sum.exe";
$logdir		= "$rootdir\\logs";
$datadir	= "$rootdir\\data";

$logfile	= "$logdir/_" . date("Ymd") . ".txt";
$datafile	= "$datadir/data.txt";
$statsfile	= "$datadir/stats.txt";

$hostfile	= '/c/inetpub/wwwroot/gitcmd/ssh/known_hosts';
$publickey	= '/c/inetpub/wwwroot/gitcmd/ssh/id_rsa';

$json = json_decode(file_get_contents("$datafile"));
$systems	= (array) $json->systems;
$sysadmins	= (array) $json->admins;
$sysgroups	= (array) $json->groups;
$approval_emails= (array) $json->approval_emails;

# $timeFormat = "M d Y h:i:s A";
$timeFormat = "D M j G:i:s Y"; # Tue Apr 7 07:46:06 2015



# =====================================
#	Get params from query string
# =====================================
$t	= microtime(TRUE);
$op	= strtolower($_GET['OP'])	? strtolower($_GET['OP'])	: strtolower($_GET['op']);
$debug	= strtolower($_GET['DEBUG'])	? strtolower($_GET['DEBUG'])	: strtolower($_GET['debug']);	$debug	 = intval($debug);
$compact= strtolower($_GET['COMPACT'])	? strtolower($_GET['COMPACT'])	: strtolower($_GET['compact']);	$compact = intval($compact);
$_GET	= array_change_key_case ($_GET);
if (!$op) {
	header('Location: index.html');
	exit;
} else {
	# send page header
	# only output text since this is a json service, ie no html markup needed
	header('Content-type: text/plain');
}


# =====================================
# 	SETUP - DO NOT MODIFY THIS PART
# =====================================

# db config
$dbHost = 'scar.es.ebay.com';
$dbUser = 'rw';
$dbPass = 'rwrw0216sc@r';
$dbName = 'scar';
$dbConn	= null;

# enable/disable debugging
setdebug($debug);

# Connect to DB
if (!db_begin()) {
	eprint("Unable to connect to DB");
	exit;
}


# =====================================
# 	BEGIN: DO REAL WORK
# =====================================


dprint("Executing dynamic function: $op()");
if (function_exists($op)) {
	$ret = $op();
	$final['data'] = $ret;
} else {
	print "ERROR: Unknown op '$op'\n";
}


# =====================================
# 	END: DO REAL WORK
# =====================================



# =====================================
# 	REPORT RESULTS
# =====================================

if (!($_GET['json'] === '0')) {
	if ($compact) {
		print json_encode($final);
	} else {
		print json_format(json_encode($final));
	}
	print "\n";
}

# Disconnect from DB
db_end();



# =============================================================================
#
#		HIGH LEVEL FUNCTIONS
#
# =============================================================================

function getToken($h) {
	global $datadir;
	$ret = file_get_contents("$datadir/$h.token");
	return trim($ret);
}

function get_systems() {
	global $systems;
	foreach(array_keys($systems) as $s) {
		$data[]=$s;
	}
	return $data;
}


function send_review_approvals_cron_email($to) {
	global $bcc;
	if (!$to) {
		$to = $_GET['to'];
	}
	if (!$to) {
		return 0;
	}
	
	$subject = "Review SCAR Approvals";
	if ($bcc) {
		$headers .= "Bcc: dlau@ebay.com\r\n";
	}

	$headers .= 'From: SCM Admin <scar-admin@ebay.com>' . "\r\n" .
'Reply-To: scar-admin@ebay.com' . "\r\n" .
'MIME-Version: 1.0' . "\r\n" .
'Content-Type: text/html; charset=ISO-8859-1' . "\r\n";

	$body = "<html><head></head><body><h1>Review Your SCAR Approval</h1><br>";
	$body .= "Hello $to<br>
<br>
Please review your SCAR approvals every 6 months to make sure that only the people who require access to our source code have access.<br>
https://scar.es.ebay.com/scar/review_approvals.pl<br>
<br>
<b>Instructions</b><br><br>
Every person you have approved through SCAR will appear on the list. You can perform one of these actions to each person:<br>
<li><b>Approve</b> - re-approve this person's access for the next 6 months.
<li><b>Deny</b> - remove this person's access effective immediately.
<li><b>Do Nothing</b> - do nothing, this person's access will be revoked automatically later.<br><br>\n";

	$body .= "If you have any problems, please contact the SCM team by email at <a href='mailto:support@ebay.zendesk.com'>support@ebay.zendesk.com</a>.<br><br>\n</body></html>";

	# xxx beta mails
	// $to = 'dlau';
	// print ("T=$to S=$subject H=$header B=$body");
	$ret = mail ($to . '@corp.ebay.com', $subject, $body, $headers);
	lprint("	=> send_review_approvals_cron_email to=$to status=$ret");
	return $ret;
}


function send_added_email($req, $to, $sys) {
	global $systems, $bcc, $approval_emails;
	if (!$to) {
		return 0;
	}
	$subject = "Request for Access to " . $systems[$sys];
	if ($bcc) {
		$headers .= "Bcc: dlau@ebay.com\r\n";
	}

	# xxx beta mails
	// $to = 'dlau';
	
	$headers .= 'From: SCM Admin <scar-admin@ebay.com>' . "\r\n" .
'Reply-To: scar-admin@ebay.com' . "\r\n" .
'MIME-Version: 1.0' . "\r\n" .
'Content-Type: text/html; charset=ISO-8859-1' . "\r\n";

	$body = "<html><head></head><body><h1>SCM Access Approval</h1><br>";
	$body .= "Hello $to<br><br>Your account '$req' has been approved for access to: " . $systems[$sys] . "<br><br>";
	$body .= $approval_emails[$sys] . "<br>\n";
	$body .= "If you have any problems, please contact the SCM team by email at <a href='mailto:support@ebay.zendesk.com'>support@ebay.zendesk.com</a>.<br><br>\n</body></html>";
	$ret = mail ($to . '@corp.ebay.com', $subject, $body, $headers);
	lprint("	=> send_added_email status = $ret");
	return $ret;
}


function resend_new_request_email() {
	global $timeFormat;
	$arg = $_GET;
	$sql = "SELECT DISTINCT id,sha1 FROM approvals WHERE requester='" . $arg['requester'] . "' AND system='" . $arg['system'] . "' AND owner='" . $arg['owner'] . "' AND approver='" . $arg['approver'] . "'";
	db_sql($sql, $result);
	if ($result) {
		$sha1 = $result[0]->sha1;
		$id = $result[0]->id;
		if(send_new_request_email($arg['approver'], $arg['requester'], $arg['owner'], $arg['system'], $sha1, 0)) {
			$status = "Resent approval request at " . date($timeFormat);
		} else {
			$status = "ERROR: Unable to resend approval request at " . date($timeFormat);
		}
		update_status($id, $status);
	} else {
		return "ERROR: Unable to find request";
	}
}

function send_new_request_email($to, $req, $owner, $sys, $sha1, $all) {
	if (!$to) {
		return 0;
	}

	global $perl, $rootdir, $systems, $bcc;

	$ldap = `$perl $rootdir/ldap.pl -op getUser -u $owner`;
	$userinfo = json_decode($ldap);

	$subject = "Request by $owner for Access to " . $systems[$sys];

	if ($bcc) {
		$headers .= "Bcc: dlau@ebay.com\r\n";
	}

	$headers .= 'From: SCM Admin <scar-admin@ebay.com>' . "\r\n" .
'Reply-To: scar-admin@ebay.com' . "\r\n" .
'MIME-Version: 1.0' . "\r\n" .
'Content-Type: text/html; charset=ISO-8859-1' . "\r\n";

	$body = "<html><head></head><body>
<h1>SCM Access Approval</h1>

Hello<br><br>You have an SCM Access Request approval awaiting your response.<br><br>

<table border=1 cellspacing=0 cellpadding=5>
<tr><td>Your Approver ID</td><td>$to</td></tr>
<tr><td>Requester ID</td><td>$owner</td></tr>
<tr><td>Requester Name</td><td>"
. urldecode($userinfo->fullname)
. "</td></tr>";

	if ($owner != $req) {
		$body .= "<tr><td>Service Account ID</td><td>$req</td></tr>";
	}
	$body .= "<tr><td>System</td><td>" . $systems[$sys] . "</td></tr></table><br>";

	$body .= "Please select an action:<br><br>\n
<a href='https://scar.es.ebay.com/scar/email.pl?action=approve&id=$sha1' target='_blank'
style='color: #ffffff; text-decoration: none; border-radius: 3px; -webkit-border-radius: 3px; -moz-border-radius: 3px; background-color: #008800; border: 10px solid #008800; display: inline-block;'>
&nbsp;&nbsp;APPROVE&nbsp;&nbsp;
</a>
&nbsp;&nbsp;
<a href='https://scar.es.ebay.com/scar/email.pl?action=deny&id=$sha1' target='_blank'
style='color: #ffffff; text-decoration: none; border-radius: 3px; -webkit-border-radius: 3px; -moz-border-radius: 3px; background-color: #ff0000; border: 10px solid #ff0000; display: inline-block;'>
&nbsp;&nbsp;DENY&nbsp;&nbsp;
</a>
<br><br>
You may delegate this task by forwarding this email.
<br><br>
You can also view the full full list of approvals awaiting your response:<br>
<a href=https://scar.es.ebay.com/scar/approvals.pl>https://scar.es.ebay.com/scar/approvals.pl</a><br>";

	$body .= "<br><hr><br>\n
Q) Why am I receiving this email?<br>\n
A) Access to eBay's source control systems (ie GitHub and ClearCase) now require a person's immediate manager. You are receiving this because you are in this person's management chain. You can read the <a href=https://wiki.vip.corp.ebay.com/display/SCM/Requesting+Access+to+GitHub+and+ClearCase>wiki page</a><br>\n
<br>
Q) This thing is buggy! Or, I have feedback. Who can I talk to?<br>\n
A) The SCAR tool is still in public beta. Send all feedback to Derek Lau at <a href='mailto:dlau@ebay.com'>dlau@ebay.com</a><br>
";

	// xxx for beta purposes only
	if ($owner == "dlau") {
		$to = "dlau";
	}
	$ret = mail ($to . '@corp.ebay.com', $subject, $body, $headers);
	lprint("	=> email status = $ret");
	return $ret;
}


function send_new_invite_email() {
	global $bcc;
	$arg = $_GET;
	$to = $arg['to'];
	$host = $arg['host'];
	if (!$to || !$host) {
		return -1;
	}


	$subject = "Invitation to join $host";
	
	if ($bcc) {
		$headers .= "Bcc: dlau@ebay.com\r\n";
	}

	$headers .= 'From: SCM Admin <scar-admin@ebay.com>' . "\r\n" .
'Reply-To: scar-admin@ebay.com' . "\r\n" .
'MIME-Version: 1.0' . "\r\n" .
'Content-Type: text/html; charset=ISO-8859-1' . "\r\n";

	$body = "<html><head></head><body>
<h1>Invitation to join $host</h1>
You have been invited to join $host<br>
<br>
Your email = $to<br>
Please go to <a href=https://$host/password_reset>https://$host/password_reset</a> to reset your password and login<br>
</body></html>";

	$ret = mail ($to, $subject, $body, $headers);
	return $ret;
}


function new_request() {
	global $debug, $timeFormat, $systems, $rootdir, $perl, $sha1sum;
	$arg = $_GET;
	$sql = "SELECT DISTINCT * FROM approvals WHERE requester='" . $arg['requester'] . "' AND system='" . $arg['system'] . "' AND approver='" . $arg['approver'] . "'";
	db_sql($sql, $result);
	
	if ($result) {
		$ret = "Request " . $arg['requester'] . " / " . $arg['system'] . " already exists";
		$status = $result[0]->id;
		print("status = " . $status . "\n");

		lprint("	=> existing request $status");
		return 0;
	}

	$cmd = "$perl $rootdir\ldap.pl -op isActiveUser -u " . $arg['requester'];
	$out = exec($cmd);
	if (!$out) {
		$ret = "ERROR: Account " . $arg['requester'] . " does not exist in LDAP.";
		print $ret;
		return 0;
	}

	$sha1 = $arg['approver'] . '|' . $arg['requester'] . '|' . $arg['owner'] . '|' . $arg['system'] . '|' . rand(1,100000);
	$sha1 = `echo "$sha1" | $sha1sum`;
	$sha1 = substr($sha1, 0, 40);
	$arg['sha1'] = $sha1;
	$arg['ctime'] = time();
	$arg['status'] = "Email sent at " . date($timeFormat);
	lprint("new request " . json_encode($arg));

	$status = db_insert("approvals", $arg);
	lprint("	=> request id " . json_encode($status));
	
	$emailed = send_new_request_email($arg['approver'], $arg['requester'], $arg['owner'], $arg['system'], $sha1, $arg['all']);
	hprint($arg['owner'], "new request", $status);
	return 1;
}

function has_signed_github_tos() {
	global $debug;
	$arg = $_GET;
	$sql = "SELECT DISTINCT * FROM tos WHERE user='" . $arg['requester'] . "' AND system='github' AND ctime>0";
	db_sql($sql, $result);

	if ($result) {
		print $result[0]->ctime;
	} else {
		print 0;
	}
}

function sign_tos() {
	$arg = $_GET;
	$arg['ctime'] = time();
	lprint("sign-tos " . json_encode($arg));
	$status = db_insert("tos", $arg);
}

function print_stats() {
	global $statsfile;
	$arg = $_GET;
	$sql = "SELECT COUNT(id) as COUNT FROM approvals WHERE approver='SCM'";
	db_sql($sql, $result);
	$approved = $result[0]->COUNT;

	$sql = "SELECT COUNT(distinct requester,system) as COUNT FROM approvals as A1 where
		approved=0 AND denied=0
		AND
		not exists (select * from approvals as A2 where (approver='SCM' and A2.requester=A1.requester AND A2.system=A1.system))";
	db_sql($sql, $result);
	$pending= $result[0]->COUNT;

	file_put_contents($statsfile, "$approved approvals have been processed, and there are $pending pending management approval");
}

function is_suspended() {
	global $curl, $githubs;
	$ret = 0;
	$arg = $_GET;
	$user = $arg['u'];
	foreach($githubs as $gh) {
		$ghToken = getToken($gh);
		$json = `$curl -s -H "Authorization: token $ghToken" "https://$gh/api/v3/users/$user"`;
		$obj = json_decode($json);
		$ret = $ret || $obj->{'suspended_at'};
	}
	return $ret;
}


function get_user_requests() {
	global $debug;
	$arg = $_GET;
	$sql = "SELECT DISTINCT id,ctime,requester,owner,approver,system,approved,denied,status FROM approvals WHERE (requester='" . $arg['requester'] . "' OR owner='" . $arg['requester'] . "')";
	db_sql($sql, $result);
	return $result;
}

function get_all_scm_approvals() {
	global $debug;
	$arg = $_GET;
	$sql = "SELECT DISTINCT requester FROM approvals where approver='SCM' AND system='github' AND approved>=0 AND denied=0";
	db_sql($sql, $result);
	return $result;
}

function get_oauth_accesses() {
	global $curl, $publickey, $hostfile, $githubs;
	$user = $_GET['user'];
	$sql = "select id,created_at,updated_at,accessed_at,token_last_eight,description from oauth_accesses where application_id=0 AND user_id=(select id from users where login=\\\"$user\\\")";
	// $sql = "select * from oauth_accesses where application_id=0 AND user_id=(select id from users where login=\\\"$user\\\")";

	foreach($githubs as $gh) {
		$c = "echo '$sql' | ghe-dbconsole -y";
		$c = "ssh -o UserKnownHostsFile=$hostfile -i $publickey -p 122 admin@$gh \"$c\"";
		$out = `$c 2>NUL`; 
		$arr = explode("\n",$out);
		$rows = count($arr);
		
		// print $out;
		# header = first line
		$header = preg_split ("/\s+/", $arr[0]);
		$cols = count($header);
		
		for($i = 1; $i < ($rows-1); $i++) {
			$temp['hostname'] = $gh;
			$line = explode("\t", $arr[$i]);
			for($j = 0; $j < $cols; $j++) {
				$temp[$header[$j]] = $line[$j];
			}
			$ret[] = $temp;
			unset($temp);
		}
	}
	return $ret;
}

function approve_request() {
	global $timeFormat;
	if ($_GET['source']) {
		$arg['source'] = $_GET['source'];
	} else {
		eprint("Invalid source format for approve_request");
		return 0;
	}
	if($_GET['actor']) {
		$arg['actor'] = $_GET['actor'];
	}
	if ($_GET['id']) {
		$arg['id'] = $_GET['id'];
	}
	if ($_GET['sha1']) {
		$arg['sha1'] = $_GET['sha1'];
	}
	$arg['approved'] = time();
	$arg['denied'] = 0;
	if ($_GET['status']) {
		$arg['status'] = $_GET['status'];
	} else {
		$arg['status'] = "Approved by " . $_GET['actor'] . " at " . date($timeFormat);
	}
	$ret = edit_request($arg);
	if ($ret) {
		lprint("approved request " . json_encode($arg));
		hprint(id2username($arg['id'] ? $arg['id'] : $arg['sha1']), "Approved by " . $arg['actor'] . " via " . $arg['source'], $arg['id']);
	}
	return $ret;
}

function deny_request() {
	global $timeFormat;
	if ($_GET['source']) {
		$arg['source'] = $_GET['source'];
	}
	if($_GET['actor']) {
		$arg['actor'] = $_GET['actor'];
	}
	if ($_GET['id']) {
		$arg['id'] = $_GET['id'];
	}
	if ($_GET['sha1']) {
		$arg['sha1'] = $_GET['sha1'];
	}
	$source = $arg['source'];
	$arg['denied'] = time();
	$arg['approved'] = 0;
	$arg['status'] = "Denied by " . $_GET['actor'] . " at " . date($timeFormat);
	$ret = edit_request($arg);
	if ($ret) {
		lprint("denied request " . json_encode($arg));
		hprint(id2username($arg['id'] ? $arg['id'] : $arg['sha1']), "Denied by " . $arg['actor'] . " via " . $arg['source'], $arg['id']);
		
		if ($arg['id']) {
			$r = read_request($arg['id']);
		}
		if ($arg['sha1']) {
			$r = read_request($arg['sha1']);
		}
		
		if ($r->id) {
			$arg['system'] = $r->system;
			$arg['requester'] = $r->requester;
			$arg['reason'] = "Denied by " . $arg['actor'];
			$arg['force'] = 1;
			remove_scm_approval($arg);
		}
	}
	return $ret;
}

function update_status($id, $status, $actor = 'SCM') {
	global $timeFormat;
	if (!$id) {
		$arg['id'] = $_GET['id'];
		$arg['status'] = $_GET['status'];
	} else {
		$arg['id'] = $id;
		$arg['status'] = $status;
	}
	$arg['actor'] = $actor;
	$ret = edit_request($arg);
	lprint("update request " . json_encode($arg));
	return $ret;
}

function edit_request($arg) {
	if ($arg['id']) {
		$sql = "SELECT * FROM approvals WHERE id='" . $arg['id'] . "'";
	} else if ($arg['sha1']) {
		$sql = "SELECT * FROM approvals WHERE sha1='" . $arg['sha1'] . "'";
	}
	db_sql($sql, $result);
	$arg['id'] = $result[0]->id;
	if (!$arg['id']) {
		return 0;
	}
	
	$approver = $result[0]->approver;
	if ($arg['actor'] == $approver || substr($arg['actor'], 0, 5) == 'email' || substr($arg['actor'], 0, 3) == 'SCM') {
		dprint("Setting id to " . $arg['id']);
		hprint($result[0]->owner, "Edit request " . json_encode($arg));
		return db_update("approvals", $arg);
	} else {
		dprint("ERROR: Current user " . $arg['actor'] . " is not the correct approver = $approver");
		return 0;
	}
}

function delete_request($arg=array()) {
	global $debug;
	if ($arg) {
		$arg = (array) $arg;
	} else {
		$arg = $_GET;
	}

	if ($arg['id']) {
		hprint(id2username($arg['id']), "Request deleted by " . $arg['actor'], $arg['id']);
		$sql = "DELETE FROM approvals WHERE id='" . $arg['id'] . "' LIMIT 1";
		db_sql($sql, $result);
		return 1;
	} elseif($arg['system'] && $arg['requester']) {
		hprint($arg['requester'], "Request deleted for system " . $arg['system'] . " by " . $arg['actor']);
		$sql = "DELETE FROM approvals WHERE system='" . $arg['system'] . "' AND requester='" . $arg['requester'] ."'";
		db_sql($sql,$result);
		return 1;
	} else {
		return 0;
	}
}

function redo_request($arg=array()) {
	global $debug, $perl, $rootdir, $sysgroups;
	$arg = $_GET;
	if ($arg['system'] && $arg['requester'] && $arg['actor']) {
		hprint($arg['requester'], "SCM approval deleted for system " . $arg['system'] . " by " . $arg['actor']);
		$sql = "DELETE FROM approvals WHERE system='" . $arg['system'] . "' AND requester='" . $arg['requester'] ."' AND approver='SCM'";
		$ret = db_sql($sql,$result);
		$cmd = "$perl $rootdir/ldap.pl -op groupdel -g " . $sysgroups[$arg['system']] . " -u " . $arg['requester'];
		`$cmd`;
		return $ret;
	} else {
		return 0;
	}
}



function get_user_approvals() {
	global $debug;
	$arg = $_GET;
	if ($arg['completed']) {
		$sql = "SELECT DISTINCT * FROM approvals WHERE approver='" . $arg['approver'] . "' AND (approved>0 OR denied>0)";
	} else {
		$sql = "SELECT DISTINCT * FROM approvals WHERE approver='" . $arg['approver'] . "' AND (approved=0 AND denied=0)";
	}
	db_sql($sql, $result);
	return $result;
}

function get_approved_users() {
	global $debug;
	$arg = $_GET;
	$sql = "SELECT DISTINCT requester,system,ctime FROM approvals WHERE approver='SCM' AND status not like 'Error%'";
	if ($arg['system']) {
		$sql .= " AND system='" . $arg['system'] . "'";
	}
	$sql .= " ORDER BY id";
	db_sql($sql, $result);
	return $result;
}

function get_expiring_users() {
	global $timeFormat, $debug, $expiration_max_days, $expiration_warn_days;
	$arg = $_GET;
	$sql = "SELECT DISTINCT ctime,requester,system FROM approvals WHERE approver='SCM'";
	if ($arg['system']) {
		$sql .= " AND system='" . $arg['system'] . "'";
	}
	$sql .= " AND ctime >= " . (time() - $expiration_max_days * 86400);
	$sql .= " AND ctime < " . (time() - ($expiration_max_days - $expiration_warn_days) * 86400);
	$sql .= " ORDER BY ctime";
	db_sql($sql, $result);

	foreach ($result as $item) {
		$ctime = $item->ctime;
		$expiration = $ctime + ($expiration_max_days * 86400);
		$item->etime = $expiration;
		$item->expiration = date($timeFormat, $expiration);
	}
	return $result;
}

function get_expired_users() {
	global $debug, $timeFormat, $expiration_max_days;
	$arg = $_GET;
	$sql = "SELECT DISTINCT ctime,requester,system FROM approvals WHERE approver='SCM'";
	if ($arg['system']) {
		$sql .= " AND system='" . $arg['system'] . "'";
	}
	$sql .= " AND ctime < " . (time() - $expiration_max_days * 86400);
	$sql .= " ORDER BY id";
	db_sql($sql, $result);
	foreach ($result as $item) {
		$ctime = $item->ctime;
		$expiration = $ctime + ($expiration_max_days * 86400);
		$item->etime = $expiration;
		$item->expiration = date($timeFormat, $expiration);
	}
	return $result;
}


function get_users() {
	global $debug;
	$arg = $_GET;
	$sql = "SELECT DISTINCT * FROM approvals WHERE approver='SCM'";
	$users = explode(',', $arg[s]);
	if ($arg[s]) {
		$sql .= "AND (0 OR ";
		foreach($users as $user) {
			$sql .= "requester='$user' OR ";
		}
		$sql .= " 0)";
	}
	db_sql($sql, $result);
	return $result;
}


function new_scm_approval($arg=array()) {
	global $timeFormat, $systems, $sysgroups, $perl, $rootdir, $curl, $githubs;
	if ($arg) {
		$arg = (array) $arg;
	} else {
		$arg = $_GET;
	}
	lprint("new SCM request " . json_encode($arg));

	$arg['approved'] = time();
	$arg['denied'] = 0;
	$arg['approver'] = 'SCM';
	$arg['ctime'] = time();

	$ret = "unknown error";
	if ($systems[$arg['system']]) {
		$u = $arg['requester'];
		$cmd = "$perl $rootdir/ldap.pl -op groupadd -g " . $sysgroups[$arg['system']] . " -u " . $u;
		$groupadd = `$cmd`;
		if ($arg['system'] == 'clearcase') {
			lprint(`ssh ccadmin@crpcc03.corp.ebay.com "sudo /usr/sbin/useradd -g 105 $u 2>&1 ; /usr/atria/bin/Perl /pools02/public_html/account_sync/cc_account_sync.pl > /dev/null 2>&1"`);
		}

		if ($arg['system'] == 'github') {
			# Unsuspend user in Github
			foreach($githubs as $gh) {
				$ghToken = getToken($gh);
				$unsuspend = `$curl -s -X DELETE -H "Authorization: token $ghToken" "https://$gh/api/v3/users/$u/suspended"`;
				// lprint("g=$gh t=$ghToken\n$unsuspend");
			}
		}

		if ($groupadd == '1') {
			$arg['status'] = "$u added at " . date($timeFormat);
			lprint("added $u to " . $sysgroups[$arg['system']]);
		} else {
			$arg['status'] = "ERROR: Please contact the SCM team";
			lprint("Error adding $u to " . $sysgroups[$arg['system']] . " - $groupadd");
		}
		$ret = $groupadd;
	} else {
		if (!$arg['status']) {
			$arg['status'] = "Approval notice sent to SCM at " . date($timeFormat);
			$ret = "unknown params - " . print_r($arg, 1);
		}
	}


	$status = db_insert("approvals", $arg);
	lprint("	=> new request " . json_encode($status));

	if ($ret == 1) {
		send_added_email($arg['requester'], $arg['owner'], $arg['system']);
		hprint($arg['requester'], "Added user=" . $arg['requester'] . " owner=" . $arg['owner'] . " system=" . $arg['system']);
	}

	return $ret;
}



function remove_scm_approval($arg=array()) {
	global $timeFormat, $systems, $sysgroups, $sysadmins, $gh_url, $no_remove_limit, $perl, $rootdir, $curl, $githubs;
	if ($arg) {
		$arg = (array) $arg;
	} else {
		$arg = $_GET;
	}
	lprint("remove SCM approval " . json_encode($arg));

	# default to remove from github
	if (!$arg['system']) {
		$arg['system'] = 'github';
	}
	
	if ($arg['reason']) {
		$reason = $arg['reason'];
	} else {
		$reason = 'no 2FA';
	}
	
	if(!$arg['requester']) {
		eprint("'requester' parameter required");
		return 0;
	}


	$sql = "SELECT id,ctime FROM approvals WHERE requester='" . $arg['requester'] . "' AND system='" . $arg['system'] . "' AND approver='SCM' LIMIT 1";
	db_sql($sql, $result);
	$arg['id'] = $result[0]->id;
	if($result[0]->ctime > (time() - ($no_remove_limit * 3600)) && !$arg['force'] && ($reason == 'no 2FA')) {
		eprint("Not removing user " . $arg['requester'] . " - has been recently added within the last $no_remove_limit hours");
		lprint("    Not removing user " . $arg['requester'] . " - has been recently added within the last $no_remove_limit hours");
		return 1;
	}
	$arg['approved'] = 0;
	$arg['denied'] = time();
	$arg['approver'] = 'SCM';

	if ($systems[$arg['system']]) {
		$u = $arg['requester'];
		
		$cmd = "$perl $rootdir/ldap.pl -op groupdel -g " . $sysgroups[$arg['system']] . " -u $u";
		// lprint("    cmd = $cmd");
		$out = `$cmd 2>&1`;
		$out = substr($out, -1);
		if ($out == "1") {
			$arg['status'] = "Account locked - $reason - " . date($timeFormat);
			lprint("    removed $u from " . $sysgroups[$arg['system']]);
			hprint($u, "removed $u from " . $arg['system'] . ' - ' . $reason);

			if ($arg['system'] == 'github') {
				foreach($githubs as $gh) {
					$ghToken = getToken($gh);
					$url = "https://$gh/api/v3/admin/ldap/users/$u/sync";
					$out = `$curl -X POST -s -L -H "Authorization: token $ghToken" $url`; 
				}
			}
			
			if ($reason == 'no 2FA') {
				$headers .= 'From: SCM Admin <scar-admin@ebay.com>' . "\r\n" . 'Reply-To: scar-admin@ebay.com' . "\r\n" . 'MIME-Version: 1.0' . "\r\n" . 'Content-Type: text/html; charset=ISO-8859-1' . "\r\n";
				$to = $u . '@corp.ebay.com';
				$subject = "Github Account Suspended";
				$body = "<html><head></head><body><h1>Github Account Suspended</h1><br>\n";
				$body .= "Hello $u<br><br>\n";
				$body .= "Your Github account has been suspended<br><br>\n";
				$body .= "To unsuspend your account, please go to http://scar, click on \"View Existing Request\" link.<br>After unsuspending your account, please setup 2FA<br>\n";
				$body .= "</body></html>";
				$mail = mail ($to, $subject, $body, $headers);
				hprint($u, "    mail sent to $to return=$mail");
			}
		} else {
			$arg['status'] = "ERROR: Please contact the SCM team ($out)";
			lprint("    " . $out);
		}

		lprint("ID=" . $arg['id']);
		
		if($arg['id']) {
			$arg['actor'] = 'SCM';
			delete_request($arg);
		} else {
			$ret = 1;
			lprint("    no need to update db, return=$ret");
		}
		return $ret;
	} else {
		eprint("unknown params - " . print_r($arg, 1));
		lprint("    unknown params - " . print_r($arg, 1));
		return 0;
	}
	lprint("    something went wrong");
	return 0;
}


function process_approved() {
	global $rootdir;
	$lockfile = "$rootdir/scar_cron.lock";
	if (file_exists($lockfile)) {
		$ftime = file_get_contents($lockfile);
		if ($ftime > (time() - 300)) {
			lprint("ERROR: lock file exists $lockfile");
			return 0;
		} else {
			lprint("WARNING: removed old lock file dated $ftime");
			unlink($lockfile);
		}
	}
	file_put_contents($lockfile, time());

	global $debug, $sysgroups, $sysadmins, $timeFormat;
	$time = time();
	$sql = "SELECT DISTINCT requester,system,owner FROM approvals as A1 where approved>0
		AND
		not exists (select * from approvals as A2 where (approver='SCM' and A2.requester=A1.requester AND A2.system=A1.system))
		AND
		not exists (select * from approvals as A2 where (approved=0 and A2.requester=A1.requester AND A2.system=A1.system))";
	db_sql($sql, $result);
	
	$found = 0;
	$errors = array();
	foreach($result as $item) {
		$found++;
		lprint("found r=" . $item->requester . " s=" . $item->system . " o=" . $item->owner);
		$ret = new_scm_approval((array)$item);
		if ($ret != "1") {
			$errors[$item->system . '|' . $item->requester] = $ret;
			$ecmd[$item->system] .= $item->requester  . ' ';
			$ulist .= $item->requester . ',';
		}
	}

	if ($found > 0) {
		lprint("processed $found approvals");
		print_stats();
	}

	unlink($lockfile);
}

# expiration = 180 days
# reminders 30, 14, 7, 3,2,1 days before
# send email to user with link scar
# one email per user per product
function get_approvers() {
	global $maxSelectRows;
	# $maxSelectRows = 14;
	$sql = "SELECT DISTINCT approver FROM approvals where approved>0";
	// print "sql = $sql\n";
	db_sql($sql, $result);
	foreach($result as $item) {
		// print("found r=" . $item->approver . "\n");
		$return[] = $item->approver;
	}
	return $return;
}

# =============================================================================
#
#		LOW LEVEL DB FUNCTIONS
#
# =============================================================================

# open a db connection
function db_begin() {
	global $dbHost, $dbUser, $dbPass, $dbName, $dbConn;
	$dbConn = mysqli_connect($dbHost, $dbUser, $dbPass, $dbName);
	if (!$dbConn) {
		eprint(mysqli_connect_error());
		return 0;
	}
	return 1;
}

# close db connection
function db_end() {
	global $dbConn;
	if ($dbConn) {
		mysqli_close($dbConn);
		return 1;
	} else {
		return 0;
	}
}


# Run a INSERT query, return the ID of the inserted row
# returns FALSE if failed
function db_insert($table, $arg) {
	global $dbConn;
	# never allow insert to directly manipulate id column
	unset($arg['id']);

	if (!isset($arg['epochtime'])) {
		$arg['epochtime'] = time();
	}
	$arg['time'] = date("Ymd.His",$arg['epochtime']);

	if (!$table) {
		eprint('Param "table" is missing');
		return 0;
	}

	# validate $arg to make sure that all keys correspond to all table columns
	foreach($arg as $key => $value) {
		if (!db_validate_column($table, $key)) {
			// echo "Removing $key cos validate_col failed<br>";
			unset($arg[$key]);
		} else {
			// echo "Setting $key -> $value<br>";
			$arg[$key] = mysqli_real_escape_string($dbConn, $value);
			// echo "   " . $arg[$key] . "<br>";
		}
	}

	dprint("db_insert $table " . json_encode($arg));
	$values = array_values($arg);
	$keys = array_keys($arg);
	if (!$keys || !$values) {
		eprint('No key/value pairs specified for insert operation');
		return 0;
	} else {
		$sql = 'INSERT INTO `'
			. $table
			. '` (`'
			. implode('`,`', $keys)
			. '`) VALUES (\''
			. implode('\',\'', $values)
			. '\')';
		$sql = str_replace("''", "NULL", $sql);

		dprint("db_insert: SQL = $sql");
		$result = mysqli_query($dbConn, $sql);
		dprint("Result is $result");

		if ($result) {
			$ret = mysqli_insert_id($dbConn);
		} else {
			$ret = 0;
			$mysqli_error = mysqli_error($dbConn);
			dprint("Error is: $mysqli_error");
			eprint($mysqli_error);
		}
		dprint("RET = $ret");
		return $ret;
	}
}


# update a db record, return false if it fails, return the id if it succeeds or if there is no modification required
function db_update($table, $arg) {
	global $dbConn;
	# never allow insert to directly manipulate id column
	$id = (int) $arg['id'];
	unset($arg['id']);

	if (!isset($arg['epochtime'])) {
		$arg['epochtime'] = time();
	}
	$arg['time'] = date("Ymd.His",$arg['epochtime']);

	# validate $arg to make sure that all keys correspond to all table columns
	foreach($arg as $key => $value) {
		if (!db_validate_column($table, $key)) {
			unset($arg[$key]);
		} else {
			// print "$key=$value ->";
			$arg[$key] = mysqli_real_escape_string($dbConn, $value);
			// print $arg[$key] . "<br>";
		}
	}
	if (!$arg) {
		dprint("No updates required for table $table");
		return 1;
	}

	dprint("db_update $table " . json_encode($arg));
	$sql = "UPDATE $table SET ";
	foreach($arg as $key => $value) {
		$key = mysqli_real_escape_string($dbConn, $key);
		$value = mysqli_real_escape_string($dbConn, $value);
		if ($value == 'NULL') {
			$sql .= "`$key` = NULL,";
		} else {
			$sql .= "`$key` = '$value',";
		}
	}
	$sql = rtrim($sql, ',');
	$sql .= " WHERE `id` = '$id' LIMIT 1";

	// print("db_update: SQL = $sql");
	$result = mysqli_query($dbConn, $sql);
	if ($result) {
		if (mysqli_affected_rows() > 0) {
			dprint("Update was ok");
			$ret = mysqli_affected_rows();
		} else {
			dprint("Update was ok but no rows were changed");
			$ret = 1;
		}
	} else {
		# this means no rows were changed, which MIGHT be an error
		$ret = 0;
		$err = mysqli_error($dbConn);
		if ($err) {
			eprint($err);
		}
	}
	mysqli_free_result($result);
	return $ret;
}


# Run a SELECT query, return the number of rows and an array of objects
# returns FALSE if failed
function db_sql($sql, &$returnArray) {
	global $maxSelectRows, $dbConn;
	$return = 0;

	$returnArray = array();
	$result = mysqli_query($dbConn, $sql);
	// print_r($result);
	
	if ($result) {
		$rowsFound = mysqli_affected_rows($dbConn);
		$return = $rowsFound;
		// echo "Found $rowsFound rows\n";
		if ($rowsFound > 0) {
			if ($rowsFound > $maxSelectRows) {
				eprint("$rowsFound rows were found, but only returning the first $maxSelectRows");
			}

			while ($i<$maxSelectRows && $temp = mysqli_fetch_object($result)) {
				// if(!in_array($temp, $returnArray)) {
					$returnArray[] = $temp; # push this object into an array of objects
					$i++;
				// }
			}
		} else {
		}
	} else {
		$return = 0;
		$err = mysqli_error($dbConn);
		if ($err) {
			eprint($err);
			// echo $err;
		}
	}
	mysqli_free_result($result);
	return $return;
}


function db_validate_column($table, $column) {
	global $cache_db_columns;
	if (!$cache_db_columns[$table]) {
		$cache_db_columns[$table] = db_enumerate_columns($table);
	}
	foreach($cache_db_columns[$table] as $item) {
		// print "checking $column vs $item<br>";
		if (strtolower($column) == strtolower($item)) {
			return 1;
		}
	}
	return 0;
}


# given a table name, return an array of all valid columns for that table
function db_enumerate_columns($table) {
	global $dbName;
	$sql = "SHOW columns FROM $table";
	$ret = array();
	if (db_sql($sql, $returnArray)) {
		foreach($returnArray as $item) {
			$ret[] = $item->Field;
		}
	} else {
	}
	return $ret;
}

function dprint($s) {
	global $debug, $final;
	if ($debug && $s) {
		# print "DEBUG: " . $s . "\n";
		$final['debug'] .= "$s\n";
		if (isset($argv)) {
			print "[DEBUG] $s\n";
		}
	} else {
		return;
	}
}

function lprint($string) {
	global $logfile;
	$string = rtrim($string);
	if (!$handle = fopen($logfile, 'a')) {
		return 0;
	}
	if (fwrite($handle, date('Ymd.His') . " - $string\n") === FALSE) {
		return 0;
	}
	fclose($handle);
	if (isset($argv)) {
		print "[DEBUG] $string\n";
	}
	return 1;
}

function hprint($user, $string, $id = 0) {
	global $logdir;
	$ts = date("Ymd.His");
	$logf = "$logdir/$user" . ".txt";

	if ($id) {
		$string .= " " . json_encode(read_request($id));
	}
	dprint("hpring $string");
	if (!$handle = fopen($logf, 'a')) {
		return 0;
	}
	if (fwrite($handle, "$ts - $string\n") === FALSE) {
		return 0;
	}
	fclose($handle);
	return 1;
}

function eprint($s) {
	global $final;
	if ($s) {
		$final['errors'] .= "ERROR: " . $s . "\n";
		if (isset($argv)) {
			print "[DEBUG] $s\n";
		}
	}
}

function id2username($id) {
	if (is_numeric($id)) {
		$sql = "SELECT requester,owner FROM approvals WHERE id='$id' limit 1";
	} else {
		$sql = "SELECT requester,owner FROM approvals WHERE sha1='$id' limit 1";
	}
	dprint("sql=$sql");
	db_sql($sql, $result);
	return $result[0]->owner ? $result[0]->owner : $result[0]->requester;
}

function read_request($id=0) {
	if (!$id) {
		$id = $_GET['id'];
	}
	if ($id) {
		if (is_numeric($id)) {
			$sql = "SELECT * FROM approvals WHERE id='$id' limit 1";
		} else {
			$sql = "SELECT * FROM approvals WHERE sha1='$id' limit 1";
		}
		db_sql($sql, $result);
		return $result[0];
	} else {
		return 0;
	}
}

function setdebug($value) {
	global $debug;
	$debug = $value ? 1 : 0;
	ini_set("html_errors", "0");
	if ($value) {
		ini_set("display_errors", 1);
		error_reporting(E_ALL & ~E_NOTICE & ~E_WARNING);
	} else {
		error_reporting(E_ERROR | E_PARSE);
	}
}

# from http://us2.php.net/manual/en/function.json-encode.php#80339
function json_format($json) {
	$tab = "  ";
	$new_json = "";
	$indent_level = 0;
	$in_string = false;
	$json_obj = json_decode($json);

	if($json_obj === false) {
		return false;
	}

	$json = json_encode($json_obj);
	$len = strlen($json);

	for($c = 0; $c < $len; $c++) {
		$char = $json[$c];
		switch($char) {
			case '{':
			case '[':
				if(!$in_string) {
					$new_json .= $char . "\n" . str_repeat($tab, $indent_level+1);
					$indent_level++;
				} else {
					$new_json .= $char;
				}
				break;
			case '}':
			case ']':
				if(!$in_string) {
					$indent_level--;
					$new_json .= "\n" . str_repeat($tab, $indent_level) . $char;
				} else {
					$new_json .= $char;
				}
				break;
			case ',':
				if(!$in_string) {
					$new_json .= ",\n" . str_repeat($tab, $indent_level);
				} else {
					$new_json .= $char;
				}
				break;
			case ':':
				if(!$in_string) {
					$new_json .= ": ";
				} else {
					$new_json .= $char;
				}
				break;
			case '"':
				if($c > 0 && $json[$c-1] != '\\') {
					$in_string = !$in_string;
				}
			default:
				$new_json .= $char;
				break;
		}
	}

	return $new_json;
}

function xxx() {
	$sql = "SELECT DISTINCT requester,system,owner FROM approvals as A1 where approver='SCM' AND approved>0
		AND
		not exists (select * from approvals as A2 where (approver!='SCM' and A2.requester=A1.requester AND A2.system=A1.system))
		
		"		;
	db_sql($sql, $result);
	print_r($result);
}

?>
