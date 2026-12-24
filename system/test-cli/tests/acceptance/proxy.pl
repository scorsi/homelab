use strict;
use warnings;

# A test-only adapter around a real engine. Files beside its executable
# specify the one amendment to make after the engine has written its report.
sub read_bytes {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "$path: $!\n";
    local $/;
    my $value = <$in> // '';
    close $in or die "$path: $!\n";
    return $value;
}

for my $path ("$0.engine", "$0.trace") {
    next unless -f $path;
    my $value = read_bytes($path);
    chomp $value;
    if ($path eq "$0.engine") {
        open my $log, '>>:raw', "$0.args" or die "$0.args: $!\n";
        print {$log} join("\n", @ARGV), "\n";
        print {$log} "environment:", map(" $_", sort keys %ENV), "\n";
        print {$log} "stdin: ", readlink('/proc/self/fd/0'), "\n";
        close $log or die "$0.args: $!\n";
    } else {
        for my $i (1 .. $#ARGV - 1) {
            $ARGV[$i + 1] = $value if $ARGV[$i] eq '--trace' && $ARGV[$i + 1] eq '/t';
        }
    }
}

my $engine = read_bytes("$0.engine");
chomp $engine;
if (-f "$0.quiet") {
    open STDOUT, '>:raw', "$0.build-output" or die "$0.build-output: $!\n";
}
my $status = system { $engine } $engine, @ARGV;
die "start $engine: $!\n" if $status == -1;
die "$engine ended by a signal\n" if $status & 127;
exit($status >> 8) if $status;

if (-f "$0.replace-source") {
    my ($path, $from, $to) = split /\n/, read_bytes("$0.replace-source");
    my $source = read_bytes($path);
    $source =~ s/\Q$from\E/$to/ or die "$path: fixture edit found no match\n";
    open my $out, '>:raw', $path or die "$path: $!\n";
    print {$out} $source;
    close $out or die "$path: $!\n";
}

if (-f "$0.object") {
    my ($operation, $path) = split /\n/, read_bytes("$0.object");
    die "$path: expected regular store object\n" unless -f $path && !-l $path;
    if ($operation eq 'remove') {
        unlink $path or die "$path: $!\n";
    } elsif ($operation eq 'corrupt') {
        chmod 0600, $path or die "chmod $path: $!\n";
        open my $object, '>:raw', $path or die "$path: $!\n";
        print {$object} "not an object\n";
        close $object or die "$path: $!\n";
    } else {
        die "unknown object operation $operation\n";
    }
}

exit 0 unless -f "$0.artifact";
my ($target, $name, $reference) = split /\n/, read_bytes("$0.artifact");
my ($size, $hex) = $reference =~ /\Ablob,(0|[1-9][0-9]*),b3:([0-9a-f]{64})\z/
    or die "invalid replacement reference\n";
my $report;
for my $i (1 .. $#ARGV - 1) {
    $report = $ARGV[$i + 1] if $ARGV[$i] eq '--emit';
}
die "no --emit in the engine invocation\n" unless defined $report;

# Decode enough of the documented artifact report to locate its typed blob
# reference. Keep every other byte unchanged, including the requirements.
my $data = read_bytes($report);
my $at = 0;
sub take {
    my ($n) = @_;
    die "$report: truncated at $at\n" if $n > length($data) - $at;
    my $value = substr($data, $at, $n);
    $at += $n;
    return $value;
}
sub u8 { unpack 'C', take(1) }
sub u32 { unpack 'V', take(4) }
sub str { take(u32()) }
my $header = take(6);
die "$report: wrong artifact report header\n" unless $header eq "HBLD\x07\x01";
str(); # consumer
my $replaced = 0;
for (1 .. u32()) {
    my $label = str();
    my $producer = u8();
    if ($producer == 1) { str(); str(); }
    elsif ($producer != 0) { die "$report: unknown producer $producer\n"; }
    for (1 .. u32()) {
        my $artifact = str();
        my $kind = u8();
        if ($kind == 4) { str(); str(); }
        elsif ($kind < 1 || $kind > 3) { die "$report: unknown artifact kind $kind\n"; }
        str(); # role
        my $abi = u8();
        if ($abi == 1) { str(); }
        elsif ($abi != 0) { die "$report: unknown ABI tag $abi\n"; }
        u8(); # executable flag
        my $offset = $at;
        my $old = take(42);
        if ($target eq $label && $name eq $artifact) {
            die "$report: not a BLAKE3 blob reference\n"
                unless substr($old, 0, 1) eq "\x01" && substr($old, 9, 1) eq "\x01";
            substr($data, $offset, 42, pack('C Q< C H64', 1, $size, 1, $hex));
            $replaced++;
        }
        for (1 .. u32()) {
            my $tag = u8();
            str();
            if ($tag == 2) { str(); }
            elsif ($tag != 1) { die "$report: unknown requirement $tag\n"; }
        }
    }
}
die "$report: expected exactly one matching artifact and no trailing data\n"
    unless $replaced == 1 && $at == length($data);
open my $out, '>:raw', $report or die "$report: $!\n";
print {$out} $data;
close $out or die "$report: $!\n";
