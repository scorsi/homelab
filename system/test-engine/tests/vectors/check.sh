#!/bin/sh
# Compare the result statement, run key and pass entry vectors with fresh generation.
set -eu
LC_ALL=C
export LC_ALL
[ "$#" -eq 1 ] || { echo "usage: check.sh /absolute/path/to/cas-test-tool" >&2; exit 2; }
case "$1" in
    /*) ;;
    *) echo "usage: check.sh /absolute/path/to/cas-test-tool" >&2; exit 2;;
esac

case "$0" in
    */*) here=${0%/*};;
    *) here=.;;
esac
perl -MFile::Temp=tempdir -MFile::Compare=compare -e '
    use strict;
    use warnings;
    my ($here, $tool) = @ARGV;
    my $work = tempdir("test-engine-vectors.XXXXXXXX", TMPDIR => 1, CLEANUP => 1);
    system($^X, "$here/encode.pl", $tool, $work) == 0 or die "encode.pl failed\n";
    my $status = 0;
    for my $file (qw(statement-accepted.tsv statement-refused.tsv key.tsv key-refused.tsv
                    pass-entry.tsv pass-entry-refused.tsv)) {
        my $comparison = compare("$here/$file", "$work/$file");
        if ($comparison != 0) {
            my $message = $comparison < 0 ? "cannot compare: $!" : "differs from fresh generation";
            print STDERR "FAIL $file: $message\n";
            $status = 1;
        } else {
            print "PASS $file matches fresh generation\n";
        }
    }
    exit $status;
' -- "$here" "$1"
