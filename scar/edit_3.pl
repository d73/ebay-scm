#ok 2/24
use strict;
use LWP::Simple;
use HTML::Entities;
use JSON;
use CGI "param";
use CGI ':cgi-lib';

my $php		= 'c:/php/php.exe';
my $rootdir	= 'c:/inetpub/wwwroot/scar';
require "$rootdir/include.pl";
print "X-FRAME-OPTIONS: DENY\nContent-type: text/html\n\n";


my $user = getLogin();
if (!isScarAdmin($user)) {
	print "ERROR: only for SCM team";
	exit;
}

if ($ENV{'HTTP_REFERER'} !~ /^http.*:\/\/scar\S*\/scar\/edit_2.pl/) {
	print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/edit.pl\">";
	exit 0;
}

open(DATA, "< $rootdir/data/data.txt");
my $file; { local $/; $file = <DATA>; }
close DATA;
my %data = %{decode_json($file)};
my %systems = %{$data{'systems'}};

my $r = param('r');
my $o = param('o');
$r = $o if !$r;
if ($r !~ /^[\w\.\-\_]+$/ || $o !~ /^[\w\.\-\_]+$/) {
	print "ERROR: Invalid params for r and o";
	exit;
}


my $msg;
my @systems = param('s');
my @approvers = param('a');
if (@systems && @approvers) {
	my $all = join(',', @approvers);
	foreach(@approvers) {
		next if !$_;
		my $a = $_;
		next if $a !~ /^[\w\.\-\_]+$/;
		foreach(@systems) {
			next if !$_;
			my $s = $_;
			if ($systems{$s}) {
				my $g = `$php -f $rootdir/index.php op=new_request approver=$a system=$s requester=$r owner=$o all=$all json=0`;
				if ($g) {
					$msg .= "$g|";
				} else {
					$msg .= "Sent new request for $s to $a|";
				}
			}
		}
	}
}

my %params = Vars;
foreach (reverse sort keys %params) {
	my $key = $_;
	my $val = $params{$key};
	if ($key =~ /state_(\d+)/) {
		my $id = $1;
		if ($val eq 'delete') {
			`$php -f $rootdir/index.php op=delete_request id=$id actor=SCM.$user`;
			$msg .= "Deleted request id $id|";
		}
		if ($val eq 'approve') {
			my $status = "Approved by $user at " . localtime();
			`$php -f $rootdir/index.php op=approve_request id=$id status="$status" source=edit_3 actor=SCM.$user`;
			$msg .= "Approved request id $id|";
		}
	}
}
# print "o=$o m=$msg";
$o = encode_entities($o);
$msg = encode_entities($msg);
print "<meta http-equiv=\"refresh\" content=\"0; url=/scar/edit_2.pl?o=$o&m=$msg\">";
exit 0;

