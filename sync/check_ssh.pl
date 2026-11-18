use strict;
my $debug = 0;
my $failed;

my $master = "crp-scmtools-03.corp.ebay.com";
my @corp = (
	"crpccase20.corp.ebay.com",
	"crpccase21.corp.ebay.com",
	"crpccase22.corp.ebay.com",
	"crpccase23.corp.ebay.com",
	"crpccase24.corp.ebay.com",
	"crpview01.corp.ebay.com",
	"crpview02.corp.ebay.com",
	"ccase04.vip.corp.ebay.com",
);
my @qa = (
	"qacase18.vip.qa.ebay.com",
	"qacase19.vip.qa.ebay.com",
	"qacase20.vip.qa.ebay.com",
	"qacase21.vip.qa.ebay.com",
	"qacase22.vip.qa.ebay.com",
	"qacase23.vip.qa.ebay.com",
	"qacase24.vip.qa.ebay.com",
	"qacase25.vip.qa.ebay.com",
);

foreach (@corp) {
	my $cmd = "/usr/bin/ssh -o LogLevel=FATAL -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null ccadmin\@$_ hostname";
	my $out = `$cmd 2>&1`;
	chomp $out;
	if ($out !~ /\d\d$/) {
		$failed .= "  $master  ->  $_\n$out\n";
	}
	print "$master -> $_ = $out\n" if $debug;
}

foreach (@qa) {
	my $cmd = "/usr/bin/ssh -o LogLevel=FATAL -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null ccadmin\@$_ hostname";
	my $out = `$cmd 2>&1`;
	chomp $out;
	if ($out !~ /\d\d$/) {
		$failed .= "  $master  ->  $_\n$out\n";
	}
	print "$master -> $_ = $out\n" if $debug;
}

if (!$failed) {
	foreach (@corp) {
		my $corp = $_;
		foreach(@qa) {
			my $qa = $_;
			my $cmd = "/usr/bin/ssh -o LogLevel=FATAL -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null ccadmin\@$corp \"/usr/bin/ssh -o LogLevel=FATAL -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null ccadmin\@$qa hostname\"";
			my $out = `$cmd 2>&1`;
			chomp $out;
			if ($out !~ /\d\d$/) {
				$failed .= "  $corp  ->  $qa\n$out\n";
			}
			print "$corp -> $qa = $out\n" if $debug;
		}
	}
}

if ($failed) {
	print localtime() . "\n\nSSH failures detected\n$failed\n";
}

# foreach(@corp) {
	# my $corp = $_;
	# my $cmd = "/usr/bin/ssh -o LogLevel=FATAL -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null ccadmin\@$corp cat ~/.ssh/id_rsa.pub";
	# my $out = system("$cmd 2>&1");
# }
