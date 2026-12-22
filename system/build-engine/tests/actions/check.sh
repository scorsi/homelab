#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
    printf 'usage: check.sh /absolute/path/to/cas-test-tool /absolute/work/directory\n' >&2
    exit 2
fi

fail() {
    printf 'FAIL %s\n' "$*" >&2
    exit 1
}

pass() {
    printf 'PASS %s\n' "$*"
}

here=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
decoder=$here/decode.pl
tool=$1
case "$tool" in
    /*) [ -x "$tool" ] || fail "hash tool is not executable: $tool" ;;
    *) fail 'hash tool path must be absolute' ;;
esac
umask 077
work=$(perl -MCwd=abs_path -MFile::Temp=tempdir -e '
    my ($checkout, $work) = @ARGV;
    $checkout = abs_path($checkout);
    $work =~ m{\A/} && -d $work or die "WORK must be an existing absolute directory\n";
    $work = abs_path($work);
    defined $work && $work ne $checkout && index($work, "$checkout/") != 0
        or die "WORK must be outside the checkout\n";
    print tempdir("actions.XXXXXXXX", DIR => $work);
' "$here/../../../.." "$2") || fail 'create fresh work directory'

tab=$(printf '\t')
while IFS="$tab" read -r variant label id hex key; do
    dir=$work/vectors/$variant/${label%:*}/${label#*:}
    file=$dir/$id.action
    mkdir -p "$dir" || fail "mkdir $dir"
    perl -e 'print pack("H*", $ARGV[0])' "$hex" > "$file" || fail "write $variant $label $id"
    printf '%s\n' "$key" > "$dir/$id.key"
    perl "$decoder" decode --hash-tool "$tool" "$file" > "$work/dump" &&
        grep -Fqx "key $key" "$work/dump" &&
        perl "$decoder" reencode "$file" > "$work/reencoded.action" &&
        cmp "$file" "$work/reencoded.action" ||
        fail "vector $variant $label $id (decode, key or round trip)"
    pass "vector $variant $label $id (decode, key and round trip)"
done < "$here/../vectors/expected.tsv"

base_lib=$work/vectors/base/vectors/lib/compile.action
producer_lib=$work/vectors/producer/vectors/lib/compile.action
base_stat=$work/vectors/base/vectors/stat/compile.action
base_run=$work/vectors/base/vectors/check/run.action
base_key=$(cat "${base_lib%.action}.key")
producer_key=$(cat "${producer_lib%.action}.key")
run_key=$(cat "${base_run%.action}.key")

perl "$decoder" decode "$base_lib" "$base_run" > "$work/dump" || fail 'decode field examples'
# Action layout and the documented vectors for vectors:lib compile and vectors:check run.
cat > "$work/fields" <<'EOF'
toolchain "rust"
toolchain-identity 22da67cb742ce73bb790ba6a080e4120681d71515e7f4d3d5f395a04d7806f9a
runner blob,55,b3:8075d20e654a3f9543a460900288be87592a0aebae296e1580689f062db17ece
platform "x86_64-unknown-linux-gnu"
policy local scratch-root "/homelab-action-vector-scratch"
step 0 program launcher
step 0 program mounted "test"
step 0 cwd "work"
step 0 stdin null
step 0 stdout "out/stdout"
step 0 stderr "out/stderr"
step 0 arg 0 atom literal "--edition=2024"
step 0 arg 6 atom mount "work/lib.rs"
step 0 arg 8 atom output "libvec_lib.rlib"
variable "LC_ALL" "C"
inputs file "work/lib.rs" executable 0 ref blob,33,b3:bd96667b3d816c356859e8c7a5684c1af1a0309302540a4e5d43eee8a243ac62
output "libvec_lib.rlib" kind opaque "rust" "rlib" role "vec_lib" abi absent executable 0 source file "out/libvec_lib.rlib"
output "stderr" kind log role "stderr" abi absent executable 0 source stderr 0
output "stdout" kind log role "stdout" abi absent executable 0 source stdout 0
EOF
while IFS= read -r line; do
    grep -Fqx "$line" "$work/dump" || fail "missing decoded field: $line"
done < "$work/fields"
pass 'documented decoded fields'

perl - "$work" "$base_lib" "$base_stat" "$base_run" <<'PERL' || fail 'generate mutation fixtures'
use strict;
use warnings;

my ($work, $lib_file, $stat_file, $run_file) = @ARGV;
sub bytes {
    open my $input, '<:raw', $_[0] or die "$_[0]: $!";
    local $/;
    return scalar <$input>;
}
sub write_fixture {
    my ($name, $value) = @_;
    open my $output, '>:raw', "$work/$name.action" or die "$name: $!";
    print {$output} $value or die "$name: $!";
    close $output or die "$name: $!";
}
sub str { return pack('V', length($_[0])) . $_[0]; }
sub locate {
    my ($bytes, $needle) = @_;
    my $offset = index($bytes, $needle);
    $offset >= 0 && index($bytes, $needle, $offset + 1) < 0 or die "expected a unique byte pattern";
    return $offset;
}

my $lib = bytes($lib_file);
write_fixture('truncated', substr($lib, 0, -1));
write_fixture('trailing', $lib . "\0");

my $version = $lib;
substr($version, 5, 1, "\x01");
write_fixture('version', $version);

my $first_arg = pack('V', 1) . "\x01" . str('--edition=2024');
my $atom_offset = locate($lib, $first_arg) + 4;
my $unknown = $lib;
substr($unknown, $atom_offset, 1, "\xff");
write_fixture('unknown', $unknown);

my $steps_start = pack('VCV', 1, 1, 9) . $first_arg;
my $empty_steps = $lib;
substr($empty_steps, locate($lib, $steps_start), 4, pack('V', 0));
write_fixture('empty-steps', $empty_steps);

my $env_first = str('LC_ALL') . str('C');
my $env_second = str('PATH') . str('/nonexistent/bin');
my $env_pair = $env_first . $env_second;
my $env_offset = locate($lib, $env_pair);
my $unsorted_env = $lib;
substr($unsorted_env, $env_offset, length($env_pair), $env_second . $env_first);
write_fixture('unsorted-environment', $unsorted_env);
my $duplicate_env = $lib;
substr($duplicate_env, $env_offset, length($env_pair), $env_first . $env_first);
write_fixture('duplicate-environment', $duplicate_env);

my $stat = bytes($stat_file);
my $first_path = str('work/data/b.txt');
my $second_path = str('work/data/deep/c.rs');
my $input_offset = locate($stat, pack('V', 3) . $first_path) + 4;
my $first_size = length($first_path) + 1 + 42; # executable flag and reference
my $second_size = length($second_path) + 1 + 42;
my $first_input = substr($stat, $input_offset, $first_size);
my $second_input = substr($stat, $input_offset + $first_size, $second_size);
index($second_input, $second_path) == 0 or die "unexpected second input path";
my $unsorted_inputs = $stat;
substr($unsorted_inputs, $input_offset, $first_size + $second_size, $second_input . $first_input);
write_fixture('unsorted-inputs', $unsorted_inputs);
my $flag = $stat;
substr($flag, $input_offset + length($first_path), 1, "\x02");
write_fixture('executable-flag', $flag);

my $argument = $lib;
my $literal_offset = locate($lib, str('--edition=2024')) + 4;
substr($argument, $literal_offset, length('--edition=2024'), '--edition=2021');
write_fixture('changed-argument', $argument);

my $run = bytes($run_file);
my $consumed_prefix = str('test') . pack('CCQ<C', 1, 1, length('vector test executable'), 1);
my $digest_offset = locate($run, $consumed_prefix) + length($consumed_prefix);
my $consumed = $run;
substr($consumed, $digest_offset, 1, pack('C', unpack('C', substr($run, $digest_offset, 1)) ^ 1));
write_fixture('changed-consumed', $consumed);
PERL

refuse() {
    problem=$1
    expected_error=$2
    file=$work/$problem.action
    if perl "$decoder" decode "$file" > "$work/stdout" 2> "$work/stderr"; then
        fail "accepted $problem"
    fi
    grep -Fq "$file: offset " "$work/stderr" &&
        grep -Fq "$expected_error" "$work/stderr" || fail "unexpected diagnostic for $problem"
    pass "refused $problem"
}

refuse truncated 'truncated output file'
refuse trailing 'trailing bytes'
refuse version 'expected Action v2 header'
refuse unknown 'unknown argument atom tag'
refuse empty-steps 'empty step list'
refuse unsorted-environment 'environment not strictly sorted by name'
refuse duplicate-environment 'environment not strictly sorted by name'
refuse unsorted-inputs 'inputs not strictly sorted by path'
refuse executable-flag 'unknown executable flag'

# Compute keys for synthetic actions directly from their mutated bytes.
synthetic_key() {
    answer=$(perl -e 'print "homelab-build-action-key\0"; print while <>' "$1" | "$tool" hash-blob) ||
        fail "hash $1"
    printf '%s\n' "${answer#b3:}"
}

arg_key=$(synthetic_key "$work/changed-argument.action")
consumed_key=$(synthetic_key "$work/changed-consumed.action")

emit_action() {
    side=$1 label=$2 id=$3 source=$4 key=$5
    dir=$work/$side/${label%:*}/${label#*:}
    mkdir -p "$dir" && cp "$source" "$dir/$id.action" &&
        printf 'action %s %s %s\n' "$label" "$id" "$key" >> "$work/$side.report" ||
        fail "emit $side $label $id"
}

emit_action base vectors:diff same "$base_lib" "$base_key"
printf 'pending vectors:diff same\n' >> "$work/base.report"
emit_action head vectors:diff same "$base_lib" "$base_key"
emit_action base vectors:input compile "$base_lib" "$base_key"
emit_action head vectors:input compile "$producer_lib" "$producer_key"
emit_action base vectors:diff arg "$base_lib" "$base_key"
emit_action head vectors:diff arg "$work/changed-argument.action" "$arg_key"
emit_action base vectors:diff consumed "$base_run" "$run_key"
emit_action head vectors:diff consumed "$work/changed-consumed.action" "$consumed_key"
emit_action base vectors:diff only-base "$base_lib" "$base_key"
emit_action head vectors:diff only-head "$base_lib" "$base_key"
emit_action base vectors:diff pending-head "$base_lib" "$base_key"
emit_action head vectors:diff pending-base "$base_lib" "$base_key"
cat >> "$work/base.report" <<'EOF'
pending vectors:diff pending-base
pending vectors:diff pending-both
pending vectors:diff only-base-pending
EOF
cat >> "$work/head.report" <<'EOF'
pending vectors:diff pending-both
pending vectors:diff pending-head
pending vectors:diff only-head-pending
EOF

cat > "$work/compare.expected" <<EOF
changed vectors:diff arg $base_key $arg_key field:steps
changed vectors:diff consumed $run_key $consumed_key consumed:test
only-base vectors:diff only-base $base_key
only-base vectors:diff only-base-pending pending
only-head vectors:diff only-head $base_key
only-head vectors:diff only-head-pending pending
pending-base vectors:diff pending-base $base_key
pending vectors:diff pending-both
pending-head vectors:diff pending-head $base_key
same vectors:diff same $base_key
changed vectors:input compile $base_key $producer_key input:work/lib.rs
EOF
summary='summary same=1 changed=3 only-base=2 only-head=2 pending=1 pending-base=1 pending-head=1'
set -- "$work/base" "$work/base.report" "$work/head" "$work/head.report"
perl "$decoder" compare --hash-tool "$tool" "$@" > "$work/stdout" 2> "$work/stderr" &&
    cmp "$work/compare.expected" "$work/stdout" &&
    [ "$(cat "$work/stderr")" = "$summary" ] || fail 'compare classifications and counts'
pass 'compare classifications and counts'

status=0
perl "$decoder" compare --require-input-change --hash-tool "$tool" "$@" \
    > "$work/stdout" 2> "$work/stderr" || status=$?
printf 'changed vectors:diff arg %s %s field:steps\n%s\n' "$base_key" "$arg_key" "$summary" \
    > "$work/compare.stderr.expected"
[ "$status" -eq 1 ] && cmp "$work/compare.expected" "$work/stdout" &&
    cmp "$work/compare.stderr.expected" "$work/stderr" || fail 'require input change rejects steps only'
pass 'require input change rejects steps only'

emit_action input-base vectors:input compile "$base_lib" "$base_key"
emit_action input-head vectors:input compile "$producer_lib" "$producer_key"
emit_action input-base vectors:input run "$base_run" "$run_key"
emit_action input-head vectors:input run "$work/changed-consumed.action" "$consumed_key"
perl "$decoder" compare --require-input-change --hash-tool "$tool" \
    "$work/input-base" "$work/input-base.report" "$work/input-head" "$work/input-head.report" \
    > "$work/stdout" 2> "$work/stderr" || fail 'require input change accepts inputs and consumed files'
pass 'require input change accepts inputs and consumed files'

refuse_plan() {
    problem=$1
    expected_error=$2
    shift 2
    if perl "$decoder" compare "$@" > "$work/stdout" 2> "$work/stderr"; then
        fail "accepted $problem"
    fi
    grep -Fq "$expected_error" "$work/stderr" || fail "unexpected diagnostic for $problem"
    pass "refused $problem"
}

mkdir "$work/empty"
touch "$work/empty.report"
refuse_plan 'missing action file' 'missing action file' \
    "$work/empty" "$work/input-base.report" "$work/empty" "$work/empty.report"
refuse_plan 'unreported action file' 'action file has no action line' \
    "$work/input-base" "$work/empty.report" "$work/empty" "$work/empty.report"

emit_action inconsistent vectors:input compile "$producer_lib" "$base_key"
emit_action inconsistent vectors:input run "$base_run" "$run_key"
refuse_plan 'equal keys with different bytes' 'different action bytes' \
    "$work/input-base" "$work/input-base.report" "$work/inconsistent" "$work/inconsistent.report"
refuse_plan 'incorrect report key' 'differs from' --hash-tool "$tool" \
    "$work/inconsistent" "$work/inconsistent.report" "$work/empty" "$work/empty.report"

pass 'action decoder self-test'
