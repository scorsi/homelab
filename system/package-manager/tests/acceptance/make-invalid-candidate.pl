#!/usr/bin/env perl
use strict;
use warnings;

# Write fixture package payloads in canonical store nodes.
# The store treats payloads as opaque. Neither CLI under test supplies bytes.
@ARGV == 4 || @ARGV == 5 or die "usage: make-invalid-candidate.pl STORE CAS-TEST-TOOL TREE CASE [SECOND-TREE]\n";
my ($store, $tool, $tree, $case, $second_tree) = @ARGV;
my $platform = 'x86_64-unknown-linux-gnu';

sub str { return pack('V/a*', $_[0]); }
sub list { return pack('V', scalar @_) . join('', @_); }
sub file {
    my ($path, $executable, @requirements) = @_;
    return str($path) . pack('C', $executable) . list(@requirements);
}
sub wire_ref {
    my ($ref) = @_;
    my ($kind, $size, $hex) = $ref =~ /\A(tree|node),([0-9]+),b3:([0-9a-f]{64})\z/
        or die "invalid tree or node reference: $ref\n";
    return pack('C Q< C H64', $kind eq 'tree' ? 2 : 3, $size, 1, $hex);
}
sub node {
    my ($payload, @references) = @_;
    my $bytes = "HCAS\x03\x01" . list(map { wire_ref($_) } @references) . str($payload);
    my $pid = open my $reader, '-|';
    defined $pid or die "fork: $!\n";
    if ($pid == 0) {
        # Feed the exact binary bytes to the store's independent hash tool.
        open my $writer, '|-', $tool, 'hash-blob' or die "hash-blob: $!\n";
        binmode $writer;
        print {$writer} $bytes or die "write hash input: $!\n";
        close $writer or die "hash input: $!\n";
        exit 0;
    }
    my $id = <$reader> // '';
    close $reader or die "hashing node failed\n";
    chomp $id;
    my ($shard) = $id =~ /\Ab3:([0-9a-f]{2})[0-9a-f]{62}\z/ or die "bad digest $id\n";
    my $directory = "$store/objects/node/$shard";
    mkdir $directory unless -d $directory;
    open my $out, '>:raw', "$directory/$id" or die "$directory/$id: $!\n";
    print {$out} "HOBJ\0", $bytes or die "write node: $!\n";
    close $out or die "close node: $!\n";
    return 'node,' . length($bytes) . ",$id";
}
sub package_node {
    my ($name, $version, $files, $commands, $package_tree) = @_;
    my $payload = "HPKG\x01" . pack('C', $version) . str($name) . "\x01" . str($platform)
        . list() . list(@$files) . list(map { str($_) } @$commands);
    return node($payload, $package_tree // $tree);
}

my (@labels, @refs);
my $label = 'build-cli:hlab-build';
if ($case eq 'version') {
    @labels = ($label);
    @refs = (package_node($label, 2, [], []));
} elsif ($case eq 'prefix') {
    @labels = ($label);
    @refs = (package_node($label, 1, [file('build', 1)], ['build']));
} elsif ($case eq 'beside') {
    @labels = ($label);
    @refs = (package_node($label, 1, [file('bin/hlab-build', 1, "\x01" . str('runtime'))], []));
} elsif ($case eq 'collision') {
    @labels = ($label, 'build-cli:other');
    @refs = map { package_node($_, 1, [file('bin/hlab-build', 1)], []) } @labels;
} elsif ($case eq 'shared-directory' && defined $second_tree) {
    @labels = ('kit:one', 'kit:two');
    @refs = (package_node($labels[0], 1, [file('bin/hlab-one', 1)], ['bin/hlab-one']),
             package_node($labels[1], 1, [file('bin/other-data', 0)], [], $second_tree));
} else {
    die "unknown case $case\n";
}
print node("HPKG\x02\x01" . str($platform) . str('r1') . list(map { str($_) } @labels), @refs),
    "\n", $refs[0], "\n";
