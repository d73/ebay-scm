use strict;

my $mysqlDir	= "C:/Program Files (x86)/MySQL/MySQL Server 5.7";
my $backupDir	= "C:/inetpub/wwwroot/scar-db-backup/backup";
my $codeDir	= "C:/inetpub/wwwroot/scar";

my $mysql	= $mysqlDir . "/bin/mysql.exe";
my $backupFile	= "mysql_db_dump.sql";
my $t = localtime() . "";

chdir($codeDir);
print "Resetting $codeDir to HEAD...\n";
system("git reset --hard");
system("git pull");

chdir($backupDir);
print "Re-reading MySQL database from $backupDir/$backupFile...\n";
system("\"$mysql\" < $backupFile");
