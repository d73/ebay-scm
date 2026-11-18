<?php
# send page header
# only output text since this is a json service, ie no html markup needed
header('Content-type: text/plain');

# =====================================
#	Get params from query string
# =====================================
$t = microtime(TRUE);
$op = strtolower($_GET['OP']);
if (!$op) {
	help();
	exit;
}

# =====================================
# 	SETUP - DO NOT MODIFY THIS PART
# =====================================

# db config
$dbHost = "localhost";
$dbUser = "readwrite";
$dbPass = "readwrite";
$dbName = "cc2git";
$dbRows = 1000;
$dbConn	= null;


# operational variables
$pretty = 1;
$debug	= $_GET['DEBUG'];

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
	$final['data'] = $op();
} else {
	print "ERROR: Unknown op '$op'\n";
	help();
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

if ($debug || $pretty) {
	print json_format(json_encode($final));
} else {
	print json_encode($final);
}
print "\n";

# Disconnect from DB
db_end();



# =============================================================================
#
#		HIGH LEVEL FUNCTIONS
#
# =============================================================================

function help() {
print "

Usage: http://" . $_SERVER['SERVER_NAME'] . $_SERVER['PHP_SELF'] . "?<query> where <query> is as shown below... Eg:
http://" . $_SERVER['SERVER_NAME'] . $_SERVER['PHP_SELF'] . "?OP=read&cc_branch=mybranch

To get data about a branch:
  OP=read&cc_branch=XXX
  OP=read&git_branch=XXX

To setup a new branch
  OP=branch_setup&cc_branch=XXX&base=E123_DEV_BASE
  OP=branch_setup&git_branch=XXX&base=E123_DEV_BASE&repo=MYREPO

To mark a branch as synced
  OP=cc_sync&cc_branch=XXX
  OP=git_sync&git_branch=XXX

To mark a branch as rebased
  OP=cc_rebase&cc_branch=XXX&base=E234_DEV_BASE
  OP=git_rebase&git_branch=XXX&base=E234_DEV_BASE&repo=MYREPO

To get a list of all ClearCase/Git branches
  OP=list_cc_branches
  OP=list_git_branches\n";
exit;
}

function read() {
	if ($_GET['cc_branch']) {
		return read_cc_branch($_GET['cc_branch']);
	}
	if ($_GET['git_branch']) {
		return read_git_branch($_GET['git_branch']);
	}
}

function read_cc_branch($cc_branch) {
	$data['cc_branch'] = $cc_branch;

	# get the current baseline that this branch is rebased to
	$sql = "SELECT * FROM `baselines` WHERE cc_branch='" . $cc_branch . "' LIMIT 1";
	$status = db_sql($sql, $baselines);
	$base = $baselines[0]->base;
	$data['base'] = $base;	
	return $data;
}

function read_git_branch($git_branch) {
	$data['git_branch'] = $git_branch;

	# get the current baseline that this branch is rebased to, for each repo
	$sql = "SELECT * FROM `baselines` WHERE git_branch='" . $git_branch . "'";
	db_sql($sql, $baselines);
	foreach($baselines as $obj) {
		$data['base'][$obj->git_repo] = $obj->base;
	}
	return $data;
}

function list_cc_branches() {
	# get the current baseline that this branch is rebased to, for each repo
	$sql = "SELECT a.cc_branch,a.base FROM `baselines` AS a";
	db_sql($sql, $cc_branches);
	foreach($cc_branches as $obj) {
		$data[]=$obj;
	}
	return $data;
}


function list_git_branches() {
	# get the current baseline that this branch is rebased to, for each repo
	$sql = "SELECT DISTINCT git_branch FROM `branches` WHERE (git_branch IS NOT NULL OR git_branch<>'')";
	db_sql($sql, $git_branches);
	foreach($git_branches as $obj) {
		$data[]=$obj->git_branch;
	}
	return $data;
}

function branch_setup() {
	$status = 0;
	$arg = $_GET;
	$table = "branches";

	if ($arg['cc_branch']) {
		$sql = "SELECT id FROM $table WHERE cc_branch='" . $arg['cc_branch'] . "' LIMIT 1";
		if ($arg['base']) {
			cc_rebase($arg);
		}
	}
	if ($arg['git_branch']) {
		$sql = "SELECT id FROM $table WHERE git_branch='" . $arg['git_branch'] . "' LIMIT 1";
		if ($arg['base']) {
			git_rebase($arg);
		}
	}
	db_sql($sql, $result);
	$id = $result[0]->id;
	if ($id) {
		$arg['id'] = $id;
		$status = db_update($table, $arg);
	} else {
		$status = db_insert($table, $arg);
	}
	
	return $status;
}


# done
function git_sync() {
	$status = 0;
	$arg = $_GET;
	$table = "git_syncs";

	$sql = "SELECT id FROM $table WHERE git_branch='" . $_GET['git_branch'] . "' AND git_repo='" . $_GET['git_repo'] . "' LIMIT 1";
	db_sql($sql, $result);
	$id = $result[0]->id;
	
	if ($id) {
		$arg['id'] = $id;
		$status = db_update($table, $arg);
	} else {
		$status = db_insert($table, $arg);
	}
	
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

	if ($id) {
		$arg['id'] = $id;
		$status = db_update($table, $arg);
	} else {
		$status = db_insert($table, $arg);
	}
	
	return $status;
}

# done
function git_rebase() {
	$status = 0;
	$arg = $_GET;
	$table = "baselines";

	$sql = "SELECT id FROM $table WHERE git_repo='" . $_GET['git_repo']
		. "' AND git_branch='" . $_GET['git_branch'] . "' LIMIT 1";
	db_sql($sql, $result);
	$id = $result[0]->id;
	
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
	$table = "baselines";

	$sql = "SELECT id FROM $table WHERE cc_branch='" . $_GET['cc_branch'] . "' LIMIT 1";
	db_sql($sql, $result);
	$id = $result[0]->id;
	
	if ($id) {
		$arg['id'] = $id;
		$status = db_update($table, $arg);
	} else {
		$status = db_insert($table, $arg);
	}
	
	return $status;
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
	
	if (!$arg['time']) {
		$arg['time'] = date("Ymd.His",time());
	}
	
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

		if ($result) {
			$ret = mysql_insert_id();
		} else {
			$ret = 0;
			eprint(mysql_error());
		}
		return $ret;
	}
}


# update a db record, return false if it fails, return the id if it succeeds or if there is no modification required
function db_update($table, $arg) {
	# never allow insert to directly manipulate id column
	$id = (int) $arg['id'];
	unset($arg['id']);
	$repo = $arg['git_repo'];

	if (!$arg['time']) {
		$arg['time'] = date("Ymd.His",time());
	}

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
	global $debug;
	if ($debug && $s) {
		print "DEBUG: " . $s . "\n";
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
?>