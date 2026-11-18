#!/usr/bin/perl

use strict;
use CGI "param";
if (!param("op")) {
	print "Content-type: text/html\n\n<meta http-equiv=\"refresh\" content=\"0; url=http://crp-scmtools-03.corp.ebay.com/cc2git/cc_adapter.html\">";
	exit 0;
}

print "Content-type: text/plain\n\n";

# =========================================================
# 	CONFIG
# =========================================================
my $tmpdir 					= '/var/tmp';
my $input_file				= $tmpdir . "/cc_adapter_input.$$";

my $cc_adapter_path 		= '/ebay/repos/cc_adapter';
my $adapter_configure_pl	= $cc_adapter_path . '/adapter_configure_dlau.pl';
my $admin_pl				= $cc_adapter_path . '/admin_dlau.pl';


# =========================================================
# 	URL OPTIONS
# =========================================================
my $op			= param("op");
my $baseline	= param("baseline");
my $ccbranch	= param("ccbranch");
my $syncset		= param("syncset");
my $vobtag		= param("vobtag");
my $label		= param("label");

# =========================================================
# 	DO STUFF
# =========================================================

print "Begin = " . localtime() . "\n";

$ENV{'ACCUREV_HOME'} = $tmpdir;
ccgit_do_it(ccgit_set_options($op)) . "\n";
cleanup();

print "End   = " . localtime() . "\n";


# =========================================================
# 	SUBROUTINES
# =========================================================

sub trim_ccadapter_output() {
	my ($s) = @_;
	my @lines = split(/\n/, $s);
	foreach(@lines) {
	}
}

sub ccgit_set_options() {
	my ($option) = @_;
	my $output;
	my $scriptname;
	open(INFILE, "> $input_file") || die($!);
	for (lc($option)) {
		if (!$_) {
			print "ERROR: op required\n";
			return 0;
		}
		
		# =================================================
		# admin.pl stuff
		# =================================================
		
		elsif ($_ eq 'list baselines') {
			$scriptname = $admin_pl;
			$output = "1\nq\n";
		}

		elsif ($_ eq 'list syncsets') {
			$scriptname = $admin_pl;
			$output = "2\nq\n";
		}

		elsif ($_ eq 'deactivate syncset') {
			$scriptname = $admin_pl;
			if (!$syncset) {
				print "ERROR: syncset required";
				return 0;
			}
			$output = "3\n$syncset\nq\n";
		}

		elsif ($_ eq 'activate syncset') {
			$scriptname = $admin_pl;
			if (!$syncset) {
				print "ERROR: syncset required";
				return 0;
			}
			$output = "4\n$syncset\nq\n";
		}

		# =================================================
		# adapter_configure.pl stuff
		# =================================================
		
		elsif ($_ eq 'display adapter setup') {
			$scriptname = $adapter_configure_pl;
			$output = "1\nq\n";
		}

		elsif ($_ eq 'create syncset') {
			$scriptname = $adapter_configure_pl;
			if (!$baseline) {
				print "ERROR: baseline required";
				return 0;
			}
			if (!$ccbranch) {
				print "ERROR: ccbranch required";
				return 0;
			}
			my $syncviewtag = $baseline . "_ccgit_" . time();
			my $gitbranch = $ccbranch . "_git";
			$output = "4\nn\n$baseline\n2\n$syncviewtag\n\n3\n$ccbranch\n$gitbranch\n$gitbranch\n$ccbranch\n\n\nq\n";
		}

		elsif ($_ eq 'import cc label as baseline') {
			if (!$vobtag) {
				print "ERROR: vobtag required";
				return 0;
			}
			if (!$label) {
				print "ERROR: label required";
				return 0;
			}
			
			# massage vobtag
			my $shortvobtag = $vobtag;
			$shortvobtag =~ s/.*\\//; # \test => test
			$shortvobtag =~ s/\/vobs\///; # /vobs/test => test
			$vobtag = "/vobs/$shortvobtag";
			
			my $viewtag = $label . '_' . $shortvobtag . '_' . time();
			my $acstream = $label . '_' . time();
			$scriptname = $adapter_configure_pl;
			$output = "3\n$vobtag\n$label\n$acstream\n\n\n2\n$viewtag\n\nebay\nebay\n2\n\n\nq\n";
		}

		# =================================================
		# fail
		# =================================================

		else {
			print "ERROR: No recognized ops found.\n";
			return 0;
		}
	}
	print INFILE $output . "\n";
	close INFILE;
	return $scriptname;
}

sub ccgit_do_it() {
	my ($script) = @_;
	return 0 if !$script;
	return 0 if -z $input_file;
	
	# exec
	# my $cmd = "cd $cc_adapter_path && $^X $adapter_configure_pl < $input_file";
	my $cmd = "$^X $script < $input_file 2>&1";
	print "CMD = $cmd\n";

	# print "INPUT =\n";
	# open(INFILE, "< $input_file");
	# print <INFILE>;
	# close INFILE;
	
	chdir($cc_adapter_path);
	system($cmd);
}

sub cleanup() {
	unlink $input_file;
}