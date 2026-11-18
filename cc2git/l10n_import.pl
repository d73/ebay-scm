use strict;

my $rootdir = '/pools04/repos/l10n';
my $commit_message = 'Sync at ' . localtime();

opendir(rootdir, $rootdir);
my @views = readdir(rootdir);
closedir rootdir;

foreach(@views) {
	next if /^\./;
	my $view = "$rootdir/$_/vobs";
	
	opendir(view, $view);
	my @vobs = readdir(view);
	closedir view;
	
	foreach(@vobs) {
		next if /^\./;
		
		my $dir = "$view/$_";
		print "-> $dir\n";
		chdir $dir;
		
		system("cleartool update -force -overwrite");
		system("git add -a");
		system("git commit -am \"$commit_message\"");
		system("git push");
		exit;
	}
}

# xxx
# create .gitignore - exclude update logs, view storage
# cleartool mkview -snapshot -tag l10n_git_migration_e975 -colocated_server -host crp-scmtools-03.corp.ebay.com -hpath /pools04/repos/L10N/l10n_git_migration_e975 -gpath  /pools04/repos/L10N/l10n_git_migration_e975  l10n_git_migration_e975