#!/usr/bin/env perl
use strict;
use warnings;

# The subprocess's response depends only on the test case and its request.
# Report bytes follow HBLD 7/1 with an empty artifact list for each target.
my ($case, $command, @args) = @ARGV;
$command eq 'artifacts' or die "expected artifacts\n";
my %flags;
while (@args && $args[0] =~ /\A--/) {
    my $name = shift @args;
    $flags{$name} = shift @args;
}
my $path = $flags{'--emit'} // die "missing report path\n";
my $consumer = $flags{'--consumer'} // die "missing consumer\n";
if ($case eq 'signal') {
    kill 'TERM', $$ or die "cannot signal stand-in: $!\n";
    die "stand-in survived TERM\n";
} elsif ($case eq 'consumer') {
    $consumer = 'other';
} elsif ($case eq 'different-labels') {
    $args[-1] = 'build-cli:unexpected';
} elsif ($case eq 'more-labels') {
    push @args, 'build-cli:unexpected';
} elsif ($case eq 'no-target') {
    @args = ();
} elsif ($case ne 'empty-outputs') {
    die "unknown stand-in case: $case\n";
}
sub str { return pack('V/a*', $_[0]); }
open my $out, '>:raw', $path or die "$path: $!\n";
print {$out} "HBLD\007\001", str($consumer), pack('V', scalar @args);
for my $label (sort @args) {
    print {$out} str($label), "\001", str('ocaml'), str('x86_64-unknown-linux-gnu'), pack('V', 0);
}
close $out or die "$path: $!\n";
