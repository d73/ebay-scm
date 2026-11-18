# ok 2/23

use strict;
use JSON;
# use LWP::Simple;
use CGI "param";
# use HTML::Entities;
use Time::Piece;

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";

# how long are tokens valid for users/service accounts
my %timeout;
$timeout{'user'} = 90;
$timeout{'service'} = 365;

my $user = getLogin();
my $currentUser = $user;
if (isScarAdmin($user) && param('u')) {
	$currentUser = param('u');
}

my $phpout = `$php -f $rootdir/index.php op=get_oauth_accesses user=$currentUser`;
my %json = %{decode_json($phpout)};
my @temp;
if ($json{'data'}) {
	@temp = @{$json{'data'}};
};

my $timeout;
if ($currentUser =~ /githubbot/i) {
	$timeout = $timeout{'service'};
} else {
	$timeout = $timeout{'user'};
}

header("Personal OAuth Tokens / $currentUser");

if (@temp) {
	my $s = $_;
	my $found = 0;
	my $out = "<br>\n";
	# $out .= "<font size=+2><b>" . $systems{$s} . "</b></font>\n";
	$out .= "<table border=0 cellpadding=10 cellspacing=0>\n";
	# $out .= "<tr valign=top><th>Token</th><th>Hostname</th><th>Created</th><th>Accessed</th><th>Age</th><th>Description</th></tr>\n";
	$out .= "<tr valign=top><th>Token<br>Last 8</th><th>Modified</th><th>Accessed</th><th>Age</th><th>Description</th></tr>\n";
	foreach(sort appr_sort @temp) {
		my %temp = %{$_};
		$temp{'updated_at'} =~ s/\s.*//;
		$temp{'accessed_at'} =~ s/\s.*//;
		my $t = Time::Piece->strptime($temp{'updated_at'}, "%Y-%m-%d");
		$t = $t->epoch;
		my $age = int((time() - $t) / 86400);
		my $bad = $age>$timeout;
		
		$out .= "<tr valign=top class='nowrap' title='" . $temp{'token_last_eight'} . " \@ " . $temp{'hostname'} . "'>
		<td><a href=\"https://" . $temp{'hostname'} . "/settings/tokens/" . $temp{'id'} . "\" target=_new>" . $temp{'token_last_eight'} . "</a></td>
		<td>";
		if ($bad) {
			$found = 1;
			$out .= "<font color=red>" . $temp{'updated_at'} . "</font>";
		} else {
			$out .= $temp{'updated_at'};
		}
		 $out .= "</td>		
		<td>" . $temp{'accessed_at'} . "</td>
		<td>" . $age . "</td>
		<td>" . $temp{'description'} . "</td>
		</td></tr>\n";
	}
	$out .= "</table>\n";
	print $out;
	
	if ($found) {
		print "<h2>How to Update a Token</h2>
		<li> Click on the token that needs to be recreated
		<li> Click on the 'Regenerate Token' button
		<li> Update any applications you own that use the token with the new token value
		<br><br>
		<img src=images/regenerate_token.png border=1>
		";
	}
} else {
	print "No tokens found<br>\n";
}

footer();
exit 0;

sub appr_sort {
	my %a = %{$a};
	my %b = %{$b};
	return 0
		|| $a{'updated_at'}			cmp $b{'updated_at'}
		|| $a{'hostname'}			cmp $b{'hostname'}
		|| $a{'accessed_at'}		cmp $b{'accessed_at'}
		|| $a{'token_last_eight'}	cmp $b{'token_last_eight'}
		;
}
