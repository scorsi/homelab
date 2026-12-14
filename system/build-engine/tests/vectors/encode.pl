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
sub strings { return pack('V', scalar @_) . strs(@_); }
sub blob { return pack('C Q< C H*', 1, length($_[0]), 1, digest($_[0])); }
sub file { return str($_[0]) . pack('C', $_[1]) . blob($_[2]); }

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
my $identity = 'b3:' . digest($identity_bytes);
print STDERR "toolchain identity $identity\n";

my %source;
for my $path ('lib.rs', 'main.rs', 'stat.rs', 'tool.sh', 'data/b.txt', 'data/deep/c.rs') {
    $source{$path} = file($path, $path eq 'tool.sh' ? 1 : 0, contents("$Bin/workspace/vectors/$path"));
}
my %dependency = (
    lib  => file('_outputs/vectors/lib/libvec_lib.rlib', 0, 'abcd'),
    stat => file('_outputs/vectors/stat/libvec_stat.a', 0, 'efgh'),
);
my @targets = (
    ['lib', 1, '2024', '2', 'lib.rs', ['-Cdebuginfo=0'], ['lib.rs'], [], ['libvec_lib.rlib']],
    ['stat', 2, '2024', 's', 'stat.rs', ['-Cpanic=abort', '-Ccodegen-units=1'],
     ['data/b.txt', 'data/deep/c.rs', 'stat.rs'], ['lib'], ['libvec_stat.a']],
    ['app', 3, '2024', '0', 'main.rs', [], ['lib.rs', 'main.rs', 'stat.rs', 'tool.sh'], ['lib', 'stat'], ['app']],
    ['check', 4, '2021', '1', 'main.rs', ['-Cdebug-assertions=on'],
     ['data/deep/c.rs', 'lib.rs', 'main.rs', 'stat.rs'], ['lib'], ['stderr', 'stdout']],
);
for my $row (@targets) {
    my ($target, $tag, $edition, $opt, $root, $flags, $inputs, $consumed, $outputs) = @$row;
    my (@features, @cfgs); # Every vector declares both sets empty.
    my $action = "HBLD\x03\x01" . pack('C', $tag) . strs('rust', $identity) . $launcher
        . strs($platform, $edition, $opt, "vec_$target") . strings(@$flags) . strings(@features) . strings(@cfgs)
        . str($root)
        . pack('V', scalar @$inputs) . join('', @source{sort @$inputs})
        . pack('V', scalar @$consumed) . join('', @dependency{sort @$consumed})
        . pack('V', 2) . strs('LC_ALL', 'C', 'PATH', '/nonexistent/bin') . strings(@$outputs) . str('local');
    print join("\t", "vectors:$target", unpack('H*', $action), digest("homelab-build-engine-action-key\0$action")), "\n";
}
