#!/usr/bin/env perl
# Independent encoder for this fixture only. Invoke as:
# perl encode.pl /absolute/path/to/cas-test-tool > expected.tsv
use strict;
use warnings;
use FindBin qw($Bin);
use IPC::Open2 qw(open2);

my ($store) = @ARGV;
die "expected one absolute path to cas-test-tool\n" unless @ARGV == 1 && $store =~ m{^/};

sub contents {
    open my $fd, '<:raw', $_[0] or die "$_[0]: $!";
    local $/;
    return scalar <$fd>;
}

sub digest {
    my $pid = open2(my $answer, my $input, $store, 'hash-blob');
    binmode $input;
    print {$input} $_[0] or die $!;
    close $input or die $!;
    my $line = <$answer> // '';
    close $answer;
    waitpid($pid, 0);
    die "hash-blob failed" unless $? == 0 && $line =~ /^b3:([0-9a-f]{64})\n$/;
    return $1;
}

sub str { return pack('V', length($_[0])) . $_[0]; }
sub strs { return join '', map { str($_) } @_; }
sub list { return pack('V', scalar @_) . join('', @_); }
sub tag { return pack('C', $_[0]); }
sub blob { return pack('C Q< C H*', 1, length($_[0]), 1, digest($_[0])); }
sub file { return [$_[0], tag($_[1]) . blob($_[2])]; }
sub set {
    return list(map { str($_->[0]) . $_->[1] } sort { $a->[0] cmp $b->[0] } @_);
}

my $platform = 'x86_64-unknown-linux-gnu';
my $launcher = blob(contents("$Bin/launcher.sh"));
my $identity_bytes = "homelab-build-toolchain-identity\0HBLD\x05\x01"
    . strs('rust', 'x86_64-linux', $platform, 'launcher.sh') . "\x02"
    . pack('V', 1) . strs('bootstrap/pins/vector/payload.sha256', 'snapshot.sha256', 'payload.tar.xz')
    . pack('C*', 0..31)
    . pack('V', 5)
    . str('launcher.sh')   . pack('C V', 1, 0755) . $launcher
    . str('payload')       . pack('C V', 2, 0755)
    . str('payload/.git')  . pack('C V', 1, 0644) . blob("dot\n")
    . str('payload/alias') . "\x03" . str('.git')
    . str('payload/empty') . pack('C V', 2, 0755);
my $identity = digest($identity_bytes);
print STDERR "toolchain identity b3:$identity\n";

my $scratch = '/homelab-action-vector-scratch';
my @env = map { [$_->[0], str($_->[1])] } (['LC_ALL', 'C'], ['PATH', '/nonexistent/bin']);

sub action {
    my ($variant, $target, $id, $steps, $env, $inputs, $consumed, $outputs) = @_;
    my @fields = ("HBLD\x03\x02", str('rust'), pack('H*', $identity), $launcher, str($platform),
        tag(1) . str($scratch), list(@$steps), set(@$env), set(@$inputs), set(@$consumed), set(@$outputs));
    my $bytes = join('', @fields);
    if ($ENV{ANNOTATE} && $variant eq 'base' && $target eq 'lib') {
        my @names = qw(header toolchain toolchain_identity runner platform policy steps environment inputs consumed outputs);
        for my $i (0..$#fields) {
            printf STDERR "| `%s` | `%s` |\n", $names[$i], unpack('H*', $fields[$i]);
        }
    }
    print join("\t", $variant, "vectors:$target", $id, unpack('H*', $bytes),
        digest("homelab-build-action-key\0$bytes")), "\n";
}

sub lit { return tag(1) . str($_[0]); }
sub inp { return tag(2) . str($_[0]); }
sub out { return tag(3) . str($_[0]); }
sub args { return map { list(lit($_)) } @_; }
sub step {
    my ($program, $stdout, $stderr, @argv) = @_;
    return $program . list(@argv) . str('work') . tag(1) . strs($stdout, $stderr);
}
sub artifact {
    my ($name, $kind, $role, $abi, $exec, $location) = @_;
    return [$name, $kind . str($role) . (defined $abi ? tag(1) . str($abi) : tag(0)) . tag($exec) . $location];
}
sub disk { return tag(1) . str($_[0]); }

my %source;
for my $path ('lib.rs', 'main.rs', 'stat.rs', 'tool.sh', 'data/b.txt', 'data/deep/c.rs') {
    $source{$path} = file("work/$path", $path eq 'tool.sh' ? 1 : 0, contents("$Bin/workspace/foundation/vectors/$path"));
}
my %dependency = (
    lib    => file('work/_outputs/vec_lib/libvec_lib.rlib', 0, 'abcd'),
    stat   => file('work/_outputs/vec_stat/libvec_stat.a', 0, 'efgh'),
    native => file('work/_outputs/vec_z_native/libvec_z_native.a', 0, 'ijkl'),
    test   => file('test', 1, 'vector test executable'),
);
my $rlib = tag(4) . strs('rust', 'rlib');
my @targets = (
    ['lib', 'vec_lib', 'rlib', '2024', '2', 'lib.rs', ['-Cdebuginfo=0'], ['lib.rs'], [],
     artifact('libvec_lib.rlib', $rlib, 'vec_lib', undef, 0, disk('out/libvec_lib.rlib'))],
    ['stat', 'vec_stat', 'staticlib', '2024', 's', 'stat.rs', ['-Cpanic=abort', '-Ccodegen-units=1'],
     ['stat.rs', 'data/b.txt', 'data/deep/c.rs'], ['lib'],
     artifact('libvec_stat.a', tag(2), 'vec_stat', 'c', 0, disk('out/libvec_stat.a'))],
    ['native', 'vec_z_native', 'staticlib', '2024', '0', 'stat.rs', [], ['stat.rs'], [],
     artifact('libvec_z_native.a', tag(2), 'vec_z_native', 'c', 0, disk('out/libvec_z_native.a'))],
    ['app', 'vec_app', 'bin', '2024', '0', 'main.rs', [], ['tool.sh', 'stat.rs', 'main.rs', 'lib.rs'],
     ['lib', 'native', 'stat'], artifact('app', tag(1), 'vec_app', undef, 1, disk('out/app'))],
    ['check', 'vec_check', 'test', '2021', '1', 'main.rs', ['-Cdebug-assertions=on'],
     ['data/deep/c.rs', 'lib.rs', 'main.rs', 'stat.rs'], ['lib'],
     artifact('test', tag(1), 'vec_check', undef, 1, disk('test'))],
);
for my $row (@targets) {
    my ($target, $crate, $kind, $edition, $opt, $root, $flags, $inputs, $consumed, $output) = @$row;
    my @argv = args("--edition=$edition", "--crate-name=$crate",
        ($kind eq 'test' ? '--test' : "--crate-type=$kind"), "--target=$platform", "-Copt-level=$opt", @$flags);
    for my $dep (@$consumed) {
        if ($dep eq 'lib') {
            push @argv, args('--extern'), list(lit('vec_lib='), inp($dependency{lib}[0])),
                args('-L', 'dependency=_outputs/vec_lib');
        } else {
            push @argv, list(lit('-Clink-arg='), inp($dependency{$dep}[0]));
        }
    }
    push @argv, list(inp("work/$root")), args('-o'), list(out($output->[0]));
    my @steps = (step(tag(1), 'stdout', 'stderr', @argv));
    my @inputs = @source{@$inputs};
    my @consumed = @dependency{@$consumed};
    action('base', $target, 'compile', \@steps, \@env, \@inputs, \@consumed, [$output]);
    if ($target eq 'stat') {
        action('permuted', $target, 'compile', \@steps, [reverse @env], [reverse @inputs], \@consumed, [$output]);
        action('producer', $target, 'compile', \@steps, \@env, \@inputs, \@consumed, [$output]);
    } elsif ($target eq 'lib') {
        my $changed = contents("$Bin/workspace/foundation/vectors/lib.rs") . "// changed producer\n";
        action('producer', $target, 'compile', \@steps, \@env, [file('work/lib.rs', 0, $changed)], [], [$output]);
    }
}

action('base', 'check', 'run',
    [step(tag(3) . str('test'), 'out/stdout', 'out/stderr', args('--test-threads=1'))],
    \@env, [$source{'data/b.txt'}], [$dependency{test}],
    [artifact('stderr', tag(3), 'stderr', undef, 0, tag(3) . pack('V', 0)),
     artifact('stdout', tag(3), 'stdout', undef, 0, tag(2) . pack('V', 0))]);
