use strict;
use warnings;
use Fcntl qw(F_GETFL F_SETFL O_NONBLOCK);

my ($phase, $case, $key, @engine) = @ARGV;
die "expected before or report" unless $phase eq 'before' || $phase eq 'report';
pipe(my $reader, my $writer) or die "pipe: $!";
my $flags = fcntl($writer, F_GETFL, 0) // die "get pipe flags: $!";
fcntl($writer, F_SETFL, $flags | O_NONBLOCK) // die "make pipe nonblocking: $!";
my $filled = 0;
for my $chunk ('x' x 4096, 'x') {
    while (defined(my $n = syswrite($writer, $chunk))) { $filled += $n; }
    die "fill pipe: $!" unless $!{EAGAIN};
}
fcntl($writer, F_SETFL, $flags) // die "make pipe blocking: $!";

my $pid = fork() // die "fork: $!";
if ($pid == 0) {
    close $reader;
    open STDOUT, '>&', $writer or die "redirect stdout: $!";
    close $writer;
    open STDERR, '>', "$case/b1.err" or die "redirect stderr: $!";
    exec @engine or die "exec engine: $!";
}
close $writer;
local $SIG{ALRM} = sub {
    kill 'KILL', $pid;
    waitpid($pid, 0);
    die "timed out waiting for $phase barrier or report";
};
alarm 45;

sub wait_until {
    my ($ready) = @_;
    until ($ready->()) { select(undef, undef, undef, 0.02); }
}

sub write_file {
    my ($mode, $file, $data) = @_;
    open my $out, $mode, $file or die "$file: $!";
    print {$out} $data or die "$file: $!";
    close $out or die "$file: $!";
}

wait_until(sub { -e "$case/ready" });
if ($phase eq 'report') {
    write_file('>', "$case/release", '');
    # Linux x86_64: wait for the engine itself to be blocked in write(1, ...).
    wait_until(sub {
        open my $f, '<', "/proc/$pid/syscall" or die "read engine syscall: $!";
        my $syscall = <$f>;
        return defined($syscall) && $syscall =~ /^1 0x1 /;
    });
}
my $entry = "$case/index/entries/" . substr($key, 0, 2) . "/$key";
write_file('>', "$case/before-edit", -f $entry ? "committed\n" : "absent\n");
write_file('>>', "$case/ws/foundation/chain/other.rs", "\n// edited with stdout full\n");
write_file('>', "$case/release", '') if $phase eq 'before';

open my $out, '>', "$case/b1.out" or die "open report: $!";
while (1) {
    my $n = sysread($reader, my $data, 4096) // die "drain pipe: $!";
    last unless $n;
    my $skip = $filled < $n ? $filled : $n;
    $filled -= $skip;
    print {$out} substr($data, $skip) or die "save report: $!";
}
close $out or die "close report: $!";
waitpid($pid, 0) == $pid or die "wait for engine: $!";
alarm 0;
die "engine killed by signal " . ($? & 127) if $? & 127;
write_file('>', "$case/b1.status", ($? >> 8) . "\n");
