# ok 2/23

my $outage;
# set $outage to 0 to disable outage
# set to the outage message to enable outage, eg uncomment following line
# $outage = "March 13 2am PST -- SCAR is offline indefinitely due to problems connecting to the domain controller";


my $maxLoginAge	= 60 * 60 * 24 * 1;
my $salt	= 'i<3killerbunnies';
my $datadir	= 'c:/inetpub/wwwroot/scar/data';
my $tosdir	= 'c:/inetpub/wwwroot/tos';
my $curl	= 'c:/git/mingw64/bin/curl.exe';
my $git		= 'c:/git/cmd/git.exe';



# ===================================================================
#
# SCRIPT CONFIG
#

#
# END SCRIPT CONFIG
# ===================================================================


# ===================================================================
#
# LOGIN RELATED FUNCTIONS
#
# ===================================================================

sub getLogin() {
	use CGI::Cookie;
	use URI::Escape;
	use Digest::SHA qw(sha1_hex);
	my %allCookies = CGI::Cookie->fetch;
	my $cookie = $allCookies{'LdapCorpUsername'};
	if ($cookie) {
		my $cookieValue = $cookie->value;
		if ($cookieValue =~ /(\w{40})(\d{10})(\S+)/) {
			my $hash = $1;
			my $time = $2;
			my $user = $3;
			if (time() - $time <= $maxLoginAge) {
				my $value = generateCookieValue($user, $time, $salt);
				if ($value eq $hash) {
					# print "Returning $user";
					return lc($user);
				}
			}
		}
	}
	
	# if the cookie falls thru...
	my $hostname = $ENV{'HTTP_HOST'};
	if ($hostname !~ /es.ebay.com/) {
		$hostname .= ".es.ebay.com";
	}
	my $url = $ENV{'REQUEST_URI'} || $ENV{'SCRIPT_NAME'};
	if (!$ref) {
		$ref = $ENV{'SERVER_PROTOCOL'} =~ /https/ ? 'https://' : 'http://';
	}
	$ref .= $hostname . $url;
	
	my $query = $ENV{'QUERY_STRING'};
	$ref .= "?" . uri_escape($query) if $query;

	print "<META HTTP-EQUIV=\"Refresh\" CONTENT=\"0;url=/scar/login.pl?ref=$ref\">";
	exit;
}


sub generateCookieValue() {
	my ($u, $t, $s) = @_;
	$u =~ s/\W//g;
	$u = lc($u);
	my $ret = Digest::SHA->sha1_hex($u . $t . $s);
	return $ret;
}


# check if the user is part of the SCM group by checking the SCM list
sub isScarAdmin() {
	my %scarAdmins = (
		'dlau'	=> 1,
		'qcong' => 1,
		'hsure' => 1,
		'yiwu1' => 1,
		'hgautam' => 1,
		'pmrowczynski' => 1,
		'liweyao' => 1,
	);
	my ($username) = @_;
	return $scarAdmins{$username};
}

# ===================================================================
#
# DEBUG PRINTING RELATED FUNCTIONS
#
# ===================================================================

my $debug = 0;

sub setDebug() {
	$debug = shift;
}

# turn ON debugging
sub enableDebug() {
	$debug = 1;
}

# turn OFF debugging
sub disableDebug() {
	$debug = 0;
}

# show the entire environment
sub printEnv() {
	return if !$debug;
	print "<pre>";
	foreach (sort keys %ENV) {
		dprint("$_\t=\t" . $ENV{$_} . "\n");
	}
	print "</pre>";
}

# ===================================================================
#
# LOGGING RELATED FUNCTIONS
#
# ===================================================================

my $logfile;
my $html;

sub setLogfile() {
	$logfile = shift;
}

sub setHtmlOutput() {
	$html = shift();
}

# print a command
# execute the command
# print the return status of the command
sub dsystem() {
	my ($c) = @_;
	dprint("$c");
	my $r = system($c);
	dprint("=> $r");
	return $r;
}

# print a debug string
sub dprint() {
	return if !$debug;
	my ($s) = @_;
	chomp $s;
	print "DEBUG: $s\n";
}



# ===================================================================
#
# HEADER and FOOTER FUNCTIONS
#
# ===================================================================


sub header {
	# only allow HTTPS
	if ($ENV{'HTTPS'} ne 'on' && !$outage) {
		my $url = 'https://scar.es.ebay.com' . $ENV{'SCRIPT_NAME'};
		$url .= '?' . $ENV{'QUERY_STRING'} if $ENV{'QUERY_STRING'};
		print "<META http-equiv=\"refresh\" content=\"0;URL=$url\">";
		exit;
	}
	
	my ($title) = @_;
	$title = 'SCAR OUTAGE' if $outage;
	
	print "<head><title>$title</title>
<link rel=stylesheet type=text/css href=/scar/style.css>
</head><body>
<a href=https://scar.es.ebay.com/scar/index.pl><img class=logo width=100 src=/scar/images/scar.gif title='SCAR - Source Code Access Request' alt='SCAR!'><div class=version>SCAR / beta</div></a>
<br><br><br><center><table width=100% border=1 cellpadding=50><tr><td>
<font size=-1>SCAR - Source Code Access Request</font>";

	print "<h1>$title</h1>\n" if $title;
	print "<br>\n";

	if ($outage) {
		print "<h2>$outage</h2><br><br>Email <a href=mailto:support\@ebay.zendesk.com>support\@ebay.zendesk.com</a> if you need help urgently</h2>";
		exit;
	};


}


sub footer {
	print "<br><br><br><font size=-1>
<div style='white-space: nowrap;'>";

open(STATS, "< stats.txt" );
print while(<STATS>);
close STATS;

print "<hr>
Read the <a href='https://wiki.vip.corp.ebay.com/pages/viewpage.action?pageId=294201613'>wiki page</a> or contact us <a href=mailto:support\@ebay.zendesk.com>support\@ebay.zendesk.com</a> if you need help or would like to give us any feedback</div>
</font>
</td></tr></table>
<br><br><br>
</body></html>\n";
}


sub getTOS {
	my ($system) = @_;
	my $token  = getToken("github.corp.ebay.com");
	
	open(TOS, "$tosdir/ToS.md"); # xxx
	# open(TOS, "$tosdir/$system.md");
	local $/;
	my $content = <TOS>;
	close TOS;
	# print $content;
	
	$content =~ s/\\/\\\\/g;	# \ to \\
	$content =~ s/\n/\\n/g;		# newlines to \n
	$content =~ s/\"/\\\"/g;	# " to \"
	open(T, "> temp_md.txt");
	print T "{\"mode\": \"gfm\",\"context\": \"scm/scar\",\"text\": \"$content\"}";
	close T;
	
	my $c = "$curl -sk -X POST -H \"Authorization: token $token\" -d \"\@temp_md.txt\" https://github.corp.ebay.com/api/v3/markdown";
	my $html = `$c`;
	
	unlink("temp_md.txt");
	return $html;
}

sub getTOSCommit {
	my ($system) = @_;
	# my $f = "$tosdir/$system.tos";
	my $f = "$tosdir/ToS.MD"; # xxx
	chdir($tosdir);
	my $ret = `$git log -n 1 --pretty=format:%H -- $f`;
	return $ret;
}

sub getToken() {
	my ($s) = @_;
	open(TOKEN, "$datadir/$s.token");
	my $ret = <TOKEN>;
	chomp $ret;
	close TOKEN;
	return $ret;
}

# ===================================================================
#
# END OF INCLUDE.PL
#
# ===================================================================
return 1;