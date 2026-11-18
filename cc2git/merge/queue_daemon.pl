use strict;
use URI::Escape;
use Storable qw (freeze thaw);
use Data::Dumper;
use Getopt::Long;

my $perl		= $^X;
my $tempdir		= '/var/tmp';
my $fork_pl		= '/ebay/html/include/fork.pl';
my $merge_pl	= '/ebay/html/cc2git/merge/automerge_2.pl';
my $logdir		= '/ebay/html/cc2git/logs/merge';
my $log			= "$logdir/_automerge.log";
my $sleepTime	= 60;  # how many sec to wait between iterations
my $i			= 0;
my $queueFile;
my $debug;

GetOptions(
	"qfile=s"	=> \$queueFile,
	"sleep=s"	=> \$sleepTime,
	"debug"		=> \$debug,
);


if (!$queueFile || !-r $queueFile) {
	print "ERROR: 'qfile' is a required param, and must be a readable file\n";
	exit 1;
}

my @qArray = readQueueFile();
open(LOG, ">> $log");
print LOG localtime() . " - Started queue daemon, pid $$, queue file = $queueFile\n";
close LOG;

while (1) {
	sleep $sleepTime;
	@qArray = readQueueFile();

	$i++;
	dprint("Iteration $i");
	dprint("Current state of qArray: " . Dumper(\@qArray));
	
	# pick a merge target
	my %targetHash = ();
	my $arrayIsEmpty = 1;
	foreach(@qArray) {
		if (%{$_}) {
			$arrayIsEmpty = 0;
			
			# pick the first target and test it...
			%targetHash = %{$_} if %{$_};
			
			# check if we can get a mutex for this target
			# skip if this target cannot be merged
			if (setMutex($targetHash{'target'})) {
				dprint("OK, set mutex for target: " . $targetHash{'target'});
				
				# once we get a mutex, we can consider the queue to be processed
				# so we delete the queue file now
				unlink $queueFile;
				last;
			} else {
				dprint("Skipping because unable to set mutex for target branch " . $targetHash{'target'});
				%targetHash = ();
				next;
			}
		}
	}

	if ($arrayIsEmpty) {
		dprint("Queue is empty. Nothing to process.");
		last;
	}

	if (%targetHash) {
		dprint("OK, selected target: " . $targetHash{'target'});
	} else {
		dprint("All possible targets are busy... Waiting to try again");
		next;
	}
	
	# find similar target sets
	open(LOG, ">> $log");
	print LOG localtime() . " - array state: " . Dumper(\@qArray);
	close LOG;
	foreach(@qArray) {
		my %temp = %{$_};
		next if !%temp;
		
		if (freeze(\%temp) eq freeze(\%targetHash)) {
			# print "Identical\n";
			%{$_} = (); # remove current array element
			next;
		}
		
		# merge 'similar' entries
		if (($temp{'target'} eq $targetHash{'target'}) && ($temp{'source'} eq $targetHash{'source'})){
			$targetHash{'preview'}	 = $targetHash{'preview'} || $temp{'preview'};
			$targetHash{'debug'} 	 = $targetHash{'debug'}   || $temp{'debug'};
			$targetHash{'notify'}	 = "," . $temp{'notify'} if $temp{'notify'};
			$targetHash{'user'}		.= "," . $temp{'user'}   if $temp{'user'};
			$targetHash{'vobs'}		.= "," . $temp{'vobs'}   if $temp{'vobs'};
			%{$_} = (); # remove current array element
			next;
		}
	}

	# uniq any values in user, notify and vobs
	$targetHash{'notify'}	= join(',',uniq(split(/,/, $targetHash{'notify'})));
	$targetHash{'user'}		= join(',',uniq(split(/,/, $targetHash{'user'})));
	$targetHash{'vobs'}		= join(',',uniq(split(/,/, $targetHash{'vobs'})));

	# this is the final product that will be executed
	dprint("Final merge target: " . Dumper(\%targetHash));
	
	open(LOG, ">> $log");
	print LOG localtime() . " - processing: " . Dumper(\%targetHash);
	close LOG;


	# fork and execute it
	my $c = "$perl $merge_pl -source $targetHash{'source'} -target $targetHash{'target'} -user $targetHash{'user'} ";
	$c .= "-notify " . $targetHash{'notify'} if $targetHash{'notify'};
	$c .= "-vobs " . $targetHash{'vobs'} . " " if $targetHash{'vobs'};
	$c .= "-debug " if $debug;
	$c .= "-readonly " if $targetHash{'preview'};
	my $fork_cmd = "$perl $fork_pl -log $log -cmd \"$c\"";

	my $pid = fork();
	if ($pid) {
		# parent
		# parent keeps running until the queue is empty
	} else {
		# child forks process then terminates
		dprint("Forking $fork_cmd");
		system("$fork_cmd");
		exit;
	}
}

dprint("Exiting");
open(LOG, ">> $log");
print LOG localtime() . " - Exit queue daemon, pid $$";
close LOG;
exit 0;




sub readQueueFile {
	my @ret;
	dprint("Reading $queueFile");
	open(QQ, "< $queueFile");
	while(<QQ>) {
		chomp;
		if ($_) {
			my %optHash = %{thaw(uri_unescape($_))};
			push (@ret, \%optHash);
		} else {
			push (@ret, ());
		}
	}
	close QQ;
	return @ret;
}

sub uniq {
	my %seen;
	my @uniq = grep { ! $seen{$_}++ } @_;
	return @uniq;
}

sub setMutex {
	my ($branch) = @_;
	my $ret;
	my $mutex = "$tempdir/automerge.$branch.mutex";
	if (-f $mutex) {
		print "=> 0\n" if $debug;
		$ret = 0;
	} else {
		print "=> 1\n" if $debug;
		open (MUTEX, "> $mutex");
		print MUTEX time();
		close MUTEX;
		$ret = 1;
	}
	dprint("Set mutex $mutex => $ret");
	return $ret;
}


sub dprint {
	return if !$debug;
	my ($s) = @_;
	chomp $s;
	print "$s [debug]\n";
	
}