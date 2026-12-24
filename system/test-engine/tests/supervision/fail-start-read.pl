#!/usr/bin/env perl
use strict;
use warnings;

# A filter inherited by this fixture only. S4 reads exactly one byte from
# the start pipe; the normal trace identifies its descriptor. No tracer is
# present to change the race between the holder and supervisor.
my ($fd, @command) = @ARGV;
@command && $fd =~ /\A(?:[3-9]|[1-9][0-9]+)\z/
    or die "usage: fail-start-read.pl FD COMMAND ...\n";
my @instructions = (
    [0x20, 0, 0, 0],              # load syscall number
    [0x15, 0, 7, 0],              # SYS_read; another call is allowed
    [0x20, 0, 0, 16],             # descriptor, low word of argument 0
    [0x15, 0, 5, $fd],
    [0x20, 0, 0, 32],             # count, argument 2
    [0x15, 0, 3, 1],
    [0x20, 0, 0, 36],
    [0x15, 0, 1, 0],
    [0x06, 0, 0, 0x00050005],    # SECCOMP_RET_ERRNO | EIO
    [0x06, 0, 0, 0x7fff0000],    # SECCOMP_RET_ALLOW
);
my $filter = join '', map { pack 'SCCL', @$_ } @instructions;
my $program = pack 'S x6 J', scalar(@instructions), unpack('J', pack('p', $filter));
syscall(157, 38, 1, 0, 0, 0) == 0 or die "PR_SET_NO_NEW_PRIVS: $!\n";
syscall(157, 22, 2, $program, 0, 0) == 0 or die "PR_SET_SECCOMP: $!\n";
exec @command or die "exec $command[0]: $!\n";
