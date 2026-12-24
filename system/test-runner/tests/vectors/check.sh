#!/bin/sh
# Compare the runner's vectors with a fresh generation.
set -eu
LC_ALL=C
export LC_ALL
[ "$#" -eq 0 ] || { echo "usage: check.sh" >&2; exit 2; }

case "$0" in
    */*) here=${0%/*};;
    *) here=.;;
esac
perl -MFile::Temp=tempdir -MFile::Compare=compare -e '
    use strict;
    use warnings;
    my ($here) = @ARGV;
    my $work = tempdir("runner-vectors.XXXXXXXX", TMPDIR => 1, CLEANUP => 1);
    system($^X, "$here/encode.pl", $work) == 0 or die "encode.pl failed\n";
    my $status = 0;
    for my $format (qw(declaration host-paths report)) {
        for my $result (qw(accepted refused)) {
            my $file = "$format-$result.tsv";
            my $comparison = compare("$here/$file", "$work/$file");
            if ($comparison != 0) {
                my $message = $comparison < 0 ? "cannot compare: $!" : "differs from fresh generation";
                print STDERR "FAIL $file: $message\n";
                $status = 1;
            }
        }
    }
    print "PASS runner vectors match\n" unless $status;
    exit $status;
' -- "$here"
