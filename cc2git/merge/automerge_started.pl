#!/usr/bin/perl

use strict;
use CGI 'param', 'Vars';
print "Content-type: text/plain\n\n";

my $perl		= '/usr/bin/perl';
my $fork_pl	= '/pools03/html/include/fork.pl';
my $merge_pl	= '/pools03/html/cc2git/merge/automerge_2.pl';
my $logdir		= '/pools03/html/cc2git/logs/merge';
my $log			= "$logdir/_automerge.log";

my $sourceBranch	= param("source");
my $targetBranch	= param("target");
my $debug	= param("debug");
my $vobs	= param("vobs");
my $comment	= param("comment");
my $user	= param("user");
my $notify	= param("notify");

if (!$sourceBranch || !$targetBranch || !$user) {
	print "ERROR: 'source' 'target' and 'user' are required params\n";
	exit;
}

my $c = "$perl $merge_pl -source $sourceBranch -target $targetBranch -user $user ";
$c .= "-notify $notify " if $notify;
$c .= "-vobs $vobs " if $vobs;
$c .= "-debug " if $debug;
$c .= "-comment $comment" if $comment;

if ($debug) {
	print localtime() . " - Started branch merge from $sourceBranch to $targetBranch\n";
	print "CMD = $c\n\n";
	print "You may close this window.\n";
	print "An email will be sent after the merge script completes.\n" if ($notify || $user);
} else {
	print "OK";
}

# log this attempt
open LOG, ">> $log";
print LOG localtime() . " $c\n";
close LOG;

my $pid = fork();
if ($pid) {
	# parent
	exit;
} else {
	my $f = "$perl $fork_pl -log $log -cmd \"$c\"";
	system("$f");
	exit;
}