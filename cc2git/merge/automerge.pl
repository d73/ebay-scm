#!/usr/bin/perl

use strict;
use CGI 'param';
use Storable qw (freeze);
use URI::Escape;
print "Content-type: text/plain\n\n";

my $perl		= $^X;
my $tempdir		= '/var/tmp';
my $fork_pl		= '/ebay/html/include/fork.pl';
my $queue_pl	= '/ebay/html/cc2git/merge/queue_daemon.pl';
my $merge_pl	= '/ebay/html/cc2git/merge/automerge_2.pl';
my $log			= '/ebay/html/cc2git/logs/merge/_automerge.log';

my $sourceBranch	= param("source");
my $targetBranch	= param("target");
my $debug	= param("debug");
my $vobs	= param("vobs");
my $comment	= param("comment");
my $user	= param("user");
my $preview	= param("preview");
my $notify	= param("notify");
my %optHash = (
	"source"	=> $sourceBranch,
	"target"	=> $targetBranch,
	"vobs"		=> $vobs,
	"comment"	=> $comment,
	"user"		=> $user,
	"notify"	=> $notify,
	"preview"	=> $preview,
	"debug"		=> $debug,
);

if (!$sourceBranch || !$targetBranch || !$user) {
	print "ERROR: 'source' 'target' and 'user' are required params\n";
	exit 1;
}

my $merge_cmd = "$perl $merge_pl -source $sourceBranch -target $targetBranch -user $user ";
$merge_cmd .= "-notify $notify " if $notify;
$merge_cmd .= "-vobs $vobs " if $vobs;
$merge_cmd .= "-debug " if $debug;
$merge_cmd .= "-readonly " if $preview;
$merge_cmd .= "-comment $comment" if $comment;

my $queueFile	= "$tempdir/queue.$sourceBranch.$targetBranch";
my $queue_cmd = "$perl $queue_pl -qfile $queueFile";


my $fork_cmd;
open LOG, ">> $log";
# is there a merge currently going on for the target branch?
if (setMutex($targetBranch)) {
	# fork child process to do the real work
	$fork_cmd = "$perl $fork_pl -log $log -cmd \"$merge_cmd\"";
	print LOG localtime() . " - Forking merge: $fork_cmd\n";
} else {
	# queue up this request and start the queue daemon
	enqueue();
	$fork_cmd = "$perl $fork_pl -log $log -cmd \"$queue_cmd\"";
	print LOG localtime() . " - Forking queue daemon: $fork_cmd\n";
}
close LOG;


my $pid = fork();
if ($pid) {
	# parent
} else {
	system("$fork_cmd");
}
exit;
# the end



sub setMutex {
	my ($branch) = @_;
	my $mutex = "$tempdir/automerge.$branch.mutex";
		print "Set mutex $mutex\n" if $debug;
	if (-f $mutex) {
		print "=> 0\n" if $debug;
		return 0;
	} else {
		print "=> 1\n" if $debug;
		open (MUTEX, "> $mutex");
		print MUTEX time();
		close MUTEX;
		return 1;
	}
}


sub enqueue {
	# write to the queue file, then fork a queue daemon
	my $frozen = uri_escape(freeze(\%optHash));
	print "Writing to $queueFile => $frozen\n" if $debug;
	open(QQ, ">> $queueFile");
	print QQ "$frozen\n";
	close QQ;
}
