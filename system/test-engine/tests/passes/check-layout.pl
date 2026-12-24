#!/usr/bin/env perl
use strict;
use warnings;
use Fcntl qw(S_ISDIR S_ISREG);

my ($root, $expected, $entry, $lookup, $staging, $residue) = @ARGV;
my $key = '1' x 64;

sub names {
    my ($path) = @_;
    my @stat = lstat $path;
    die "not a directory: $path\n" unless @stat && S_ISDIR($stat[2]);
    opendir my $dir, $path or die "$path: $!\n";
    local $! = 0;
    my @names = grep { $_ ne '.' && $_ ne '..' } readdir $dir;
    die "$path: $!\n" if $!;
    closedir $dir or die "$path: $!\n";
    return sort @names;
}

sub listing {
    my ($path, @expected) = @_;
    my @actual = names($path);
    die "$path: expected [@expected], found [@actual]\n"
        unless join("\0", @actual) eq join("\0", @expected);
}

sub contents {
    my ($path) = @_;
    my @stat = lstat $path;
    die "not a regular file: $path\n" unless @stat && S_ISREG($stat[2]);
    open my $in, '<:raw', $path or die "$path: $!\n";
    local $/;
    my $bytes = <$in> // '';
    close $in or die "$path: $!\n";
    return $bytes;
}

listing($root, qw(passes source store));
listing("$root/passes", qw(entries format tmp));
die "changed pass index format\n"
    unless contents("$root/passes/format") eq "test-engine-pass-index 1\n";
my @shards = names("$root/passes/entries");
die "unexpected pass shards: @shards\n" unless !@shards || "@shards" eq '11';
if ($lookup eq 'hit') {
    listing("$root/passes/entries/11", $key);
    die "committed entry differs from the publication vector\n"
        unless contents("$root/passes/entries/11/$key") eq contents($entry);
} elsif (@shards) {
    listing("$root/passes/entries/11");
}

my @pass_tmp = names("$root/passes/tmp");
die "unexpected staged entries: @pass_tmp\n"
    if @pass_tmp > 1 || (@pass_tmp && $staging eq 'no-staging');
contents("$root/passes/tmp/$_") for @pass_tmp;

listing("$root/store", qw(layout objects quarantine tmp));
die "changed store layout\n" unless contents("$root/store/layout")
    eq "content-addressed-store layout 1\nalgorithm=b3\nencoding=none\n";
listing("$root/store/objects", qw(blob node tree));
listing("$root/store/objects/node");
listing("$root/store/objects/tree");
listing("$root/store/quarantine");
my @store_tmp = names("$root/store/tmp");
die "more than one unfinished store publication\n" if @store_tmp > 1;
for my $name (@store_tmp) {
    die "unexpected store temporary name: $name\n" unless $name =~ /\A[0-9a-f]{32}\z/;
    contents("$root/store/tmp/$name");
}

my %source;
for my $name (names($expected)) {
    my ($shard) = $name =~ /\Ab3:([0-9a-f]{2})[0-9a-f]{62}\z/
        or die "unexpected expected-blob filename: $name\n";
    $source{$shard}{$name} = contents("$expected/$name");
}
my $found = 0;
my $blobs = "$root/store/objects/blob";
for my $shard (names($blobs)) {
    die "unexpected blob shard $shard\n" unless exists $source{$shard};
    for my $id (names("$blobs/$shard")) {
        die "unexpected blob $shard/$id\n" unless exists $source{$shard}{$id};
        die "incomplete or incorrect object $id\n"
            unless contents("$blobs/$shard/$id") eq "HOBJ\0" . $source{$shard}{$id};
        ++$found;
    }
}
die "a hit did not retain all four blobs\n" if $lookup eq 'hit' && $found != 4;

my @remaining = (map("passes/tmp/$_", @pass_tmp), map("store/tmp/$_", @store_tmp));
if ($staging eq 'recovery') {
    my %existing = map { $_ => 1 } split /\n/, contents($residue);
    for my $name (@remaining) {
        die "retry left new temporary file: $name\n" unless $existing{$name};
    }
} else {
    print "$_\n" for @remaining;
}
