use strict;
use LWP::Simple;
use JSON;
use CGI "param";
use Getopt::Long;

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';

# my $show_ok = param('ok');
# my $show_na = param('na');
# my $show_bad = param('bad');
my $system = param('system');

my %groups = (
	'github' => 'ghusers',
	'clearcase' => 'ccusers',
);

if (@ARGV) {
	GetOptions (
		"system=s"	=> \$system,
	);
}

if (!$system) {
	print "ERROR: -system [clearcase | github]\n";
	exit 1;
}

my $group = $groups{$system};
my %users;

# users in the LDAP group
my $found = 0;
foreach (`net group $group /domain`) {
	chomp;
	my $line = $_;
	if ($line =~ /\-\-\-\-\-/) {
		$found = 1;
		next;
	}
	next if !$found;
	
	foreach(split(/\s+/, $line)) {
		$users{$_} = 1;
	}
}


# users with SCAR approval
my $json  = `$php $rootdir/index.php op=get_approved_users system=$system`;
my %obj = %{decode_json($json)};
my @data = @{$obj{'data'}};
foreach(@data) {
	my %item = %{$_};
	$users{$item{'requester'}} += 2;
}


my $i = 0;
print "In LDAP group but NOT APPROVED IN SCAR\n";
foreach(keys %users) {
	if ($users{$_} == 1) {
		# users are in the LDAP group but not approved
		# send email?
		# purge?
		# print "$_\n";
		$i++;
	}
}
print "i == $i\n";

print "Approved in SCAR but not in LDAP group\n";
$i = 0;
foreach(keys %users) {
	if ($users{$_} == 2) {
		# users are approved but not added into the group - this is a bug with SCAR i think!
		# print "$_\n";
		$i++;
	}
}
print "i == $i\n";

print "OK\n";
$i = 0;
foreach(keys %users) {
	if ($users{$_} == 3) {
		# these users are in the group AND have approvals == OK 
		$i++;
	}
}
print "i == $i\n";

