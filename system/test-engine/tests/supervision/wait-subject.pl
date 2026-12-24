#!/usr/bin/env perl
use strict;
use warnings;
use POSIX qw(WIFSTOPPED WNOHANG WUNTRACED);

# Supply a real, stable PID and start time for tracing the whole wait sequence.
# A zombie has a readable pidfd and still has /proc/PID/stat until we reap it.
# Live mode deliberately forges a record for our own child. It must still be
# alive when the fixture command returns, even if the command reports an error.
my $live = @ARGV && $ARGV[0] eq '--live';
shift @ARGV if $live;
my $expected = $live ? shift @ARGV : 0;
my ($record, @command) = @ARGV;
@command && defined($expected) && $expected =~ /\A[01]\z/
    or die "usage: wait-subject.pl [--live STATUS] RECORD COMMAND ...\n";
pipe(my $release, my $gate) or die "wait subject gate: $!\n";
my $pid = fork // die "fork wait subject: $!\n";
if (!$pid) {
    close $gate;
    if ($live) {
        my $received = sysread($release, my $byte, 1);
        defined $received && $received == 0 or die "invalid wait subject gate\n";
    }
    exit 0;
}
close $release;

my @stat;
for (1 .. 200) {
    open my $stat, '<', "/proc/$pid/stat" or die "stat $pid: $!\n";
    my $state = $live ? qr/[^ZX]/ : qr/Z/;
    if ((<$stat> // '') =~ /^\d+ \(.*\) ($state .*)$/) {
        @stat = split / /, $1;
        last;
    }
    select undef, undef, undef, .01;
}
@stat or die "wait subject did not reach its fixture state\n";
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
if ($live) {
    my $changed = waitpid($pid, WNOHANG | WUNTRACED);
    if ($changed != 0) {
        if ($changed == $pid && WIFSTOPPED($?)) {
            kill 'KILL', $pid or die "end stopped wait subject: $!\n";
            waitpid($pid, 0) == $pid or die "reap stopped wait subject: $!\n";
        }
        die "live wait subject did not survive the fixture unimpeded\n";
    }
}
close $gate or die "close wait subject gate: $!\n";
waitpid($pid, 0) == $pid or die "reap wait subject: $!\n";
$? == 0 or die "wait subject did not exit normally\n";
$status == ($expected << 8) or die "wait fixture command returned $status\n";
