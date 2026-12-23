#!/usr/bin/env perl
use strict;
use warnings;

# Write canonical store objects for invalid package fixtures.
# The store treats package payloads as opaque. Neither CLI under test supplies bytes.
@ARGV == 4 || @ARGV == 5 or die "usage: make-invalid-candidate.pl STORE CAS-TEST-TOOL TREE-OR-BLOB CASE [SECOND-TREE]\n";
my ($store, $tool, $input_ref, $case, $second_tree) = @ARGV;
my $tree = $input_ref;
my $platform = 'x86_64-unknown-linux-gnu';
my %kind_tag = (blob => 1, tree => 2, node => 3);

sub str { return pack('V/a*', $_[0]); }
sub list { return pack('V', scalar @_) . join('', @_); }
sub artifact {
    my ($path, @requirements) = @_;
    return str($path) . list(@requirements);
}
sub wire_ref {
    my ($ref) = @_;
    my ($kind, $size, $hex) = $ref =~ /\A(blob|tree|node),([0-9]+),b3:([0-9a-f]{64})\z/
        or die "invalid reference: $ref\n";
    return pack('C Q< C H64', $kind_tag{$kind}, $size, 1, $hex);
}
sub store_object {
    my ($kind, $body) = @_;
    my $bytes = 'HCAS' . pack('CC', $kind_tag{$kind}, 1) . $body;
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
    close $reader or die "hashing $kind failed\n";
    chomp $id;
    my ($shard) = $id =~ /\Ab3:([0-9a-f]{2})[0-9a-f]{62}\z/ or die "bad digest $id\n";
    my $directory = "$store/objects/$kind/$shard";
    mkdir $directory unless -d $directory;
    open my $out, '>:raw', "$directory/$id" or die "$directory/$id: $!\n";
    print {$out} "HOBJ\0", $bytes or die "write $kind: $!\n";
    close $out or die "close $kind: $!\n";
    return "$kind," . length($bytes) . ",$id";
}
sub node {
    my ($payload, @references) = @_;
    return store_object('node', list(map { wire_ref($_) } @references) . str($payload));
}
sub entry {
    my ($name, $type, $body) = @_;
    return pack('C/a* C', $name, $type) . $body;
}
sub package_node {
    my ($name, $version, $commands, $artifacts, $package_tree) = @_;
    my $payload = "HPKG\x01" . pack('C', $version) . str($name) . "\x01" . str($platform)
        . list() . list(map { str($_) } @$commands) . list(@$artifacts);
    return node($payload, $package_tree // $tree);
}

my (@labels, @refs);
my $label = 'build-cli:hlab-build';
if ($case eq 'version') {
    @labels = ($label);
    @refs = (package_node($label, 2, [], []));
} elsif ($case eq 'prefix') {
    @labels = ($label);
    @refs = (package_node($label, 1, ['build'], []));
} elsif ($case eq 'beside') {
    @labels = ($label);
    @refs = (package_node($label, 1, ['bin/hlab-build'], [artifact('bin/hlab-build', "\x01" . str('runtime'))]));
} elsif ($case eq 'collision') {
    @labels = ($label, 'build-cli:other');
    @refs = map { package_node($_, 1, [], []) } @labels;
} elsif ($case eq 'tree-entry-bound') {
    my $blob = wire_ref($input_ref);
    my $branch = store_object('tree', list(map { entry(sprintf('f%04d', $_), 0, $blob) } 1 .. 1023));
    my $child = wire_ref($branch);
    # 1024 * (one directory + 1023 files) valid entries. The final symlink
    # guards against materialization if the count is missing; the count must win.
    my @branches = map { entry(sprintf('d%04d', $_), 2, $child) } 1 .. 1024;
    $tree = store_object('tree', list(@branches, entry('z-link', 3, pack('v/a*', 'target'))));
    @labels = ($label);
    @refs = (package_node($label, 1, [], []));
} elsif ($case eq 'shared-directory' && defined $second_tree) {
    @labels = ('kit:one', 'kit:two');
    @refs = (package_node($labels[0], 1, ['bin/hlab-one'], []),
             package_node($labels[1], 1, [], [], $second_tree));
} else {
    die "unknown case $case\n";
}
print node("HPKG\x02\x01" . str($platform) . str('r1') . list(map { str($_) } @labels), @refs),
    "\n", $refs[0], "\n";
