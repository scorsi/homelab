#!/usr/bin/env perl
use strict;
use warnings;
use Fcntl qw(S_ISDIR S_ISREG);

my ($root, $expected, $index_state, $entry_state) = @ARGV;
my $key = '1' x 64;
my $format = "test-engine-pass-index 1\n";

sub metadata {
    my ($path) = @_;
    my @stat = lstat $path;
    die "missing $path: $!\n" unless @stat;
    return @stat;
}

sub names {
    my ($path) = @_;
    my @stat = metadata($path);
    die "not a directory: $path\n" unless S_ISDIR($stat[2]);
    opendir my $dir, $path or die "$path: $!\n";
    local $! = 0;
    my @names = grep { $_ ne '.' && $_ ne '..' } readdir $dir;
    die "$path: $!\n" if $!;
    closedir $dir or die "$path: $!\n";
    return sort @names;
}

sub exact_names {
    my ($path, $actual, @expected) = @_;
    die "$path: expected [@expected], found [@$actual]\n"
        unless join("\0", @$actual) eq join("\0", @expected);
}

sub listing {
    my ($path, @expected) = @_;
    exact_names($path, [names($path)], @expected);
}

sub contents {
    my ($path) = @_;
    my @stat = metadata($path);
    die "not a regular file: $path\n" unless S_ISREG($stat[2]);
    open my $in, '<:raw', $path or die "$path: $!\n";
    local $/;
    my $bytes = <$in> // '';
    close $in or die "$path: $!\n";
    return $bytes;
}

sub mode_is {
    my ($path, $mode) = @_;
    my @stat = metadata($path);
    die "$path: wrong mode\n" if ($stat[2] & 07777) != $mode;
}

sub snapshot {
    my ($path, $file) = @_;
    my @stat = metadata("$root/$path");
    my $bytes = $file ? unpack('H*', contents("$root/$path")) : '-';
    print join("\t", $path, @stat[0, 1, 2], $bytes), "\n";
}

my @root_names = names($root);
my @initializing = grep { /\Apasses\.init\.(?:0|[1-9][0-9]*)\z/ } @root_names;
my @ordinary = grep { !/\Apasses\.init\.(?:0|[1-9][0-9]*)\z/ } @root_names;
exact_names($root, \@ordinary, $index_state eq 'absent' ? qw(previous source store)
                                                       : qw(passes previous source store));
for my $init (@initializing) {
    my @parts = names("$root/$init");
    mode_is("$root/$init", 0700);
    snapshot($init, 0);
    for my $part (@parts) {
        my $path = "$root/$init/$part";
        if ($part eq 'format') {
            mode_is($path, 0600);
            # The kill can occur after writing the format but before committing
            # the directory. Only a prefix of the format can be present.
            die "unexpected bytes in $path\n" unless index($format, contents($path)) == 0;
            snapshot("$init/$part", 1);
        } elsif ($part eq 'entries' || $part eq 'tmp') {
            mode_is($path, 0700);
            listing($path);
            snapshot("$init/$part", 0);
        } else {
            die "unexpected provisional entry $path\n";
        }
    }
}

if ($index_state ne 'absent') {
    my $index = "$root/passes";
    my @parts = names($index);
    if ($index_state eq 'whole') {
        exact_names($index, \@parts, qw(entries format tmp));
    } else {
        die "unexpected index content: @parts\n" if grep { !/\A(?:entries|format|tmp)\z/ } @parts;
    }
    mode_is($index, 0700);
    mode_is("$index/format", 0600);
    die "changed index format\n" unless contents("$index/format") eq $format;
    if (grep { $_ eq 'entries' } @parts) {
        mode_is("$index/entries", 0700);
        my @shards = names("$index/entries");
        die "unexpected pass shards: @shards\n" unless !@shards || "@shards" eq '11';
        if (@shards) {
            mode_is("$index/entries/11", 0700);
            if ($entry_state eq 'miss') {
                listing("$index/entries/11");
            } else {
                listing("$index/entries/11", $key);
                my $entry = "$index/entries/11/$key";
                mode_is($entry, 0600);
                die "committed entry differs from the $entry_state vector\n"
                    unless contents($entry) eq contents("$expected/$entry_state.entry");
            }
        } elsif ($entry_state ne 'miss') {
            die "missing shard for a hit\n";
        }
    } elsif ($entry_state ne 'miss') {
        die "missing entries for a hit\n";
    }
    if (grep { $_ eq 'tmp' } @parts) {
        mode_is("$index/tmp", 0700);
        for my $tmp (names("$index/tmp")) {
            die "invalid staging name: $tmp\n" unless $tmp =~ /\A\Q$key\E\.(?:0|[1-9][0-9]*)\z/;
            mode_is("$index/tmp/$tmp", 0600);
            my $bytes = contents("$index/tmp/$tmp");
            die "staging does not hold a prefix of a pass entry\n"
                unless index(contents("$expected/hit.entry"), $bytes) == 0;
            snapshot("passes/tmp/$tmp", 1);
        }
    }
}

# Store calls aren't injection sites. Every visible object must still be a
# complete fixture blob and the store must have no unfinished publications.
listing("$root/store", qw(layout objects quarantine tmp));
die "changed store layout\n" unless contents("$root/store/layout")
    eq "content-addressed-store layout 1\nalgorithm=b3\nencoding=none\n";
listing("$root/store/objects", qw(blob node tree));
listing("$root/store/objects/node");
listing("$root/store/objects/tree");
listing("$root/store/quarantine");
listing("$root/store/tmp");
my $blobs = "$root/store/objects/blob";
for my $shard (names($blobs)) {
    die "unexpected blob shard $shard\n" unless $shard =~ /\A[0-9a-f]{2}\z/;
    for my $id (names("$blobs/$shard")) {
        die "unexpected blob $shard/$id\n" unless $id =~ /\Ab3:\Q$shard\E[0-9a-f]{62}\z/
            && -e "$expected/blobs/$id";
        die "incomplete or incorrect object $id\n"
            unless contents("$blobs/$shard/$id") eq "HOBJ\0" . contents("$expected/blobs/$id");
    }
}
