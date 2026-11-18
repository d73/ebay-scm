<?php
# send page header
# only output text since this is a json service, ie no html markup needed
header('Content-type: text/plain');

$perl	= '/usr/bin/perl';
$branch	= $_GET['branch'];
$label	= $_GET['label'];
$old	= $_GET['prevlabel'];
$cs		= $_GET['configspec'];

$cmd = "$perl ../cc_rebase.pl -branch $branch -base $label 2>&1 &";
print "CMD: $cmd\n";
passthru($cmd);
?>