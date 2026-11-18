use strict;
use LWP::Simple;
use CGI "param";
use JSON;

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
my $maxBatchSize = 100;

my $t = time();
my $string = `$php -f $rootdir/index.php op=get_approvers`;
# print "STRING =\n$string\n";

my %obj = %{decode_json($string)};
my @approvers = @{$obj{'data'}};

my $found = 0;
my $size = 0;
my $userlist;
my %checked;
my $listsize = @approvers;
# print "List size = $listsize\n";
foreach(sort @approvers) {
	$found++;
	s/\s//g;
	next if !$_;
	
	my $approver = lc($_);
	$checked{$approver} = 0;
	# print "a = $approver\n";
	if ($size<=$maxBatchSize) {
		$userlist .= ",$approver";
		$size++;
	}
	if ($size == $maxBatchSize || $found >= $listsize) {
		my $isValidUser = `$^X $rootdir/ldap.pl -op getuser -l $userlist`;
		# print  "LIST = $userlist\n";
		# print "$isValidUser\n";
		$userlist = "";
		$size = 0;
		my @list = @{decode_json($isValidUser)};
		foreach(@list) {
			my %obj = %{$_};
			my $id = $obj{'id'};
			my $valid = int(!$obj{'disabled'} && !$obj{'invalid'});
			print "$valid $id\n";
			$checked{$id} = 1;
			
			if ($valid) {
				my $c = "$php -f $rootdir/index.php op=send_review_approvals_cron_email to=$id";
				my $x = `$c`;
			}
		}
	}
}

foreach(sort keys %checked) {
	print "error - $_\n" if !$checked{$_};
}

$t = time() - $t;
print "Processed $found entries in $t sec\n";
