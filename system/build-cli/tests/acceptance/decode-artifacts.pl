#!/usr/bin/env perl
use strict;
use warnings;

# Independent reader of HBLD 7/1. Render byte strings as ASCII, escaping
# separators, backslashes, controls and non-ASCII bytes as \xHH.
@ARGV == 1 or die "usage: decode-artifacts.pl REPORT\n";
my ($file) = @ARGV;
open my $in, '<:raw', $file or die "$file: $!\n";
my $bytes = do { local $/; <$in> } // '';
close $in or die "$file: $!\n";
my $at = 0;

sub invalid { die "$file: offset $at: $_[0]\n"; }
sub remaining { return length($bytes) - $at; }
sub take {
    my ($length) = @_;
    $length <= remaining() or invalid('truncated');
    my $value = substr($bytes, $at, $length);
    $at += $length;
    return $value;
}
sub u8 { return unpack('C', take(1)); }
sub count {
    my $n = unpack('V', take(4));
    $n <= remaining() or invalid('truncated list');
    return $n;
}
sub str {
    my $bytes = take(unpack('V', take(4)));
    my $text = $bytes;
    utf8::decode($text) && $text !~ /[^\x{0}-\x{d7ff}\x{e000}-\x{10ffff}]/
        or invalid('invalid UTF-8');
    return $bytes;
}
sub quote {
    my ($text) = @_;
    $text =~ s/([^ -~]|[\\"])/sprintf('\\x%02x', ord($1))/ge;
    return qq("$text");
}
sub name { return $_[0] =~ /\A[a-z][a-z0-9-]{0,63}\z/; }
sub leaf { return $_[0] ne '' && $_[0] ne '.' && $_[0] ne '..' && $_[0] !~ m{[/\0]}; }
sub ordered {
    my ($previous, $next, $field) = @_;
    !defined($previous) || $previous lt $next or invalid("noncanonical $field");
    return $next;
}

take(6) eq "HBLD\x07\x01" or invalid('expected artifact report v1');
my $consumer = str();
name($consumer) or invalid('invalid consumer');
my @lines = ("consumer\t$consumer");
my $last_target;
my $targets = count();
$targets > 0 or invalid('report has no requested target');
for (1 .. $targets) {
    my $label = str();
    my @parts = split /:/, $label, -1;
    @parts == 2 && name($parts[0]) && name($parts[1]) or invalid('invalid target label');
    $last_target = ordered($last_target, $label, 'target order');
    my $producer = u8();
    if ($producer == 0) {
        push @lines, "target\t$label\t-";
    } elsif ($producer == 1) {
        my $toolchain = str();
        my $platform = str();
        name($toolchain) or invalid('invalid toolchain');
        $platform =~ /\A[A-Za-z0-9_.-]+\z/ or invalid('invalid platform');
        push @lines, "target\t$label\t$toolchain\t$platform";
    } else {
        invalid("unknown producer tag $producer");
    }

    my ($last_artifact, %artifacts, @siblings);
    for (1 .. count()) {
        my $name = str();
        leaf($name) or invalid('invalid artifact name');
        $last_artifact = ordered($last_artifact, $name, 'artifact order');
        $artifacts{$name} = 1;
        my $tag = u8();
        my $kind;
        if ($tag >= 1 && $tag <= 3) {
            $kind = (qw(executable static-archive log))[$tag - 1];
        } elsif ($tag == 4) {
            $kind = join ' ', 'specific', quote(str()), quote(str());
        } else {
            invalid("unknown kind tag $tag");
        }
        my $role = quote(str());
        my $abi_tag = u8();
        $abi_tag <= 1 or invalid("unknown ABI tag $abi_tag");
        my $abi = $abi_tag == 1 ? quote(str()) : '-';
        my $executable = u8();
        $executable <= 1 or invalid('invalid executable flag');
        my ($ref_kind, $size, $algorithm, $digest) = unpack('C Q< C H64', take(42));
        $ref_kind == 1 && $algorithm == 1 or invalid('invalid blob reference');
        push @lines, join "\t", 'artifact', $label, quote($name),
            $kind, $role, $abi, $executable, "blob,$size,b3:$digest";

        my $last_requirement;
        for (1 .. count()) {
            my $tag = u8();
            if ($tag == 1) {
                my $sibling = str();
                leaf($sibling) && $name ne $sibling or invalid('invalid beside name');
                $last_requirement = ordered($last_requirement, "1$sibling", 'requirement order');
                push @siblings, $sibling;
                push @lines, join "\t", 'beside', quote($sibling);
            } elsif ($tag == 2) {
                my $capability = str();
                my $path = str();
                name($capability) or invalid('invalid capability name');
                my ($root, @components) = split m{/}, $path, -1;
                defined($root) && $root eq '' && @components && !grep { !leaf($_) } @components
                    or invalid('invalid capability path');
                $last_requirement = ordered($last_requirement, "2$capability\0$path", 'requirement order');
                push @lines, join "\t", 'capability', quote($capability), quote($path);
            } else {
                invalid("unknown requirement tag $tag");
            }
        }
    }
    exists $artifacts{$_} or invalid('beside name is not an export') for @siblings;
}
remaining() == 0 or invalid('trailing bytes');
print "$_\n" for @lines;
