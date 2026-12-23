#!/usr/bin/env perl
use strict;
use warnings;

# Read the store's canonical envelope and the two HPKG v1 layouts.
# cas-test-tool reads and verifies the store object without interpreting HPKG.
@ARGV == 3 or die "usage: decode-node.pl CAS-TEST-TOOL STORE NODE\n";
my ($cas, $store, $node) = @ARGV;
open my $in, '-|', $cas, 'read', $store, $node or die "read $node: $!\n";
binmode $in;
my $bytes = do { local $/; <$in> } // "";
close $in or die "cannot read $node\n";
my $at = 0;
sub take {
    my ($length) = @_;
    $length <= length($bytes) - $at or die "truncated node $node at byte $at\n";
    my $value = substr($bytes, $at, $length);
    $at += $length;
    return $value;
}
sub u8 { return unpack('C', take(1)); }
sub u32 { return unpack('V', take(4)); }
sub str { return take(u32()); }
sub count {
    my $count = u32();
    $count <= length($bytes) - $at or die "invalid list count in $node\n";
    return $count;
}
sub reference {
    my ($kind) = @_;
    my ($tag, $size, $algorithm, $digest) = unpack('C Q< C H64', take(42));
    my $expected = $kind eq 'tree' ? 2 : 3;
    $tag == $expected && $algorithm == 1 or die "invalid $kind reference in $node\n";
    return "$kind,$size,b3:$digest";
}
sub line { print join("\t", @_), "\n"; }

take(6) eq "HCAS\003\001" or die "not a canonical store node: $node\n";
my $references = count();
my $refs_start = $at;
take(42 * $references);
my $payload = str();
$at == length($bytes) or die "trailing bytes in store node $node\n";
my $envelope = $bytes;
$bytes = $payload;
$at = 0;
take(4) eq 'HPKG' or die "not a package manager payload: $node\n";
my $kind = u8();
u8() == 1 or die "unknown HPKG version in $node\n";
my @labels;
if ($kind == 2) {
    line('candidate', str(), str());
    @labels = map { str() } 1 .. count();
} elsif ($kind == 1) {
    my $name = str();
    u8() == 1 or die "not a built package: $node\n";
    line('package', $name, 'built', str());
    @labels = map { str() } 1 .. count();
    line('command', str()) for 1 .. count();
    for (1 .. count()) {
        my $path = str();
        my $requirements = count();
        $requirements > 0 or die "artifact $path states no requirement in $node\n";
        line('artifact', $path);
        for (1 .. $requirements) {
            my $tag = u8();
            if ($tag == 1) {
                line('beside', str());
            } elsif ($tag == 2) {
                line('capability', str(), str());
            } else {
                die "unknown requirement tag in $node\n";
            }
        }
    }
} else {
    die "unknown HPKG kind in $node\n";
}
$at == length($bytes) or die "trailing bytes in HPKG payload $node\n";
$references == @labels + ($kind == 1 ? 1 : 0) or die "reference count mismatch in $node\n";
$bytes = $envelope;
$at = $refs_start;
line('tree', reference('tree')) if $kind == 1;
line($kind == 1 ? 'requires' : 'named', $_, reference('node')) for @labels;
