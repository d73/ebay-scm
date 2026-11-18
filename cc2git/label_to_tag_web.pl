#!/usr/bin/perl

# usage /usr/bin/perl /ebay/html/cc2git/label_to_tag.pl -label 19-August-13.15:47:52 -train 839 [-vob v3bes] [-clean] [-debug]

print "Content-type: text/html\n\n";
use strict;
use CGI 'param';
require "../include/include.pl";

my $user = param('user');
if (!$user) {
	$user = getLogin();
	doLogin() if (!$user);
}

my $perl	= $^X;
my $fork_pl	= '/ebay/html/include/fork.pl';
my $label_pl	= '/ebay/html/cc2git/label_to_tag.pl';

my $email	= param('email') ? param('email') : $user;
my $vob		= param('vob');
my $label	= param('label');
my $clean	= param('clean');
my $submit	= param('submit');

if ($label =~ /\-/) {
	print "Tagging of timestamps temporarily disabled for today - dlau 5/18 11.30pm\n";
	exit;
}

if ($label && $email && $submit) {
	my $c = "$perl $label_pl -label $label -email $email";
	$c .= " -vob $vob" if $vob;
	$c .= " -clean" if $clean;

	print localtime() . " - Started importing label $label<br>\n";
	print "CMD = $c<br><br>\n";
	print "You may close this window.<br>\n";
	print "An email will be sent to $email\@ebay.com after the labelling script completes.<br>\n" if $email;

	my $pid = fork();
	if ($pid) {
		# parent
		print "<hr>";
		exit 0;
	} else {
		my $f = "$perl $fork_pl -cmd \"$c\"";
		system("$f");
		exit 0;
	}
	exit 0;
}

print "<form action=label_to_tag_web.pl method=get>
<table border=0>
<tr>
	<td>Label Name</td>
	<td><input type=text size=20 name=label value=\"$label\"></td>
	<td>eg E777_DEV_BASE</td>
</tr>
<tr>
	<td>Notify List</td>
	<td><input type=text size=20 name=email value=\"$email\"></td>
	<td>eg dlau,jsmith</td>
</tr>
<tr>
	<td>VOBs</td>
	<td><input type=text size=20 name=vob value=\"$vob\"></td>
	<td>eg v3jars,v3core</td>
</tr>
<tr>
	<td>Other Options</td>
	<td colspan=2>
		<input type=checkbox name=clean>erase and recreate cache (expensive)
	</td>
</tr>
<tr>
	<td>&nbsp;</td>
	<td><br><input type=submit name=submit value=\"CREATE!\"></td>
	<td>&nbsp;</td>
</tr>
</table>
</form>\n";