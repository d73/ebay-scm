# ok 2/23

use strict;
use JSON;
use LWP::Simple;
use CGI "param";
use HTML::Entities;

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

open(DATA, "< $rootdir/data/data.txt");
my $file; { local $/; $file = <DATA>; }
close DATA;

my %data = %{decode_json($file)};
my %systems = %{$data{'systems'}};

my $user = getLogin();

my $currentUser = $user;
if (isScarAdmin($user) && param('u')) {
	$currentUser = param('u');
}

my $phpout = `$php -f $rootdir/index.php op=get_user_requests requester=$currentUser`;
my %json = %{decode_json($phpout)};

my @temp = @{$json{'data'}};

header("Existing Requests / $currentUser");

my $message = param('message');
if ($message) {
	print "<font color=red>\n";
	foreach(split(/\|/, $message)) {
		chomp;
		print "<li>" . encode_entities($_) . "</li>\n" if $_;
	}
	print "</font><br><br>\n";
}


if (@temp) {
	print "Need additional access types? <a href=request.pl>Click here</a><br>";

	my $s = $_;
	my $found = 0;
	my $out = "<br>\n";
	$out .= "<font size=+2><b>" . $systems{$s} . "</b></font>\n";
	$out .= "<table border=0 cellpadding=10 cellspacing=0>\n";
	$out .= "<tr><th>Username</th><th>System</th><th>Approver</th><th>Status</th></tr>\n";
	foreach(sort appr_sort @temp) {
		my %temp = %{$_};
		$found = 1;
		my $reqid = '#' . $temp{'id'};
		my $circle = 'circle_yellow';
		my $imgTitle = 'Waiting for approval';
		my $line1 = $temp{'status'};
		my $line2;
		
		if ($temp{'status'} =~ /denied/i
		||  $temp{'status'} =~ /error/i
		||  $temp{'status'} =~ /removed/i ) {
			$circle = 'circle_red';
			$imgTitle = 'Request denied';
		} 
		
		if ($temp{'status'} =~ /account locked/i) {
			$circle = 'circle_red';
			$imgTitle = 'Account locked';
			my $lockouts = get_lockout_count($temp{'requester'});
			$line2 .="&nbsp;&nbsp;&nbsp;&nbsp;  You have been locked out $lockouts times. <a href=unlock.pl?"
			. "&owner="	. $temp{'owner'}
			. "&requester="	. $temp{'requester'}
			. "&system="	. $temp{'system'} . ">Click here to unlock your account</a>";
		}
		
		if ($temp{'status'} =~ /added at/i
		||  $temp{'status'} =~ /added to/i
		||  $temp{'status'} =~ /account created/i
		||  $temp{'status'} =~ /already exists/i
		||  $temp{'status'} =~ /already a member of/i
		||  $temp{'status'} =~ /approved/i ) {
			$circle = 'circle_green';
			$imgTitle = 'Request approved';
		}

		
		if ($circle eq 'circle_yellow') {
			$line2 .=" <a href=resend.pl?approver=" . $temp{'approver'}
			. "&requester="	. $temp{'requester'}
			. "&owner="	. $temp{'owner'}
			. "&system="	. $temp{'system'} . ">
			<img height=20 src=images/resend.png title='resend request'></a> Click icon to resend the request to your manager";
		}

		$out .= "<tr valign=top class='nowrap' title='request $reqid'>
		<td>" . $temp{'requester'} . "</td>
		<td>" . $systems{$temp{'system'}} . "</td>
		<td>" . $temp{'approver'} . "</td>
		<td><img height=18 title='$imgTitle' src=images/$circle.png> $line1";
		$out .= "<br>$line2" if $line2;
		$out .= "</td></tr>\n";
	}
	$out .= "</table>\n";
	print $out if $found;
} else {
	print "No access requests found<br>\n";
	print "Request access <a href=request.pl>here</a><br>";
}

	my $cmd = "$php -f $rootdir/index.php op=has_signed_github_tos requester=$user json=0";
	my $out = `$cmd`;
	if ($out) {
		print "<br>(testing) GitHub TOS signed on " . localtime($out) . "\n";
	}


print "<br><br>Manager didn't get your request? You can either:<br>";
print "<li>Click the <img height=20 src=images/resend.png valign=middle> icon to resend the request to your manager, OR";
print "<li>Ask your manager to login to http://scar to view and approve your request";

footer();
exit 0;

sub appr_sort {
	my %a = %{$a};
	my %b = %{$b};
	return 0
		|| $a{'requester'}	cmp $b{'requester'}
		|| $a{'system'}		cmp $b{'system'}
		|| $a{'approver'}	cmp $b{'approver'}
		|| $a{'status'}		cmp $b{'status'}
		;
}

sub get_lockout_count {
	my ($x) = @_;
	my $count = 0;
	my $logfile = "$rootdir/logs/$x.txt";
	open(LOGFILE, "< $logfile");
	while(<LOGFILE>) {
		$count++ if /no 2FA/i;
	}
	close LOGFILE;
	return $count;
}