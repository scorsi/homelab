#!/usr/bin/env perl
# Independent encoder and first-failure checks for docs/formats.md.
use strict;
use warnings;
use FindBin qw($Bin);
use Encode qw(encode_utf8);
use Math::BigInt;

die "usage: perl encode.pl [OUTPUT_DIR]\n" unless @ARGV <= 1;
my $output_dir = $ARGV[0] // $Bin;
my $declaration_bound = 65536;
my $paths_bound = 1048576;
my $text_bound = 4096;
my $number_bound = '4611686018427387903';
my $above_number_bound = Math::BigInt->new($number_bound)->binc->bstr;
my $ellipsis = encode_utf8(chr(0x2026));
my $scalar = qr{
    [\x00-\x7f] | [\xc2-\xdf][\x80-\xbf]
  | \xe0[\xa0-\xbf][\x80-\xbf] | [\xe1-\xec\xee-\xef][\x80-\xbf]{2}
  | \xed[\x80-\x9f][\x80-\xbf]
  | \xf0[\x90-\xbf][\x80-\xbf]{2} | [\xf1-\xf3][\x80-\xbf]{3}
  | \xf4[\x80-\x8f][\x80-\xbf]{2}
}x;
my $decimal = qr/(?:0|[1-9][0-9]*)/;
my $name = qr/[a-z][a-z0-9-]{0,63}/;
my $symbol_part = qr/(?![0-9']|[+.-][0-9]|\.)(?![^\/ ]*\.{2})[a-zA-Z0-9*+!_\x27?<>.=&%\x24\x2d]+(?<!\.)/;
my $keyword = qr/:$symbol_part(?:\/$symbol_part)?/;

sub unsigned_compare {
    my ($a, $b) = @_;
    return length($a) <=> length($b) || $a cmp $b;
}

sub edit {
    my ($bytes, $offset, $length, $replacement) = @_;
    substr($bytes, $offset, $length, $replacement);
    return $bytes;
}

my %escape = ('"' => '\\"', "\\" => '\\\\', "\n" => '\n', "\t" => '\t', "\r" => '\r');
sub quoted {
    my ($text) = @_;
    $text =~ s{["\\\x00-\x1f\x7f]}{$escape{$&} // sprintf('\\u%04x', ord($&))}ge;
    return '"' . $text . '"';
}

sub cut_text {
    my ($text, $bound) = @_;
    die "invalid UTF-8 while encoding text\n" unless $text =~ /\A(?:$scalar)*\z/;
    return $text if length($text) <= $bound;
    my $capacity = $bound - length($ellipsis);
    my ($prefix) = substr($text, 0, $capacity) =~ /\A((?:$scalar)*)/;
    return $prefix . $ellipsis;
}

sub value { return [@_]; }
sub string { return value('string', @_); }
sub integer { return value('integer', @_); }
sub vector { return value('vector', [@_]); }
sub map_value { return value('map', [@_]); }
sub strings { return vector(map { string($_) } @_); }

sub value_rank {
    my ($item) = @_;
    my %rank = (nil => 1, boolean => 2, integer => 3, string => 4, keyword => 5, symbol => 6);
    return $rank{$item->[0]} // die "fixture has an unsupported map key or set item\n";
}

sub name_parts {
    my ($text) = @_;
    $text =~ s/\A://;
    return split('/', $text, 2) if index($text, '/') >= 0;
    return ('', $text);
}

sub canonical_order {
    my ($a, $b) = @_;
    my $rank = value_rank($a);
    my $different = $rank <=> value_rank($b);
    return $different if $different;
    my ($left, $right) = ($a->[1], $b->[1]);
    if ($rank == 3) {
        my $left_negative = $left =~ s/\A-//;
        my $right_negative = $right =~ s/\A-//;
        return $right_negative <=> $left_negative
            || ($left_negative ? -1 : 1) * unsigned_compare($left, $right);
    }
    if ($rank == 5 || $rank == 6) {
        my ($left_ns, $left_name) = name_parts($left);
        my ($right_ns, $right_name) = name_parts($right);
        return $left_ns cmp $right_ns || $left_name cmp $right_name;
    }
    return $left cmp $right;
}

sub entry { return [value('keyword', ':' . $_[0]), $_[1]]; }
sub ordered_entries { return sort { canonical_order($a->[0], $b->[0]) } @{$_[0]}; }

sub print_value {
    my ($kind, $contents) = @{$_[0]};
    return quoted($contents) if $kind eq 'string';
    if ($kind eq 'map') {
        return '{' . join(' ', map { print_value($_->[0]) . ' ' . print_value($_->[1]) }
            ordered_entries($contents)) . '}';
    }
    my %delimiters = (vector => ['[', ']'], list => ['(', ')'], set => ['#{', '}']);
    if (my $pair = $delimiters{$kind}) {
        my @items = @$contents;
        @items = sort { canonical_order($a, $b) } @items if $kind eq 'set';
        return $pair->[0] . join(' ', map { print_value($_) } @items) . $pair->[1];
    }
    return $contents;
}

# Parse the language's literal subset exercised by the vectors, including their
# noncanonical spellings. Positions are byte offsets here, converted to scalar columns
# only when formatting a data-profile refusal.
sub data_error { die [@_]; }

sub read_string {
    my ($source) = @_;
    my $start = pos($$source);
    $$source =~ /\G"/gc or die "expected a quote\n";
    my $text = '';
    my %unescape = ('"' => '"', "\\" => "\\", n => "\n", t => "\t", r => "\r");
    until ($$source =~ /\G"/gc) {
        my $at = pos($$source);
        if ($$source =~ /\G\\(.)/gcs) {
            my $escape = $1;
            if ($escape eq 'u') {
                if ($$source =~ /\G([0-9a-fA-F]{4})/gc) {
                    my $code = hex($1);
                    if ($code < 0xd800 || $code > 0xdfff) {
                        $text .= encode_utf8(chr($code));
                        next;
                    }
                }
                data_error($at, '\u needs four hexadecimal digits naming a Unicode scalar value');
            }
            data_error($at, 'unsupported string escape \\' . $escape) unless exists $unescape{$escape};
            $text .= $unescape{$escape};
        } elsif ($$source =~ /\G([^\x00-\x08\x0b\x0c\x0e-\x1f\x7f"\\]+)/gc) {
            $text .= $1;
        } elsif ($$source =~ /\G([\x00-\x08\x0b\x0c\x0e-\x1f\x7f])/gc) {
            data_error($at, sprintf('unescaped control character U+%04X in a string', ord($1)));
        } else {
            data_error($start, 'unexpected end of input: unclosed " opened here');
        }
    }
    return $text;
}

sub skip_space {
    my ($source) = @_;
    $$source =~ /\G(?:[ \t\n\r\f\x0b,]+|;[^\n]*)*/gc;
}

sub read_value {
    my ($source) = @_;
    skip_space($source);
    my $at = pos($$source);
    return string(read_string($source)) if substr($$source, $at, 1) eq '"';
    if ($$source =~ /\G(\#\{|[\[\{\(])/gc) {
        my $open = $1;
        my %close = ('[' => ']', '{' => '}', '(' => ')', '#{' => '}');
        my $close = $close{$open};
        my @items;
        skip_space($source);
        until ($$source =~ /\G\Q$close\E/gc) {
            my $item_at = pos($$source);
            data_error($at, "unexpected end of input: unclosed $open opened here")
                if $item_at == length($$source);
            if ($$source =~ /\G([\]\}\)])/gc) {
                data_error($item_at, "expected $close to close $open but found $1");
            }
            push @items, [$item_at, read_value($source)];
            skip_space($source);
        }
        if ($open eq '{' || $open eq '#{') {
            data_error($at, 'a map literal needs an even number of forms')
                if $open eq '{' && @items % 2;
            my (%seen, @contents);
            while (@items) {
                my ($key_at, $key) = @{shift @items};
                my $text = print_value($key);
                my $message = $open eq '{' ? 'duplicate key in a map literal: '
                    : 'duplicate item in a set literal: ';
                data_error($key_at, $message . $text) if $seen{$text}++;
                push @contents, $open eq '{' ? [$key, (shift @items)->[1]] : $key;
            }
            return value($open eq '{' ? 'map' : 'set', \@contents);
        }
        return value($open eq '[' ? 'vector' : 'list', [map { $_->[1] } @items]);
    }
    if ($$source =~ /\G\#_/gc) {
        read_value($source);
        return read_value($source);
    }
    if ($$source =~ /\G(['`^]|~\@?|\#\()/gc) {
        my %notation = ("'" => 'quote', '`' => 'syntax-quote', '^' => 'metadata',
            '~' => 'unquote', '~@' => 'unquote-splicing', '#(' => 'function shorthand');
        data_error($at, "not a data value: $notation{$1}");
    }
    if ($$source =~ /\G([\]\}\)])/gc) {
        data_error($at, "unexpected $1");
    }
    $$source =~ /\G([^ \t\r\n\f\x0b,()\[\]{}";]+)/gc
        or die "unhandled data at $at: " . substr($$source, $at, 30) . "\n";
    my $token = $1;
    return value('keyword', $token) if $token =~ /\A$keyword\z/;
    return value('nil', $token) if $token eq 'nil';
    return value('boolean', $token) if $token eq 'true' || $token eq 'false';
    if ($token =~ /\A([+-]?)($decimal)\z/) {
        return integer(($1 eq '-' && $2 ne '0' ? '-' : '') . $2);
    }
    if ($token =~ /\A([+-]?$decimal)\/([1-9][0-9]*)\z/) {
        my ($numerator, $denominator) = (Math::BigInt->new($1), Math::BigInt->new($2));
        my $gcd = $numerator->copy->babs->bgcd($denominator);
        $numerator->bdiv($gcd);
        $denominator->bdiv($gcd);
        return integer($numerator->bstr) if $denominator->is_one;
        return value('ratio', $numerator->bstr . '/' . $denominator->bstr);
    }
    # 1.0 already has the reference's shortest positional spelling. Doubles only
    # occur as wrong-kind inputs, so the corpus needs no double-to-decimal conversion.
    return value('double', $token) if $token eq '1.0';
    if ($token =~ /\A[+-]?0[0-9]/) {
        data_error($at, "invalid number: $token: leading zeros and octal notation are not supported");
    }
    return value('symbol', $token) if $token =~ /\A$symbol_part\z/;
    die "unhandled data token $token at $at\n";
}

sub read_data {
    my ($source) = @_;
    $source =~ /\A(?:$scalar)*/;
    my $valid = length($&);
    data_error($valid, 'the source is not valid UTF-8') if $valid < length($source);
    my @forms;
    pos($source) = 0;
    skip_space(\$source);
    while (pos($source) < length($source)) {
        push @forms, read_value(\$source);
        skip_space(\$source);
    }
    return @forms;
}

sub data_message {
    my ($bytes, $error) = @_;
    die $error unless ref($error) eq 'ARRAY';
    my ($at, $message) = @$error;
    my $before = substr($bytes, 0, $at);
    my $line = 1 + ($before =~ tr/\n/\n/);
    $before =~ s/.*\n//s;
    my $column = 1 + (() = $before =~ /$scalar/g);
    return "declaration.sexp:$line:$column: $message";
}

my @declaration_keys = qw(backend environments grace-ms limits namespace scenario soft-deadline-ms test);
my @limits_keys = qw(depth memory-bytes processor-ms);
my @declaration_kinds = qw(string vector integer map string string integer string);
my %kind_message = (string => 'a string', vector => 'a vector of strings', integer => 'an integer',
    map => 'a map');
my %base = (
    backend => string('a'), environments => strings(), 'grace-ms' => integer(1),
    limits => map_value(map { entry($_, integer(1)) } @limits_keys),
    namespace => string('a.b'), scenario => string('a:b'), 'soft-deadline-ms' => integer(1),
    test => string('t'),
);

sub fields {
    my ($map, $prefix, $keys) = @_;
    my %fields = map { $_->[0][1] => $_->[1] } grep { $_->[0][0] eq 'keyword' } @$map;
    my %known = map { (":$_", 1) } @$keys;
    for my $key (@$keys) {
        return (undef, "missing key $prefix:$key") unless exists $fields{":$key"};
    }
    for my $entry (ordered_entries($map)) {
        next if $entry->[0][0] eq 'keyword' && exists $known{$entry->[0][1]};
        return (undef, "unknown key $prefix" . print_value($entry->[0]));
    }
    return (\%fields, undef);
}

sub has_kind {
    my ($item, $kind) = @_;
    return $item->[0] eq $kind
        && ($kind ne 'vector' || !grep { $_->[0] ne 'string' } @{$item->[1]});
}

sub in_integer_range {
    my ($text, $max) = @_;
    return $text =~ /\A[1-9][0-9]*\z/ && unsigned_compare($text, $max) <= 0;
}

sub declaration_failure {
    my ($bytes) = @_;
    return (1, 'longer than 65536 bytes') if length($bytes) > $declaration_bound;
    my @forms;
    eval { @forms = read_data($bytes); 1 } or return (2, data_message($bytes, $@));
    return (3, 'expected one value, found ' . scalar(@forms)) unless @forms == 1;
    my $map = $forms[0];
    return (4, 'expected a map') unless $map->[0] eq 'map';
    my ($fields, $problem) = fields($map->[1], '', \@declaration_keys);
    return (5, $problem) if defined $problem;
    for my $i (0 .. $#declaration_keys) {
        my $key = ':' . $declaration_keys[$i];
        my $kind = $declaration_kinds[$i];
        return (6, "$key: expected $kind_message{$kind}") unless has_kind($fields->{$key}, $kind);
    }
    my ($limits, $limit_problem) = fields($fields->{':limits'}[1], ':limits ', \@limits_keys);
    return (7, $limit_problem) if defined $limit_problem;
    for my $key (@limits_keys) {
        return (7, ":limits :$key: expected an integer") unless has_kind($limits->{":$key"}, 'integer');
    }
    my $backend = $fields->{':backend'}[1];
    return (8, ':backend: ' . quoted($backend) . ' is not a name') unless $backend =~ /\A$name\z/;
    for my $item (@{$fields->{':environments'}[1]}) {
        my $environment = $item->[1];
        return (8, ':environments: ' . quoted($environment) . ' is not an environment name')
            unless $environment =~ /\A$name\z/ && $environment ne 'log' && $environment ne 'clock';
    }
    my $previous = '';
    for my $item (@{$fields->{':environments'}[1]}) {
        my $environment = $item->[1];
        return (8, ':environments: ' . quoted($environment) . ' is out of order')
            if $environment le $previous;
        $previous = $environment;
    }
    for my $key (':grace-ms', map { ":limits :$_" } @limits_keys) {
        my $item = $key =~ /\A:limits (.*)\z/ ? $limits->{$1} : $fields->{$key};
        my $max = $key eq ':limits :depth' ? '10000' : $number_bound;
        return (8, "$key: $item->[1] is out of range") unless in_integer_range($item->[1], $max);
    }
    my $namespace = $fields->{':namespace'}[1];
    return (8, ':namespace: ' . quoted($namespace) . ' is not a namespace name')
        unless length($namespace) <= 255 && $namespace =~ /\A$name(?:\.$name)+\z/;
    my $scenario = $fields->{':scenario'}[1];
    return (8, ':scenario: ' . quoted($scenario) . ' is not a label')
        unless $scenario =~ /\A$name:$name\z/;
    my $deadline = $fields->{':soft-deadline-ms'}[1];
    return (8, ":soft-deadline-ms: $deadline is out of range") unless in_integer_range($deadline, $number_bound);
    my $test = $fields->{':test'}[1];
    return (8, ':test: not a test name') unless length($test) >= 1 && length($test) <= 255;
    return (9, 'not in canonical form') unless $bytes eq print_value($map) . "\n";
    return;
}

my (%vectors, %refused_count);
sub add_row {
    my ($file, $name, $bytes, @fields) = @_;
    die "$file: duplicate $name\n" if exists $vectors{$file}{$name};
    die "$file: invalid UTF-8, tab, LF or empty field for $name\n"
        if grep { !/\A(?:$scalar)+\z/ || /[\t\n]/ } @fields;
    $vectors{$file}{$name} = [length($bytes) ? unpack('H*', $bytes) : '-', @fields];
}

sub accepted {
    my ($format, $check, $name, $bytes, @fields) = @_;
    my ($failed, $message) = $check->($bytes);
    die "$name: accepted vector fails check $failed: $message\n" if defined $failed;
    add_row("$format-accepted.tsv", $name, $bytes, @fields);
    return $bytes;
}

sub refused {
    my ($format, $check, $name, $want, $bytes) = @_;
    my ($failed, $message) = $check->($bytes);
    die "$name: refused vector is accepted\n" unless defined $failed;
    die "$name: fails check $failed, expected $want: $message\n" unless $failed eq $want;
    add_row("$format-refused.tsv", $name, $bytes, $message);
    ++$refused_count{$format}{$failed};
}

sub declaration {
    my (%changed) = @_;
    my %fields = (%base, %changed);
    return print_value(map_value(map { entry($_, $fields{$_}) }
        grep { defined $fields{$_} } keys %fields)) . "\n";
}

sub limits {
    my (%changed) = @_;
    return map_value(map { entry($_, $changed{$_}) } grep { defined $changed{$_} }
        sort keys %changed);
}

sub changed_limits {
    return limits((map { $_ => integer(1) } @limits_keys), @_);
}

sub accept_declaration { return accepted('declaration', \&declaration_failure, @_); }
sub refuse_declaration { refused('declaration', \&declaration_failure, @_); }

my $mixed = encode_utf8(join('', map { chr($_) } (0xe9, 0x20ac, 0x1f600)));
my $escapes = "\"\\\n\t\r" . join('', map { chr($_) } (0 .. 8, 11, 12, 14 .. 31, 127));
my $short = accept_declaration('no-environment', declaration());
accept_declaration('one-environment', declaration(environments => strings('a')));
accept_declaration('several-environments', declaration(environments => strings(qw(a a- a0 b))));
accept_declaration('escapes-and-utf8', declaration(test => string($escapes . $mixed)));
my $name64 = 'a' x 64;
my $namespace255 = join('.', $name64, $name64, $name64, 'b' x 60);
accept_declaration('name-bounds', declaration(backend => string($name64),
    environments => strings('a', $name64), namespace => string($namespace255),
    scenario => string("$name64:$name64"), test => string(('t' x 246) . $mixed)));
accept_declaration('integer-bounds', declaration('grace-ms' => integer($number_bound),
    'soft-deadline-ms' => integer($number_bound), limits => changed_limits(depth => integer(10000),
        'memory-bytes' => integer($number_bound), 'processor-ms' => integer($number_bound))));
my @long_environment = map { sprintf('a%04d', $_) . ('x' x 59) } 0 .. 974;
my $long_base = declaration(environments => strings(@long_environment));
my $test_length = 1 + $declaration_bound - length($long_base);
accept_declaration('65535-bytes', declaration(
    environments => strings(@long_environment), test => string('t' x ($test_length - 1))));
my $large = accept_declaration('65536-bytes', declaration(
    environments => strings(@long_environment), test => string('t' x $test_length)));
die "declaration size fixture is off the bound\n" unless length($large) == $declaration_bound;
refuse_declaration('65537-bytes', 1, edit($large, -1, 0, ' '));

refuse_declaration('empty', 3, '');
refuse_declaration('two-values', 3, $short . "0\n");
refuse_declaration('second-value-not-data', 2, $short . "'0\n");
refuse_declaration('not-a-map', 4, "[0]\n");
refuse_declaration('invalid-utf8', 2, edit($short, index($short, '"a"') + 1, 1, "\xff"));
refuse_declaration('leading-zero', 2, $short =~ s/:grace-ms 1/:grace-ms 01/r);
refuse_declaration('unclosed-map', 2, edit($short, -2, 1, ''));
refuse_declaration('odd-map', 2, edit($short, -6, 4, ''));
refuse_declaration('extra-key', 5, declaration(extra => integer(1)));
refuse_declaration('extra-string-key', 5, edit($short, 1, 0, quoted('a') . ' 1 '));
refuse_declaration('missing-before-unknown', 5, declaration(backend => undef, extra => integer(1)));
refuse_declaration('unknown-canonical-first', 5, declaration(z => integer(1), a => integer(1)));
refuse_declaration('limits-extra-key', 7, declaration(limits => changed_limits(extra => integer(1))));
refuse_declaration('kind-before-limits', 6, declaration(test => integer(1), limits => limits()));
refuse_declaration('limits-before-range', 7, declaration(backend => string('!'), limits => limits()));
refuse_declaration('range-before-canonical', 8,
    edit(declaration(backend => string('!')), 1, 0, ' '));

my %wrong_kinds = (
    nil => value('nil', 'nil'), boolean => value('boolean', 'true'),
    integer => integer(1), ratio => value('ratio', '1/2'), double => value('double', '1.0'),
    string => string('a'), keyword => value('keyword', ':a'), symbol => value('symbol', 'a'),
    list => value('list', []), vector => vector(), map => map_value(), set => value('set', []),
);
for my $scope ('declaration', 'limits') {
    my @keys = $scope eq 'declaration' ? @declaration_keys : @limits_keys;
    for my $i (0 .. $#keys) {
        my $key = $keys[$i];
        my $prefix = $scope eq 'declaration' ? $key : "limits-$key";
        my $kind = $scope eq 'declaration' ? $declaration_kinds[$i] : 'integer';
        my $change = $scope eq 'declaration' ? sub { declaration($key => $_[0]) }
            : sub { declaration(limits => changed_limits($key => $_[0])) };
        refuse_declaration("$prefix-missing", $scope eq 'declaration' ? 5 : 7, $change->(undef));
        for my $replacement (sort keys %wrong_kinds) {
            next if $kind eq $replacement;
            refuse_declaration("$prefix-is-$replacement", $scope eq 'declaration' ? 6 : 7,
                $change->($wrong_kinds{$replacement}));
        }
        my $item = $scope eq 'declaration' ? $base{$key} : integer(1);
        my $pair = ":$key " . print_value($item);
        my $offset = index($short, $pair);
        my $pair_end = $offset + length($pair);
        refuse_declaration("$prefix-repeated", 2, edit($short, $pair_end, 0, " $pair"));
        my $first = $scope eq 'declaration' ? 1 : index($short, '{', 1) + 1;
        my $out_of_order;
        if ($i == 0) {
            my $next = ":$keys[1] " . print_value($scope eq 'declaration' ? $base{$keys[1]} : integer(1));
            my $after_next = $pair_end + 1 + length($next);
            $out_of_order = edit(edit($short, $after_next, 0, " $pair"), $offset, length($pair) + 1, '');
        } else {
            $out_of_order = edit(edit($short, $offset - 1, length($pair) + 1, ''), $first, 0, "$pair ");
        }
        refuse_declaration("$prefix-out-of-order", 9, $out_of_order);
    }
}
refuse_declaration('environment-element-not-string', 6, declaration(environments => vector(integer(1))));
for my $case (
    ['backend-empty', backend => ''], ['backend-uppercase', backend => 'A'],
    ['backend-utf8', backend => encode_utf8(chr(0xe9))],
    ['backend-65-bytes', backend => $name64 . 'a'], ['backend-leading-digit', backend => '0'],
    ['namespace-one-part', namespace => 'a'], ['namespace-empty-part', namespace => 'a..b'],
    ['namespace-65-byte-part', namespace => "$name64" . 'a.b'],
    ['namespace-256-bytes', namespace => $namespace255 . 'b'],
    ['scenario-no-colon', scenario => 'ab'], ['scenario-two-colons', scenario => 'a:b:c'],
    ['scenario-empty-left', scenario => ':b'], ['scenario-empty-right', scenario => 'a:'],
    ['scenario-long-left', scenario => "${name64}a:b"], ['scenario-long-right', scenario => "a:${name64}a"],
    ['test-empty', test => ''], ['test-256-bytes', test => ('t' x 247) . $mixed],
) {
    my ($id, $key, $text) = @$case;
    refuse_declaration($id, 8, declaration($key => string($text)));
}
for my $case (
    ['clock', 'clock'], ['log', 'log'], ['empty', ''], ['65-bytes', $name64 . 'a'],
    ['descending', 'b', 'a'], ['repeated', 'a', 'a'],
    ['invalid-name-before-order', 'b', 'a', 'log'],
) {
    my ($id, @names) = @$case;
    refuse_declaration("environment-$id", 8, declaration(environments => strings(@names)));
}
for my $key (qw(grace-ms soft-deadline-ms depth memory-bytes processor-ms)) {
    my $change = exists $base{$key} ? sub { declaration($key => integer($_[0])) }
        : sub { declaration(limits => changed_limits($key => integer($_[0]))) };
    refuse_declaration("$key-zero", 8, $change->(0));
    refuse_declaration("$key-negative", 8, $change->(-1));
    refuse_declaration("$key-above-maximum", 8, $change->($key eq 'depth' ? 10001 : $above_number_bound));
    if ($key eq 'depth') {
        refuse_declaration('depth-at-global-maximum', 8, $change->($number_bound));
        refuse_declaration('depth-above-global-maximum', 8, $change->($above_number_bound));
    }
}
refuse_declaration('missing-lf', 9, edit($short, -1, 1, ''));
refuse_declaration('second-space', 9, edit($short, index($short, ' '), 0, ' '));
refuse_declaration('comment', 9, edit($short, -1, 0, ';comment'));
refuse_declaration('discard', 9, "#_0 $short");
refuse_declaration('signed-integer', 9, $short =~ s/:grace-ms 1/:grace-ms +1/r);
refuse_declaration('integer-as-reducible-ratio', 9, $short =~ s/:grace-ms 1/:grace-ms 2\/2/r);

sub header {
    my ($magic, $bytes) = @_;
    return $1 if $bytes =~ /\A\Q$magic\E ($decimal)\n/;
    return;
}

my $paths_header = "test-host-paths 1\n";
sub host_paths { return $paths_header . join('', map { "$_\0" } @_); }

sub paths_failure {
    my ($bytes) = @_;
    return (1, 'longer than 1048576 bytes') if length($bytes) > $paths_bound;
    my $version = header('test-host-paths', $bytes);
    return (2, 'not a list of host paths') unless defined $version;
    return (3, "unknown host paths version $version") unless $version eq '1';
    my $rest = substr($bytes, length($paths_header));
    return if $rest eq '';
    return (4, 'truncated') unless substr($rest, -1) eq "\0";
    my @paths = split(/\0/, substr($rest, 0, -1), -1);
    @paths = ('') if !@paths;
    for my $i (0 .. $#paths) {
        my $path = $paths[$i];
        my $number = $i + 1;
        my @components = split('/', substr($path, 1), -1) if substr($path, 0, 1) eq '/';
        return (5, "path $number is not an absolute path")
            unless length($path) <= 4095 && @components
                && !grep { length($_) < 1 || length($_) > 255 || $_ eq '.' || $_ eq '..' } @components;
    }
    for my $i (1 .. $#paths) {
        return (6, 'path ' . ($i + 1) . ' is out of order') if $paths[$i] le $paths[$i - 1];
    }
    return;
}

sub accept_paths {
    my ($id, @paths) = @_;
    return accepted('host-paths', \&paths_failure, $id, host_paths(@paths), scalar @paths);
}
sub refuse_paths { refused('host-paths', \&paths_failure, @_); }

sub long_path {
    my ($first, $length) = @_;
    my $path = '/' . $first . ('x' x (255 - length($first)));
    $path .= '/' . ('x' x 255) while length($path) + 256 < $length;
    return $path . '/' . ('x' x ($length - length($path) - 1));
}

accept_paths('none');
my $one_path = accept_paths('one', '/a');
accept_paths('several', '/A', '/a', "/a\nb", '/a/b', "/\xff");
accept_paths('component-255-bytes', '/' . ('x' x 255));
accept_paths('path-4094-bytes', long_path('a', 4094));
accept_paths('path-4095-bytes', long_path('a', 4095));
my @full_paths = map { long_path(sprintf('%03d', $_), 4095) } 0 .. 254;
my $last_path_length = $paths_bound - length(host_paths(@full_paths)) - 1;
accept_paths('1048575-bytes', @full_paths, long_path('255', $last_path_length - 1));
my $full_paths = accept_paths('1048576-bytes', @full_paths, long_path('255', $last_path_length));
die "host paths size fixture is off the bound\n" unless length($full_paths) == $paths_bound;
refuse_paths('1048577-bytes', 1, edit($full_paths, -1, 0, 'x'));
refuse_paths('empty', 2, '');
refuse_paths('magic-byte', 2, edit($one_path, 0, 1, '?'));
refuse_paths('magic-space', 2, edit($one_path, length('test-host-paths'), 1, "\t"));
refuse_paths('magic-crlf', 2, edit($one_path, length($paths_header) - 1, 0, "\r"));
refuse_paths('magic-leading-zero', 2, edit($one_path, length($paths_header) - 2, 0, '0'));
refuse_paths('unknown-version', 3, edit($one_path, length($paths_header) - 2, 1, '2'));
refuse_paths('unknown-version-above-number-bound', 3,
    edit($one_path, length($paths_header) - 2, 1, $above_number_bound));
refuse_paths('unknown-version-many-digits', 3,
    edit($one_path, length($paths_header) - 2, 1, '9' x 64));
refuse_paths('without-final-nul', 4, edit($one_path, -1, 1, ''));
for my $case (
    ['empty-path', ''], ['root', '/'], ['relative', 'a'],
    ['final-slash', '/a/'], ['empty-component', '//a'], ['dot', '/.'], ['dot-dot', '/..'],
    ['component-256-bytes', '/' . ('x' x 256)], ['path-4096-bytes', long_path('a', 4096)],
) {
    my ($id, $path) = @$case;
    refuse_paths($id, 5, host_paths($path));
}
refuse_paths('empty-path-after-path', 5, host_paths('/a', ''));
refuse_paths('invalid-later-path-before-order', 5, host_paths('/b', '/a', 'c'));
refuse_paths('repeated-path', 6, host_paths('/a', '/a'));
refuse_paths('descending-path', 6, host_paths('/b', '/a'));

my $report_header = "test-report 1\n";
my %event_fields = (
    start => [qw(text text text text)], refused => ['text'], called => [],
    'step-begin' => ['text'], 'step-end' => ['text', 'returned|raised'], log => ['text'],
    operation => ['number', 'operation'], done => ['number', 'outcome'],
    'soft-deadline' => [], returned => [],
    error => [qw(keyword text text place)], frame => ['call|expansion', 'text', 'place'],
    'frames-omitted' => ['number'], cause => [qw(keyword text text place)],
    'causes-omitted' => ['number'], limit => ['time|memory|depth|grace'],
    lost => [qw(text number text)], defect => ['text'],
    end => ['pass|failure|infrastructure-error|timeout'],
);
my %operation_fields = (
    start => ['text'], run => [qw(text number text)],
    'read-file' => [qw(text number text)], 'read-bytes' => [qw(text number text)],
    end => [qw(text number)], sleep => ['number'],
);
my %outcome_fields = (
    started => [['number']], exited => [[('number') x 5]], signaled => [[('number') x 5]],
    ok => [[], ['number']], error => [[qw(keyword text)]], interrupted => [[]], lost => [[]],
);

sub grammar {
    my ($name, @fields) = @_;
    return unless exists $event_fields{$name};
    if ($name eq 'operation') {
        my $word = $fields[1][0];
        return defined($word) && exists($operation_fields{$word})
            ? [ 'number', $word, @{$operation_fields{$word}} ] : undef;
    }
    if ($name eq 'done') {
        my $word = $fields[1][0];
        return unless defined($word) && exists $outcome_fields{$word};
        for my $form (@{$outcome_fields{$word}}) {
            return ['number', $word, @$form] if @fields == @$form + 2;
        }
        return;
    }
    return $event_fields{$name};
}

sub event_parts {
    my ($time, $name, @values) = @_;
    my $schema = grammar($name, map { [$_] } @values);
    die "$name: inconsistent event fixture\n" unless $schema && @$schema == @values;
    my @fields;
    for my $i (0 .. $#values) {
        my ($kind, $value) = ($schema->[$i], $values[$i]);
        if ($kind eq 'text') {
            push @fields, quoted(cut_text($value, $text_bound));
        } elsif ($kind eq 'place' && defined $value) {
            my ($source, $line, $column) = @$value;
            my $suffix = ":$line:$column";
            push @fields, quoted(cut_text($source, $text_bound - length($suffix)) . $suffix);
        } else {
            push @fields, defined $value ? $value : '-';
        }
    }
    return ($time, $name, @fields);
}

sub event_line { return join(' ', event_parts(@_)) . "\n"; }

sub read_fields {
    my ($rest) = @_;
    my @fields;
    pos($rest) = 0;
    while (pos($rest) < length($rest)) {
        return unless $rest =~ /\G /gc;
        if (substr($rest, pos($rest), 1) eq '"') {
            my $start = pos($rest);
            # Find the field boundary independently of whether its escapes are legal.
            if ($rest =~ /\G"(?:[^"\\]|\\.)*"[^ ]*/gcs) {
                push @fields, [substr($rest, $start, pos($rest) - $start), 'quoted'];
            } else {
                push @fields, [substr($rest, $start), 'quoted'];
                last;
            }
        } else {
            return unless $rest =~ /\G([^ ]+)/gc;
            push @fields, [$1, 'bare'];
        }
    }
    return \@fields;
}

sub event_failure {
    my ($line, $previous) = @_;
    return ('no time') unless $line =~ s/\A($decimal) //;
    my $time = $1;
    return ('no time') if unsigned_compare($time, $number_bound) > 0;
    return ('time goes back') if unsigned_compare($time, $previous) < 0;
    $line =~ s/\A([^ ]*)//;
    my $name = $1;
    return ('unknown event') unless exists $event_fields{$name};
    my $fields = read_fields($line);
    return ('wrong fields') unless $fields;
    my $schema = grammar($name, @$fields);
    return ('wrong fields') unless $schema && @$schema == @$fields;
    my $malformed = 0;
    for my $i (0 .. $#$fields) {
        my ($raw, $form) = @{$fields->[$i]};
        my $kind = $schema->[$i];
        if ($kind eq 'text' || $kind eq 'place') {
            next if $kind eq 'place' && $raw eq '-';
            return ('wrong fields') unless $form eq 'quoted';
            my $text;
            my $decoded = $raw =~ /\A(?:$scalar)*\z/ && eval {
                pos($raw) = 0;
                $text = read_string(\$raw);
                pos($raw) == length($raw);
            };
            if (!$decoded || length($text) > $text_bound || quoted($text) ne $raw) {
                $malformed = 1;
            } elsif ($kind eq 'place') {
                return ('wrong fields') unless $text =~ /\A(.+):([1-9][0-9]*):([1-9][0-9]*)\z/s
                    && unsigned_compare($2, $number_bound) <= 0
                    && unsigned_compare($3, $number_bound) <= 0;
            }
        } elsif ($kind eq 'keyword') {
            return ('wrong fields') unless $raw =~ /\A$keyword\z/;
        } elsif ($kind eq 'number') {
            return ('wrong fields') unless $raw =~ /\A$decimal\z/
                && unsigned_compare($raw, $number_bound) <= 0;
        } else {
            return ('wrong fields') unless grep { $raw eq $_ } split(/\|/, $kind);
        }
    }
    return ('malformed text') if $malformed;
    return (undef, $time, $name);
}

sub report_failure {
    my ($bytes) = @_;
    my $version = header('test-report', $bytes);
    return ('header', 'not a test report') unless defined $version;
    return ('version', "unknown report version $version") unless $version eq '1';
    my $rest = substr($bytes, length($report_header));
    my ($number, $previous, $finished) = (1, '0', 0);
    while ($rest =~ /([^\n]*)\n/g) {
        my ($message, $time, $name) = event_failure($1, $previous);
        ++$number;
        return ($message, "line $number: $message") if defined $message;
        return ('after end', "line $number: event after the end") if $finished;
        $finished = $name eq 'end';
        $previous = $time;
    }
    return;
}

sub accept_report {
    my ($id, $tail, @events) = @_;
    my $finished = @events && $events[-1][1] eq 'end' ? 'finished' : 'unfinished';
    return accepted('report', \&report_failure, $id,
        $report_header . join('', map { event_line(@$_) } @events) . $tail, scalar @events, $finished);
}
sub refuse_report { refused('report', \&report_failure, @_); }

my $args = print_value(vector(string('a b'), string("x\n"), string($mixed)));
my $data = print_value(map_value(entry('z', vector(integer(-9), vector(string($mixed)))),
    entry('a/b', string("\0")), entry('a', integer(1))));
my $source = 'source:part';
my $max = $number_bound;
my $long_text = 'x' x $text_bound;
my $long_place = ['s' x ($text_bound - length(":$max:$max")), $max, $max];
my $long_arguments = print_value(vector(string('x' x ($text_bound - 4))));
my $long_data = print_value(map_value(entry('a', string('x' x ($text_bound - 7)))));
my @small_events = (
    [0, start => 'a:b', 'a.b', 't', 'a'], [0, refused => ''], [0, 'called'],
    [0, 'step-begin', ''], [0, 'step-end', '', 'returned'], [0, log => ''],
    [0, operation => 1, start => 'a'], [0, operation => 1, run => 'a', 1, '[]'],
    [0, operation => 1, 'read-file', 'a', 1, '.'], [0, operation => 1, 'read-bytes', 'a', 1, '.'],
    [0, operation => 1, end => 'a', 1], [0, operation => 1, sleep => 0],
    [0, done => 1, started => 1], [0, done => 1, exited => 0, 0, 0, 0, 0],
    [0, done => 1, signaled => 1, 0, 0, 0, 0], [0, done => 1, ok => 0], [0, done => 1, 'ok'],
    [0, done => 1, error => ':a', ''], [0, done => 1, 'interrupted'], [0, done => 1, 'lost'],
    [0, 'soft-deadline'], [0, 'returned'], [0, error => ':a', '', '{}', undef],
    [0, frame => call => '', undef], [0, 'frames-omitted', 1],
    [0, cause => ':a', '', '{}', undef], [0, 'causes-omitted', 1],
    [0, limit => 'time'], [0, lost => 'a', 1, ''], [0, defect => ''], [0, end => 'pass'],
);
my @large_events = (
    [$max, start => ($long_text) x 4], [$max, refused => $long_text], [$max, 'called'],
    [$max, 'step-begin', $long_text], [$max, 'step-end', $long_text, 'raised'], [$max, log => $long_text],
    [$max, operation => $max, start => $long_text],
    [$max, operation => $max, run => $long_text, $max, $long_arguments],
    [$max, operation => $max, 'read-file', $long_text, $max, $long_text],
    [$max, operation => $max, 'read-bytes', $long_text, $max, $long_text],
    [$max, operation => $max, end => $long_text, $max], [$max, operation => $max, sleep => $max],
    [$max, done => $max, started => $max], [$max, done => $max, exited => ($max) x 5],
    [$max, done => $max, signaled => ($max) x 5], [$max, done => $max, ok => $max], [$max, done => $max, 'ok'],
    [$max, done => $max, error => ':test/failure', $long_text],
    [$max, done => $max, 'interrupted'], [$max, done => $max, 'lost'],
    [$max, 'soft-deadline'], [$max, 'returned'], [$max, error => ':test/failure', $long_text, $long_data, $long_place],
    [$max, frame => expansion => $long_text, $long_place], [$max, 'frames-omitted', $max],
    [$max, cause => ':test/failure', $long_text, $long_data, $long_place], [$max, 'causes-omitted', $max],
    [$max, limit => 'memory'], [$max, lost => $long_text, $max, $long_text],
    [$max, defect => $long_text], [$max, end => 'timeout'],
);
sub case_name {
    my ($event) = @_;
    return join('-', $event->[1], $event->[3], ($event->[3] eq 'ok'
        ? (@$event == 4 ? 'unit' : 'bytes') : ())) if $event->[1] eq 'operation' || $event->[1] eq 'done';
    return $event->[1];
}

for my $i (0 .. $#small_events) {
    my $id = case_name($small_events[$i]);
    accept_report("$id-minimum", '', $small_events[$i]);
    accept_report("$id-maximum", '', $large_events[$i]);
}
accept_report('header-only', '');
accept_report('other-limits', '', [0, limit => 'depth'], [1, limit => 'grace']);
accept_report('end-failure', '', [0, end => 'failure']);
accept_report('end-infrastructure-error', '', [0, end => 'infrastructure-error']);
accept_report('mixed-escaped-text', '', [0, log => $escapes . $mixed]);
accept_report('canonical-field-values', '',
    [2, operation => 3, run => 'a', 1, $args],
    [4, error => ':test/failure', "one\ntwo", $data, [$source, 1, 2]]);
accept_report('distinct-numeric-fields', '',
    [1, done => 2, exited => 3, 5, 7, 11, 13],
    [2, done => 17, signaled => 19, 23, 29, 31, 37],
    [3, done => 41, started => 43], [4, lost => 'a', 47, 'diagnostic']);
accept_report('text-4095-bytes', '', [0, log => 'x' x 4095]);
accept_report('text-4096-bytes-before-escaping', '', [0, log => "\0" x 4096]);
accept_report('text-4097-bytes-cut-inside-scalar', '', [0, log =>
    ('x' x 4092) . encode_utf8(chr(0x1f600)) . 'z']);
accept_report('text-4097-ascii-bytes-cut', '', [0, log => 'x' x 4097]);
my $place_prefix = 'source:part:';
my $place_at_bound = $place_prefix . ('s' x 4077);
my $place_above_bound = $place_at_bound . 's';
my $place_above_bound_utf8 = $place_prefix . ('s' x 4072) . encode_utf8(chr(0x1f600)) . 'xy';
accept_report('place-at-4096-bytes', '', [0, frame => call => 'frame', [$place_at_bound, 12, 345]]);
accept_report('place-4097-ascii-bytes-cut', '',
    [0, error => ':type', 'error', '{}', [$place_above_bound, 12, 345]]);
accept_report('place-4097-bytes-cut-inside-scalar', '',
    [0, cause => ':type', 'cause', '{}', [$place_above_bound_utf8, 12, 345]]);
my @short_events = ([0, 'called'], [1, log => "a b\n"], [2, end => 'pass']);
my $short_report = accept_report('short-complete', '', @short_events);
my $offset = 0;
for my $cut (0 .. length($short_report) - 1) {
    my $id = sprintf('short-cut-%02d', $cut);
    my $prefix = substr($short_report, 0, $cut);
    if ($cut < length($report_header)) {
        refuse_report($id, 'header', $prefix);
    } else {
        my $count = ($prefix =~ tr/\n/\n/) - 1;
        accept_report($id, substr($prefix, rindex($prefix, "\n") + 1), @short_events[0 .. $count - 1]);
    }
}
accept_report('tail-after-end', " \xff", @short_events);

for my $difference (-1, 0, 1) {
    my @trace = ([0, error => ':type', 'error', '{}', undef],
        map { [0, frame => call => "f$_", undef] } 1 .. (64 + ($difference < 0 ? -1 : 0)));
    push @trace, [0, 'frames-omitted', 1] if $difference > 0;
    for my $i (1 .. (8 + ($difference < 0 ? -1 : 0))) {
        push @trace, [0, cause => ':type', "cause$i", '{}', undef];
        push @trace, [0, frame => expansion => "cause-frame$i", undef];
    }
    push @trace, [0, 'causes-omitted', 1] if $difference > 0;
    push @trace, [0, end => 'failure'];
    my $position = $difference < 0 ? 'below' : $difference > 0 ? 'over' : 'at';
    accept_report("trace-$position-both-bounds", '', @trace);
}
accept_report('trace-unbounded-by-format', '', [0, error => ':type', 'error', '{}', undef],
    (map { [0, frame => call => "f$_", undef] } 1 .. 65),
    (map { [0, cause => ':type', "cause$_", '{}', undef] } 1 .. 9),
    [0, end => 'failure']);

for my $i (0 .. length($report_header) - 1) {
    refuse_report(sprintf('header-byte-%02d-replaced', $i + 1), 'header',
        edit($short_report, $i, 1, '?'));
}
for my $version (0, 2, $above_number_bound, '9' x 64) {
    refuse_report("version-$version", 'version', edit($short_report, length($report_header) - 2, 1, $version));
}
refuse_report('header-leading-zero', 'header', edit($short_report, length($report_header) - 2, 0, '0'));
refuse_report('header-crlf', 'header', edit($short_report, length($report_header) - 1, 0, "\r"));
refuse_report('backwards-time', 'time goes back', $short_report =~ s/0 called/2 called/r);
refuse_report('time-before-event-name', 'time goes back', $short_report =~ s/0 called\n1 log/2 called\n1 ???/r);
refuse_report('leading-zero-time', 'no time', $short_report =~ s/0 called/00 called/r);
refuse_report('missing-time', 'no time', $short_report =~ s/0 called/called/r);
refuse_report('signed-time', 'no time', $short_report =~ s/0 called/+0 called/r);
refuse_report('time-above-maximum', 'no time', $report_header . "$above_number_bound called\n");
refuse_report('event-after-end', 'after end', $short_report . event_line(2, 'called'));
refuse_report('second-end', 'after end', $short_report . event_line(2, end => 'pass'));
refuse_report('malformed-text-after-end', 'malformed text', $short_report . "2 log \"a\"b\n");
refuse_report('wrong-fields-after-end', 'wrong fields', $short_report . "2 log \"a\" \"b\n");

my %number_names = (
    'operation-start' => ['ordinal'],
    'operation-run' => ['ordinal', undef, undef, 'start'],
    'operation-read-file' => ['ordinal', undef, undef, 'start'],
    'operation-read-bytes' => ['ordinal', undef, undef, 'start'],
    'operation-end' => ['ordinal', undef, undef, 'start'],
    'operation-sleep' => ['ordinal', undef, 'milliseconds'],
    'done-started' => ['ordinal', undef, 'start'],
    'done-exited' => ['ordinal', undef, qw(status stdout-offset stdout-length stderr-offset stderr-length)],
    'done-signaled' => ['ordinal', undef, qw(signal stdout-offset stdout-length stderr-offset stderr-length)],
    'done-ok-bytes' => ['ordinal', undef, 'bytes'],
    'done-ok-unit' => ['ordinal'],
    'done-error' => ['ordinal'],
    'done-interrupted' => ['ordinal'],
    'done-lost' => ['ordinal'],
    'frames-omitted' => ['count'],
    'causes-omitted' => ['count'],
    lost => [undef, 'start'],
);
for my $event (@large_events) {
    my $id = case_name($event);
    my $schema = grammar($event->[1], map { [$_] } @$event[2 .. $#$event]);
    my @parts = event_parts(@$event);
    for my $i (0 .. $#$schema) {
        next unless $schema->[$i] eq 'number';
        my $label = $number_names{$id}[$i] // die "$id: missing name for number field $i\n";
        my @overflow = @parts;
        $overflow[$i + 2] = $above_number_bound;
        refuse_report("$id-$label-above-maximum", 'wrong fields',
            $report_header . join(' ', @overflow) . "\n");
    }
}

for my $event (@small_events) {
    my $id = case_name($event);
    my $line = event_line(@$event);
    my $schema = grammar($event->[1], map { [$_] } @$event[2 .. $#$event]);
    # This family's fields never contain embedded spaces.
    my $separator = 0;
    while ($line =~ / /g) {
        my $at = pos($line) - 1;
        my $check = $separator == 0 ? 'no time' : $separator == 1 ? 'unknown event' : 'wrong fields';
        my $replacement = edit($line, $at, 1, '?');
        refuse_report("$id-separator-$separator-replaced", $check, $report_header . $replacement);
        ++$separator;
    }
    my $name_at = length($event->[0]) + 1;
    refuse_report("$id-event-name-byte", 'unknown event',
        $report_header . edit($line, $name_at, 1, '?'));
    my $without_lf = edit($line, -1, 1, "\r");
    # An unclosed final line is dropped. For a non-end event the same byte
    # replacement also merges it with a following complete line.
    if ($event->[1] ne 'end') {
        refuse_report("$id-lf-replaced-before-next-line", @$schema ? 'wrong fields' : 'unknown event',
            $report_header . $without_lf . "0 called\n");
    }
    accept_report("$id-lf-replaced-at-eof", $without_lf);
    for my $i (0 .. $#$schema) {
        my $kind = $schema->[$i];
        next if $kind eq 'text' || $kind eq 'place';
        my @parts = split(' ', substr($line, 0, -1));
        $parts[$i + 2] = $kind eq 'number' ? '-1' : '?';
        refuse_report("$id-field-$i-wrong-kind", 'wrong fields', $report_header . join(' ', @parts) . "\n");
    }
}
my $log = event_line(0, log => 'x');
for my $case (
    ['raw-control', "\0"], ['invalid-utf8', "\xff"], ['noncanonical-escape', '\u0078'],
    ['unknown-escape', '\q'], ['surrogate-escape', '\ud800'], ['truncated-escape', '\u00'],
) {
    my ($id, $replacement) = @$case;
    refuse_report("text-$id", 'malformed text', $report_header . edit($log, index($log, '"x"') + 1, 1, $replacement));
}
refuse_report('text-4097-bytes-uncut', 'malformed text', $report_header . '0 log ' . quoted('x' x 4097) . "\n");
refuse_report('text-unterminated', 'malformed text', $report_header . edit($log, -2, 1, ''));
refuse_report('text-suffix-after-quote', 'malformed text', $report_header . "0 log \"a\"b\n");
refuse_report('fields-extra-unclosed-text', 'wrong fields', $report_header . "0 log \"a\" \"b\n");
refuse_report('fields-wrong-word-before-malformed-text', 'wrong fields',
    $report_header . "0 frame wrong \"\\q\" -\n");
refuse_report('fields-wrong-word-after-malformed-text', 'wrong fields',
    $report_header . "0 step-end \"\\q\" wrong\n");
refuse_report('text-bare', 'wrong fields', $report_header . "0 log x\n");
refuse_report('text-extra-field', 'wrong fields', $report_header . edit($log, -1, 0, ' x'));
refuse_report('text-second-space', 'wrong fields', $report_header . edit($log, 6, 0, ' '));
refuse_report('text-raw-lf', 'malformed text', $report_header . edit($log, 7, 1, "\n"));
refuse_report('wrong-place', 'wrong fields', $report_header . "0 frame call \"\" \"source:1\"\n");
refuse_report('wrong-place-zero-line', 'wrong fields', $report_header . "0 frame call \"\" \"source:0:1\"\n");
refuse_report('wrong-place-zero-column', 'wrong fields', $report_header . "0 frame call \"\" \"source:1:0\"\n");
refuse_report('wrong-place-empty-source', 'wrong fields', $report_header . "0 frame call \"\" \":1:1\"\n");
refuse_report('place-malformed-escape-and-zero-line', 'malformed text',
    $report_header . "0 frame call \"frame\" \"\\q:0:1\"\n");
refuse_report('place-noncanonical-escape-and-zero-line', 'malformed text',
    $report_header . "0 frame call \"frame\" \"\\u0078:0:1\"\n");
refuse_report('place-too-long-without-coordinates', 'malformed text',
    $report_header . '0 frame call "frame" ' . quoted('x' x 4097) . "\n");
refuse_report('place-4097-bytes-uncut', 'malformed text',
    $report_header . '0 frame call "frame" ' . quoted("$place_above_bound:12:345") . "\n");
for my $event (grep { $_->[1] eq 'frame' || $_->[1] eq 'error' || $_->[1] eq 'cause' } @large_events) {
    my @parts = event_parts(@$event);
    my $source = $event->[-1][0];
    for my $coordinate ('line', 'column') {
        my ($line, $column) = $coordinate eq 'line' ? ($above_number_bound, $max) : ($max, $above_number_bound);
        $parts[-1] = quoted("$source:$line:$column");
        refuse_report("$event->[1]-place-$coordinate-above-maximum", 'wrong fields',
            $report_header . join(' ', @parts) . "\n");
    }
}

my %checks = (
    declaration => [1 .. 9], 'host-paths' => [1 .. 6],
    report => ['header', 'version', 'no time', 'time goes back', 'unknown event',
        'wrong fields', 'malformed text', 'after end'],
);
for my $format (sort keys %checks) {
    for my $check (@{$checks{$format}}) {
        die "$format: missing refused vector for check $check\n" unless $refused_count{$format}{$check};
    }
}

for my $file (sort keys %vectors) {
    my $path = "$output_dir/$file";
    open my $output, '>:raw', $path or die "$path: $!";
    for my $name (sort keys %{$vectors{$file}}) {
        print {$output} join("\t", $name, @{$vectors{$file}{$name}}), "\n" or die "$path: $!";
    }
    close $output or die "$path: $!";
}
