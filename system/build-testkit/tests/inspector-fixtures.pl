use strict;
use warnings;
use FindBin qw($Bin);
use File::Path qw(make_path);

my $directory = "$Bin/inspector";
make_path($directory);

sub fixture {
    my ($name, $bytes) = @_;
    open my $output, '>:raw', "$directory/$name" or die "$name: $!";
    print {$output} $bytes or die "$name: $!";
    close $output or die "$name: $!";
}

# Minimal ELF64 metadata: little-endian x86-64, a dynamic segment and one
# section header. Each variant changes one property, independently of the inspector.
sub elf {
    my (%options) = @_;
    my $ident = "\x7fELF\x02\x01\x01" . ("\0" x 9);
    my @tags = $options{no_needed} ? () : (1); # DT_NEEDED
    push @tags, 15 if $options{rpath};        # DT_RPATH
    push @tags, 29 if $options{runpath};      # DT_RUNPATH
    push @tags, 0;                           # DT_NULL
    my $dynamic = join '', map { pack 'Q<Q<', $_, 0 } @tags;
    my $phnum = $options{interp} ? 2 : 1;
    my $dynamic_offset = 64 + 56 * $phnum;
    my $interpreter = "/example/loader\0";
    my $interpreter_offset = $dynamic_offset + length $dynamic;
    my $shoff = $interpreter_offset + ($options{interp} ? length $interpreter : 0);
    my $header = $ident . pack 'vvVQ<Q<Q<Vvvvvvv',
        3, 62, 1, 0, 64, $shoff, 0, 64, 56, $phnum, 64, 1, 0;
    my $program = pack 'VVQ<Q<Q<Q<Q<Q<',
        2, 4, $dynamic_offset, 0, 0, length($dynamic), length($dynamic), 8;
    if ($options{interp}) {
        $program .= pack 'VVQ<Q<Q<Q<Q<Q<',
            3, 4, $interpreter_offset, 0, 0, length($interpreter), length($interpreter), 1;
    }
    my $section = pack 'VVQ<Q<Q<Q<VVQ<Q<',
        0, ($options{symtab} ? 2 : 0), 0, 0, 0, 0, 0, 0, 0, 0;
    return $header . $program . $dynamic . ($options{interp} ? $interpreter : '') . $section;
}

my $stripped = elf();
fixture('stripped.elf', $stripped);
fixture('interpreter.elf', elf(interp => 1));
fixture('rpath.elf', elf(rpath => 1));
fixture('runpath.elf', elf(runpath => 1));
fixture('symbols.elf', elf(symtab => 1));
fixture('no-needed.elf', elf(no_needed => 1));
fixture('invalid.elf', "\0" x 64);
fixture('truncated.elf', substr($stripped, 0, length($stripped) - 1));

fixture('original.bin', "abc\0d");
fixture('copy.bin', "abc\0d");
fixture('different.bin', "abc\x01d");
fixture('shorter.bin', "abc");
fixture('find.bin', "START" . ('x' x (4094 - length('START'))) . "CROSSEND");
