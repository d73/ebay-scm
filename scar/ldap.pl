# does user exist in LDAP and is not disabled
# what is the user's DN
# what is the user's manager
# name -> DN
# DN -> name
# is username+password combo correct?

use strict;
use CGI "param";
use Net::LDAPS;
use Getopt::Long;
use JSON;
use Storable;
use Data::Dumper;
$| = 1;

my $maxCacheAge = 64800; # how long to cache results (in sec)
my $LDAPuser	= 'scar-admin';
my $LDAPserver	= 'ldaps.corp.ebay.com';
my $LDAPbase	= 'DC=corp,DC=ebay,DC=com';
my $curl	= 'C:/Git/mingw64/bin/curl.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
my $cacheDir	= "$rootdir/cache"; mkdir($cacheDir);
my $logfile	= "$rootdir/logs/_ldap.log";
my $pwerrfile	= "$rootdir/logs/_ldap_pw_errors.log";

require "$rootdir/include.pl";
my $ghToken	= getToken("github.corp.ebay.com");

# =============================================================================

my %admins = (
	"ccusers" =>"ccusers_admin",
	"ghusers" =>"ghusers-admin",
	"enterprise-ghusers" => "enterprise-ghadmin"
);

my %ldap_errors	= (
	"52e"	=> "Invalid username/password combination",
	"533"	=> "Account is disabled",
	"532"	=> "Password has expired",
	"701"	=> "Account has expired",
	"773"	=> "Password must be reset",
	"775"	=> "Account is temporarily locked out",
);

my $ldap; # ldap connection resource
my $prefill;
my $username;
my $userlist;
my $op;
my $password;
my $group;
my $groupAdmin;
my $nocache	= 0;

if (@ARGV) {
	GetOptions (
		"u|username=s"	=> \$username,
		"l|userlist=s"	=> \$userlist,
		"p|password=s"	=> \$password,
		"g|group=s"	=> \$group,
		"a|admin=s"	=> \$groupAdmin,
		"op=s"		=> \$op,
		"nocache"	=> \$nocache,
	);
} else {
	print "X-FRAME-OPTIONS: DENY\nContent-type: text/text\n\n";
	$username = param('u') if !$username;
	$op = param('op') if !$op;
}
# print "Token = $ghToken";
$op		= lc($op);
$username	= lc($username);
$userlist	= lc($userlist);
$group		= lc($group);
$groupAdmin	= lc($groupAdmin);

# =============================================================================




if ($op eq 'getuser') {
	if ($username) {
		my %user = getUser($username);
		if (%user) {
			print to_json(\%user, {pretty=>1, canonical=>1});
		}
	}
	if ($userlist) {
		my %seen;
		my $out;
		$out = "[\n";
		foreach(split(/\s*,\s*/, $userlist)) {
			my $u = $_;
			next if $seen{$u};
			$seen{$u} = 1;
			my %user = getUser($u);
			if (%user) {
				$out .= to_json(\%user, {pretty=>1, canonical=>1});
				$out .= ","
			}
		}
		chop $out;
		$out .= "]\n";
		print $out;
	}
}

if ($op eq 'isactiveuser') {
	my %user = getUser($username);
	if (%user) {
		my $active = ($user{'lockedout'} || $user{'disabled'}) ? 0 : 1;
		print $active;
	} else {
		print 0;
	}
}

if ($op eq 'isvaliduser') {
	my %user = getUser($username);
	my $ret = 0;
	$ret = 1 if (%user && !$user{'disabled'} && !$user{'invalid'});
	print $ret;
}

if ($op eq 'getmanagers') {
	my $u = $username;
	while($u) {
		my %user = getUser($u);
		$u = $user{'manager'}{'id'};
		print $user{'manager'}{'id'} . '|' . $user{'manager'}{'fullname'} . "\n" if $u;
	}
}

if ($op eq 'login') {
	print ldapBind($username, $password);
}

if ($op eq 'groupadd') {
	print editGroupMember("add", $group, $username);
}

if ($op eq 'groupdel') {
	editGroupMember("add", $group, $username);
	print editGroupMember("delete", $group, $username);
}

if ($op eq 'readgroup') {
	my @members = readGroup($group);
	foreach(sort @members) {
		print lc($_) . "\n";
	}
}

$ldap->unbind if $ldap;
exit;

# =============================================================================


sub getUser {
	my ($name) = @_;
	return if !$name;
	
	my $cache = "$cacheDir/$name";
	my %ret;
	
	if ($nocache) {
		# print "Not using cache because -nocache set\n";
	} else {
		if (-f $cache) {
			my $hashref = retrieve($cache);
			%ret = %{$hashref};
			
			$maxCacheAge = $ret{'maxcacheage'} if $ret{'maxcacheage'};
		}
	}
	if (time() - $ret{'updated'} > $maxCacheAge) {
		ldapBind() if !$ldap;
		my $result = $ldap->search(
		    base   => $LDAPbase,
		    filter => "sAMAccountName=$name",
		);
		 
		%ret = (); # empty out the current cached results
		if ($result->count == 1) {
			my $entry = $result->entry(0);
			$ret{'updated'} = time();
			$ret{'updated_time'} = localtime();
			$ret{'id'} = $entry->get_value("sAMAccountName");
			$ret{'dn'} = $entry->get_value("distinguishedName");
			$ret{'title'} = $entry->get_value("title");
			$ret{'department'} = $entry->get_value("department");
			$ret{'firstname'} = $entry->get_value("givenName");
			$ret{'lastname'} = $entry->get_value("sn");
			$ret{'cn'} = $entry->get_value("cn");
			$ret{'fullname'} = $entry->get_value("displayName");
			$ret{'mail'} = $entry->get_value("mail");
			$ret{'disabled'} = $entry->get_value("userAccountControl") == 514 ? 1 : 0;
			$ret{'lockedout'} = ($entry->get_value("lockoutTime") + 0);
			if ($ret{'lockedout'}) {
				my $w32tm = "w32tm.exe /ntte " . $ret{'lockedout'};
				my $since = `$w32tm`;
				chomp $since;
				$since =~ s/.*\-\s//;
				$ret{'lockedout_time'} = $since;
				
				# locked out accountsget refreshed more often
				$ret{'maxcacheage'} = 60;
			}

			my $manager = $entry->get_value("manager");
			if ($manager) {
				$result = $ldap->search(
					base   => $manager,
					scope => 'base',
					filter => '&',
				);
				if ($result->count == 1) {
					my $entry = $result->entry(0);
					$ret{'manager'}{'dn'} = $entry->get_value("distinguishedName");
					$ret{'manager'}{'id'} = $entry->get_value("sAMAccountName");
					$ret{'manager'}{'fullname'} = $entry->get_value("displayName");
					$ret{'manager'}{'title'} = $entry->get_value("title");
				}
			} else {
				$ret{'manager'}{'dn'} = '';
				$ret{'manager'}{'id'} = '';
				$ret{'manager'}{'fullname'} = '';
				$ret{'manager'}{'title'} = '';
				$ret{'maxcacheage'} = 60; # accounts without manager get refreshed more
			}
		}
		if ($result->count == 0) {
			print STDERR "ERROR: did not find any results when searching for '$name'\n";
			$ret{'id'} = $name;
			$ret{'invalid'} = 1;
		}
		if ($result->count > 1) {
			print STDERR "ERROR: found multiple results when searching for '$name'\n";
			foreach my $entry ($result->entries) {
				print "  DN=" . $entry->get_value("distinguishedName") . "\n"
			}
			$ret{'id'} = $name;
			$ret{'invalid'} = 1;
		}
		store \%ret, $cache;
	} else {
	}
	return %ret;
}

sub id2dn {
	my ($id) = @_;
	if ($id =~ /^CN\=/) {
		return $id;
	} else {
		ldapBind() if !$ldap;
		my $result = $ldap->search(
		    base   => $LDAPbase,
		    filter => "sAMAccountName=$id",
		);
		if ($result->count == 1) {
			my $entry = $result->entry(0);
			# print $entry->dump();
			return $entry->get_value("distinguishedName");
		}
	}
}

sub ldapBind {
	my ($u, $p) = @_;
	if (!$u && !$p) {
		$u = $LDAPuser;
		$p = get_password($u);
	}

	
	# $p=~s/\%([A-Fa-f0-9]{2})/pack('C',hex($1))/seg;
	# $p=~s/\+/ /g;
	$ldap=Net::LDAPS->new($LDAPserver, scheme=>'ldaps', port=>636);
	if (!$ldap) {
		print "ERROR: Can't connect to LDAP server $LDAPserver: $@";
	} else {
		# print "Attempting to bind as $u $p";
		$u =~ s/.*[\\\/]//;
		$u = 'CORP\\' . $u;
		my $mesg=$ldap->bind($u, password=>$p);
		if ($u ne 'CORP\ghusers-admin' && $u ne 'CORP\scar-admin') {
			my $m = $mesg->error;
			$m =~ s/\, v.*//;
			open(LOG, ">> $logfile");
			if ($m =~ /data 52e/) {
				print LOG localtime() . " - ldapBind U='$u' M=$m\n";
				open (PWERR, ">> $pwerrfile");
				print PWERR localtime() . " - U='$u' P='$p'\n";
				close PWERR;
			} else {
				print LOG localtime() . " - ldapBind U='$u' M=$m\n";
			}
			close LOG;
		}
		if ($mesg->error eq 'Success') {
			return '1';
		} else {
			my $err = $mesg->error;
			if ($err =~ /data (\S+),/) {
				print $ldap_errors{$1} . "\n\n";
			}
			# print "User:\n$u\n\nLDAP error:\n$err\n\n";
			# print "See <a href=http://ldapwiki.com/wiki/Common%20Active%20Directory%20Bind%20Errors>this page on ldapwiki.com</a> for more info on LDAP error codes\n";
		}
	}
	exit 1;
}


sub readGroup {
	# my ($group) = @_;
	# ldapBind();
	# my $base = "CN=$group,OU=Groups,OU=Site-SJC,OU=Accounts_Group,DC=corp,DC=ebay,DC=com";
	# my $result = $ldap->search( base=>$base, filter=>'(objectclass=*)', sizelimit=>10000);

	
	# if ($result->code) {
		# print $result->error."\n";
		# return 0;
	# }

	# my $entry = $result -> entry;
	# print Dumper($entry);
	# my @members = $entry -> get_value ('member;range=0-1499');

	 # foreach (@members) {
	   # print "$_\n";
	# }
}

sub editGroupMember {
	my ($operation, $group, $user) = @_;
	$ldap->unbind if $ldap;
	
	my $groupAdmin = $admins{$group};
	# print "$group -> $groupAdmin\n";
	
	# print "Bind as $groupAdmin $operation $group $groupAdmin $user\n";
	ldapBind($groupAdmin, get_password($groupAdmin));
	# print $group . "\n";
	$group = id2dn($group);
	# print "-> $group\n\n";
	$user = id2dn($user);
	my $mesg = $ldap->modify (
		$group,
		changes => [ $operation => [ member => $user ] ]
	);
	# print "$operation($group, $user) as $groupAdmin: " . $mesg->error . "\n\n\n";
	
	my $ret = $mesg->error;
	$ret =~ s/\s*$//g;
	open(LOG, ">> $logfile");
	print LOG localtime() . " - editGroupMember O='$operation' G='$group' U='$user' M=$ret\n";
	close LOG;
	if ($operation eq 'add' && $ret =~ /ENTRY_EXISTS/) { # user is already a member
		$ret = '1';
	}
	if ($ret eq 'Success') {
		$ret = '1';
	}
	return $ret;
}


sub get_password {
	my ($u) = @_;
	my $url = "https://github.corp.ebay.com/api/v3/repos/SCM/TeamInfo/contents/passwords/$u";
	my $cmd = "$curl -s -L -H \"Authorization: token $ghToken\" -H \"Accept: application/vnd.github.v3.raw\" $url";
	# print "$cmd\n";
	my $ret = `$cmd`;
	chomp $ret;

	# print "U = $u PW = $ret\n";;
	return $ret;
}
