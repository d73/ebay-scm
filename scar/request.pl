#!/usr/bin/perl
use strict;
use LWP::Simple;
use URI::Escape;
use CGI "param";
use JSON;
use HTML::Entities;


my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

my $magentoHead = "mlavelle";

open(DATA, "< $rootdir/data/data.txt");
my $file; { local $/; $file = <DATA>; }
close DATA;

my %data = %{decode_json($file)};
my %systems = %{$data{'systems'}};
my %notes = %{$data{'notes'}};
my %active = %{$data{'active'}};

my $user = getLogin();
my $currentUser = $user;

if (isScarAdmin($user) && param('u')) {
	$currentUser = param('u');
}

header("Request Access / $currentUser");

my $message = param('message');
if ($message) {
	print "<font color=red>\n";
	foreach(split(/\|/, $message)) {
		chomp;
		print "<li>" . encode_entities($_) . "</li>\n" if $_;
	}
	print "</font><br><br>\n";
}

print "<script>
function validate_form(myform) {
	var svcs = document.getElementsByName('svc');
	if (svcs.length >= 1) {
		if(myform.svc.value=='') {
			alert('Please enter the name of your service account');
			myform.svc.focus();
			return false;
		}
	}

	var inputs = document.getElementsByName('s');
	for (var i=inputs.length; i--;) {
	    if (inputs[i].type.toLowerCase() == 'checkbox' && inputs[i].checked) {
		return true;
	    }
	}
	alert('Please select at least one system to request access for');
	return false;
}
</script>";

my $cmd = "$^X $rootdir/ldap.pl -op getManagers -u $currentUser";
my @managers = `$cmd`;
# print $cmd;
# print @managers;
if (!@managers) {
	print "ERROR: Unable to find management chain for user '$currentUser'.<br><br>";
	print "TROUBLESHOOTING<br><br>";
	print "1) Please check <a target='_scar' href='https://hub.corp.ebay.com/profile/$currentUser'>your entry on eBay Hub</a> to see if it has a valid manager.<br><br>";
	print "2a) If you do not have a manager in eBay Hub, please <a href=http://gsd.corp.ebay.com target='_scar'>contact GSD</a><br>";
	print "2b) If you have a valid manager in eBay Hub, please <a target='_scar' href=\"mailto:support\@ebay.zendesk.com?subject=unable to find management chain for username '$currentUser'&body=Profile https://hub.corp.ebay.com/profile/$currentUser\">open an SCM ticket</a><br>Include who your immediate manager is according to eBay Hub.";
	exit 0;
}

print "<form action=request_2.pl method=get onsubmit=\"return validate_form(this)\">\n";

if (param('svc')) {
	print "<table>\n";
	print "<tr id=mono><td>Service Account Name</td> <td><input type=text name=svc></td></tr>\n" ;
	print "<tr id=mono><td>Owner Name</td> <td>$currentUser</td></tr>\n" ;
	print "</table><br>\n";
} else {
	print "Requesting access for a service account that you own? <a href=?svc=1>Click here</a><br><br>\n";
}

print "Check all the systems that you are requesting access for:<br>\n";
print "<table border=0>\n";

# my $isMagentoUser = isMagentoUser();

foreach(sort keys %systems) {
	if ($active{$_}) {
		print "<tr id=mono><td><input type=checkbox name=s value=$_></td><td>" . $systems{$_};
		if ($notes{$_}) {
			print " - " . $notes{$_};
		}
		print "</td></tr>\n";
	}
	
}
print "</table><br>\n";


print "Your approval requests will be sent to:<br>\n";
my ($manager_id, $manager_name) = split(/\|/, $managers[0]);
print "<li>$manager_name</li>\n";


print "<br>If the above management list is incorrect, please <a target='_scar' href='http://gsd.corp.ebay.com'>contact GSD</a> to get your LDAP entry updated. SCAR gets your management chain directly from LDAP. <br>\n";
print "<br><br>\n";
print "<button type=submit id=submit>Next</button>\n";
print "</form>";


footer();
exit 0;

