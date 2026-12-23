#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;

# Read the data forms used by the description. Keep scalar tokens as written
# so strings, symbols, and keywords stay distinguishable.
sub datum {
    my ($line) = @_;
    $$line =~ /\G\s*/gc;
    return $1 if $$line =~ /\G("(?:\\.|[^"\\])*"|[^()[\]{}" \t\r\n]+)(?=\s|[()[\]{}]|\z)/gc;
    $$line =~ /\G([([{])/gc or die "expected a data form at byte " . pos($$line) . "\n";
    my ($open, @items) = ($1);
    my $close = {'(' => ')', '[' => ']', '{' => '}'}->{$open};
    until ($$line =~ /\G\s*\Q$close\E/gc) {
        push @items, datum($line);
    }
    return \@items if $open ne '{';
    my (%map, $last);
    while (@items) {
        my ($key, $value) = splice @items, 0, 2;
        defined $value && !ref($key) && $key =~ /\A:/ && (!defined $last || $key gt $last)
            or die "expected a map with distinct keys in canonical order\n";
        $map{$key} = $value;
        $last = $key;
    }
    return \%map;
}

sub quoted { return JSON::PP->new->allow_nonref->encode($_[0]); }
sub exact {
    my ($what, $expected, $actual) = @_;
    my $json = JSON::PP->new->canonical->allow_nonref;
    my ($want, $got) = map { $json->encode($_) } ($expected, $actual);
    $want eq $got or die "$what:\nexpected $want\nobserved $got\n";
}

my ($reference, $output) = @ARGV;
open my $lines, '<:raw', $output or die "$output: $!\n";
my @maps;
while (my $line = <$lines>) {
    chomp $line or die "missing final LF\n";
    my $map = datum(\$line);
    ref($map) eq 'HASH' && pos($line) == length($line) or die "expected one map per line\n";
    push @maps, $map;
}

my @rules = qw(c-test files ocaml-binary ocaml-library ocaml-test rust-binary rust-library rust-staticlib rust-test);
my @natives = map {
    +{':name' => quoted($_), ':arities' => [$_ eq 'target' ? '2' : '1']}
} sort(@rules, 'glob', 'target');
exact('native interface', {':namespace' => '"build.native"', ':natives' => \@natives}, shift @maps);
my %rules;
for my $name (@rules) {
    my $rule = shift @maps;
    exact('rule order', quoted($name), $rule->{':rule'});
    $rules{$name} = $rule;
}

# Field order and names for every rule are independently listed in the reference.
open my $docs, '<:raw', $reference or die "$reference: $!\n";
my (%vocabulary, %conventions, %fields);
while (<$docs>) {
    if (/^\| `(build\.[a-z-]+)` \| `([^`]+)` \| (.*) \|$/) {
        my ($name, $file, $names) = ($1, $2, $3);
        $vocabulary{$name} = [$file, [sort($names =~ /`([^`]+)`/g)]];
    }
    if (/^\| `\(?(build\.[a-z-]+)\/([a-z-]+)(?: [^`]*)?` \|/) {
        $conventions{"$1/$2"}++;
    }
    if (/^\| ((?:`(?:files|c-test|rust-[a-z]+|ocaml-[a-z]+)`(?:, )?)+) \| (.*) \|$/) {
        my ($names, $spec) = ($1, $2);
        my @fields = $spec =~ /`:([a-z-]+)`/g;
        for my $name ($names =~ /`([^`]+)`/g) {
            # The Rust derived rules say "those of rust-library".
            my @base = $spec =~ /those of `rust-library`/ ? @{$fields{'rust-library'}} : ();
            $fields{$name} = [sort(@base, @fields)];
        }
    }
}
exact('rules in the reference', \@rules, [sort keys %fields]);
for my $name (@rules) {
    exact("$name fields in the reference", [map { quoted($_) } @{$fields{$name}}],
        [map { $_->{':name'} } @{$rules{$name}{':fields'}}]);
}

# Detailed field maps for representative schemas. The enum and identifier
# contents are the constraints in the build-file reference and the schemas.
sub kind { +{':kind' => ":$_[0]"} }
sub enum { +{':kind' => ':enum', ':values' => [map { quoted($_) } @_]} }
sub identifier {
    my ($first, $rest, $max) = @_;
    return {':kind' => ':identifier', ':first' => quoted($first), ':rest' => quoted($rest), ':max' => "$max"};
}
sub field {
    my ($name, $type, $order, $text) = @_;
    my %map = (':name' => quoted($name), ':type' => ":$type");
    $map{':order'} = ":$order" if defined $order;
    $map{':text'} = $text if defined $text;
    return \%map;
}
sub sources { field($_[0], 'sources', 'set') }
sub strings { field($_[0], 'strings', 'unique-sequence', $_[1]) }
my $links = field('links', 'dependencies', 'unique-sequence');
my $digits = '0123456789';
my $lower = 'abcdefghijklmnopqrstuvwxyz';
my $upper = uc($lower);
my $cfg = $lower . $upper . '_';
my $features = $cfg . $digits;
my $letter = $upper . $lower . '_';
my $c_flags = enum(qw(-O0 -O2 -g0 -fPIC -Wall -Wextra -Werror));
my $c_link = strings('c-link-flags', enum(qw(-lunwind -lutil -lrt -pthread -lm -ldl)));
my %detail = (
    'files' => [field('kind', 'keyword', undef, enum('c-header')), field('role', 'string', undef, kind('leaf')),
                field('srcs', 'strings', 'set', kind('path'))],
    'c-test' => [$c_link, strings('flags', $c_flags), $links, field('srcs', 'strings', 'set', kind('path'))],
    'rust-library' => [
        field('cfgs', 'strings', 'set',
            { %{identifier($cfg, $cfg . $digits, 64)}, ':kind' => ':setting', ':reserved' => ['"_"', '"feature"'] }),
        field('crate', 'string', undef, identifier($lower . '_', $lower . '_' . $digits, 64)),
        field('edition', 'string', undef, enum(qw(2015 2018 2021 2024))),
        field('features', 'strings', 'set', identifier($features, $features . '.+-', 64)),
        strings('flags', enum(qw(-Cdebuginfo=0 -Cdebuginfo=1 -Cdebuginfo=2 -Cpanic=abort -Cpanic=unwind
            -Cdebug-assertions=on -Cdebug-assertions=off -Coverflow-checks=on -Coverflow-checks=off
            -Crelocation-model=pic -Ccodegen-units=1))),
        $links, field('optimize', 'string', undef, enum(qw(0 1 2 3 s z))),
        field('root', 'string', undef, kind('path')), sources('srcs')],
    'ocaml-test' => [strings('c-flags', $c_flags), $c_link, sources('c-stubs'),
        field('executable', 'keyword', undef, enum(qw(internal restorable))),
        strings('flags', enum(qw(-g -opaque -no-keep-locs))), $links, sources('run-srcs'),
        sources('srcs'), strings('stdlib-libraries', enum('unix')),
        strings('wrap-symbols', identifier($letter, $letter . $digits, 255))],
);
for my $name (sort keys %detail) {
    my ($backend) = split /-/, $name;
    exact("$name schema", {
        ':fields' => $detail{$name}, ':implementation' => quoted("$backend 1"),
        ':rule' => quoted($name), ':toolchain' => $name eq 'files' ? 'nil' : quoted($backend),
    }, $rules{$name});
}

exact('vocabulary order', [map { quoted($_) } sort keys %vocabulary], [map { $_->{':namespace'} } @maps]);
keys(%vocabulary) or die "no vocabulary tables found\n";
my %arglists = (deftarget => 2, glob => 1, 'program-links' => 2, map { ($_ => 1) } @rules);
my %primitives = map { ($_ => 1) } (@rules, 'deftarget', 'glob');
my @described_conventions;
for my $namespace (sort keys %vocabulary) {
    my ($file, $names) = @{$vocabulary{$namespace}};
    my $definitions = shift(@maps)->{':definitions'};
    exact("$namespace names", [map { quoted($_) } @$names], [sort map { $_->{':name'} } @$definitions]);
    for my $definition (@$definitions) {
        my $name = decode_json($definition->{':name'});
        push @described_conventions, "$namespace/$name" unless $primitives{$name};
        exact("$namespace/$name source", quoted($file), $definition->{':source'});
        exact("$namespace/$name macro", $name eq 'deftarget' ? 'true' : 'false', $definition->{':macro'});
        my $doc = $definition->{':doc'} // '';
        $doc =~ /\A"/ && decode_json($doc) =~ /\S/ or die "$namespace/$name has no documentation\n";
        for my $coordinate (':line', ':column') {
            ($definition->{$coordinate} // '') =~ /\A[1-9][0-9]*\z/ or die "$namespace/$name lacks $coordinate\n";
        }
        my $arity = $arglists{$name};
        if (defined $arity) {
            my $args = $definition->{':arglists'};
            ref($args) eq 'ARRAY' && @$args == 1 && ref($args->[0]) eq 'ARRAY' && @{$args->[0]} == $arity
                && !grep { ref($_) || !/\A[a-z-]+\z/ } @{$args->[0]} or die "$namespace/$name has malformed arglists\n";
        } else {
            !exists $definition->{':arglists'} or die "$namespace/$name is a convention value, not a function\n";
        }
    }
}
exact('names in the shared-values table', \%conventions,
    {map { ($_ => 1) } @described_conventions});
