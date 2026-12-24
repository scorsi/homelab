#!/usr/bin/env perl
use strict;
use warnings;

# Supply a real, stable PID and start time for tracing the whole wait sequence.
# A zombie has a readable pidfd and still has /proc/PID/stat until we reap it.
# No stale-directory acquisition is tested using this synthetic record.
my ($record, @command) = @ARGV;
@command or die "usage: wait-subject.pl RECORD COMMAND ...\n";
my $pid = fork // die "fork wait subject: $!\n";
exit 0 unless $pid;

my @stat;
for (1 .. 200) {
    open my $stat, '<', "/proc/$pid/stat" or die "stat $pid: $!\n";
    if ((<$stat> // '') =~ /^\d+ \(.*\) (Z .*)$/) {
        @stat = split / /, $1;
        last;
    }
    select undef, undef, undef, .01;
}
@stat or die "wait subject did not terminate\n";
open my $boot, '<', '/proc/sys/kernel/random/boot_id' or die "boot id: $!\n";
open my $out, '>', $record or die "$record: $!\n";
print {$out} "test-supervision 1\nboot ", scalar(<$boot>), "holder $$\nsupervisor $pid $stat[19]\n";
for my $namespace (qw(pid user ipc)) {
    my $link = readlink "/proc/self/ns/$namespace";
    defined $link && $link =~ /\A\Q$namespace\E:\[([0-9]+)\]\z/ or die "namespace $namespace\n";
    print {$out} "$namespace-namespace $1\n";
}
close $out or die "$record: $!\n";
my $status = system @command;
waitpid($pid, 0) == $pid or die "reap wait subject: $!\n";
$status == 0 or die "traced wait returned $status\n";
