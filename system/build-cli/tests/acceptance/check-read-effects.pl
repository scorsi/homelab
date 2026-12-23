#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(realpath);
use File::Basename qw(dirname basename);

my ($trace, $shell_libraries, $engine, $workspace, @files) = @ARGV;
my $distribution = dirname(realpath($engine));
my $command = basename($engine);
my $loader = "$distribution/ld-linux-x86-64.so.2";

# The relocatable launcher uses /bin/sh, then execs its sibling loader.
# The seed instead has its loader and libraries under lib/. Enumerate only
# those files, the shell's loader dependencies, and the base runtime entries.
my %allowed = map { $_ => 1 } (
    @files, $distribution, "$distribution/$command", "$distribution/$command-real",
    "$distribution/lib", $loader, "$distribution/lib/ld-linux-x86-64.so.2",
    "$distribution/libc.so.6", "$distribution/libm.so.6",
    "$distribution/lib/libc.so.6", "$distribution/lib/libm.so.6",
    realpath('/bin/sh'), '/etc/ld.so.cache', '/dev/null', '/dev/tty', '/proc/self/exe',
);
open my $libraries, '<', $shell_libraries or die "$shell_libraries: $!\n";
while (my $library = <$libraries>) {
    chomp $library;
    my $path = realpath($library) or die "$library: $!\n";
    $allowed{$path} = 1;
}

open my $calls, '<', $trace or die "$trace: $!\n";
my (%seen, $pid, $loaded);
while (my $call = <$calls>) {
    if ($call =~ /^\s*\d+\s+(?:clone3?|fork|vfork|execveat)\(/) {
        die "unexpected process call: $call";
    }
    if ($call =~ /^\s*(\d+)\s+execve\("([^"]+)".*\) += +0$/) {
        my ($caller, $path) = ($1, $2);
        if (!defined $pid && $path eq $engine) {
            $pid = $caller;
        } elsif (defined $pid && $caller eq $pid && !$loaded && $path eq $loader) {
            $loaded = 1;
        } else {
            die "unexpected execution: $call";
        }
    }
    next unless $call =~ /^\s*\d+\s+(?:open|openat2?|creat)\(/;
    next if $call =~ /\) += +-1\b/;
    $call =~ /\) += +\d+<([^>]+)>(?:\s|$)/ or die "cannot classify opened descriptor: $call";
    my $path = $1;
    $seen{$path} = 1;
    next if $allowed{$path};
    if ($workspace ne '-' && ($path eq $workspace || index($path, "$workspace/") == 0)) {
        next if -d $path;
        my $file = substr($path, length($workspace) + 1);
        next if $file =~ m{\A[^/]+/[^/]+/(?:build\.sexp|modules/(?:[^/]+/)*[^/]+\.sexp)\z};
    }
    die "unexpected opened path: $path\n";
}
defined $pid or die "trace lacks the engine startup\n";
for my $file (@files) {
    $seen{$file} or die "trace lacks an open of $file\n";
}
if ($workspace ne '-') {
    for my $file (qw(foundation/content-addressed-store/build.sexp
                    foundation/sexp-lang/modules/core.sexp system/build-engine/modules/engine.sexp)) {
        $seen{"$workspace/$file"} or die "trace lacks an open of $workspace/$file\n";
    }
}
