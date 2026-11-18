# back up the cc2git database
# runs as a cron job

use strict;

my $dbname = 'cc2git';
my $dbuser = 'backup';
my $dbpass = 'backup';
my $dbdump = '/usr/bin/mysqldump';
my $backup_dir	= '/ebay/html/cc2git/backups';
my $backup = $backup_dir . '/db_' . time() . '.sql';

# insert human readable timestamp
open(BAK, "> $backup");
print BAK "-- cc2git db backup time: " . localtime() . "\n";
close BAK;

# do real backup
system("$dbdump --user=$dbuser --password=$dbpass $dbname > $backup");

# remove old backups
my $oldest_t = time() - (30 * 24 * 60 * 60);
opendir(DIR, $backup_dir);
my @entries = readdir(DIR);
foreach (@entries) {
	chomp;
	my $f = $_;
	if ($f =~ /db\_(\d+)\.sql/) {
		my $t = $1;
		if ($t <= $oldest_t) {
			unlink("$backup_dir/$f");
		}
	}
}
closedir DIR;
