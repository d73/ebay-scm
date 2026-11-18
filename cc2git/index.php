<?php
# =====================================
#	User config
# =====================================
# max number of rows to return on a SELECT statement
$dbRows = 10000;

# path to stuff
$perl		= "/usr/bin/perl";
$git		= '/usr/local/bin/git';
$cc2git		= '/ebay/html/cc2git';
$lsh_pl		= $cc2git . '/lsh.pl';
$logfile	= $cc2git . '/logs/index.php.log';

# =====================================
#	Get params from query string
# =====================================
$t			= microtime(TRUE);
$op			= strtolower($_GET['OP'])		? strtolower($_GET['OP'])		: strtolower($_GET['op']);
$debug		= strtolower($_GET['DEBUG'])	? strtolower($_GET['DEBUG'])	: strtolower($_GET['debug']);
$compact	= strtolower($_GET['COMPACT'])	? strtolower($_GET['COMPACT'])	: strtolower($_GET['compact']);
$_GET		= array_change_key_case ($_GET);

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
$dbHost = "localhost";
$dbUser = "readwrite";
$dbPass = "readwrite";
$dbName = "cc2git";
$dbConn	= null;

# how long before branches are automatically disabled
$disableDays = 120;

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

// dprint("Let's see who is doing what");
// lprint(print_r($_GET, true));


dprint("Executing dynamic function: $op()");
if (function_exists($op)) {
	$final['data'] = $op();
} else {
	print "ERROR: Unknown op '$op'\n";
}


# =====================================
# 	END: DO REAL WORK
# =====================================



# =====================================
# 	REPORT RESULTS
# =====================================

if ($debug) {
	$t = microtime(TRUE) - $t;
	$t = (int) ($t * 1000);
	$final['inserted_id'] = mysql_insert_id();
	$final['affected_rows'] = mysql_affected_rows();
	$final['time_taken_ms'] = $t;
}

if ($compact) {
	print json_encode($final);
} else {
	print json_format(json_encode($final));
}
# if ($debug) {
	# print json_format(json_encode($final));
# } else {
	# print json_encode($final);
# }


# Disconnect from DB
print "\n";
db_end();



# =============================================================================
#
#		HIGH LEVEL FUNCTIONS
#
# =============================================================================

function list_cc2git_dirmaps() {
	$sql = "select * from cc_dirs where enabled=1";
	db_sql($sql, $maps);
	foreach($maps as $obj) {
		$data[]=$obj;

	}
	return $data;
}

function list_cc_branches() {
	# get the current baseline that this branch is rebased to, for each repo
	$sql = "
SELECT a.cc_branch,c.git_branch,a.base,b.time,b.epochtime,c.notify,c.comments,c.enabled,c.user,c.time as ctime, a.configspec
FROM 
`cc_baselines` AS a JOIN
`cc_syncs` AS b JOIN
`cc_branches` as c
ON a.cc_branch=b.cc_branch AND b.cc_branch=c.cc_branch WHERE 1";

	# custom searches for user, enabled state, git/cc branch name
	$arg = $_GET;
	if (array_key_exists('enabled', $arg)) {
		if ($arg['enabled'] == 0) {
			$sql .= " AND c.enabled = 0";
		}
		if ($arg['enabled'] == 1) {
			$sql .= " AND c.enabled = 1";
		}
	}
	// if ($arg['cc_branch']) {
		// $sql .= " AND c.cc_branch LIKE '%" . $arg['cc_branch'] . "%'";
	// }
	// if ($arg['git_branch']) {
		// $sql .= " AND c.git_branch LIKE '%" . $arg['git_branch'] . "%'";
	// }	
	// if ($arg['user']) {
		// $sql .= " AND c.user = '" . $arg['user'] . "'";
	// }
	if ($arg['search']) {
		$arg['search'] = str_replace ('_', '\_', $arg['search']);
		$sql .= " AND (";
		$sql .= " c.cc_branch LIKE '%" . $arg['search'] . "%'";
		$sql .= " OR c.git_branch LIKE '%" . $arg['search'] . "%'";
		$sql .= " OR c.user LIKE '%" . $arg['search'] . "%'";
		$sql .= " OR a.base LIKE '%" . $arg['search'] . "%'";
		$sql .= ")";
	}
	
	# sort order
	$sql .= " ORDER BY b.epochtime DESC";

	# disable branches that have not synced in the last X days
	global $disableDays;
	$disableTime = time() - (24 * 60 * 60 * $disableDays);

	db_sql($sql, $cc_branches);
	foreach($cc_branches as $obj) {
		$data[]=$obj;

		# Automatically disable syncs that have been unused for X days
		if ($disableDays > 0 && ($obj->enabled == 1) && ($obj->epochtime < $disableTime)) {
			$sql = "SELECT id FROM cc_branches WHERE cc_branch='" . $obj->cc_branch . "' LIMIT 1";
			db_sql($sql, $result);
			$disableArg['id'] = $result[0]->id;
			$disableArg['cc_branch'] = $obj->cc_branch;
			$disableArg['git_branch'] = $obj->git_branch;
			$disableArg['enabled'] = 0;
			lprint("AUTO-DISABLE: $obj->cc_branch -> $obj->git_branch disabled because last sync time is $obj->time");
			db_update("cc_branches", $disableArg);
		}
	}
	return $data;
}


function list_git_branches() {
	# get the current baseline that this branch is rebased to, for each repo
	$sql = "
SELECT a.target_branch,a.bugid,a.enabled,a.user,a.cc_branch,a.git_branch,a.url,b.commit,b.epochtime,b.time
FROM 
`git_repos` AS a JOIN
`git_sync_status` AS b
ON a.git_branch=b.git_branch AND a.cc_branch=b.cc_branch AND a.url=b.url
WHERE b.time = (
	select MAX(x.time) 
	FROM git_sync_status as x 
	WHERE 
		x.url=a.url 
		AND x.git_branch = a.git_branch 
		AND x.cc_branch = a.cc_branch)";

	# custom searches
	$arg = $_GET;
	if (array_key_exists('enabled', $arg)) {
		if ($arg['enabled'] == 0) {
			$sql .= " AND c.enabled = 0";
		}
		if ($arg['enabled'] == 1) {
			$sql .= " AND c.enabled = 1";
		}
	}
	if ($arg['cc_branch']) {
		$sql .= " AND a.cc_branch = '" . $arg['cc_branch'] . "'";
	}
		if ($arg['git_branch']) {
			$sql .= " AND a.git_branch = '" . $arg['git_branch'] . "'";
		}
	// if ($arg['url']) {
		// $sql .= " AND a.url LIKE '%" . $arg['url'] . "%'";
	// } else {
		// if ($arg['org']) {
			// $sql .= " AND a.url LIKE '%/" . $arg['org'] . "/%'";
		// }
		// if ($arg['repo']) {
			// $sql .= " AND a.url LIKE '%/" . $arg['repo'] . "%'";
		// }
	// }
	// if ($arg['user']) {
		// $sql .= " AND a.user = '" . $arg['user'] . "'";
	// }
	if ($arg['search']) {
		$arg['search'] = str_replace ('_', '\_', $arg['search']);
		$sql .= " AND (";
		$sql .= " a.cc_branch LIKE '%" . $arg['search'] . "%'";
		$sql .= " OR a.git_branch LIKE '%" . $arg['search'] . "%'";
		$sql .= " OR a.bugid LIKE '%" . $arg['search'] . "%'";
		$sql .= " OR a.user LIKE '%" . $arg['search'] . "%'";
		$sql .= " OR a.url LIKE '%" . $arg['search'] . "%'";
		$sql .= ")";
	}
	
	# sort order
	$sql .= " ORDER BY b.epochtime DESC";

	# disable branches that have not synced in the last X days
	# global $disableDays;
	# $disableTime = time() - (24 * 60 * 60 * $disableDays);

	db_sql($sql, $sql_result);
	foreach($sql_result as $obj) {
		$data[]=$obj;
		$seen[]=$obj->url . $obj->cc_branch . $obj->git_branch;

		# Automatically disable syncs that have been unused for X days
		# if ($disableDays > 0 && ($obj->enabled == 1) && ($obj->epochtime < $disableTime)) {
			# $sql = "SELECT id FROM cc_branches WHERE cc_branch='" . $obj->cc_branch . "' LIMIT 1";
			# db_sql($sql, $result);
			# $disableArg['id'] = $result[0]->id;
			# $disableArg['cc_branch'] = $obj->cc_branch;
			# $disableArg['git_branch'] = $obj->git_branch;
			# $disableArg['enabled'] = 0;
			# lprint("AUTO-DISABLE: $obj->cc_branch -> $obj->git_branch disabled because last sync time is $obj->time");
			# db_update("cc_branches", $disableArg);
		# }
	}
	
	
	
	# now, attempt to query urls that end in an asterisk
	$sql = "SELECT target_branch,bugid,enabled,user,cc_branch,git_branch,url FROM  `git_repos` WHERE url LIKE \"%*\"";

	# custom searches
	$arg = $_GET;
	if (array_key_exists('enabled', $arg)) {
		if ($arg['enabled'] == 0) {
			$sql .= " AND enabled = 0";
		}
		if ($arg['enabled'] == 1) {
			$sql .= " AND enabled = 1";
		}
	}
	if ($arg['cc_branch']) {
		$sql .= " AND cc_branch = '" . $arg['cc_branch'] . "'";
	}
		if ($arg['git_branch']) {
			$sql .= " AND git_branch = '" . $arg['git_branch'] . "'";
		}
	if ($arg['search']) {
		$arg['search'] = str_replace ('_', '\_', $arg['search']);
		$sql .= " AND (";
		$sql .= " cc_branch LIKE '%" . $arg['search'] . "%'";
		$sql .= " OR git_branch LIKE '%" . $arg['search'] . "%'";
		$sql .= " OR bugid LIKE '%" . $arg['search'] . "%'";
		$sql .= " OR user LIKE '%" . $arg['search'] . "%'";
		$sql .= " OR url LIKE '%" . $arg['search'] . "%'";
		$sql .= ")";
	}
	
	# sort order
	$sql .= " ORDER BY url DESC";

	db_sql($sql, $sql_result);
	
	foreach($sql_result as $obj) {
		$unstarURL = substr($obj->url,0,-1);
		
		# now, attempt to query urls that end in an asterisk
		$sql = "SELECT commit,time,epochtime,cc_branch,git_branch,url FROM  `git_sync_status` WHERE url LIKE \"$unstarURL%\"";

		# custom searches
		$arg = $_GET;
		if ($arg['cc_branch']) {
			$sql .= " AND cc_branch = '" . $arg['cc_branch'] . "'";
		}
		if ($arg['git_branch']) {
			$sql .= " AND git_branch = '" . $arg['git_branch'] . "'";
		}
		if ($arg['search']) {
			$arg['search'] = str_replace ('_', '\_', $arg['search']);
			$sql .= " AND (";
			$sql .= " cc_branch LIKE '%" . $arg['search'] . "%'";
			$sql .= " OR git_branch LIKE '%" . $arg['search'] . "%'";
			$sql .= " OR url LIKE '%" . $arg['search'] . "%'";
			$sql .= ")";
		}
		
		# sort order
		$sql .= " ORDER BY url DESC";
		
		// print "SQL = $sql\n";
		db_sql($sql, $sql_result2);
		foreach($sql_result2 as $obj2) {
			$g = $obj2->url . $obj2->cc_branch . $obj2->git_branch;
			if (!in_array($g, $seen)) {
				$obj2->target_branch = $obj->target_branch;
				$obj2->bugid = $obj->bugid;
				$obj2->enabled = $obj->enabled;
				$obj2->user = $obj->user;
				$data[]=$obj2;
				$seen[]=$g;
			}
		}

	}
	
	foreach($sql_result as $obj) {
		$g = $obj->url . $obj->cc_branch . $obj->git_branch;
		if (!in_array($g, $seen)) {
			$obj->commit = "000000";
			$obj->epochtime = "1";
			$obj->time = "19691231.000000";
			$data[]=$obj;
		}
	}
	
	return $data;
}

function cc_new_sync() {
	return new_branch();
}

function new_branch() {
	global $debug, $git;
	$status = 0;
	$arg = $_GET;
	$table = "cc_branches";

	if (!($arg['base'] && $arg['cc_branch'] && $arg['user'] && $arg['git_branch'])) {
		eprint("user and base and cc_branch and git_branch are required params\nSupplied params: " . print_r($arg, TRUE));
		return 0;
	}
	
	if (preg_match('/\W/', $arg['base'])) {
		eprint("illegal value of base '" . $arg['base'] . "' - only label names are allowed");
		return 0;
	}

	if (system("$git check-ref-format refs/tags/" . $arg['base'])) {
		eprint($arg['base'] . " is not a valid Git tag");
		return 0;
	}
	
	if (preg_match('/\W/', $arg['base'])) {
		eprint("illegal value of base '" . $arg['base'] . "' - only label names are allowed");
		return 0;
	}

	if (!$arg['git_branch']) {
		dprint("Setting git branch to be same as clearcase branch");
		$arg['git_branch'] = $arg['cc_branch'];
	}
	
	if (!$arg['state']) {
		dprint("Setting state to be 'OK'");
		$arg['state'] = "OK";
	}
	
	# make sure this branch has not been added yet
	if ($arg['cc_branch']) {
		$sql = "SELECT * FROM $table WHERE cc_branch='" . $arg['cc_branch'] . "' AND state='OK' LIMIT 1";
		db_sql($sql, $id);
		if ($id[0]->id > 0) {
			eprint("clearcase branch " . $arg['cc_branch'] . " is already mapped to " . $id[0]->git_branch . "\n");
			return 0;
		}
	}

	# make sure this branch has not been added yet
	if ($arg['cc_branch']) {
		$sql = "SELECT * FROM $table WHERE git_branch='" . $arg['git_branch'] . "' LIMIT 1";
		db_sql($sql, $id);
		if ($id[0]->id > 0) {
			eprint("Git branch " . $arg['git_branch'] . " is already mapped from ClearCase branch " . $id[0]->cc_branch . "\n");
			return 0;
		}
	}
	lprint("CC_NEW_SYNC: creating " . $arg['cc_branch'] . " -> " . $arg['git_branch']);

	# mark the baseline
	dprint("Start cc_rebase()");
	cc_rebase($arg);
	dprint("Completed cc_rebase()");
	
	# create an empty sync to show it has never synced
	$sync_arg = $arg;
	$sync_arg['time'] = 0;
	$sync_arg['epochtime'] = 0;
	dprint("Start cc_sync()");
	cc_sync($sync_arg);
	dprint("End cc_sync()");
	
	# create the new branch in the repo
	$cmd = '/usr/bin/perl new_branch.pl -base ' . $arg['base'] . ' -cc_branch ' . $arg['cc_branch'] . ' -git_branch ' . $arg['git_branch'] . ' 2>&1';
	
	dprint("CMD: $cmd");
	dprint("Start new_branch.pl");
	$status = `$cmd`;
	dprint("End new_branch.pl");
	if ($status) {
		eprint($status);
		return 0;
	}

	$status = db_insert($table, $arg);
	lprint("CC_NEW_SYNC(): created " . $arg['cc_branch'] . " -> " . $arg['git_branch'] . " = $status");
	return $status;
}

function git_new_sync() {
	$status = 0;
	$arg = $_GET;
	$table = "git_repos";
	global $git;
	
	if (!$arg['user'] || !$arg['url'] || !$arg['cc_branch'] || !$arg['git_branch']) {
		eprint("user and url and and cc_branch and git_branch are required params\nSupplied params: " . print_r($arg, TRUE));
		return 0;
	}
	
	# standardize to git@... urls
	if ($arg['url']) {
		$arg['url'] = fix_git_url($arg['url']);
	}

	# Is this mapping an existing source branch to a diff target name
	$sql = "SELECT * FROM $table WHERE git_branch='" . $arg['git_branch'] . "'";
	db_sql($sql, $result);
	foreach($result as $res) {
		if ($res->cc_branch != $arg['cc_branch']) {
			eprint($arg['git_branch'] . " is already mapped to " . $res->cc_branch . " in this URL " . $res->url . ". Cannot re-map it to " . $arg['cc_branch']);
			return 0;
		}
	}
	
	# Is this mapping an existing target branch from a diff source name
	$sql = "SELECT * FROM $table WHERE cc_branch='" . $arg['cc_branch'] . "'";
	db_sql($sql, $result);
	foreach($result as $res) {
		if ($res->git_branch != $arg['git_branch']) {
			eprint($arg['cc_branch'] . " is already mapped from " . $res->git_branch . " in this URL " . $res->url . ". Cannot re-map it to " . $arg['git_branch']);
			return 0;
		}
	}
	
	# Is this recreating the same mapping
	$sql = "SELECT * FROM $table WHERE url='" . $arg['url'] . "' AND git_branch='" . $arg['git_branch'] . "' AND cc_branch='" . $arg['cc_branch'] . "' LIMIT 1";
	db_sql($sql, $id);
	if ($id[0]->id > 0) {
		eprint("git branch " . $arg['git_branch'] . " is already mapped to clearcase branch " . $arg['cc_branch'] . " for " . $arg['url'] . "\n");
		return 0;
	}

	# check if the specified url is a real git repo
	# disabling check for now since the repo may not yet exist
	// system("$git ls-remote " . $arg['url'] . " >/dev/null 2>&1", $ret);
	// if ($ret) {
		// eprint($arg['url'] . " is not a valid git repo");
		// return 0;
	// }
	
	# check if URL matches a known good pattern, eg git@github.corp.ebay.com:dlau/v3jars
	// print "ARG = " . $arg['url'] . "\n";

	if (!preg_match("/^git\@github.corp.ebay.com\:[\w\-\.]+\/[\w\-\.\*]+$/", $arg['url'])) {
		eprint("'" . $arg['url'] . "' is not a valid git repo. Eg git@github.corp.ebay.com:MYORG/myrepo 1");
		return 0;
	}

	# ok everything passed... set it to enabled
	$arg['enabled'] = 1;

	# insert a dummy value into the git_sync_status table also
	$arg2 = array(
		"git_branch" => $arg['git_branch'],
		"cc_branch" => $arg['cc_branch'],
		"url" => $arg['url'],
		"commit" => "000000",
	);
	$status = db_insert($table, $arg) && db_insert('git_sync_status', $arg2);
	
	lprint("GIT_NEW_SYNC(): created " . $arg['git_branch'] . " -> " . $arg['cc_branch'] . " = $status");
	return $status;
}

function enable() {
	$status = 0;
	$arg = $_GET;
	$table = "cc_branches";
	$arg['enabled'] = 1;

	$sql = "SELECT * FROM $table WHERE cc_branch='" . $_GET['cc_branch'] . "' AND state='OK' LIMIT 1";
	db_sql($sql, $result);
	$id = $result[0]->id;

	# if ID does not exist, this is a new branch/baseline situation
	# if it exists, then this is a rebase op, and we need to do "git rebase" stuff
	if ($id) {
		$arg['id'] = $id;
		$status = db_update($table, $arg);
		
		# after a branch is re-enabled, re-run lsh against the branch's last sync'ed timestamp
		$sql = "SELECT epochtime FROM `cc_syncs` WHERE cc_branch='" . $_GET['cc_branch'] . "'";
		db_sql($sql, $cc_branches);
		foreach($cc_branches as $obj) {
			$rollback = time() - ($obj->epochtime) + 86400;
			global $perl, $lsh_pl;
			$cmd = "$perl $lsh_pl -rollback $rollback -branch " . $_GET['cc_branch'];
			if ($debug) {
				$cmd .= " -debug";
			}

			# update the branch's epoch time so that it doesn't get re-disabled from disuse
			$arg2['id'] = $id;
			$arg2['time'] = $arg['time'];
			$arg2['epochtime'] = $arg['epochtime'];
			db_update("cc_syncs", $arg2);

			dprint("Running cmd: $cmd");
			system($cmd);
		}
		
	} else {
		eprint("Unable to enable sync for ClearCase branch " . $_GET['cc_branch'] . " - no valid branches found");
	}
	
	lprint("ENABLE(): enabled sync for " . $arg['cc_branch'] . " = $status");
	return $status;
}

function disable() {
	$status = 0;
	$arg = $_GET;
	$table = "cc_branches";
	$arg['enabled'] = 0;

	$sql = "SELECT id FROM $table WHERE cc_branch='" . $_GET['cc_branch'] . "' LIMIT 1";
	db_sql($sql, $result);
	$id = $result[0]->id;

	# if ID does not exist, this is a new branch/baseline situation
	# if it exists, then this is a rebase op, and we need to do "git rebase" stuff
	if ($id) {
		$arg['id'] = $id;
		$status = db_update($table, $arg);
	}
	lprint("DISABLE(): disabled sync for " . $arg['cc_branch'] . " = $status");
	return $status;
}

function rm() {
	$status = 0;
	$arg = $_GET;
	$table = "cc_branches";
	$arg['state'] = "DELETED";
	$arg['enabled'] = 0;

	$sql = "SELECT id FROM $table WHERE cc_branch='" . $_GET['cc_branch'] . "' AND state='OK' LIMIT 1";
	db_sql($sql, $result);
	$id = $result[0]->id;

	# if ID does not exist, this is a new branch/baseline situation
	# if it exists, then this is a rebase op, and we need to do "git rebase" stuff
	if ($id) {
		$arg['id'] = $id;
		$status = db_update($table, $arg);
	}
	lprint("RM(): deleted sync for " . $arg['cc_branch'] . " = $status");
	return $status;
}

# done
function cc_sync() {
	$status = 0;
	$arg = $_GET;
	$table = "cc_syncs";

	$sql = "SELECT id FROM $table WHERE cc_branch='" . $_GET['cc_branch'] . "' LIMIT 1";
	db_sql($sql, $result);
	$id = $result[0]->id;

	# if ID does not exist, this is a new branch/baseline situation
	# if it exists, then this is a rebase op, and we need to do "git rebase" stuff
	if ($id) {
		$arg['id'] = $id;
		$status = db_update($table, $arg);
	} else {
		$status = db_insert($table, $arg);
	}
	
	return $status;
}

# done
function cc_rebase() {
	$status = 0;
	$arg = $_GET;
	$table = "cc_baselines";

	if (!$arg['base']) {
		eprint("'base' cannot be empty");
		return 0;
	}
	
	if ($arg['base'] == "main/LATEST" || $arg['base'] == "main\\LATEST") {
		lprint("CC_REBASE(): WARNING: using base='main' instead of " . $arg['base']);
		$arg['base'] = 'main';
	}
	
	if (system("$git check-ref-format refs/tags/" . $arg['base'])) {
		lprint("CC_REBASE(): invalid rebase for " . $arg['cc_branch'] . " to " . $arg['base'] . " (invalid Git tag)");
		eprint($arg['base'] . " is not a valid Git tag");
		return 0;
	}

	$sql = "SELECT id FROM $table WHERE cc_branch='" . $arg['cc_branch'] . "' LIMIT 1";
	db_sql($sql, $result);
	$id = $result[0]->id;
	
	if ($id) {
		$arg['id'] = $id;
		$status = db_update($table, $arg);
		lprint("CC_REBASE(): updated db entry for sync for branch:" . $arg['cc_branch'] . " to base:" . $arg['base'] . " = $status");

		system("$perl " . $cc2git . "/cc_rebase.pl -branch " . $arg['cc_branch'] . " -base " . $arg['base'], $status);
		lprint("CC_REBASE(): performed rebase for branch:" . $arg['cc_branch'] . " to base:" . $arg['base'] . " = $status");
	} else {
		$status = db_insert($table, $arg);
		lprint("CC_REBASE(): inserted db entry for new sync for branch:" . $arg['cc_branch'] . " to base:" . $arg['base'] . " = $status");
	}
	
	return $status;
}


function get_git_rebase() {
	$arg = $_GET;
	$table = 'git_sync_status';
	$sql = "SELECT url,ccbase FROM $table WHERE cc_branch='" . $arg['cc_branch'] . "'";
	db_sql($sql, $result);
	foreach($result as $obj) {
		$data[]=$obj;

		# Automatically disable syncs that have been unused for X days
		# if ($disableDays > 0 && ($obj->enabled == 1) && ($obj->epochtime < $disableTime)) {
			# $sql = "SELECT id FROM cc_branches WHERE cc_branch='" . $obj->cc_branch . "' LIMIT 1";
			# db_sql($sql, $result);
			# $disableArg['id'] = $result[0]->id;
			# $disableArg['cc_branch'] = $obj->cc_branch;
			# $disableArg['git_branch'] = $obj->git_branch;
			# $disableArg['enabled'] = 0;
			# lprint("AUTO-DISABLE: $obj->cc_branch -> $obj->git_branch disabled because last sync time is $obj->time");
			# db_update("cc_branches", $disableArg);
		# }
	}
	return $data;
}

# =============================================================================
#
#		CRUD style operations
#
# =============================================================================

function create() {
	$arg = $_GET;
	$table = $arg['table'];
	return db_insert($_GET['table'], $_GET);
}

function update() {
	$arg = $_GET;
	$table = $arg['table'];
	return db_update($_GET['table'], $_GET);
}


# reads an item from a table
function read() {
	$arg = $_GET;
	$table = $arg['table'];
	
	# validate $arg to make sure that all keys correspond to all table columns
	foreach($arg as $key => $value) {
		if (!db_validate_column($table, $key)) {
			unset($arg[$key]);
		} else {
			$arg[$key] = mysql_real_escape_string($value);
		}
	}

	# create sql statement
	$sql = "SELECT * FROM $table WHERE ";
	foreach($arg as $key => $value) {
		$key = mysql_real_escape_string($key);
		$value = mysql_real_escape_string($value);
		if ($value == 'NULL') {
			$sql .= "`$key` = NULL,"; 
		} else {
			$sql .= "`$key` = '$value' AND "; 
		}
	}
	$sql .= '1';
	
	# sort order
	$sql .= " ORDER BY epochtime DESC";
	
	db_sql($sql, $ret);
	return $ret;
}

# =============================================================================
#
#		LOW LEVEL DB FUNCTIONS
#
# =============================================================================

# open a db connection
function db_begin() {
	global $dbHost, $dbUser, $dbPass, $dbName, $dbConn;
	$dbConn = mysql_connect($dbHost, $dbUser, $dbPass);
	if (!$dbConn) {
		eprint(mysql_error());
		return 0;
	}
	if (!mysql_select_db($dbName, $dbConn)) {
		eprint(mysql_error());
		return 0;
	}
	return 1;
}

# close db connection
function db_end() {
	global $dbConn;
	if ($dbConn) {
		mysql_close($dbConn);
		return 1;
	} else {
		return 0;
	}
}


# Run a INSERT query, return the ID of the inserted row
# returns FALSE if failed
function db_insert($table, $arg) {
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
			unset($arg[$key]);
		} else {
			$arg[$key] = mysql_real_escape_string($value);
		}
	}

	if ($arg['url']) {
		$arg['url'] = fix_git_url($arg['url']);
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
		$result = mysql_query($sql);
		dprint("Result is $result");

		if ($result) {
			$ret = mysql_insert_id();
		} else {
			$ret = 0;
			$mysql_error = mysql_error();
			dprint("Error is: $mysql_error");
			eprint($mysql_error);
		}
		dprint("RET = $ret");
		return $ret;
	}
}


# update a db record, return false if it fails, return the id if it succeeds or if there is no modification required
function db_update($table, $arg) {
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
			$arg[$key] = mysql_real_escape_string($value);
		}
	}
	if (!$arg) {
		dprint("No updates required for table $table");
		return 1;
	}

	dprint("db_update $table " . json_encode($arg));
    $sql = "UPDATE $table SET ";
	foreach($arg as $key => $value) {
		$key = mysql_real_escape_string($key);
		$value = mysql_real_escape_string($value);
		if ($value == 'NULL') {
			$sql .= "`$key` = NULL,"; 
		} else {
			$sql .= "`$key` = '$value',"; 
		}
	}
	$sql = rtrim($sql, ',');
	$sql .= " WHERE `id` = '$id' LIMIT 1";

	dprint("db_update: SQL = $sql");
	$result = mysql_query($sql);
	if ($result) {
		if (mysql_affected_rows() > 0) {
			dprint("Update was ok");
			$ret = mysql_affected_rows();
		} else {
			dprint("Update was ok but no rows were changed");
			$ret = 1;
		}
	} else {
		# this means no rows were changed, which MIGHT be an error
		$ret = 0;
		$err = mysql_error();
		if ($err) {
			eprint($err);
		}
	}
	return $ret;
}


# Run a SELECT query, return the number of rows and an array of objects
# returns FALSE if failed
function db_sql($sql, &$returnArray) {
	global $dbRows;
	dprint("db_sql: SQL = $sql");
	$return = 1;
	
	$returnArray = array();
	$result = mysql_query($sql);
	if ($result) {
		$rowsFound = mysql_num_rows($result);
		if ($rowsFound > 0) {
			if ($rowsFound > $dbRows) {
				eprint("$rowsFound rows were found, but only returning the first $dbRows");
			}
			$i = 0;
			while ($i<$dbRows && $temp = mysql_fetch_object($result)) {
				if(!in_array($temp, $returnArray)) {
					$returnArray[] = $temp; # push this object into an array of objects
					$i+=1;
				}
			}
			$return = $i;
		}
	} else {
		$return = 0;
		$err = mysql_error();
		if ($err) {
			eprint($err);
		}
	}
	return $return;
}


function db_validate_column($table, $column) {
	global $cache_db_columns;
	$ret = 0;
	if (!$cache_db_columns[$table]) {
		$cache_db_columns[$table] = db_enumerate_columns($table);
	}
	foreach($cache_db_columns[$table] as $item) {
		if (strtolower($column) == strtolower($item)) {
			$ret = 1;
		}
	}
	return $ret;
}


# given a table name, return an array of all valid columns for that table
function db_enumerate_columns($table) {
	$sql = "SHOW columns FROM $table";
	$ret = array();
	if (db_sql($sql, $returnArray)) {
		foreach($returnArray as $item) {
			$ret[] = $item->Field;
		}
	}
	return $ret;
}

function dprint($s) {
	global $debug, $final;
	if ($debug && $s) {
		# print "DEBUG: " . $s . "\n";
		$final['debug'] .= "$s\n";
	} else {
		return;
	}
}

function eprint($s) {
	global $final;
	if ($s) {
		$final['errors'] .= "ERROR: " . $s . "\n";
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
		ini_set("display_errors", 0);	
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

function lprint($string) {
	global $logfile;
	$string = rtrim($string);
	# print("$string\n");
	if (!$handle = fopen($logfile, 'a')) {
		# print "Unable to open $logfile";
		return 0;
	}
	if (fwrite($handle, date('Ymd.His') . " - $string\n") === FALSE) {
		# print "Unable to write";
		return 0;
	}
	fclose($handle);
	return 1;
}

function fix_git_url($string) {
	# git://github/org/repo.git
	# https://github/org/repo.git
	# http://github/org/repo.git
	# remove .git
	
	$string = str_replace (".git",							"",									$string); # remove git
	$string = str_replace ("github.scm.corp.ebay.com",	"github.corp.ebay.com",				$string); # rectify FQDN
	$string = str_replace ("git://github.corp.ebay.com/",	"git@github.corp.ebay.com:",	$string); # change git:// to git@ protocol
	$string = str_replace ("http://github.corp.ebay.com/",	"git@github.corp.ebay.com:",	$string); # change git:// to git@ protocol
	$string = str_replace ("https://github.corp.ebay.com/",	"git@github.corp.ebay.com:",	$string); # change git:// to git@ protocol
	return $string;
}
?>
