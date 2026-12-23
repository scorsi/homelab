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
    return [$open, @items] if $open ne '{';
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
sub vector { ['[', @_] }
sub items {
    my ($form, $opener) = @_;
    ref($form) eq 'ARRAY' && $form->[0] eq $opener or die "expected a $opener form\n";
    return @$form[1 .. $#$form];
}
sub exact {
    my ($what, $expected, $actual) = @_;
    my $json = JSON::PP->new->canonical->allow_nonref;
    my ($want, $got) = map { $json->encode($_) } ($expected, $actual);
    $want eq $got or die "$what:\nexpected $want\nobserved $got\n";
}

my ($reference, $output, $workspace) = @ARGV;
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
    +{':name' => quoted($_), ':arities' => vector($_ eq 'target' ? '2' : '1')}
} sort(@rules, 'glob', 'target');
exact('native interface', {':namespace' => '"build.native"', ':natives' => vector(@natives)}, shift @maps);
my %rules;
for my $name (@rules) {
    my $rule = shift @maps;
    exact('rule order', quoted($name), $rule->{':rule'});
    $rules{$name} = $rule;
}

# Read the vocabulary and both tables under "Rules and fields". Match
# identifiers generically so an unexpected documented rule/field cannot hide.
open my $docs, '<:raw', $reference or die "$reference: $!\n";
my (%vocabulary, %conventions, %fields, %values, $section, $table);
# The resolver splits PRODUCT.NAME... at each dot. Within a component
# accept the language's symbol characters other than the separator.
my $component = qr/[A-Za-z0-9*+!_'?<>=&%\$-]+/;
my $namespace = qr/build(?:\.$component)+/;
while (<$docs>) {
    if (/^#{2,3} (.*)/) {
        ($section, $table) = ($1, '');
    }
    if (($section // '') eq 'Vocabulary' && /^\| `($namespace)` \| `([^`]+)` \| (.*) \|$/) {
        my ($name, $file, $names) = ($1, $2, $3);
        $vocabulary{$name} = [$file, [sort($names =~ /`([^`]+)`/g)]];
    }
    if (($section // '') eq 'Vocabulary' && /^\| `\(?($namespace)\/($component)(?: [^`]*)?` \|/) {
        $conventions{"$1/$2"}++;
    }
    next unless ($section // '') eq 'Rules and fields';
    if (/^\| (Rule|Field) \|/) {
        $table = $1;
    } elsif ($table eq 'Rule' && /^\| ((?:`[a-z][a-z0-9-]*`(?:, )?)+) \| (.*) \|$/) {
        my ($names, $spec) = ($1, $2);
        my @fields = $spec =~ /`:([a-z][a-z0-9-]*)`/g;
        for my $name ($names =~ /`([^`]+)`/g) {
            !exists $fields{$name} or die "duplicate rule $name in the reference\n";
            my @base = $spec =~ /those of `rust-library`/ ? @{$fields{'rust-library'}} : ();
            $fields{$name} = [sort(@base, @fields)];
        }
    } elsif ($table eq 'Field' && /^\| `:([a-z][a-z0-9-]*)` \| (.*) \|$/) {
        !exists $values{$1} or die "duplicate field :$1 in the reference\n";
        $values{$1} = $2;
    }
}
for my $name (sort keys %fields) {
    exists $rules{$name} or die "unexpected documented rule $name\n";
}
for my $name (@rules) {
    exists $fields{$name} or die "missing documentation for rule $name\n";
    exact("$name fields in the reference", [map { quoted($_) } @{$fields{$name}}],
        [map { $_->{':name'} } items($rules{$name}{':fields'}, '[')]);
}
my %used_fields = map { ($_ => 1) } map { @$_ } values %fields;
for my $name (sort keys %used_fields) {
    exists $values{$name} or die "missing field description for :$name\n";
}
for my $name (sort keys %values) {
    exists $used_fields{$name} or die "unused field description for :$name\n";
}
my %value_shape = (
    kind => qr/^Keyword:/, role => qr/^String: a leaf name/,
    edition => qr/^String:/, optimize => qr/^String:/,
    crate => qr/\Q[a-z_][a-z0-9_]{0,63}\E/,
    flags => qr/^Sequence of strings without repetition/,
    features => qr/^Set of strings:.*\Q[A-Za-z0-9_][A-Za-z0-9_.+-]{0,63}\E/,
    cfgs => qr/^Set of strings.*\Q[A-Za-z_][A-Za-z0-9_]{0,63}\E.*`_` and `feature` are reserved/,
    root => qr/^String: the path/,
    srcs => qr/Rust and OCaml: set of paths and glob values.*files.*c-test.*set of paths/,
    'run-srcs' => qr/^Set of paths and glob values/,
    archive => qr/^String: the leaf name/,
    'c-stubs' => qr/^Set of paths and glob values/,
    'c-flags' => qr/^Sequence of strings without repetition.*`c-test`'s `:flags`/,
    'stdlib-libraries' => qr/^Sequence of strings without repetition/,
    'c-link-flags' => qr/^Sequence of strings without repetition/,
    'wrap-symbols' => qr/^Sequence of strings without repetition.*\Q[A-Za-z_][A-Za-z0-9_]{0,254}\E/,
    executable => qr/^Keyword:/, distribution => qr/^Keyword:/,
    links => qr/^Sequence without repetition/,
    output => qr/^String:.*a single path component/,
);
exact('field descriptions with shape oracles', [sort keys %values], [sort keys %value_shape]);
for my $name (sort keys %value_shape) {
    $values{$name} =~ $value_shape{$name} or die "unexpected value contract for :$name\n";
}

# Complete field maps. build-files.md supplies the semantic sets/enums and
# the schemas fix the representation (e.g. C paths vs Rust/OCaml sources),
# order of identifier alphabets and shared rule fields.
sub kind { +{':kind' => ":$_[0]"} }
sub enum { +{':kind' => ':enum', ':values' => vector(map { quoted($_) } @_)} }
sub strings_in { return $_[0] =~ /`"([^"]+)"`/g; }
sub keywords_in { return $_[0] =~ /`:([a-z-]+)`/g; }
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
my ($rust_text, $ocaml_text, $c_text) = $values{flags} =~ /Rust: (.*?)\. OCaml: (.*?); .* C: (.*)/;
defined $c_text or die "the flags reference must state Rust, OCaml and C values\n";
my $c_flags = enum(strings_in($c_text));
my $c_link = strings('c-link-flags', enum(strings_in($values{'c-link-flags'})));
my $output_field = field('output', 'string', undef, kind('leaf'));
my $run_srcs = sources('run-srcs');
my @ocaml_common = (strings('flags', enum(strings_in($ocaml_text))), $links, sources('srcs'),
                    strings('stdlib-libraries', enum(strings_in($values{'stdlib-libraries'}))));
my @stubs = (strings('c-flags', $c_flags), sources('c-stubs'));
my %detail = (
    'files' => [field('kind', 'keyword', undef, enum(keywords_in($values{kind}))), field('role', 'string', undef, kind('leaf')),
                field('srcs', 'strings', 'set', kind('path'))],
    'c-test' => [$c_link, strings('flags', $c_flags), $links, field('srcs', 'strings', 'set', kind('path'))],
    'rust-library' => [
        field('cfgs', 'strings', 'set',
            { %{identifier($cfg, $cfg . $digits, 64)}, ':kind' => ':setting', ':reserved' => vector('"_"', '"feature"') }),
        field('crate', 'string', undef, identifier($lower . '_', $lower . '_' . $digits, 64)),
        field('edition', 'string', undef, enum(strings_in($values{edition}))),
        field('features', 'strings', 'set', identifier($features, $features . '.+-', 64)),
        strings('flags', enum(strings_in($rust_text))),
        $links, field('optimize', 'string', undef, enum(strings_in($values{optimize}))),
        field('root', 'string', undef, kind('path')), sources('srcs')],
    'ocaml-library' => [@ocaml_common, @stubs, field('archive', 'string', undef, kind('leaf'))],
    'ocaml-binary' => [@ocaml_common, $c_link, $output_field,
        field('distribution', 'keyword', undef, enum(keywords_in($values{distribution})))],
    'ocaml-test' => [@ocaml_common, @stubs, $c_link, $run_srcs,
        field('executable', 'keyword', undef, enum(keywords_in($values{executable}))),
        strings('wrap-symbols', identifier($letter, $letter . $digits, 255))],
);
$detail{'rust-staticlib'} = $detail{'rust-library'};
$detail{'rust-binary'} = [@{$detail{'rust-library'}}, $output_field];
$detail{'rust-test'} = [@{$detail{'rust-library'}}, $run_srcs];
exact('rules with full schema oracles', \@rules, [sort keys %detail]);
my %identities = (c => 'c 1', files => 'files 1', ocaml => 'ocaml 2', rust => 'rust 1');
for my $name (@rules) {
    my ($backend) = split /-/, $name;
    my @ordered = sort { $a->{':name'} cmp $b->{':name'} } @{$detail{$name}};
    my %rule = %{$rules{$name}};
    my @actual_fields = items(delete $rule{':fields'}, '[');
    exact("$name schema field count", scalar @ordered, scalar @actual_fields);
    for my $i (0 .. $#ordered) {
        my $field = decode_json($ordered[$i]{':name'});
        exact("$name :$field schema", $ordered[$i], $actual_fields[$i]);
    }
    exact("$name schema", {
        ':implementation' => quoted($identities{$backend}),
        ':rule' => quoted($name), ':toolchain' => $name eq 'files' ? 'nil' : quoted($backend),
    }, \%rule);
}

# Locate top-level definitions in the vocabulary source. Token offsets count
# Unicode characters. Quoted strings and comments cannot look like defs;
# metadata maps may span lines and contain forms before the actual name.
sub source_definitions {
    my ($file) = @_;
    open my $module, '<:encoding(UTF-8)', $file or die "$file: $!\n";
    my $source = do { local $/; <$module> };
    my @tokens;
    while ($source =~ /;[^\n]*|"(?:\\.|[^"\\])*"|[()[\]{}^']|[^\s;()[\]{}^'"]+/gs) {
        my $token = $&;
        push @tokens, [$token, $-[0]] unless $token =~ /^;/;
    }
    my (@public, $depth);
    $depth = 0;
    for (my $i = 0; $i < @tokens; ++$i) {
        my $token = $tokens[$i][0];
        if ($depth == 0 && $token eq '(' && ($tokens[$i+1][0] // '') =~ /\Adef(?:n|macro)?\z/) {
            my $j = $i + 2;
            my $private = 0;
            while ($tokens[$j][0] eq '^') {
                ++$j;
                if ($tokens[$j][0] eq '{') {
                    my $braces = 1;
                    while ($braces) {
                        my $metadata = $tokens[++$j][0];
                        ++$braces if $metadata eq '{';
                        --$braces if $metadata eq '}';
                        $private = 1 if $braces == 1 && $metadata eq ':private' && $tokens[$j+1][0] eq 'true';
                    }
                } else {
                    $private = 1 if $tokens[$j][0] eq ':private';
                }
                ++$j;
            }
            unless ($private) {
                my ($name, $offset) = @{$tokens[$j]};
                my $before = substr($source, 0, $offset);
                my $line = 1 + ($before =~ tr/\n/\n/);
                my $column = $offset - rindex($before, "\n");
                push @public, [$name, "$line", "$column"];
            }
        }
        ++$depth if $token =~ /\A[([{]\z/;
        --$depth if $token =~ /\A[)\]}]\z/;
    }
    return @public;
}

exact('vocabulary order', [map { quoted($_) } sort keys %vocabulary], [map { $_->{':namespace'} } @maps]);
keys(%vocabulary) or die "no vocabulary tables found\n";
my %arglists = (deftarget => 2, glob => 1, 'program-links' => 2, map { ($_ => 1) } @rules);
my %primitives = map { ($_ => 1) } (@rules, 'deftarget', 'glob');
my @described_conventions;
for my $namespace (sort keys %vocabulary) {
    my ($file, $names) = @{$vocabulary{$namespace}};
    my @definitions = items(shift(@maps)->{':definitions'}, '[');
    exact("$namespace names", [map { quoted($_) } @$names], [sort map { $_->{':name'} } @definitions]);
    my @source = source_definitions("$workspace/$file");
    exact("$namespace definition order", [map { $_->[0] } @source],
        [map { decode_json($_->{':name'}) } @definitions]);
    for my $i (0 .. $#definitions) {
        my $definition = $definitions[$i];
        my $name = decode_json($definition->{':name'});
        exact("$namespace/$name definition location", [@{$source[$i]}[1, 2]],
            [$definition->{':line'}, $definition->{':column'}]);
        push @described_conventions, "$namespace/$name" unless $primitives{$name};
        exact("$namespace/$name source", quoted($file), $definition->{':source'});
        exact("$namespace/$name macro", $name eq 'deftarget' ? 'true' : 'false', $definition->{':macro'});
        my $doc = $definition->{':doc'} // '';
        $doc =~ /\A"/ && decode_json($doc) =~ /\S/ or die "$namespace/$name has no documentation\n";
        my $arity = $arglists{$name};
        if (defined $arity) {
            my @lists = items($definition->{':arglists'}, '(');
            my @args = items($lists[0], '[');
            @lists == 1 && @args == $arity && !grep { ref($_) || !/\A[a-z-]+\z/ } @args
                or die "$namespace/$name has malformed arglists\n";
        } else {
            !exists $definition->{':arglists'} or die "$namespace/$name is a convention value, not a function\n";
        }
    }
}
exact('names in the shared-values table', \%conventions,
    {map { ($_ => 1) } @described_conventions});
