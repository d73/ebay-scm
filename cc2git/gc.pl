use strict;
use JSON;
use Time::Local;

# do gc for bridge repos
my @dirs = (
	'/ebay/repos/cc2git',
	'/ebay/repos/label2tag',
	'/pools04/repos/BRIDGE',
	'/pools04/repos/CLEARCASE',
);
my @gh_instances = (
	'github.corp.ebay.com',
	'githubv3.es.ebay.com',
);

my $age_limit	= 7; # days
my $import_dir	= '/ebay/repos/imported';
my $import_org	= 'IMPORTED';

my $curl	= 'curl';

foreach(@dirs) {
	my $dir = $_;
	chdir($dir);
	foreach (split(/\n/,`ls`)) {
		# print "gc $dir/$_\n";
		chdir("$dir/$_");
		system("git gc");
	}
}

# remove old imported repos after X days
# https://developer.github.com/v3/repos/#delete-a-repository
# DELETE /repos/:owner/:repo
# 

opendir(IMP, $import_dir);
my @entries = readdir(IMP);
closedir IMP;
foreach(@entries) {
	next if /^\./;
	my $filename = $import_dir . "/$_";
	my $age = -M $filename;
	# print "$filename -> $age\n";
	if ($age > $age_limit && -r "$filename/.git") {
		print "Deleting $filename\n";
		system("rm -rf $filename");
	}
}

# GET /users/:username/repos
foreach(@gh_instances) {
	my $gh = $_;
	my $token = getOauth($gh);
	my $curl_opts	= "--silent -L -k -H \"Authorization: token $token\"";
	my $json_string = `$curl $curl_opts -X GET \"https://$gh/api/v3/users/$import_org/repos\" 2>&1`;
	my @arr = @{decode_json($json_string)};
	foreach(@arr) {
		my $delete = 0;
		my %repo = %{$_};
		my $repo = $repo{'name'};
		my $ctime = $repo{'created_at'};
		
		# 2016-06-15T01:11:18Z
		if ($ctime =~ /(\d+)\-(\d+)\-(\d+)T(\d+)\:(\d+)\:(\d+)Z/) {
			my $year	= $1;
			my $mon		= $2;
			my $day		= $3;
			my $hour	= $4;
			my $min		= $5;
			my $sec		= $6;
			my $time	= timegm($sec,$min,$hour,$day,$mon-1,$year);
			my $localtime	= localtime($time);
			# print "$gh/$import_org/$repo -> -> $localtime\n";
			
			if ((time() - $time) > ($age_limit * 24 * 60 * 60)) {
				$delete = 1;
			}
		} else {
			$delete = 1;
		}
		
		if ($delete) {
			print "Deleting $gh/$import_org/$repo\n";
			system(`$curl $curl_opts -X DELETE \"https://$gh/api/v3/repos/$import_org/$repo\" 2>&1`);
		}
	}
}

sub getOauth {
	my ($g) = @_;
	open(FF, "< /pools03/html/cc2git/$g.token");
	my $oauth = <FF>;
	chomp $oauth;
	close FF;
	return $oauth;
}
