use strict;
use JSON;
use LWP::Simple;
use CGI "param";
use HTML::Entities;

print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
my $user = getLogin();
my $currentUser = $user;
if (isScarAdmin($user) && param('u')) {
	$currentUser = param('u');
}

my %problems = (
	"SCAR_ACCESS_DENIED"	=> "One or more managers has denied your access request in SCAR",
	"SCAR_ACCESS_PENDING"	=> "One or more managers has not yet approved your access request in SCAR",
	"SCAR_NO_REQUESTS"	=> "You have not requested a SCAR approval",
	"LDAP_NO_USER"		=> "No such user found in LDAP",
	"LDAP_NO_MANAGER"	=> "Unable to determine your manager in LDAP",
	"LDAP_DISABLED"		=> "Your LDAP user account is disabled",
);
my %solutions = (
	"SCAR_ACCESS_DENIED"	=> "Talk to your manager to see why your request was denied",
	"SCAR_ACCESS_PENDING"	=> "Talk to your manager to approve your request in SCAR",
	"SCAR_NO_REQUESTS"	=> "Create an <a href=/scar/request.pl>access request</a>",
	"LDAP_NO_USER"		=> "Contact <a href=https://myit.corp.ebay.com>MyIT</a> to see why the '$currentUser' account does not exist in LDAP",
	"LDAP_NO_MANAGER"	=> "Contact <a href=https://myit.corp.ebay.com>MyIT</a> to see why the '$currentUser' account does not have a manager in LDAP",
	"LDAP_DISABLED"		=> "Contact <a href=https://myit.corp.ebay.com>MyIT</a> to see why the '$currentUser' account is disabled in LDAP",
);
my %errors;

my $php		= 'c:/php/php.exe';
my $curl	= 'C:/Git/mingw64/bin/curl.exe';
my $perl	= "c:/perl/bin/perl.exe";
my $logfile	= "$rootdir/logs/_unsuspend_me.txt";

open(DATA, "< $rootdir/data/data.txt");
my $file; { local $/; $file = <DATA>; }
close DATA;
my %data = %{decode_json($file)};

print "
<style>
ul {
  padding-left: 40px;
  list-style-position: outside;
}
</style>";

header("Unsuspend Me / $currentUser");

# print "You are logged in as $currentUser<br>\n";

# are you suspended?
my $phpout = `$php -f $rootdir/index.php op=is_suspended u=$currentUser`;
my %json = %{decode_json($phpout)};
my $temp = $json{'data'};
if ($temp) {
	# user is suspended
	if (param('verify')) {
		logit("user $currentUser is still suspended");
	} else {
		logit("attempting to unsuspend $currentUser");
		my $url = "https://scar.es.ebay.com/scar/index.php?op=redo_request&system=github&actor=unsuspend_me&requester=$currentUser";
		`$curl -sk "$url" 2>&1`;
		`$php -f $rootdir/index.php op=process_approved`;
		print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/unsuspend_me.pl?verify=1\">\n";
		exit 0;
	}
} else {
	# user is not suspended
	logit("$currentUser is OK");
	if (param('verify')) {
		print "OK - '$currentUser' is no longer suspended<br>\n";
	} else {
		print "OK - '$currentUser' is NOT suspended<br>\n";
	}
	print "<br>NOTE: If you need to unsuspend a service account you own, <a href=https://scar.es.ebay.com/scar/login.pl?ref=http://scar.es.ebay.com/scar/unsuspend_me.pl>login to SCAR</a> as the service account or <a href=mailto:support\@ebay.zendesk.com>contact the SCM team</a>";
	footer();
	exit 0;
}


# any pending approvals?
# any denies?
# at least one approval?
my $requests;
$phpout = `$php -f $rootdir/index.php op=get_user_requests requester=$currentUser`;
%json = %{decode_json($phpout)};
my @temp = @{$json{'data'}};
if (@temp) {
	my $found = 0;
	my $approvals = 0;
	$requests .= "<table border=0 cellpadding=10 cellspacing=0>\n";
	$requests .= "<tr><th>Username</th> <th>Approver</th> <th>Status</th></tr>\n";
	foreach(@temp) {
		my %temp = %{$_};
		next if $temp{'approver'} eq 'SCM';
		next if $temp{'system'} ne 'github';
		
		$found = 1;
		my $circle = 'circle_yellow';
		my $line1 = $temp{'status'};
		
		if ($temp{'status'} =~ /denied/i
		||  $temp{'status'} =~ /error/i
		||  $temp{'status'} =~ /removed/i ) {
			$circle = 'circle_red';
			$errors{"SCAR_ACCESS_DENIED"} = 1;
		}
		
		if ($temp{'status'} =~ /added at/i
		||  $temp{'status'} =~ /added to/i
		||  $temp{'status'} =~ /account created/i
		||  $temp{'status'} =~ /already exists/i
		||  $temp{'status'} =~ /already a member of/i
		||  $temp{'status'} =~ /approved/i ) {
			$circle = 'circle_green';
			$approvals++;
		}

		
		if ($circle eq 'circle_yellow') {
			$errors{"SCAR_ACCESS_PENDING"} = 1;
		}

		$requests .= "<tr valign=top class='nowrap'>
		<td>" . $temp{'requester'} . "</td>
		<td>" . $temp{'approver'} . "</td>
		<td>$line1";
		$requests .= "</td></tr>\n";
	}
	$requests .= "</table>\n";
	if (!$found) {
		$errors{"SCAR_NO_REQUESTS"} = 1;
		$requests = 0;
	}
} else {
	$errors{"SCAR_NO_REQUESTS"} = 1;
}


# LDAP exists?
# LDAP valid?
# LDAP manager?
my $out = `$perl $rootdir/ldap.pl -op getuser -u $currentUser`;
if ($out =~ /ERROR/) {
	$errors{"LDAP_NO_USER"} = 1;
} else {
	# print $out;
	%json = %{decode_json($out)};
	if ($json{'disabled'}) {
		$errors{"LDAP_DISABLED"} = 1;
	}
	if (!$json{'manager'}{'id'}) {
		$errors{"LDAP_NO_MANAGER"} = 1;
	}
}

# report all errors found
if (%errors) {
	my $logout = "problems with $currentUser = ";
	print "Unable to unsuspend '$currentUser' because...<br>\n";
	print "<ul>\n";
	foreach(sort keys %errors) {
		my $p = $problems{$_};
		my $s = $solutions{$_};
		print "<li><font color=red>PROBLEM</font> - $p<br>\n";
		print "Solution - $s</li><br>\n";
		$logout .= "$_ ";
	}
	print "</ul>\n";
	logit($logout);
} else {
# we can't find a problem so you snould be unsuspended, but since you're not, contact SCM
	if (!%errors) {
		print "ERROR: SCAR is unable to unsuspend your account automatically.<br>Please contact the SCM team at <a href=\"mailto:support\@ebay.zendesk.com?subject=Unsuspend $currentUser in github\">support\@ebay.zendesk.com</a><br>\n";
	}
}

if ($requests) {
	print "<br><hr><br>These are your github access requests according to SCAR<br><br>\n"; 
	print $requests . "\n";
}




footer();
exit 0;


sub logit {
	my ($s) = @_;
	open LOG, ">> $logfile";
	chomp $s;
	print LOG localtime() . " - $s\n";
	close LOG;
}