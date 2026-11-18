#!/usr/bin/perl
use strict;
use CGI 'param', 'query_string', 'url', ':cgi-lib', 'Vars';
use POSIX;
use JSON;
use LWP::Simple;
use URI::Escape;
require "../include/include.pl";
require "./include.pl";

my $t = time();
if (!Vars) {
	print "Content-type: text/html\n\n";
	print "<META HTTP-EQUIV=\"Refresh\" CONTENT=\"0;url=index.php\">";
	exit;
}


# =============================================================================
#
#	CONFIG
#
# =============================================================================
my $logfile	= '/ebay/html/find/find.log';
my $dbURL	= 'http://crp-scmtools-03.corp.ebay.com/db';
# my $loginURL	= 'http://crp-scmtools-01.corp.ebay.com/login/login.pl';
my $vobListFile	= '/view/crp-scmtools-03_ccadmin/vobs/TeamSCM/ClearCase/Tools/train_stations/v3.vobs.txt';
my @showFields_default = (
	"timestamp",
	"user",
	"path",
	"version",
	"comment",
	"vob",
	# "branch",
	# "changeset_number",
	# "object",
	# "type",
	# "bugid",
	# "codereviewid",
	# "dbid",
	# "op",
);

my @showFields_minimal = (
	"timestamp",
	"user",
	"path",
);

# =============================================================================
#
#	READ OPTIONS
#
# =============================================================================

my $start	= param("start");	$start =~ s/\s//g; # 26-October-11.09:57:59
my $end		= param("end");		$end =~ s/\s//g; # 26-October-11.09:57:59
my $paths	= param("paths");	$paths =~ s/\s//g; # /v3core,/v3dal or /v3core/subdir/foo etc
my $filename	= param("filename");	$filename =~ s/\s//g; # /v3core,/v3dal or /v3core/subdir/foo etc
my $users	= param("users");	$users =~ s/\s//g;
my $branch	= param("branches");	$branch =~ s/\s//g;
my $limit	= param("limit");
my @vobs	= param("vobs");
my $format	= param("format")	? param("format")	: "json";
my $details 	= param("details")	? param("details")	: "full";
my @fields	= param("fields");	my $fields = join(',', @fields);
my $sortby	= param("sortby");
my $sortorder	= param("sortorder");
my $filetype	= param("filetype"); # file or directory, F or D
my $exactPath	= param("exactpath");

# my $showfiles = param("showfiles");
# my $showdirs = param("showdirs");

my $debug 	= param("debug")	? param("debug")	: 0 ;

$fields = 0 if ($format eq "aggregated");

# =============================================================================
#
#	INIT AND ERROR CHECKING
#
# =============================================================================

# Are you logged in?
# If so, log this request
# If not, redirect to login page
my $useragent = $ENV{'HTTP_USER_AGENT'};
my $username;
if ($useragent =~ /Safari/i
		|| $useragent =~ /MSIE/i
		|| $useragent =~ /Chrome/i
		|| $useragent =~ /Mozilla/i
		|| $useragent =~ /Firefox/i) {
	# if this is a real person, then we need a login
	$username = getLogin();
} else {
	$username = 'robot';
}

# if no username, go login first
if (!$username) {
	print "Content-type: text/html\n\n";
	doLogin();
	exit;
}
# if (!$username) {
	# my $redir = $loginURL . '?ref=' . uri_escape(url() . '?' . query_string() . ';');
	# print "Content-type: text/html\n\n";
	# print "<META HTTP-EQUIV=\"Refresh\" CONTENT=\"0;url=$redir\">";
	# exit;
# }

# set debugging level - only enable debug if you are in the SCM team
$debug = 0 unless isSCM($username);
setDebug($debug);

# branch and start time are required
if (!query_string()) {
	print "Content-type: text/html\n\n";
	print "<meta http-equiv=\"refresh\" content=\"0; url=./index.php\">";
	exit;
}

# Log this access attempt
open(LOG, ">> $logfile");
print LOG localtime() . " - " . uri_unescape(query_string()) . ";username=$username;client=" . ($ENV{'REMOTE_HOST'} ? $ENV{'REMOTE_HOST'} : $ENV{'REMOTE_ADDR'}) . ";useragent=$useragent;\n";
close LOG;
if (-C $logfile > 1) {
	trimFile($logfile, 20000);
	open(LOG, ">> find.log");
	print LOG localtime() . " - trimming log file\n";
	close LOG;
}

my @showFields;
if ($fields) {
	@showFields = split(/,/, $fields);
} else {
	if (lc($details) eq 'full') {
		@showFields = @showFields_default;
	} else {
		@showFields = @showFields_minimal;
	}
}

# create HTML header based on what sort of output format is requested
if ($format eq 'json') {
	print "Content-type: text/plain\n\n";
} elsif ($format eq 'html' || $format eq 'aggregated') {
	print "Content-type: text/html\n\n";
	print "<html><head><title>Search Checkins</title>";
	print "<style> td { border-right:1px solid #bbb } </style>";
	print "</head><body>\n";
} elsif ($format eq 'csv') {
	my $fname = 'find_checkins_' . time() . ".csv";
	print "Content-Type:application/octet-stream; name=\"$fname\"\r\n";
	print "Content-Disposition: attachment; filename=\"$fname\"\r\n\n";
} else {
	print "Content-type: text/plain\n\n";
	print "ERROR: Unknown output format '$format'\n";
	exit;
}


# =============================================================================
#
#	GENERATE and RUN SQL QUERY
#
# =============================================================================

# convert start/end time strings into palatable formats
$start = convertTimeParam($start);
$end = convertTimeParam($end);
dprint("Time range = $start - $end");

# generate SQL query
my @ret;

# what fields to SELECT?
my $sql = "SELECT ";
foreach(@showFields) {
	$sql .= "$_,";
}
chop $sql;
$sql .= " FROM checkins WHERE ";

# start
if ($start) {
	$sql .= "timestamp >= $start AND ";
}

# end
if ($end) {
	$sql .= "timestamp <= $end AND ";
}

# paths
if ($paths) {
	if (index($paths, ',') >= 0) {
		my @tempArray = split(/,/, $paths);
		$sql .= '(';
		foreach(@tempArray) {
			if ($exactPath) {
				$sql .= "path = '$_' OR "
			} else {
				$sql .= "path LIKE '%$_%' OR "
			}
		}
		$sql .= '0) ';
	} else {
		if ($exactPath) {
			$sql .= "path = '$paths' ";
		} else {
			$sql .= "path LIKE '%$paths%' ";
		}
	}
	$sql .= "AND ";
}

if ($filename) {
	$sql .= "filename = '$filename' AND ";
}

#branches
if ($branch) {
	if (index($branch, ',') >= 0) {
		my @tempArray = split(/,/, $branch);
		$sql .= '(';
		foreach(@tempArray) {
			$sql .= "branch = '$_' OR " if $_;
		}
		$sql .= '0) ';
	} else {
		$sql .= "branch = '$branch' ";
	}
	$sql .= "AND ";
}

#find files or dirs
if ($filetype) {
	if ($filetype =~ /^f/i) {
		$sql .= "type = 'version' AND ";
	}
	if ($filetype =~ /^d/i) {
		$sql .= "type = 'directory version' AND ";
	}
}

# vobs
if (@vobs) {
	if (@vobs > 1) {
		$sql .= '(';
		foreach(@vobs) {
			$sql .= "vob = '$_' OR "
		}
		$sql .= '0) AND ';
	} else {
		my $voblist = $vobs[0];
		if ($voblist eq 'ALL') {
			# nothing to do
		} else {
			if ($voblist eq 'TRAIN') {
				$voblist = getV3VobList();
			}
			if (index($voblist, ',')) {
				my @tempArray = split(/,/, $voblist);
				$sql .= '(';
				foreach(@tempArray) {
					$sql .= "vob = '$_' OR "
				}
				$sql .= '0) AND ';
			} else {
				$sql .= "vob = '$voblist' AND ";
			}
		}
	}
}

# users
if ($users) {
	if (index($users, ',') >= 0) {
		my @tempArray = split(/,/, $users);
		$sql .= '(';
		foreach(@tempArray) {
			my $u = $_;
			$sql .= "user='$_' OR "
		}
		$sql .= '0) ';
	} else {
		$sql .= "user='$users' ";
	}
	$sql .= "AND ";
}

# end of sql
$sql .= "version > 0 ";
$sql .= "ORDER BY " . ($sortby ? $sortby : $showFields[0]) . " " . uc(($sortorder ? $sortorder : "DESC")) . " ";
$sql .= "LIMIT $limit " if $limit;
dprint("SQL = $sql");

# call SQL web service and get back the data
my $url			= $dbURL . '/?OP=sql&SOURCE=find&SQL=' . uri_escape($sql);
dprint("URL = $url");

my $content		= get($url);
dprint("CONTENT = $content");

my %json_sql_results	= %{decode_json($content)};
my $affected_rows	= $json_sql_results{'affected_rows'};
my $messages		= $json_sql_results{'messages'};


# =============================================================================
#
#	FORMAT AND PRINT SQL RESULTS
#
# =============================================================================

dprint("Found $affected_rows items") if $affected_rows;
print $messages if $messages;

	# =====================================
	#	OUTPUT = JSON
	# =====================================

if ($format eq "json") {
	if (@{json_sql_results{'data'}}) {
		my $json_string;
		if ($debug) {
			$json_string = to_json(@{json_sql_results{'data'}}, {pretty => 1, canonical => 0} );
		} else {
			# $json_string = to_json(@{json_sql_results{'data'}}, {pretty => 1, canonical => 0} );
			$json_string = to_json(@{json_sql_results{'data'}});
		}
		print "$json_string\n";
	} else {
		print "0";
	}
}

	# =====================================
	#	OUTPUT = HTML
	# =====================================
elsif ($format eq "html") {
	if (@{json_sql_results{'data'}}) {
		print "<table border=0 cellspacing=0 cellpadding=5 width=90%>";
		print "<tr>";
		foreach (@showFields) {
			print "<td align=left><font size=+1><b>$_</b></font></td>";
		}
		print "</tr>\n";
		
		my @dataArray = @{$json_sql_results{'data'}};
		my $flipFlop = 1;
		foreach (@dataArray) {
			my %hash = %{$_};
			my $bgcolor = $flipFlop ? "#e0e0e0" : "#ffffff";
			$flipFlop = !$flipFlop;
			print "<tr bgcolor=$bgcolor valign=top>";
			foreach (@showFields) {
				my $val = $hash{$_};
				$val =~ s/\\n/<br>/g;
				print '<td>' . $val . '&nbsp;</td>';
			}
			print "</tr>\n";
		}
		print "</table>\n";
	} else {
		print "No results found<br>\n";
	}
}

	# =====================================
	#	OUTPUT = AGGREGATED
	# =====================================
elsif ($format eq "aggregated") {
	if (@{json_sql_results{'data'}}) {
		print "<p>Click on a VOB link to view more details</p><br>\n";
		print "<table border=1 cellspacing=0 cellpadding=5>";
		
		my @dataArray = @{$json_sql_results{'data'}};
		my %vobSummary;
		foreach (@dataArray) {
			my %hash = %{$_};
			my $vob = $hash{'vob'};
			$vobSummary{$vob} ++;
		}
		
		my $url = url() . '?' . query_string() . ';';
		$url =~ s/format=aggregated/format=html/;
		
		foreach (sort {lc($a) cmp lc($b) } keys %vobSummary) {
			$url =~ s/vobs=\w+[\;\&]/vobs=$_;/;
			print "<tr><td><a href=$url>$_</a></td><td>$vobSummary{$_}</td></tr>\n";
		}
	} else {
		print "No results found<br>\n";
	}
}

	# =====================================
	#	OUTPUT = CSV
	# =====================================
elsif ($format eq "csv") {
	if (@{json_sql_results{'data'}}) {
		foreach (@showFields) {
			print "\"$_\",";
		}
		print "\n";
		my @dataArray = @{$json_sql_results{'data'}};
		foreach (@dataArray) {
			my %hash = %{$_};
			foreach (@showFields) {
				my $val = $hash{$_};
				print '"';
				$val =~ s/\./\:/ if $_ eq 'timestamp';
				print $val . '",';
			}
			print "\n";
		}
	} else {
		print "No results found\n";
	}
}

	# =====================================
	#	OUTPUT = UNKNOWN!?
	# =====================================
else {
	print "ERROR: Unknown output format '$format'\n";
	exit;
}


# =============================================================================
#
#	EXIT
#
# =============================================================================

# Record timing stats
if ($debug) {
	$t = time() - $t;
	if ($t > 120) {
		$t = (int ($t / 60)) . " min";
	} else {
		$t = "$t sec";
	}
	dprint("\n\nTIME TAKEN = $t");
}


# End
exit 0;


# =============================================================================
#
#	SUBROUTINES
#
# =============================================================================

# return comma separated list of v3 vobs
sub getV3VobList {
	my $ret;
	open (VOBLIST, "< $vobListFile");
	while(<VOBLIST>) {
		chomp;
		if (/^\\(\S+)\\/ || /^\\(\S+)/) {
			$ret .= "$1,";
		}
	}
	close VOBLIST;
	if (!$ret) {
		print "ERROR: Unable to read vob list file ($vobListFile) to determine v3/v4 vobs\n";
	}
	return $ret;
}


sub trimFile {
	my ($filename,$lines) = @_;
	return if !-r $filename;
	my $tempFile = $filename . ".temp";
	unlink $tempFile;
	system("tail -$lines $filename > $tempFile");
	unlink $filename;
	rename $tempFile, $filename;
}
