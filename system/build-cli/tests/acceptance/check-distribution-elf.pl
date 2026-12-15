use strict;
use warnings;

# Directly inspect the ELF64 headers, so acceptance needs no host binutils.
my ($path) = @ARGV;
open my $file, '<:raw', $path or die "$path: $!";
my $elf = do { local $/; <$file> };
die "expected ELF64 little-endian v1\n" unless substr($elf, 0, 7) eq "\x7fELF\x02\x01\x01";

sub bytes {
    my ($offset, $size) = @_;
    die "truncated ELF structure\n" if $offset > length($elf) || $size > length($elf) - $offset;
    return substr($elf, $offset, $size);
}

my ($machine, $phoff, $shoff, $phsize, $phnum, $shsize, $shnum) =
    unpack '@18 v @32 Q< Q< @54 v4', bytes(0, 64);
die "expected x86-64 ELF with program and section headers\n"
    unless $machine == 62 && $phsize == 56 && $phnum > 0 && $shsize == 64 && $shnum > 0;
my $needed = 0;
for my $i (0 .. $phnum - 1) {
    my ($type, $offset, $size) = unpack 'V @8 Q< @32 Q<', bytes($phoff + $i * $phsize, $phsize);
    die "unexpected PT_INTERP\n" if $type == 3;
    next unless $type == 2;  # PT_DYNAMIC
    die "invalid PT_DYNAMIC size\n" if $size % 16;
    my $dynamic = bytes($offset, $size);
    for (my $j = 0; $j < $size; $j += 16) {
        my $tag = unpack 'q<', substr($dynamic, $j, 8);
        last if $tag == 0;  # DT_NULL
        $needed++ if $tag == 1;
        die "unexpected DT_RPATH or DT_RUNPATH\n" if $tag == 15 || $tag == 29;
    }
}
die "expected dynamic dependencies\n" unless $needed;
for my $i (0 .. $shnum - 1) {
    my $type = unpack '@4 V', bytes($shoff + $i * $shsize, $shsize);
    die "unexpected SHT_SYMTAB in stripped ELF\n" if $type == 2;
}
print "ELF64 x86-64: $needed DT_NEEDED entries; no PT_INTERP, RPATH, RUNPATH or SHT_SYMTAB\n";
