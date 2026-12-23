#!/usr/bin/env perl
use strict;
use warnings;

# Read graph summary v1 records as specified in build-engine/docs/formats.md.
# Keep each complete target entry as bytes, and its resolved edges and inputs separately.
sub invalid {
    my ($reader, $message) = @_;
    die "$reader->{file}: offset $reader->{offset}: $message\n";
}

sub take {
    my ($reader, $length) = @_;
    my $offset = $reader->{offset};
    $length <= length($reader->{bytes}) - $offset or invalid($reader, 'truncated record');
    $reader->{offset} += $length;
    return substr($reader->{bytes}, $offset, $length);
}

sub u8 { return unpack('C', take($_[0], 1)); }
sub u32 { return unpack('V', take($_[0], 4)); }

sub str {
    my ($reader) = @_;
    my $bytes = take($reader, u32($reader));
    my $text = $bytes;
    utf8::decode($text) && $text !~ /[^\x{0}-\x{d7ff}\x{e000}-\x{10ffff}]/
        or invalid($reader, 'invalid UTF-8');
    return $bytes;
}

sub list {
    my ($reader, $read_item) = @_;
    my $count = u32($reader);
    my @items;
    for (my $i = 0; $i < $count; ++$i) {
        push @items, $read_item->($reader);
    }
    return @items;
}

sub decode_scalar {
    my ($reader, $tag, $last_tag) = @_;
    $tag >= 1 && $tag <= $last_tag or invalid($reader, "unknown scalar tag $tag");
    str($reader);
    return;
}

sub field {
    my ($reader) = @_;
    str($reader);
    my $tag = u8($reader);
    if ($tag == 4) {
        list($reader, sub { decode_scalar($_[0], u8($_[0]), 3) });
    } else {
        decode_scalar($reader, $tag, 2);
    }
    return;
}

sub input {
    my ($reader) = @_;
    my $path = str($reader);
    u8($reader) <= 1 or invalid($reader, 'invalid executable flag');
    u8($reader) == 1 or invalid($reader, 'expected blob reference');
    take($reader, 8); # u64 size
    u8($reader) == 1 or invalid($reader, 'unknown reference algorithm');
    take($reader, 32); # digest
    return $path;
}

sub reader {
    my ($file) = @_;
    open my $in, '<:raw', $file or die "$file: $!\n";
    my $bytes = do { local $/; <$in> } // '';
    close $in or die "$file: $!\n";
    return {file => $file, bytes => $bytes, offset => 0};
}

sub decode {
    my $reader = reader($_[0]);
    my $bytes = $reader->{bytes};
    take($reader, 6) eq "HBLD\x06\x01" or invalid($reader, 'expected graph summary v1');

    my %labels;
    list($reader, sub {
        my $project = str($reader);
        str($reader); # product
        for my $name (list($reader, \&str)) {
            my $label = "$project:$name";
            !exists $labels{$label} or invalid($reader, "duplicate project target $label");
            $labels{$label} = 1;
        }
        return;
    });

    my %targets;
    list($reader, sub {
        my $start = $reader->{offset};
        my $label = str($reader);
        delete $labels{$label} or invalid($reader, "unexpected target entry $label");
        my $implementation = $reader->{offset};
        my $identity = str($reader);
        my $declaration = $reader->{offset};
        my $rule = str($reader);
        list($reader, \&field);
        my $declaration_bytes = substr($bytes, $declaration, $reader->{offset} - $declaration);
        my @dependencies = list($reader, \&str);
        my @inputs = list($reader, \&input);
        $targets{$label} = {
            bytes => substr($bytes, $start, $reader->{offset} - $start),
            declaration => $declaration_bytes,
            implementation => [$implementation, $declaration - $implementation],
            identity => $identity,
            rule => $rule,
            dependencies => \@dependencies,
            inputs => \@inputs,
        };
        return;
    });
    !keys %labels or invalid($reader, 'missing target entries');
    $reader->{offset} == length($bytes) or invalid($reader, 'trailing bytes');
    return \%targets;
}

# The v4 bundle interposes the target name between the rule and fields.
# Compare their canonical bytes with the contiguous rule and fields in v1.
sub bundle_declarations {
    my $bundle = reader($_[0]);
    take($bundle, 6) eq "HBLD\x02\x04" or invalid($bundle, 'expected declaration bundle v4');
    my %declarations;
    list($bundle, sub {
        my $package = str($bundle);
        my $bytes = take($bundle, u32($bundle));
        my $set = {file => "$bundle->{file}: $package", bytes => $bytes, offset => 0};
        take($set, 6) eq "HBLD\x01\x04" or invalid($set, 'expected declaration set v4');
        my $project = str($set);
        str($set); # product
        list($set, sub {
            my $rule = str($set);
            my $label = "$project:" . str($set);
            my $fields = $set->{offset};
            list($set, \&field);
            !exists $declarations{$label} or invalid($set, "duplicate declaration $label");
            $declarations{$label} = pack('V/a*', $rule) . substr($bytes, $fields, $set->{offset} - $fields);
            return;
        });
        list($set, sub { str($set); u8($set); return; }); # target exports
        $set->{offset} == length($bytes) or invalid($set, 'trailing bytes');
        return;
    });
    $bundle->{offset} == length($bundle->{bytes}) or invalid($bundle, 'trailing bytes');
    return \%declarations;
}

if (@ARGV == 4 && $ARGV[0] eq '--implementation') {
    my (undef, $label, $identity, $file) = @ARGV;
    my $targets = decode($file);
    exists $targets->{$label} or die "$file: no target $label\n";
    open my $in, '<:raw', $file or die "$file: $!\n";
    my $bytes = do { local $/; <$in> };
    close $in or die "$file: $!\n";
    my ($offset, $length) = @{$targets->{$label}{implementation}};
    substr($bytes, $offset, $length) = pack('V/a*', $identity);
    binmode STDOUT;
    print $bytes;
    exit 0;
}

if (@ARGV == 3 && $ARGV[0] eq '--inputs') {
    my (undef, $label, $file) = @ARGV;
    my $targets = decode($file);
    exists $targets->{$label} or die "$file: no target $label\n";
    print "$_\n" for @{$targets->{$label}{inputs}};
    exit 0;
}

if (@ARGV == 2 && $ARGV[0] eq '--check-implementations') {
    my $file = $ARGV[1];
    my $targets = decode($file);
    my %expected = (c => 'c 1', files => 'files 1', ocaml => 'ocaml 2', rust => 'rust 1');
    my %seen;
    for my $label (sort keys %$targets) {
        my ($rule, $identity) = @{$targets->{$label}}{qw(rule identity)};
        my ($backend) = split /-/, $rule;
        exists $expected{$backend} or die "$file: $label: unexpected rule $rule\n";
        $identity eq $expected{$backend}
            or die "$file: $label ($rule): expected $expected{$backend}, got $identity\n";
        $seen{$backend} = 1;
    }
    for my $backend (sort keys %expected) {
        $seen{$backend} or die "$file: no target of $backend\n";
    }
    exit 0;
}

if (@ARGV == 3 && $ARGV[0] eq '--check-declarations') {
    my (undef, $bundle, $file) = @ARGV;
    my $targets = decode($file);
    my $declarations = bundle_declarations($bundle);
    my %labels = (%$targets, %$declarations);
    for my $label (sort keys %labels) {
        exists $targets->{$label} or die "$file: missing target $label\n";
        exists $declarations->{$label} or die "$bundle: missing declaration $label\n";
        $targets->{$label}{declaration} eq $declarations->{$label}
            or die "$file: $label: rule or declared fields differ from the declaration bundle\n";
    }
    exit 0;
}

@ARGV == 2 or die "usage: perl decode-summary.pl BASE_SUMMARY HEAD_SUMMARY\n"
                 . "       perl decode-summary.pl --inputs LABEL SUMMARY\n"
                 . "       perl decode-summary.pl --implementation LABEL ID SUMMARY\n"
                 . "       perl decode-summary.pl --check-implementations SUMMARY\n"
                 . "       perl decode-summary.pl --check-declarations BUNDLE SUMMARY\n";
my ($base, $head) = map { decode($_) } @ARGV;
my %labels = (%$base, %$head);
my @changed = grep {
    !exists $base->{$_} || !exists $head->{$_} || $base->{$_}{bytes} ne $head->{$_}{bytes}
} sort keys %labels;
print "changed $_\n" for @changed;
for my $label (@changed) {
    print "declared $label\n" if !exists $base->{$label} || !exists $head->{$label}
        || $base->{$label}{declaration} ne $head->{$label}{declaration};
}

# Close the set of byte changes over reverse edges from either summary.
my %dependents;
for my $summary ($base, $head) {
    while (my ($label, $entry) = each %$summary) {
        push @{$dependents{$_}}, $label for @{$entry->{dependencies}};
    }
}
my %affected = map { $_ => 1 } @changed;
my @pending = @changed;
while (@pending) {
    my $label = pop @pending;
    for my $consumer (@{$dependents{$label} // []}) {
        next if exists $affected{$consumer};
        $affected{$consumer} = 1;
        push @pending, $consumer;
    }
}
print "affected $_\n" for sort keys %affected;
