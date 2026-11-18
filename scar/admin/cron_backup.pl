use strict;

my $mysqldump	= "C:/Program Files (x86)/MySQL/MySQL Server 5.7/bin/mysqldump.exe";
my $rootdir	= "C:/inetpub/wwwroot/scar-db-backup/backup";
my $out = "$rootdir/mysql_db_dump.sql";
my $err = "$rootdir/mysql_db_dump.error";
my $t = localtime() . "";

# `git stash save`;
# `git checkout -f dbbackups`;
`git pull origin scar01.es`;
`"$mysqldump" --single-transaction --all-databases >$out 2>$err`;
`git commit -am "db backup $t"`;
`git push`;
# `git checkout -f scar01.es`;
# `git reset --hard`;
# `git clean -df`;
# `git stash pop`;
