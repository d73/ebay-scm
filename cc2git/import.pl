#!/usr/bin/perl

# web interface for importing a label/vob into git
# this calls import_fork.pl, which forks a child daemon process for import_vob.pl

use strict;
use CGI "param";
require "../include/include.pl";
$| = 1;

print "Content-type: text/html\n\n";

my @gh_instances = (
	'github.corp.ebay.com',
	'githubv3.es.ebay.com',
);
my $title	= 'cc2git: Import VOB to Git';
my $perl	= '/usr/bin/perl';
my $git		= '/usr/local/bin/git';
my $fork_pl	= '/ebay/html/include/fork.pl';
my $import	= '/ebay/html/cc2git/import_vob.pl';
my $log		= '/ebay/html/cc2git/logs/import/_main.log';
my $tmpdir	= '/var/tmp';
my $curl	= '/usr/bin/curl';
my $org		= 'IMPORTED';

my $user	= getLogin();
doLogin() if (!$user);
my $isSCM	= isSCM($user);

my $github	= param('gh');
my $debug	= param('debug');
my $voblist	= param('voblist');
my $email	= param('email') ? param('email') : $user;
my $label	= uc(param('label'));
my $force	= param('force');
my $cspec	= param('cspec');
my $submit	= param('submit');
my $since	= param('since');
my $getmain	= param('getmain');
my $tag		= uc(param('tag'));
my $by		= param('by') ? param('by') : 'label';
my $gbranch	= param('gitbranch') ? param('gitbranch') : 'master';
my $comment;
my $repo;

my @types = ("label", "cs", "since");


my $readme = "... readme goes here! ...";
my $other_html_form_stuff = "
<tr>
	<td>Which Github instance </td>
	<td><select name=gh>\n<option value= ''>&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;</option>\n";

foreach (sort @gh_instances) {
	$other_html_form_stuff .= "<option value=\"$_\">$_</option>\n";
}
$other_html_form_stuff .= "	</select></td>
</tr>
<tr>
	<td>Import from which VOB(s) </td>
	<td><input size=40 type=text name=voblist value='$voblist'> eg v3core or v3core,v3dal,etc (required)</td>
</tr>
<tr>
	<td>Target Git branch </td>
	<td><input size=40 type=text name=gitbranch value=$gbranch></td>
</tr>
<!--
<tr>
	<td>Import into which org </td>
	<td><input size=40 type=text name=org value=$org readonly> currently only able to import into the BRIDGE org</td>
</tr>
<tr>
	<td>Import into which repo </td>
	<td><input size=40 type=text name=repo readonly> leave empty to default to same name as the vob above</td>
</tr>
<tr>
	<td>Do not check for previous labels </td>
	<td><input size=40 type=checkbox name=force $force></td>
</tr>
-->
<tr>
	<td>Notification email </td>
	<td><input size=40 type=text name=email value=$email> eg jsmith</td>
</tr>
";

if ($force) {
	$force = 'checked';
}

print "<head><title>$title</title></head><a href='import.pl'><h1>$title</h1></a>\n";
print '<script type="text/javascript">
	function showhide(ref1) {
	';
	foreach(@types) {
		print "		currentElement = document.getElementById(\"$_\");\n";
		print "		currentElement.style.display = \"none\";\n";
	}

	print'		currentElement = document.getElementById(ref1);
		currentElement.style.display = "";
		currentElement = document.getElementById("misc");
		currentElement.style.display = "";
		return true;
	}
</script>';

if (!$submit) {
print "<table border=0 cellpadding=5 cellspacing=10>
<tr valign=top>
	<td nowrap>What do you want to import?<br><br>
		<input id=r_cs type=radio name=type value=cs onclick=showhide(\"cs\")><label for=r_cs>Import a ClearCase config spec into a Git tag</label><br>
		<input id=r_label type=radio name=type value=label onclick='showhide(\"label\")'><label for=r_label>Import a ClearCase label into a Git tag</label><br>
		<input id=r_since type=radio name=type value=since onclick='showhide(\"since\")'><label for=r_since>Import all ClearCase labels since a specific time into Git</label><br>
	</td>";
my @inProgress = findInProgressImports();
if (@inProgress) {
	print "<td colspan=2 nowrap>Imports In-Progress (" . scalar(@inProgress) . ")";
	foreach(@inProgress) {
		s/\.mutex//;
		s/\_\_\_/\//;
		print "<li>$_\n";
	}
	print "</td>\n";
}

print "</tr></table><br>\n";


# config spec import
$cspec = "element * CHECKEDOUT\nelement lost+found -none\nelement * /main/LATEST\n" if !$cspec;
print "<div id='cs' style='display:none;position:relative;'>
<form action=import.pl method=get>
<table>
<tr>
	<td valign=top>Config Spec</td>
	<td><textarea rows=10 cols=80 name=cspec>$cspec</textarea></td>
</tr>
<!--
<tr>
	<td>Target Git tag</td>
	<td><input type=text name=tag value=$tag> eg MY_TAG (required)</td>
</tr>
-->
$other_html_form_stuff
<tr>
	<td>&nbsp;</td>
	<td><input type=submit name=submit value='  IMPORT!  '></td>
</tr>
</table>
</form>
</div>";

# label import
print "<div id='label' style='display:none;position:relative;'>
<form action=import.pl method=get>
<table>
<tr>
	<td>ClearCase Label name</td>
	<td><input type=text name=label value=$label> eg MY_LABEL (required)</td>
</tr>
$other_html_form_stuff
<tr>
	<td>&nbsp;</td>
	<td><input type=submit name=submit value='  IMPORT!  '></td>
</tr>
</table>
</form>
</div>";

# time based import
{
	my ($sec,$min,$hour,$mday,$mon,$year,$wday,$yday,$isdst) = localtime(time() - (86400 * 90));
	$year += 1900;
	$mon = sprintf("%02d", ++$mon);
	$since = "$year$mon" . '01';
}
print "<div id='since' style='display:none;position:relative;'>
<form action=import.pl method=get>
<table>
<tr>
	<td>Timestamp</td>
	<td><input type=text name=since value=$since> eg 20121017 for 17th Oct 2012 (required)</td>
</tr>
$other_html_form_stuff
<tr>
	<td>Main?</td>
	<td><input type=checkbox name=getmain checked> also import main/LATEST after importing the labels? (default = yes)</td>
</tr>
<tr>
	<td>&nbsp;</td>
	<td><input type=submit name=submit value='  IMPORT!  '></td>
</tr>
</table>
</form>
</div>";

print "<hr><h3>How does this work?</h2>$readme";
} else {
	if (!$voblist) {
		print "ERROR: I don't know what vob(s) to import\n";
		exit 1;
	}

	foreach(split(/,/, $voblist)) {
		my $vob = $_;
		$vob =~ s/\s//g;

		$email =~ s/\@.*ebay.com//;
		$repo = $vob . '-' . $user . '-' . time();
		
		# validate against bad chars
		my $allOpts = $force.$getmain.$vob.$repo.$label.$since.$email.$tag.$org.$gbranch.$comment;
		if ($allOpts =~ /[^\w\-\.\_]/) {
			print "ERROR: Hax detected!<br><br>\n";
			print "<pre>BAD : $allOpts\n";
			$allOpts =~ s/[^\w\-\.\_]/ /g;
			print "GOOD: $allOpts</pre>\n";
			exit;
		}

		if (!$label && !$cspec && !$since) {
			print "ERROR: I don't know what to import since you did not specify a label, a config spec, or a timestamp\n";
			exit 1;
		}
		
		# if ($cspec && !$tag) {
			# print "ERROR: I don't know what Git tag to import these files into since you did not specify a Git tag name\n";
			# exit 1;
		# }
		
		if (!$github) {
			print "ERROR: I don't know what Github instance to import into\n";
			exit 1;
		}

		if (!$vob) {
			print "ERROR: I don't know what vob to import\n";
			exit 1;
		}

		if (!$email) {
			print "ERROR: I don't know who to notify since you did not specify an email\n";
			exit 1;
		}

		if ($label && system("$git check-ref-format refs/tags/$label")) {
			print "ERROR: $label is not a valid Git tag\n";
			exit 1;
		}

		if ($tag && system("$git check-ref-format refs/tags/$tag")) {
			print "ERROR: $tag is not a valid Git tag\n";
			exit 1;
		}

		# check that the repo is valid, ie already created in Github
		if (!isValidRepo($org, $repo)) {
			print "ERROR: $org/$repo already exists. <br>Select a different repo name.\n";
			exit 1;
		}
		
		# check that this isn't a super old date
		if ($since) {
			my ($sec,$min,$hour,$mday,$mon,$year,$wday,$yday,$isdst) = localtime();
			my $today = ($year+1900) . sprintf("%02d", ++$mon) . sprintf("%02d", $mday);
			my $diff = $today - $since;
			# print "Today = $today Since = $since Diff = $diff<br>\n";
			if ($diff > 10000) {
				print "ERROR: Cannot import labels from more than one year ago";
				exit 1;
			}
		}
		
		my $c = "$perl $import ";
		$c .= "-force " if $force;
		$c .= "-getmain " if $getmain;
		$c .= "-github \"$github\" " if $github;
		$c .= "-vob \"$vob\" " if $vob;
		$c .= "-repo \"$repo\" " if $repo;
		$c .= "-label \"$label\" " if $label;
		$c .= "-cspec '$cspec' " if $cspec;
		$c .= "-since \"$since\" " if $since;
		$c .= "-email \"$email\" " if $email;
		$c .= "-tag \"$tag\" " if $tag;
		$c .= "-org \"$org\" " if $org;
		$c .= "-gitbranch \"$gbranch\" " if $gbranch;
		$c .= "-comment '$comment' " if $comment;
		# $c .= "-org $org " if $org;
		
		print "<center><table width=90% border=1 cellpadding=10><tr><td>";
		print localtime() . " - Started import<br><br>\n";
		print "<li> vob:$vob &nbsp;&nbsp; &gt&gt; &nbsp;&nbsp; https://$github/$org/$repo<br>\n";
		print "<li> Tag: $tag<br>\n" if $tag;
		print "<li> Label: $label<br>\n" if $label;
		print "<li> All labels since $since<br>\n" if $since;
		print "<li> Config Spec:<br>\n<pre>$cspec</pre>\n" if $cspec;
		print "<br>You may close this window.<br>\n";
		print "An email will be sent to <i>$email\@ebay.com</i> after the import script completes.<br>\n" if $email;
		print "</td></tr></table></center>";
		
		print "<br><br><font size=-1>[DEBUG] CMD = $c</font>\n";
		
		# log this attempt
		open LOG, ">> $log";
		print LOG localtime() . " Import by $user: vob:$vob repo:$repo label:$label tag:$tag gitbranch:$gbranch email:$email since:$since cspec:$cspec\n";
		close LOG;
		
		my $pid = fork();
		if ($pid) {
			# parent
		} else {
			my $f = "perl $fork_pl -log $log -cmd \"$c\"";
			system("$f");
			exit;
		}
	}
}

sub checkMutex {
	my ($mutex) = @_;
	my $mutexFile = "$tmpdir/$mutex.mutex";
	return !-f $mutexFile;
}

sub findInProgressImports {
	opendir(DIR, $tmpdir);
	my @files = readdir(DIR);
	closedir DIR;
	my @ret;
	foreach(@files) {
		push @ret, $_ if /\.mutex/;
	}
	return @ret;
}

sub isValidRepo {
	my ($o, $v) = @_;
	my $out = `$git ls-remote git\@$github:$o/$v.git 2>&1`;
	if ($out =~ /Repository not found/) {
		return 1;
	} else {
		return 0;
	}
}
