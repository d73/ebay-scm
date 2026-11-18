use POSIX;

sub convertTimeParam() {
	my ($t) = @_;
	my $ret = 0;
	$t = uc($t);
	if ($t) {
		$ret = $t;
		
		# code from http://www.perlmonks.org/?node_id=95456
		my ($sec, $min, $hour, $day, $mon, $year);
		my %mon2num = qw( jan 1  feb 2  mar 3  apr 4  may 5  jun 6 jul 7  aug 8  sep 9  oct 10 nov 11 dec 12);
		
		if ($t eq "NOW") {
			$ret = 0;
		} elsif ($t eq "TODAY") {
			$ret = strftime('%Y%m%d.000000',localtime(time()));
		} elsif ($t eq "YESTERDAY") {
			$t = time() - 86400;
			$ret = strftime('%Y%m%d.000000',localtime($t));
		} elsif ($t =~ /\d{10}/) { # epoch time eg 1337214447
			$ret = strftime('%Y%m%d.%H%M%S',localtime($t));
		} elsif ($t =~ /^\-\s*(\d+)\s*(\w+)/) {	# relative time eg -1 days, -2 weeks etc
			my ($number, $timespan) = ($1, $2);
			if ($timespan =~ /MIN/) {
				$timespan = 60;
				$t = time() - ($number * $timespan);
				$ret = strftime('%Y%m%d.%H%M%S',localtime($t));
			} elsif ($timespan =~ /HOUR/ || $timespan =~ /HR/) {
				$timespan = 3600;
				$t = time() - ($number * $timespan);
				$ret = strftime('%Y%m%d.%H%M%S',localtime($t));
			} elsif ($timespan =~ /DAY/) {
				$timespan = 86400;
				$t = time() - ($number * $timespan);
				$ret = strftime('%Y%m%d.000000',localtime($t));
			} elsif ($timespan =~ /WEEK/ || $timespan =~ /WK/) {
				$timespan = 604800;
				$t = time() - ($number * $timespan);
				$ret = strftime('%Y%m%d.000000',localtime($t));
			} elsif ($timespan =~ /MON/ || $timespan =~ /MTH/ || $timespan =~ /MON/) {
				$timespan = 2592000;
				$t = time() - ($number * $timespan);
				$ret = strftime('%Y%m%d.000000',localtime($t));
			} else {
				# error!?
				$ret = -1;
			}
		} elsif ($t =~ /(\d+)\-(\w+)\-(\d+)\.(\d+)\:(\d+):(\d+)/) {	# date+time stamp eg 26-June-11.09:57:59
			$day = sprintf("%02d", $1);
			$mon = sprintf("%02d", $mon2num{lc substr($2, 0, 3)});
			$year = $3;
			$year += 2000 if $year<100;
			$hour = sprintf("%02d", $4);
			$min = sprintf("%02d", $5);
			$sec = sprintf("%02d", $6);
			$ret = "$year$mon$day.$hour$min$sec";
		} elsif ($t =~ /(\d+)\-(\w+)\-(\d+)\.(\d+)\:(\d+)/) { # date+time stamp without seconds eg 26-June-11.09:57
			$day = sprintf("%02d", $1);
			$mon = sprintf("%02d", $mon2num{lc substr($2, 0, 3)});
			$year = $3;
			$year += 2000 if $year<100;
			$hour = sprintf("%02d", $4);
			$min = sprintf("%02d", $5);
			$sec = "00";
			$ret = "$year$mon$day.$hour$min$sec";
		} elsif ($t =~ /(\d+)\-(\w+)\-(\d+)/) {	# date eg 26-June-11
			$day = sprintf("%02d", $1);
			$mon = sprintf("%02d", $mon2num{lc substr($2, 0, 3)});
			$year = $3;
			$year += 2000 if $year<100;
			$hour = "00";
			$min = "00";
			$sec = "00";
			$ret = "$year$mon$day.$hour$min$sec";
		} elsif ($t =~ /(\d{8})\.(\d{6})/) { # numeric date+timestamp 20110626.095759
			# no-op
			$ret = $t;
		} elsif ($t =~ /(\d+).(\d+).(\d+)/) { # numeric date eg 26-06-11 or 26-06-2011
			$day = sprintf("%02d", $2);
			$mon = sprintf("%02d", $1);
			$year = $3;
			$year += 2000 if $year<100;
			$hour = "00";
			$min = "00";
			$sec = "00";
			$ret = "$year$mon$day.$hour$min$sec";
		} else {
			$ret = -1;
		}
	}
	if ($ret >= 0) {
		return $ret;
	} else {
		print "ERROR: Unknown format for time string '$t'";
		exit 1;
	}
}

1;