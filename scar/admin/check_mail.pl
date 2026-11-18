use strict;
use Mail::IMAPClient;
use IO::Socket::SSL;
use Encode qw/encode decode/;

my $mailUsername= 'scar-admin';
my $hostname	= 'galaxy.corp.ebay.com';
my $curl	= 'C:/Git/mingw64/bin/curl.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
my $php		= 'c:/php/php.exe';
my $emails	= "$rootdir/email_archives";
require "$rootdir/include.pl";
my $ghToken	= getToken();

my $mailPassword= get_password($mailUsername);
if (!$mailPassword) {
	print "ERROR: unable to get password for $mailUsername\n";
	exit 1;
}
my $imap = Mail::IMAPClient->new(
	Server   => $hostname,
	User     => $mailUsername,
	Password => $mailPassword,
	Ssl      => [SSL_verify_mode => SSL_VERIFY_NONE],
	Ignoresizeerrors => 1,
);
if (!$imap) {
	print "IMAP 'connect' error $@";
	exit;
}

$imap->select('INBOX') or die "IMAP 'select' error " . $imap->LastError;
my $time = time();
my $i = 0;
foreach($imap->messages) {
	my $msgid = $_;
	
	my $from = $imap->get_header($msgid, 'From') or die "Could not read from: $@\n";
	chomp $from;

	my $subject = $imap->subject($msgid) or die "Could not read subject: $@\n";
	chomp $subject;
	if ($subject =~ /^\=\?utf\-8\?/) {
		$subject = decode('MIME-Header', $subject);
	}
	# print "$from ==> $subject\n";
	if ($subject =~ /SCAR (\S+) (\S{40})/) {
		$i++;
		my $out;
		my $cmd;
		my $op = $1;
		my $sha1 = $2;
		# print "Op = $1 ID = $sha1\n";
		if ($op =~ /approve/) {
			$cmd = "$php -f $rootdir/index.php op=approve_request sha1=$sha1 source=email actor=email";
		}
		if ($op =~ /deny/) {
			$cmd = "$php -f $rootdir/index.php op=deny_request sha1=$sha1 source=email actor=email";
		}
		$out = `$cmd`;
		# print "CMD = $cmd\n$out\n";
		
		mkdir($emails);
		$imap->message_to_file("$emails/$sha1.txt", $msgid);
	}
	$imap->delete_message($msgid);
}
$imap->close;
$imap->logout;
exit;



sub get_password {
	my ($u) = @_;
	my $url = "https://github.corp.ebay.com/api/v3/repos/SCM/TeamInfo/contents/passwords/$u";
	my $cmd = "$curl -s -L -H \"Authorization: token $ghToken\" -H \"Accept: application/vnd.github.v3.raw\" $url";
	my $ret = `$cmd`;
	chomp $ret;
	if ($ret =~ /Not Found/s) {
		return 0;
	} else {
		# print "P= $ret\n";
		return $ret;
	}
}

sub log_message {
	
}