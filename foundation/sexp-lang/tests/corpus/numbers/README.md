# Number vectors

Expected values for `tests/number_test.ml`, the acceptance tests of `Sexp_number` and `Sexp_budget`
(milestone M0004, acceptance criterion 12). Every value here was derived without any implementation
of those modules: from the text of `src/sexp_number.mli`, from mathematics, from Node.js `BigInt`
and from Perl `Math::BigInt` / `Math::BigRat`.

The files are generated. Do not edit them by hand: change the generator below and regenerate.

## Notation

- One vector per line, fields separated by one tab. Empty lines and lines starting with `#` are
  comments; the `# ---` comments name the family of the vectors that follow.
- An exact integer is its canonical decimal text: `0`, `-17`, no `+`, no leading zero.
- An exact ratio is `N/D`, reduced, `D > 1`, sign on `N`. A value that reduces to an integer is
  written as an integer. The driver checks the *representation*, so `3/2` asserts `Ratio (3, 2)`
  and `2` asserts `Integer 2`.
- A double is `x` followed by the 16 hexadecimal digits of its IEEE 754 binary64 bits
  (`x3ff8000000000000` is 1.5). Doubles are compared bit for bit, so `-0.0` and `0.0` differ.
- `nan` is any NaN result (the payload is not checked). NaN operands are `x7ff8000000000000`.
- `Division_by_zero` and `Invalid_argument` are the exception expected; `None` is an absent value.
- Text inputs are between double quotes, taken verbatim, with no escape sequence.

## Files

| File | Vectors | Line forms |
| --- | ---: | --- |
| `integer.tsv` | 8501 | `add\|sub\|mul a b result`; `divmod a b q r` or `divmod a 0 Division_by_zero`; `gcd a b g`; `cmp a b -1\|0\|1`; `of_decimal "text" canonical\|None` |
| `ratio.tsv` | 2269 | `ratio n d result` (two integers, not necessarily reduced); `add\|sub\|mul\|div a b result`; `neg a result` |
| `to_double.tsv` | 1497 | `exact bits`: `to_double` of an exact number |
| `to_exact.tsv` | 395 | `bits exact\|None`: `to_exact` of a double |
| `compare.tsv` | 829 | `a b -1\|0\|1\|None`: `compare`, operands exact or double |
| `mixed.tsv` | 1049 | `add\|sub\|mul\|div a b result`: at least one double operand, plus the division-by-zero table |
| `decimal_double.tsv` | 4277 | `parse "text" bits\|Invalid_argument`; `shortest bits digits exponent` or `shortest bits Invalid_argument` |

`divmod` truncates toward zero and the remainder has the sign of the dividend. `gcd` is never
negative and `gcd 0 0 = 0`.

From each line the driver derives more cases than the one written: `sign`, `negate`, `abs` and the
decimal round trip of every integer operand, the commuted `add` and `mul`, the swapped `compare`,
`to_double` of the negated exact number, `shortest_decimal` of the negated double, and
`double_of_decimal` of `d.ddd…e<exponent>` rebuilt from a `shortest` line. Those derived
expectations follow from the vector by sign symmetry or commutativity only.

## How the oracles are derived

Everything is exact integer arithmetic on `BigInt`, except where stated.

- **Integers.** `+`, `-`, `*`, `/` and `%` of `BigInt` (truncated division), Euclid's algorithm for
  `gcd`.
- **Ratios.** Pairs of `BigInt` reduced by the gcd, with the sign moved to the numerator.
- **Exact to double.** For `n/d`: find `e = floor(log2 |n/d|)`; the result is a multiple of `2^q`
  with `q = max(e - 52, -1074)`; divide `|n|` by `d * 2^q` with integer division and round half to
  even by comparing twice the remainder with the divisor; a significand reaching `2^53`
  renormalises; an exponent above 1023 is an infinity. Each result is then *proved* nearest by
  comparing, exactly, its distance to `n/d` with that of both neighbouring doubles (an infinity
  standing for `2^1024`), and compared with `Number(BigInt)` when the value is an integer.
- **Double to exact.** Decoding of the sign, exponent and significand bits; both zeros give `0`.
- **Comparison.** Cross-multiplication of the exact values; an infinity is beyond every exact
  number; `None` as soon as one operand is NaN.
- **Arithmetic with a double.** The exact operand is converted as above, then the operation is the
  IEEE 754 operation of the host (`+ - * /` of JavaScript numbers). These four operations are the
  only floating-point computations used as oracles. An exact number divided by an exact zero is
  `Division_by_zero`; every other division by a zero follows IEEE 754.
- **Decimal text to double.** The grammar of the interface, `[+-]? D+ (. D+)? ([eE] [+-]? D+)?`,
  is applied with a regular expression; an accepted text is turned into the exact ratio
  it denotes and converted as above. It is compared with `Number(text)`. The generator refuses to write a rejection vector whose
  text matches the grammar.
- **Shortest decimal.** See the next section.

### Shortest decimal

`shortest_decimal x` is the decimal with the fewest digits `n` that reads back as `|x|`; among the
decimals of `n` digits that read back, the nearest to `|x|`; on a tie, the one whose last digit is
even. This is the usual shortest round-trip (Steele and White, Grisu, Ryu, ECMAScript).

The generator does not use any of those algorithms. It computes the *rounding interval* of
`|x| = m × 2^q` exactly, with `BigInt`: the set of real numbers whose nearest double is `|x|`.

- Its upper end is the midpoint with the double above, `(m + 1/2) × 2^q`. For the largest double
  it is the overflow threshold `2^1024 - 2^970`.
- Its lower end is the midpoint with the double below, `(m - 1/2) × 2^q`. When `m = 2^52` and the
  double below has a smaller exponent, that double is twice as close and the lower end is
  `(m - 1/4) × 2^q`: the interval is asymmetric. This is the case of every power of two from
  `2^-1021` up. `2^-1022`, the smallest normal double, keeps `1/2`: the subnormal below it has the
  same spacing.
- A midpoint reads back as `|x|` only when `m` is even (ties to even), so the end points belong to
  the interval exactly then.

For `n = 1, 2, …` and each place `10^k` at which a decimal of `n` digits can fall in the interval,
the integers `t` with `t × 10^k` inside are an integer range obtained by exact division. The first
`n` with a non-empty range wins; the `t` nearest to `|x|` is kept, compared by exact distances,
an exact tie going to the even `t`. The generator then checks the result against its exact
decimal-to-double conversion: it reads back, and its two neighbours `t ± 1` read back exactly when
the interval says they do.

Cross-checks, on each of the 2922 derivations (2892 distinct doubles, 2098 of them the powers of two `2^-1074` to
`2^1023`):

- the digits and exponent of Node's `Number.prototype.toString`: **no disagreement**. A
  disagreement would not be resolved by the generator: the vector is left out and written to the
  file named by its second argument.
- `verify.pl`, which uses no interval at all, only exact read-backs: see below.

An earlier wording of the interface (round `|x|` to `n` digits and take the first `n` that reads
back) gave 17 digits instead of 16 for 47 powers of two, such as `2^-24`, `x3e70000000000000`:
`59604644775390625 -8` against `5960464477539063 -8`. The interface was amended; the vectors of
all powers of two guard that difference.

### Readings of the interface taken by the vectors

- A point needs digits on both sides: `1.`, `.5`, `1.e5`, `-.5`, `+.5`, `5.`, `-5.`, as well as
  `1e`, an empty text, spaces and non-ASCII digits, are outside the grammar of
  `double_of_decimal` (`Invalid_argument`) and of `Integer.of_decimal` (`None`).
- A leading `+` is accepted by both.
- An exponent of any length is valid: `1e99999999999999999999` is an infinity,
  `1e-99999999999999999999` and `0e99999999999999999999` are zeros.
- `negate` of a zero double has no vector: the interface does not say which zero results.

### Division coverage

`integer.tsv` holds, for each of 16 plausible limb bases (2^15, 2^16, 2^24, 2^26, 2^28, 2^30, 2^31,
2^32, 2^60, 2^62, 2^63, 2^64, 10^4, 10^9, 10^18, 10^19), dividends and divisors for which Knuth's
algorithm D in that base corrects its quotient estimate once, twice, or has to add back. They were
found by running an instrumented algorithm D inside the generator; the expected quotient and
remainder still come from `BigInt`, never from that instrumented code.

## Regenerating and verifying

The two programs are reproduced in full below; save them as `gen.js` and `verify.pl` outside of the
repository. They were run with Node.js v24.22.3 and Perl 5.42.3 (`Math::BigInt` and `Math::BigRat`
2.005002, library `Calc`) on `shosai` (x86_64 Linux). Neither needs anything else, nor the network.

```sh
node gen.js foundation/sexp-lang/tests/corpus/numbers      # writes the seven .tsv files
node gen.js foundation/sexp-lang/tests/corpus/numbers differing.txt   # same, plus the shortest decimals differing from Node (none)
perl verify.pl foundation/sexp-lang/tests/corpus/numbers   # about 2 min
```

The generator is deterministic (its own linear congruential generator, reseeded per file), so a
regeneration is byte-identical. It prints the vector count of each file and

```
nearest-double proofs: 3772; Number(BigInt) agreements: 1683; Number(text) agreements: 1460; shortest derivations: 2922, differing from Node: 0
```

`verify.pl` re-derives every vector of the seven files a second time, with other code and another
arbitrary-precision library: `Math::BigInt` (`btdiv` for the truncated division, `bgcd`),
`Math::BigRat`, its own rounding to the nearest double, Perl's native doubles for the IEEE
operations (with the signed-zero rules written out, since Perl's integer-preserving arithmetic
loses `-0.0`). For `shortest` it uses no rounding interval: at each count of digits `n` it takes the
two multiples of `10^k` around `|x|`, reads each back with its own exact nearest-double search, and
expects the vector to be the nearer of those that read back (even on a tie) at the first `n` where
one does. Decimals that read back form a range around `|x|`, so if neither reads back, no decimal
of that length does.
It prints one `<file>: <n> vectors re-derived` line per file, a `MISMATCH` line per disagreement,
and ends with `all vectors agree` when there is none.

### gen.js

````js
'use strict';
// Oracle generator for foundation/sexp-lang/tests/corpus/numbers/*.tsv.
// Usage: node gen.js <output-directory> [<file receiving the shortest decimals that differ from Node>]
// Everything is computed with BigInt (exact); the only floating-point
// operations used as oracles are the four IEEE operations of mixed.tsv.
const fs = require('fs'), path = require('path');
const out = process.argv[2];
if (!out) { console.error('usage: node gen.js <output-directory>'); process.exit(2); }

// ---------------------------------------------------------------- PRNG
let seed = 0n;
const M64 = (1n << 64n) - 1n;
function reseed(s) { seed = BigInt(s); for (let i = 0; i < 4; i++) next(); }
function next() { seed = (seed * 6364136223846793005n + 1442695040888963407n) & M64; return Number(seed >> 33n); }
function rnd(n) { return next() % n; }
function rbits(k) { let x = 0n; for (let i = 0; i < k; i += 31) x = (x << 31n) | BigInt(next()); return x & ((1n << BigInt(k)) - 1n); }
function rdigits(k) { let s = String(1 + rnd(9)); while (s.length < k) s += String(rnd(10)); return BigInt(s); }
function rsize(max) { return Math.min(max, 1 + rnd(2 ** (1 + rnd(11)))); }
function rsign(x) { return rnd(2) ? -x : x; }
function pick(a) { return a[rnd(a.length)]; }

// ---------------------------------------------------------------- exact helpers
const P = (b, e) => BigInt(b) ** BigInt(e);
const babs = x => (x < 0n ? -x : x);
function gcd(a, b) { a = babs(a); b = babs(b); while (b) [a, b] = [b, a % b]; return a; }
function rat(n, d = 1n) { if (d === 0n) throw new Error('zero denominator'); if (d < 0n) { n = -n; d = -d; } const g = gcd(n, d); return [n / g, d / g]; }
const rs = ([n, d]) => (d === 1n ? `${n}` : `${n}/${d}`);
const radd = (a, b) => rat(a[0] * b[1] + b[0] * a[1], a[1] * b[1]);
const rsub = (a, b) => rat(a[0] * b[1] - b[0] * a[1], a[1] * b[1]);
const rmul = (a, b) => rat(a[0] * b[0], a[1] * b[1]);
const rdiv = (a, b) => rat(a[0] * b[1], a[1] * b[0]);
const rneg = a => [-a[0], a[1]];
const rcmp = (a, b) => { const x = a[0] * b[1], y = b[0] * a[1]; return x < y ? -1 : x > y ? 1 : 0; };
const bitlen = x => x.toString(2).length; // x > 0

// ---------------------------------------------------------------- doubles
const SIGN = 1n << 63n, INF = 0x7ffn << 52n, NAN = 0x7ff8n << 48n, MAXD = INF - 1n;
const hex = b => 'x' + b.toString(16).padStart(16, '0');
const dv = new DataView(new ArrayBuffer(8));
const numToBits = x => { dv.setFloat64(0, x); return dv.getBigUint64(0); };
const bitsToNum = b => { dv.setBigUint64(0, b); return dv.getFloat64(0); };

// The double nearest to n/d (d > 0), ties to even, as IEEE bits.
//   1. e = floor(log2(|n|/d)), found from the bit lengths and one comparison.
//   2. The result is a multiple of 2^q, q = max(e - 52, -1074): 53 significant
//      bits for a normal result, the fixed subnormal quantum otherwise.
//   3. m = |n| / (d * 2^q) rounded to an integer, half to even, with integer
//      division and an exact comparison of twice the remainder to the divisor.
//   4. m = 2^53 renormalises to 2^52 * 2^(q+1); an exponent above 1023 is infinity.
function ratioToBits([n, d]) {
  if (n === 0n) return 0n;
  const sign = n < 0n ? SIGN : 0n, a = babs(n);
  let e = bitlen(a) - bitlen(d);
  if (e >= 0 ? a < (d << BigInt(e)) : (a << BigInt(-e)) < d) e--;
  if (e >= 1024) return sign | INF;
  let q = Math.max(e - 52, -1074);
  const num = q >= 0 ? a : a << BigInt(-q), den = q >= 0 ? d << BigInt(q) : d;
  let m = num / den;
  const r2 = 2n * (num % den);
  if (r2 > den || (r2 === den && (m & 1n) === 1n)) m++;
  if (m === 1n << 53n) { m = 1n << 52n; q++; }
  if (m < 1n << 52n) return sign | m; // subnormal or zero (q = -1074)
  if (q + 52 > 1023) return sign | INF;
  return sign | (BigInt(q + 52 + 1023) << 52n) | (m - (1n << 52n));
}
// Exact value of a finite double; null for an infinity or NaN.
function bitsToRat(b) {
  const neg = (b & SIGN) !== 0n, E = Number((b >> 52n) & 0x7ffn), F = b & ((1n << 52n) - 1n);
  if (E === 0x7ff) return null;
  const m = E === 0 ? F : F | (1n << 52n), q = E === 0 ? -1074 : E - 1075;
  const r = q >= 0 ? [m << BigInt(q), 1n] : rat(m, 1n << BigInt(-q));
  return neg ? rneg(r) : r;
}
// Independent check of ratioToBits: the result is at least as close to the
// exact value as both neighbouring doubles, and has an even significand on a tie.
const TWO1024 = [1n << 1024n, 1n];
function verifyNearest(r, bits) {
  const x = r[0] < 0n ? rneg(r) : r, m = bits & ~SIGN;
  if ((r[0] < 0n) !== ((bits & SIGN) !== 0n) && r[0] !== 0n) throw new Error('sign');
  const val = b => (b === INF ? TWO1024 : bitsToRat(b));
  const dist = b => { const t = rsub(x, val(b)); return t[0] < 0n ? rneg(t) : t; };
  const here = dist(m);
  for (const nb of [m - 1n, m + 1n]) {
    if (nb < 0n || nb > INF) continue;
    const c = rcmp(here, dist(nb));
    if (c > 0 || (c === 0 && (m & 1n) === 1n)) throw new Error(`not nearest: ${rs(r)} -> ${hex(bits)}`);
  }
}
let checkedNearest = 0, checkedNumber = 0, checkedParse = 0, checkedShortest = 0;
function toBits(r) {
  const b = ratioToBits(r); verifyNearest(r, b); checkedNearest++;
  if (r[1] === 1n) { if (numToBits(Number(r[0])) !== b) throw new Error('Number(BigInt) disagrees: ' + rs(r)); checkedNumber++; }
  return b;
}

// Decimal text of the grammar [+-]?D+(.D+)?([eE][+-]?D+)? to bits.
const DEC = /^([+-]?)(\d+)(?:\.(\d+))?(?:[eE]([+-]?\d+))?$/;
function decBits(s) {
  const mt = DEC.exec(s); if (!mt) throw new Error('not in the grammar: ' + s);
  const sign = mt[1] === '-' ? SIGN : 0n, frac = mt[3] || '', n = BigInt(mt[2] + frac);
  let b;
  if (n === 0n) b = 0n;
  else {
    const e = BigInt(mt[4] || '0') - BigInt(frac.length), mag = BigInt(String(n).length) + e;
    if (mag > 400n) b = INF; else if (mag < -400n) b = 0n;
    else b = toBits(e >= 0n ? [n * 10n ** e, 1n] : rat(n, 10n ** -e));
  }
  if (numToBits(Number(s)) !== (sign | b)) throw new Error('Number(string) disagrees: ' + s);
  checkedParse++;
  return sign | b;
}
// Exact decimal text of n/2^k (positional), e.g. for halfway points.
function dyadicDecimal([n, d]) {
  let k = 0; while ((1n << BigInt(k)) < d) k++;
  if ((1n << BigInt(k)) !== d) throw new Error('not dyadic');
  if (k === 0) return String(n);
  const s = String(n * 5n ** BigInt(k)).padStart(k + 1, '0');
  return s.slice(0, s.length - k) + '.' + s.slice(s.length - k).replace(/0+$/, '').padEnd(1, '0');
}
// Same value as positional text t, written d.ddd…e±X.
function scientific(t) {
  let [i, f = ''] = t.split('.'); let e = 0;
  if (/^0+$/.test(i)) { const z = /^0*/.exec(f)[0].length; e = -(z + 1); i = f[z]; f = f.slice(z + 1); }
  else { i = i.replace(/^0+/, ''); e = i.length - 1; f = i.slice(1) + f; i = i[0]; }
  f = f.replace(/0+$/, '');
  return i + (f ? '.' + f : '') + 'e' + e;
}

// shortest_decimal as sexp_number.mli defines it: the decimal t * 10^k with the
// fewest digits n that reads back as |x|; among those of n digits the nearest
// to |x|; on a tie the one whose last digit is even.
//
// A decimal reads back as |x| = m * 2^q exactly when it lies in the rounding
// interval of |x|, whose end points are the midpoints with the two
// neighbouring doubles:
//   upper end  (m + 1/2) * 2^q   (for the largest double: the overflow threshold)
//   lower end  (m - 1/2) * 2^q,  or (m - 1/4) * 2^q when m = 2^52 and the double
//              below has a smaller exponent (its spacing is half as wide);
//              the smallest normal double keeps 1/2, the subnormals below it
//              having the same spacing.
// A midpoint reads back as |x| only when m is even (ties to even).
// In units of 2^(q-2): x = 4m, upper = 4m + 2, lower = 4m - 2 or 4m - 1.
function shortestInterval(bits) {
  const E = Number((bits >> 52n) & 0x7ffn), F = bits & ((1n << 52n) - 1n);
  if (E === 0x7ff || (E === 0 && F === 0n)) throw new Error('not finite and non-zero');
  const m = E === 0 ? F : F | (1n << 52n), q = E === 0 ? -1074 : E - 1075;
  return { x: 4n * m, lo: 4n * m - (F === 0n && E > 1 ? 1n : 2n), hi: 4n * m + 2n, closed: (m & 1n) === 0n, s: q - 2 };
}
function shortestSpec(bits) {
  bits &= ~SIGN;
  const { x, lo, hi, closed, s } = shortestInterval(bits);
  const X = s >= 0 ? [x << BigInt(s), 1n] : rat(x, 1n << BigInt(-s));
  const ge = e => rcmp(X, e >= 0 ? [10n ** BigInt(e), 1n] : [1n, 10n ** BigInt(-e)]) >= 0;
  let e10 = String(X[0]).length - String(X[1]).length; // floor(log10 |x|)
  while (!ge(e10)) e10--;
  while (ge(e10 + 1)) e10++;
  const value = (t, k) => (k >= 0 ? [t * 10n ** BigInt(k), 1n] : rat(t, 10n ** BigInt(-k)));
  const dist = c => { const d = rsub(value(c.t, c.k), X); return d[0] < 0n ? rneg(d) : d; };
  for (let n = 1; n <= 17; n++) {
    const found = [];
    // An n-digit decimal of the interval has its last digit at 10^k, k = e10 - n + 1,
    // or one place higher when the interval reaches the next power of ten.
    for (let k = e10 - n; k <= e10 - n + 2; k++) {
      // u units of 2^s are u * num / den units of 10^k
      const num = (s >= 0 ? 1n << BigInt(s) : 1n) * (k < 0 ? 10n ** BigInt(-k) : 1n);
      const den = (s < 0 ? 1n << BigInt(-s) : 1n) * (k >= 0 ? 10n ** BigInt(k) : 1n);
      let tmin = (lo * num) / den; // smallest t with t * 10^k in the interval
      if (tmin * den < lo * num || !closed) tmin++;
      let tmax = (hi * num) / den; // largest such t
      if (tmax * den === hi * num && !closed) tmax--;
      const least = 10n ** BigInt(n - 1), most = 10n ** BigInt(n) - 1n;
      if (tmin < least) tmin = least;
      if (tmax > most) tmax = most;
      if (tmin > tmax) continue;
      const below = (x * num) / den; // the nearest are the two around x, brought back into the range
      for (let t of [below, below + 1n]) {
        if (t < tmin) t = tmin;
        if (t > tmax) t = tmax;
        if (!found.some(c => c.t === t && c.k === k)) found.push({ t, k });
      }
    }
    if (found.length === 0) continue;
    let best = found[0];
    for (const c of found.slice(1)) {
      const o = rcmp(dist(c), dist(best));
      if (o < 0) best = c;
      else if (o === 0) {
        if ((c.t & 1n) === (best.t & 1n)) throw new Error('tie between two decimals of the same parity: ' + hex(bits));
        if ((c.t & 1n) === 0n) best = c;
      }
    }
    if (best.t % 10n === 0n) throw new Error('a shorter decimal was missed: ' + hex(bits));
    // Checks against the exact conversion: the decimal reads back, and its two
    // neighbours at the same place read back exactly when the interval says so.
    if (ratioToBits(value(best.t, best.k)) !== bits) throw new Error('does not read back: ' + hex(bits));
    for (const t of [best.t - 1n, best.t + 1n]) {
      const c = rcmp(value(t, best.k), s >= 0 ? [lo << BigInt(s), 1n] : rat(lo, 1n << BigInt(-s)));
      const d = rcmp(value(t, best.k), s >= 0 ? [hi << BigInt(s), 1n] : rat(hi, 1n << BigInt(-s)));
      const inside = closed ? c >= 0 && d <= 0 : c > 0 && d < 0;
      if ((ratioToBits(value(t, best.k)) === bits) !== inside) throw new Error('interval and conversion disagree: ' + hex(bits));
    }
    return [String(best.t), best.k + n - 1];
  }
  throw new Error('no 17-digit round trip: ' + hex(bits));
}
// The digits and exponent of Number.prototype.toString, for cross-checking.
function shortestNode(bits) {
  const mt = /^(\d+)(?:\.(\d+))?(?:e([+-]\d+))?$/.exec(String(bitsToNum(bits & ~SIGN)));
  let digits = mt[1] + (mt[2] || ''), e = Number(mt[3] || 0) + mt[1].length - 1;
  const z = /^0*/.exec(digits)[0].length;
  digits = digits.slice(z).replace(/0+$/, ''); e -= z;
  return [digits, e];
}

// ---------------------------------------------------------------- output
const totals = [];
function file(name, header) {
  const lines = header.map(h => '# ' + h); let count = 0;
  return {
    c: s => lines.push('# ' + s),
    v: (...f) => { lines.push(f.join('\t')); count++; },
    close: () => { fs.writeFileSync(path.join(out, name), lines.join('\n') + '\n'); totals.push(`${name}\t${count}`); },
  };
}
const q = s => '"' + s + '"';

// ================================================================ integer.tsv
{
  reseed(1);
  const F = file('integer.tsv', [
    'Exact integer vectors. Generated by gen.js (see README.md); do not edit by hand.',
    'add|sub|mul <a> <b> <result>; divmod <a> <b> <q> <r> or divmod <a> 0 Division_by_zero;',
    'gcd <a> <b> <g>; cmp <a> <b> <-1|0|1>; of_decimal "<text>" <canonical|None>.']);
  const iop = (op, a, b) => {
    switch (op) {
      case 'add': F.v(op, a, b, a + b); break;
      case 'sub': F.v(op, a, b, a - b); break;
      case 'mul': F.v(op, a, b, a * b); break;
      case 'divmod': if (b === 0n) F.v(op, a, b, 'Division_by_zero'); else F.v(op, a, b, a / b, a % b); break;
      case 'gcd': F.v(op, a, b, gcd(a, b)); break;
      case 'cmp': F.v(op, a, b, a < b ? -1 : a > b ? 1 : 0); break;
    }
  };
  const OPS = ['add', 'sub', 'mul', 'divmod', 'gcd', 'cmp'];
  const allSigns = (op, a, b) => { for (const [x, y] of [[a, b], [-a, b], [a, -b], [-a, -b]]) iop(op, x, y); };

  F.c('--- zero and units');
  for (const a of [0n, 1n, -1n, 2n, -2n, 7n, -7n]) for (const b of [0n, 1n, -1n, 2n, -2n, 3n, -3n]) for (const op of OPS) iop(op, a, b);

  const BASES = [['2^15', P(2, 15)], ['2^16', P(2, 16)], ['2^24', P(2, 24)], ['2^26', P(2, 26)], ['2^28', P(2, 28)],
    ['2^30', P(2, 30)], ['2^31', P(2, 31)], ['2^32', P(2, 32)], ['2^60', P(2, 60)], ['2^62', P(2, 62)], ['2^63', P(2, 63)],
    ['2^64', P(2, 64)], ['10^4', P(10, 4)], ['10^9', P(10, 9)], ['10^18', P(10, 18)], ['10^19', P(10, 19)]];
  const edge = new Set();
  for (const [, B] of BASES) for (const x of [B - 1n, B, B + 1n, B * B - 1n, B * B, B * B + 1n]) edge.add(x);
  for (const x of [3n, 10n, P(2, 53) - 1n, P(2, 53), P(2, 53) + 1n, P(2, 127), P(2, 128) - 1n, P(2, 192), P(10, 27), P(10, 36) - 1n]) edge.add(x);
  const E = [...edge].sort((a, b) => (a < b ? -1 : 1));
  F.c('--- values around every plausible limb base, its square, and OCaml/int64 limits');
  E.forEach((a, i) => {
    for (const p of [1n, a, E[(i + 1) % E.length], pick(E), pick(E), pick(E)]) {
      allSigns('divmod', a, p);
      for (const op of ['add', 'sub', 'mul', 'gcd', 'cmp']) iop(op, rsign(a), rsign(p));
    }
  });

  F.c('--- carries and borrows rippling across many limbs');
  for (const [, B] of BASES) for (const n of [1, 2, 3, 5, 8, 40]) {
    const t = B ** BigInt(n);
    iop('add', t - 1n, 1n); iop('add', 1n, t - 1n); iop('add', -(t - 1n), -1n); iop('sub', t, 1n); iop('sub', -t, -1n);
    iop('sub', 1n, t); iop('add', t - 1n, t - 1n); iop('sub', t - 1n, t); iop('add', t, -(t - 1n));
    iop('mul', t - 1n, t - 1n); iop('mul', t - 1n, t + 1n); iop('mul', -(t - 1n), B - 1n);
    iop('divmod', t * t - 1n, t - 1n); iop('divmod', t * t, t - 1n); iop('divmod', t * t - 1n, t + 1n); iop('divmod', t - 1n, B - 1n);
  }

  // Knuth's algorithm D in base B, instrumented: how many times the quotient
  // digit estimate is corrected in step D3, and how often step D6 adds back.
  function knuthStats(u, v, B) {
    const dig = x => { const a = []; while (x > 0n) { a.push(x % B); x /= B; } return a; };
    const n = dig(v).length, m = dig(u).length - n;
    if (n < 2 || m < 0) return null;
    const d = B / (dig(v)[n - 1] + 1n), vn = v * d, vd = dig(vn), ud = dig(u * d);
    while (ud.length < m + n + 1) ud.push(0n);
    let addback = 0, maxcorr = 0;
    for (let j = m; j >= 0; j--) {
      const top = ud[j + n] * B + ud[j + n - 1];
      let qh = top / vd[n - 1], rh = top % vd[n - 1], c = 0;
      while (qh >= B || qh * vd[n - 2] > B * rh + ud[j + n - 2]) { qh--; rh += vd[n - 1]; c++; if (rh >= B) break; }
      let chunk = 0n; for (let i = n; i >= 0; i--) chunk = chunk * B + ud[j + i];
      chunk -= qh * vn;
      if (chunk < 0n) { addback++; chunk += vn; }
      for (let i = 0; i <= n; i++) { ud[j + i] = chunk % B; chunk /= B; }
      if (c > maxcorr) maxcorr = c;
    }
    return { addback, maxcorr };
  }
  F.c('--- division corner cases of Knuth algorithm D, per candidate limb base');
  F.c('(found by running an instrumented algorithm D in that base; see README.md)');
  for (const [name, B] of BASES) {
    const limb = () => pick([0n, 1n, 2n, B - 1n, B - 2n, B / 2n, B / 2n - 1n, B / 2n + 1n, rbits(bitlen(B)) % B, rbits(bitlen(B)) % B]);
    const number = k => { let x = 0n; for (let i = 0; i < k; i++) x = x * B + limb(); return x; };
    const fixed = [[(B / 2n) * B * B + (B - 2n) * B, (B / 2n) * B + (B - 1n)], [(B / 2n) * B * B + 3n, (B / 8n) * B * B + 1n],
      [B ** 4n - 1n, B * B - 1n], [B ** 5n, B * B - 1n], [B ** 5n - 1n, B * B + 1n], [(B - 1n) * B ** 3n, (B - 1n) * B + (B - 1n)]];
    for (const [u, v] of fixed) {
      const s = knuthStats(u, v, B);
      F.c(`base ${name}, fixed pattern: corrections=${s.maxcorr} add-back=${s.addback}`);
      allSigns('divmod', u, v);
    }
    const want = { addback: 3, two: 2, one: 2 };
    for (let tries = 0; tries < 300000 && want.addback + want.two + want.one > 0; tries++) {
      const n = 2 + rnd(3), v = number(n), u = number(n + 1 + rnd(4));
      if (v === 0n) continue;
      const s = knuthStats(u, v, B); if (!s) continue;
      let kind = null;
      if (s.addback > 0 && want.addback > 0) kind = 'addback';
      else if (s.addback === 0 && s.maxcorr === 2 && want.two > 0) kind = 'two';
      else if (s.addback === 0 && s.maxcorr === 1 && want.one > 0) kind = 'one';
      if (!kind) continue;
      want[kind]--;
      F.c(`base ${name}, searched: corrections=${s.maxcorr} add-back=${s.addback}`);
      iop('divmod', u, v); iop('divmod', rsign(u), rsign(v));
    }
    if (want.addback + want.two + want.one > 0) F.c(`base ${name}: search ended with ${JSON.stringify(want)} still wanted`);
    for (let i = 0; i < 12; i++) { const v = number(1 + rnd(5)); if (v !== 0n) iop('divmod', rsign(number(1 + rnd(9))), rsign(v)); }
  }

  F.c('--- division: one-limb divisors, small dividends, exact quotients, zero divisor');
  for (let i = 0; i < 40; i++) {
    const a = rdigits(1 + rnd(120)), b = rdigits(1 + rnd(60));
    iop('divmod', rsign(a), rsign([1n, 2n, 3n, 7n, 10n, P(2, 15) - 1n, P(2, 31) - 1n, P(10, 9) - 1n][i % 8]));
    iop('divmod', rsign(b), rsign(a * b + 1n)); // dividend smaller than divisor
    iop('divmod', rsign(a * b), rsign(b));      // exact
    iop('divmod', rsign(a * b + b - 1n), rsign(b)); // largest remainder
    iop('divmod', rsign(a), rsign(a));
    iop('divmod', rsign(a), 0n);
    iop('divmod', 0n, rsign(a));
  }

  F.c('--- gcd');
  { let a = 0n, b = 1n; for (let i = 0; i < 600; i++) { [a, b] = [b, a + b]; if (i % 100 === 99) { iop('gcd', b, a); iop('gcd', -a, b); } } }
  for (let i = 0; i < 60; i++) {
    const g = rdigits(1 + rnd(80)), a = rdigits(1 + rnd(80)), b = rdigits(1 + rnd(80));
    iop('gcd', rsign(g * a), rsign(g * b)); iop('gcd', rsign(g), 0n); iop('gcd', 0n, rsign(g)); iop('gcd', rsign(g * a), rsign(g));
    iop('gcd', P(2, 1 + rnd(300)), rsign(P(2, 1 + rnd(300)) * P(3, rnd(50))));
  }

  F.c('--- pseudo-random operands of mixed sizes, up to 2000 decimal digits');
  for (let i = 0; i < 480; i++) {
    const op = OPS[i % 6];
    let a = rdigits(rsize(2000)), b = rdigits(rsize(2000));
    if (op === 'divmod' && rnd(4) && a < b) [a, b] = [b, a];
    if (op === 'gcd') { const g = rdigits(rsize(500)); a = g * rdigits(rsize(900)); b = g * rdigits(rsize(900)); }
    if (op === 'cmp' && rnd(3) === 0) b = a + BigInt(rnd(3) - 1);
    iop(op, rsign(a), rsign(b));
  }
  F.c('--- the largest sizes');
  for (const op of ['add', 'sub', 'mul', 'divmod', 'gcd', 'cmp']) for (let i = 0; i < 3; i++) {
    const a = rdigits(2000 - rnd(20)), b = rdigits(op === 'divmod' ? 700 + rnd(600) : 2000 - rnd(20));
    iop(op, rsign(a), rsign(b));
  }

  F.c('--- of_decimal: accepted texts and their canonical form, rejected texts');
  for (const [s, r] of [['0', '0'], ['-0', '0'], ['+0', '0'], ['000', '0'], ['-000', '0'], ['7', '7'], ['+7', '7'], ['-7', '-7'], ['007', '7'],
    ['+007', '7'], ['-007', '-7'], ['00000000000000000000000000000000000000001', '1'], ['-00000000000000000000000000000000000000010', '-10'],
    ['4611686018427387903', '4611686018427387903'], ['4611686018427387904', '4611686018427387904'], ['-4611686018427387904', '-4611686018427387904'],
    ['-4611686018427387905', '-4611686018427387905'], ['9223372036854775807', '9223372036854775807'], ['9223372036854775808', '9223372036854775808'],
    ['-9223372036854775808', '-9223372036854775808'], ['-9223372036854775809', '-9223372036854775809'], ['18446744073709551615', '18446744073709551615'],
    ['18446744073709551616', '18446744073709551616'], ['+18446744073709551617', '18446744073709551617'],
    ['0' + '9'.repeat(100), '9'.repeat(100)], ['-1' + '0'.repeat(300), '-1' + '0'.repeat(300)]]) F.v('of_decimal', q(s), r);
  for (let i = 0; i < 40; i++) { const x = rsign(rdigits(rsize(700))); F.v('of_decimal', q(pick(['', '0', '000']) + babs(x)), babs(x)); F.v('of_decimal', q(String(x)), x); }
  for (const s of ['', '+', '-', '+-1', '-+1', '--1', '++1', '1.0', '1.', '.5', ' 1', '1 ', '- 1', '1 2', '1e5', '0x10', '0b1', '0o7', '1_000', '1,000',
    '1/2', 'a', '12a', 'a12', '1-', '1+', 'nan', 'inf', '١', '1L', '1n', '-']) F.v('of_decimal', q(s), 'None');
  F.close();
}

// ================================================================ ratio.tsv
{
  reseed(2);
  const F = file('ratio.tsv', [
    'Exact ratio vectors. Generated by gen.js (see README.md); do not edit by hand.',
    'ratio <n> <d> <result>: construction from two integers, not necessarily reduced.',
    'add|sub|mul|div <a> <b> <result>; neg <a> <result>. Operands and results are canonical exact',
    'numbers, N or N/D (reduced, D > 1, sign on N); a result may be Division_by_zero.']);
  const R = s => { const [n, d = '1'] = s.split('/'); return rat(BigInt(n), BigInt(d)); };
  const mk = (n, d) => F.v('ratio', n, d, d === 0n ? 'Division_by_zero' : rs(rat(n, d)));
  const op = (o, a, b) => {
    if (o === 'neg') return F.v(o, rs(a), rs(rneg(a)));
    if (o === 'div' && b[0] === 0n) return F.v(o, rs(a), rs(b), 'Division_by_zero');
    F.v(o, rs(a), rs(b), rs({ add: radd, sub: rsub, mul: rmul, div: rdiv }[o](a, b)));
  };
  F.c('--- construction and normalisation');
  for (const [n, d] of [[6, 4], [6, -4], [-6, 4], [-6, -4], [0, 5], [0, -5], [4, 2], [-4, 2], [4, -2], [-4, -2], [5, 1], [5, -1], [-5, -1], [1, 2], [1, -2],
    [-1, 2], [-1, -2], [1, 3], [2, 6], [3, 9], [7, 7], [7, -7], [1, 0], [-1, 0], [0, 0], [0, 1], [0, -1], [1, 1], [-1, 1], [1, -1], [100, 10], [10, 100], [3, 2], [2, 3]]) mk(BigInt(n), BigInt(d));
  mk(P(2, 200), P(2, 100)); mk(P(2, 100), P(2, 200)); mk(-P(2, 100), -P(2, 200)); mk(P(10, 50), P(6, 40)); mk(P(6, 40), -P(10, 50));
  mk(P(2, 64), P(2, 64) - 1n); mk(P(2, 64) - 1n, P(2, 32) - 1n); mk(P(2, 64) - 1n, P(2, 32) + 1n); mk(P(10, 18), P(2, 62)); mk(P(2, 63), -P(10, 19));
  mk(P(10, 40), 0n); mk(0n, P(10, 40)); mk(0n, -P(10, 40));
  for (let i = 0; i < 120; i++) {
    const g = rdigits(1 + rnd(60)), a = rdigits(1 + rnd(90)), b = rdigits(1 + rnd(90));
    mk(rsign(g * a), rsign(g * b));
    if (i % 4 === 0) mk(rsign(g * a * b), rsign(g * b)); // integral
    if (i % 10 === 0) mk(rsign(g * a), 0n);
  }
  F.c('--- arithmetic: small cases, results that become integers, signs, zeros');
  const small = ['0', '1', '-1', '2', '-3', '1/2', '-1/2', '1/3', '2/3', '-2/3', '3/2', '1/6', '5/6', '-7/2', '1/4', '-1/4', '22/7', '-355/113', '10', '1/10'].map(R);
  for (const a of small) { op('neg', a); for (const b of small) for (const o of ['add', 'sub', 'mul', 'div']) op(o, a, b); }
  F.c('--- arithmetic: pseudo-random operands');
  const rr = () => (rnd(5) === 0 ? [rsign(rdigits(1 + rnd(150))), 1n] : rat(rsign(rdigits(1 + rnd(150))), rdigits(1 + rnd(150))));
  for (let i = 0; i < 400; i++) {
    const o = ['add', 'sub', 'mul', 'div'][i % 4];
    let a = rr(), b = rr();
    const k = rnd(6);
    if (k === 0) { const d = rdigits(1 + rnd(80)); a = rat(a[0], d); b = rat(b[0], d * BigInt(1 + rnd(9))); } // related denominators
    if (k === 1) b = o === 'add' ? rneg(a) : o === 'div' || o === 'sub' ? a : rdiv([1n, 1n], a); // collapses to 0 or 1
    if (k === 2) b = rmul(b, [a[1], 1n]); // cancellations with a's denominator
    op(o, a, b);
    if (i % 40 === 0) { op('neg', a); op('div', a, [0n, 1n]); op('div', [0n, 1n], a); op('mul', a, [0n, 1n]); }
  }
  F.close();
}

// ================================================================ to_double.tsv
{
  reseed(3);
  const F = file('to_double.tsv', [
    'Exact number to the nearest double (ties to even). Generated by gen.js (see README.md).',
    '<exact> <bits>: the exact number N or N/D (canonical), then x and the 16 hexadecimal digits of',
    'the IEEE 754 binary64 result. The driver also checks the negated exact (sign bit flipped).']);
  const td = (n, d = 1n) => { const r = rat(n, d); F.v(rs(r), hex(toBits(r))); };
  const both = (n, d = 1n) => { td(n, d); if (n !== 0n) td(-n, d); };
  F.c('--- small integers and the 2^53 neighbourhood (ties to even)');
  for (let i = 0n; i <= 10n; i++) both(i);
  for (let i = -3n; i <= 9n; i++) both(P(2, 53) + i);
  for (let i = -6n; i <= 10n; i++) both(P(2, 54) + i);
  for (const x of [P(2, 55) + 4n, P(2, 55) + 12n, P(2, 55) + 5n, P(2, 55) + 11n, P(2, 55) + 13n, 9007199254740993n, 9007199254740995n]) both(x);
  F.c('--- powers of two and their neighbours');
  for (const k of [1, 24, 30, 31, 32, 52, 53, 60, 61, 62, 63, 64, 65, 100, 127, 128, 255, 256, 511, 512, 1000, 1021, 1022, 1023]) { both(P(2, k) - 1n); both(P(2, k)); both(P(2, k) + 1n); }
  for (const k of [64, 100, 500, 1023]) { both(P(2, k) + P(2, k - 53)); both(P(2, k) + P(2, k - 53) + 1n); both(P(2, k) + P(2, k - 53) - 1n); both(P(2, k) + 3n * P(2, k - 53)); both(P(2, k) - P(2, k - 54)); both(P(2, k) - P(2, k - 55)); both(P(2, k) - P(2, k - 55) - 1n); }
  F.c('--- powers of ten');
  for (let k = 0; k <= 40; k++) both(P(10, k));
  for (const k of [100, 200, 300, 307, 308]) { both(P(10, k)); both(P(10, k) + 1n); both(P(10, k) - 1n); }
  F.c('--- overflow threshold: |x| >= 2^1024 - 2^970 rounds to an infinity');
  const maxd = P(2, 1024) - P(2, 971), thr = P(2, 1024) - P(2, 970);
  for (const x of [maxd - 1n, maxd, maxd + 1n, thr - 1n, thr, thr + 1n, P(2, 1024) - 1n, P(2, 1024), P(2, 1024) + 1n, P(2, 1025), P(10, 309), P(10, 400), P(10, 5000) + 7n]) both(x);
  both(2n * thr - 1n, 2n); both(2n * thr + 1n, 2n); both(thr * P(10, 400) - 1n, P(10, 400)); both(thr * P(3, 700) + 1n, P(3, 700)); both(P(10, 3000), P(10, 2691)); both(P(10, 3000), P(10, 2692));
  F.c('--- simple fractions');
  for (const [n, d] of [[1, 2], [1, 3], [2, 3], [1, 10], [2, 10], [3, 10], [7, 10], [1, 5], [1, 7], [22, 7], [355, 113], [1, 100], [1, 1000], [123456789, 1000], [1, 1024], [5, 4], [3, 2], [9, 10], [99, 100], [1, 9], [1, 11], [1, 3000], [100, 3], [1, 49]]) both(BigInt(n), BigInt(d));
  F.c('--- subnormals, the smallest subnormal and underflow to a signed zero');
  for (const [n, k] of [[1, 1074], [1, 1075], [1, 1076], [1, 1080], [3, 1075], [5, 1075], [7, 1075], [3, 1076], [5, 1076], [7, 1076], [2, 1074], [3, 1074], [1, 1073], [1, 1022], [1, 1023],
    [1, 1021], [3, 1023], [3, 1024]]) both(BigInt(n), P(2, k));
  for (const j of [0n, 1n, 2n, 3n]) { both(P(2, 53) - 1n - j, P(2, 1075)); both(P(2, 53) + 1n + j, P(2, 1075)); both(P(2, 54) - 1n - j, P(2, 1076)); both(P(2, 52) - 1n - j, P(2, 1074)); both(P(2, 55) + 1n + j, P(2, 1077)); }
  both(P(2, 100) + 1n, P(2, 1175)); both(P(2, 100) - 1n, P(2, 1175)); both(P(10, 30) + 1n, P(10, 30) * P(2, 1075)); both(P(10, 30) - 1n, P(10, 30) * P(2, 1075));
  both(3n * P(10, 30) + 1n, P(10, 30) * P(2, 1075)); both(3n * P(10, 30) - 1n, P(10, 30) * P(2, 1075));
  for (const k of [300, 307, 308, 309, 310, 320, 323, 324, 325, 400, 1000]) { both(1n, P(10, k)); both(3n, P(10, k)); both(49n, P(10, k + 1)); }
  both(24703282292062327n, P(10, 340)); both(24703282292062328n, P(10, 340)); both(22250738585072011n, P(10, 324)); both(22250738585072012n, P(10, 324)); both(22250738585072014n, P(10, 324));
  F.c('--- huge numerators and denominators whose quotient is ordinary');
  both(P(10, 3000) + 1n, 3n * P(10, 2999)); both(P(10, 3000), P(10, 3000) + 1n); both(P(10, 3000) + 1n, P(10, 3000)); both(P(3, 5000), P(2, 7925)); both(P(7, 2000) + 1n, P(7, 2000) - 1n);
  for (const D of [P(10, 1000) + 7n, P(3, 3000), P(2, 4000) + 1n]) {
    const t = P(2, 53) + 1n; // a tie as an integer; one part in D decides
    both(t * D + 1n, D); both(t * D - 1n, D); both((t + 2n) * D + 1n, D); both((t + 2n) * D - 1n, D); both((2n * t + 1n) * D, 2n * D + 1n);
  }
  for (let i = 0; i < 40; i++) { const d = rdigits(900 + rnd(2600)); td(rsign(rdigits(String(d).length + rnd(40) - 20)), d); }
  F.c('--- exact halfway points between adjacent doubles, and one hair to each side');
  for (let i = 0; i < 70; i++) {
    let b = rbits(63); if (i % 7 === 0) b &= (1n << 56n) - 1n; // subnormal or very small
    if (i % 7 === 1) b = (b & ((1n << 52n) - 1n)) | (BigInt(1023 + rnd(120) - 60) << 52n);
    if (b >= INF) b = MAXD - BigInt(rnd(5));
    const lo = bitsToRat(b), hi = b + 1n === INF ? TWO1024 : bitsToRat(b + 1n);
    const mid = rmul(radd(lo, hi), [1n, 2n]), eps = [1n, mid[1] * P(10, 20 + rnd(300))];
    const s = rnd(2) ? rneg : x => x;
    for (const r of [mid, radd(mid, eps), rsub(mid, eps)]) { const x = s(r); F.v(rs(x), hex(toBits(x))); }
  }
  F.c('--- pseudo-random ratios of every magnitude');
  for (let i = 0; i < 300; i++) td(rsign(rdigits(1 + rnd(i % 3 ? 40 : 420))), rdigits(1 + rnd(i % 3 ? 40 : 420)));
  F.c('--- pseudo-random integers');
  for (let i = 0; i < 150; i++) td(rsign(rdigits(1 + rnd(i % 5 ? 60 : 330))));
  for (let i = 0; i < 100; i++) td(rsign(rbits(54 + rnd(12)) | 1n));
  F.close();
}

// ================================================================ to_exact.tsv
const SPECIALS = [0n, SIGN, 1n, SIGN | 1n, 2n, (1n << 52n) - 1n, 1n << 52n, (1n << 52n) + 1n, MAXD, SIGN | MAXD, MAXD - 1n,
  0x3ff0000000000000n, 0xbff0000000000000n, 0x3ff0000000000001n, 0x3fefffffffffffffn, 0x4000000000000000n, 0x3fe0000000000000n,
  0x3fb999999999999an, 0x3fd3333333333333n, 0x3fd5555555555555n, 0x3fd5555555555554n, 0x3fd5555555555556n, 0x3fe5555555555555n,
  0x4340000000000000n, 0x433fffffffffffffn, 0x4340000000000001n, 0x4340000000000002n, 0xc340000000000000n, 0x43e0000000000000n,
  0x43f0000000000000n, 0x4024000000000000n, 0x4059000000000000n, 0x40fe240c9fbe76c9n, 0x444b1ae4d6e2ef50n, 0x4480f0cf064dd592n,
  0x44b52d02c7e14af6n, 0x7e37e43c8800759cn, 0x0010000000000001n, 0x000fffffffffffffn, 0x8010000000000000n, 0x800fffffffffffffn];
const NONFINITE = [INF, SIGN | INF, NAN, SIGN | NAN, INF | 1n, SIGN | INF | 1n, INF | ((1n << 52n) - 1n), 0x7ff4000000000000n];
{
  reseed(4);
  const F = file('to_exact.tsv', [
    'Exact value of a double. Generated by gen.js (see README.md).',
    '<bits> <exact|None>: x and the 16 hexadecimal digits of the double, then its exact value',
    '(N or N/D, canonical), or None for an infinity or NaN. Both zeros give 0.']);
  const te = b => { const r = bitsToRat(b); F.v(hex(b), r ? rs(r) : 'None'); };
  F.c('--- zeros, units, boundaries, classic values, infinities and NaN');
  [...SPECIALS, ...NONFINITE].forEach(te);
  F.c('--- every power of two exponent class: sampled exponents with random significands');
  for (let E = 0; E <= 0x7fe; E += 37) te((BigInt(rnd(2)) << 63n) | (BigInt(E) << 52n) | rbits(52));
  F.c('--- pseudo-random bit patterns');
  for (let i = 0; i < 200; i++) { let b = rbits(64); if ((b & INF) === INF) b ^= 1n << 62n; te(b); }
  for (let i = 0; i < 60; i++) te((BigInt(rnd(2)) << 63n) | (BigInt(1023 - 70 + rnd(140)) << 52n) | rbits(52));
  for (let i = 0; i < 30; i++) te((BigInt(rnd(2)) << 63n) | rbits(52)); // subnormals
  F.close();
}

// ================================================================ compare.tsv
const D = b => ({ d: b });
const X = (n, d = 1n) => ({ r: rat(BigInt(n), BigInt(d)) });
const tok = v => (v.r ? rs(v.r) : hex(v.d));
function cmpVals(a, b) {
  const ext = v => { // [class, exact]: class -2 NaN, -1 -inf, 0 finite, 1 +inf
    if (v.r) return [0, v.r];
    const r = bitsToRat(v.d); if (r) return [0, r];
    return (v.d & ~SIGN) > INF ? [-2] : [(v.d & SIGN) ? -1 : 1];
  };
  const [ca, ra] = ext(a), [cb, rb] = ext(b);
  if (ca === -2 || cb === -2) return 'None';
  if (ca !== 0 || cb !== 0) return ca < cb ? -1 : ca > cb ? 1 : 0;
  return rcmp(ra, rb);
}
{
  reseed(5);
  const F = file('compare.tsv', [
    'Mathematical comparison. Generated by gen.js (see README.md).',
    '<a> <b> <-1|0|1|None>: each operand is an exact number (N or N/D, canonical) or a double',
    '(x and 16 hexadecimal digits); the sign of compare a b, or None when either is NaN.',
    'The driver also checks compare b a.']);
  const c = (a, b) => F.v(tok(a), tok(b), cmpVals(a, b));
  const ONE = 0x3ff0000000000000n, T53 = 0x4340000000000000n, THIRD = 0x3fd5555555555555n;
  F.c('--- acceptance criteria: 1 and 1.0; 9007199254740993 and 9007199254740992.0');
  c(X(1), D(ONE)); c(X(9007199254740993n), D(T53)); c(X(9007199254740992n), D(T53)); c(X(9007199254740991n), D(T53)); c(X(-9007199254740993n), D(SIGN | T53));
  c(X(9007199254740993n), D(T53 + 1n)); c(X(9007199254740994n), D(T53 + 1n)); c(X(18014398509481985n, 2), D(T53)); c(X(18014398509481983n, 2), D(T53));
  F.c('--- 1/3 and the doubles around it');
  for (const b of [THIRD - 1n, THIRD, THIRD + 1n]) { c(X(1, 3), D(b)); c(X(-1, 3), D(SIGN | b)); c(X(1, 3), D(SIGN | b)); }
  { const r = bitsToRat(THIRD); c({ r }, D(THIRD)); c({ r }, X(1, 3)); c(X(1, 10), D(0x3fb999999999999an)); c(X(1, 2), D(0x3fe0000000000000n)); c(X(3, 10), D(0x3fd3333333333333n)); c(X(3, 10), D(0x3fd3333333333334n)); }
  F.c('--- zeros');
  const zeros = [X(0), D(0n), D(SIGN)];
  for (const a of zeros) for (const b of zeros) c(a, b);
  for (const z of zeros) for (const o of [X(1), X(-1), X(1, P(10, 400)), X(-1, P(10, 400)), D(1n), D(SIGN | 1n), D(INF), D(SIGN | INF), D(NAN)]) c(z, o);
  F.c('--- infinities and NaN');
  const ends = [D(INF), D(SIGN | INF), D(NAN), D(SIGN | NAN), D(INF | 1n), X(0), X(1), X(-1, 3), X(P(10, 400)), X(-P(10, 400)), X(P(2, 1024)), D(MAXD), D(SIGN | MAXD), D(ONE)];
  for (const a of [D(INF), D(SIGN | INF), D(NAN), D(SIGN | NAN), D(INF | 1n)]) for (const b of ends) c(a, b);
  F.c('--- huge exact numbers and the largest double');
  const maxd = P(2, 1024) - P(2, 971);
  for (const x of [maxd - 1n, maxd, maxd + 1n, P(2, 1024) - P(2, 970), P(2, 1024), P(10, 400), P(10, 5000)]) { c(X(x), D(MAXD)); c(X(-x), D(SIGN | MAXD)); c(X(x), D(SIGN | MAXD)); }
  c(X(2n * maxd + 1n, 2), D(MAXD)); c(X(2n * maxd - 1n, 2), D(MAXD)); c(X(maxd * P(10, 500) + 1n, P(10, 500)), D(MAXD));
  F.c('--- tiny ratios and the smallest subnormal');
  for (const [n, d] of [[1n, P(2, 1074)], [1n, P(2, 1075)], [1n, P(2, 1074) + 1n], [1n, P(2, 1074) - 1n], [1n, P(10, 400)], [1n, P(10, 5000)], [3n, P(2, 1075)], [P(10, 50) + 1n, P(10, 50) * P(2, 1074)], [P(10, 50) - 1n, P(10, 50) * P(2, 1074)]])
    for (const b of [0n, 1n, 2n]) { c(X(n, d), D(b)); c(X(-n, d), D(SIGN | b)); }
  F.c('--- exact against exact');
  for (const [a, b] of [[X(1, 2), X(1, 3)], [X(1, 2), X(2, 3)], [X(-1, 2), X(-1, 3)], [X(-1, 2), X(1, 3)], [X(1, 2), X(1, 2)], [X(1, 2), X(1)], [X(3, 2), X(1)], [X(3, 2), X(2)], [X(-3, 2), X(-2)], [X(-3, 2), X(-1)], [X(0), X(1, 2)], [X(0), X(-1, 2)],
    [X(P(10, 40) + 1n, P(10, 40)), X(1)], [X(P(10, 40) - 1n, P(10, 40)), X(1)], [X(P(10, 40)), X(P(10, 40) + 1n)], [X(-P(10, 40)), X(P(10, 40))], [X(P(2, 64)), X(P(2, 64) - 1n)], [X(22, 7), X(355, 113)]]) c(a, b);
  for (let i = 0; i < 100; i++) {
    const n = rsign(rdigits(1 + rnd(120))), d = rdigits(1 + rnd(120)), k = rdigits(1 + rnd(60));
    c(X(n, d), X(n * k + BigInt(rnd(3) - 1), d * k));
    if (i % 4 === 0) c(X(n, d), X(rsign(rdigits(1 + rnd(120))), rdigits(1 + rnd(120))));
  }
  F.c('--- a double against its own exact value, and against that value moved by a hair');
  for (let i = 0; i < 140; i++) {
    let b = i < 20 ? SPECIALS[2 + i] : rbits(64); if ((b & INF) === INF) b ^= 1n << 62n;
    const r = bitsToRat(b), eps = [1n, r[1] * P(10, 1 + rnd(320))], k = rnd(3) - 1;
    c({ r: k === 0 ? r : k > 0 ? radd(r, eps) : rsub(r, eps) }, D(b));
    if (i % 3 === 0 && (b & ~SIGN) < MAXD) { const nb = b + 1n, mid = rmul(radd(r, bitsToRat(nb)), [1n, 2n]); c({ r: mid }, D(b)); c({ r: mid }, D(nb)); c(D(b), D(nb)); }
  }
  F.c('--- double against double');
  for (let i = 0; i < 80; i++) { const a = pick([...SPECIALS, ...NONFINITE, rbits(64), rbits(64), rbits(64)]); c(D(a), D(pick([a, a ^ SIGN, a + 1n, rbits(64), pick(SPECIALS), pick(NONFINITE)]) & M64)); }
  F.c('--- pseudo-random exact against pseudo-random double');
  for (let i = 0; i < 120; i++) {
    const b = i % 2 ? rbits(64) : (BigInt(rnd(2)) << 63n) | (BigInt(1023 - 40 + rnd(80)) << 52n) | rbits(52);
    c(X(rsign(rdigits(1 + rnd(i % 2 ? 330 : 25))), rdigits(1 + rnd(i % 2 ? 330 : 25))), D(b));
  }
  F.close();
}

// ================================================================ mixed.tsv
{
  reseed(6);
  const F = file('mixed.tsv', [
    'Arithmetic with at least one double operand, and the division-by-zero table.',
    'Generated by gen.js (see README.md).',
    'add|sub|mul|div <a> <b> <result>: operands are exact (N or N/D) or doubles (x and 16 hexadecimal',
    'digits). The result is a double (x…), nan for any NaN, Division_by_zero, or an exact number.']);
  const fn = { add: (a, b) => a + b, sub: (a, b) => a - b, mul: (a, b) => a * b, div: (a, b) => a / b };
  const num = v => bitsToNum(v.r ? toBits(v.r) : v.d);
  const m = (o, a, b) => {
    if (a.r && b.r) return F.v(o, tok(a), tok(b), o === 'div' && b.r[0] === 0n ? 'Division_by_zero' : rs({ add: radd, sub: rsub, mul: rmul, div: rdiv }[o](a.r, b.r)));
    const z = fn[o](num(a), num(b));
    F.v(o, tok(a), tok(b), Number.isNaN(z) ? 'nan' : hex(numToBits(z)));
  };
  const f = x => D(numToBits(x));
  F.c('--- division by zero: exact by exact zero is an error, anything else follows IEEE 754');
  for (const a of [X(1), X(-1), X(0), X(1, 2), X(-1, 2), X(P(10, 400))]) m('div', a, X(0));
  for (const a of [X(1), X(-1), X(0), X(1, 2), X(-1, 2), X(P(10, 400)), X(1, P(10, 400)), f(1), f(-1), f(0), f(-0), f(Infinity), f(-Infinity), f(NaN)])
    for (const z of [f(0), f(-0), X(0)]) if (!(a.r && z.r)) m('div', a, z);
  F.c('--- the exact operand is converted to the nearest double first');
  for (const o of ['add', 'sub', 'mul', 'div']) {
    for (const [a, b] of [[X(1), f(1)], [X(1), f(0.5)], [X(1, 2), f(0.5)], [X(1, 3), f(0.5)], [X(1, 3), f(1 / 3)], [X(2, 3), f(1 / 3)], [X(1, 10), f(0.2)], [X(3, 10), f(0.1)], [X(1, 10), f(3)],
      [X(9007199254740993n), f(0)], [X(9007199254740993n), f(1)], [X(9007199254740995n), f(-1)], [X(18014398509481985n, 2), f(1)], [X(P(2, 64) + 1n), f(2 ** 64)], [X(P(10, 23)), f(1e23)], [X(P(10, 23)), f(1)],
      [X(P(10, 400)), f(1)], [X(P(10, 400)), f(Infinity)], [X(P(10, 400)), f(-Infinity)], [X(-P(10, 400)), f(Infinity)], [X(P(10, 400)), f(0)], [X(P(10, 400)), f(1e-300)], [X(P(2, 1024) - P(2, 970) - 1n), f(1.7976931348623157e308)],
      [X(P(2, 1024) - P(2, 970)), f(1.7976931348623157e308)], [X(1, P(10, 400)), f(1)], [X(-1, P(10, 400)), f(1)], [X(1, P(10, 400)), f(Infinity)], [X(-1, P(10, 400)), f(0)], [X(-1, P(10, 400)), f(-0)], [X(1, P(2, 1074)), f(5e-324)],
      [X(1, P(2, 1075)), f(5e-324)], [X(3, P(2, 1075)), f(5e-324)], [X(0), f(0)], [X(0), f(-0)], [X(0), f(1)], [X(0), f(-1)], [X(0), f(Infinity)], [X(0), f(NaN)], [X(1), f(NaN)], [X(1, 3), f(NaN)], [X(1), f(Infinity)],
      [X(-1), f(Infinity)], [X(1), f(-Infinity)], [X(7), f(1e308)], [X(2), f(1.7976931348623157e308)], [X(-2), f(1.7976931348623157e308)], [X(1, 2), f(5e-324)], [X(3, 2), f(5e-324)], [X(1), f(-1)], [X(-1, 3), f(1 / 3)],
      [X(1), f(1e-17)], [X(1), f(1.1102230246251565e-16)], [X(1), f(1.1102230246251568e-16)], [X(3), f(1e16)], [X(10), f(0.1)], [X(123456789), f(1e-9)]]) { m(o, a, b); m(o, b, a); }
    for (const [a, b] of [[f(0.1), f(0.2)], [f(1), f(3)], [f(0), f(-0)], [f(-0), f(-0)], [f(Infinity), f(-Infinity)], [f(Infinity), f(0)], [f(1e308), f(1e308)], [f(5e-324), f(0.5)], [f(NaN), f(1)], [f(1.5), f(-1.5)]]) { m(o, a, b); m(o, b, a); }
  }
  F.c('--- pseudo-random operands');
  const rdouble = () => pick([() => (BigInt(rnd(2)) << 63n) | (BigInt(1023 - 60 + rnd(120)) << 52n) | rbits(52), () => (BigInt(rnd(2)) << 63n) | (BigInt(1023 - 60 + rnd(120)) << 52n) | rbits(52),
    () => numToBits(rnd(21) - 10), () => rbits(64), () => pick(SPECIALS), () => pick(NONFINITE)])();
  const rexact = () => pick([() => X(rsign(rdigits(1 + rnd(30))), rdigits(1 + rnd(30))), () => X(rsign(rdigits(1 + rnd(40)))), () => X(rnd(21) - 10), () => X(rsign(rdigits(1 + rnd(400))), rdigits(1 + rnd(400))), () => X(rnd(41) - 20, 1 + rnd(20))])();
  for (let i = 0; i < 480; i++) {
    const o = ['add', 'sub', 'mul', 'div'][i % 4], k = rnd(5);
    if (k < 2) m(o, rexact(), D(rdouble())); else if (k < 4) m(o, D(rdouble()), rexact()); else m(o, D(rdouble()), D(rdouble()));
  }
  F.close();
}

// ================================================================ decimal_double.tsv
const divergent = [];
{
  reseed(7);
  const F = file('decimal_double.tsv', [
    'Decimal text to double and shortest decimal of a double. Generated by gen.js (see README.md).',
    'parse "<text>" <bits|Invalid_argument>: double_of_decimal; bits are x and 16 hexadecimal digits.',
    'shortest <bits> <digits> <exponent> or shortest <bits> Invalid_argument: shortest_decimal;',
    'the driver also checks the negated double and that d.ddd…e<exponent> parses back to the double.']);
  const pv = s => F.v('parse', q(s), hex(decBits(s)));
  const pboth = s => { pv(s); pv('-' + s); };
  F.c('--- parse: ordinary texts, signs, exponent forms, leading and trailing zeros');
  for (const s of ['0', '0.0', '0e0', '0.000', '000', '0e5', '0e-5', '0E+5', '0.0e400', '0e999999', '0e-999999', '0e99999999999999999999', '0.000e-99999999999999999999', '1', '1.0', '1e0', '1E0', '1e+0', '1e-0', '1E-0', '001', '001.500', '1.5',
    '1.50', '15e-1', '0.15e1', '0.015E+2', '150e-2', '1e5', '1E5', '1e+5', '1e05', '1e+05', '1e-5', '1e-05', '100000', '0.00001', '0.1', '0.2', '0.3', '0.5', '0.7', '2.5', '3.14159', '123456.789', '123456789', '1e21', '1e22', '1e23',
    '1e-7', '12345678901234567890', '0.0001e4', '10000e-4', '1e1', '1e2', '1e15', '1e16', '1e17', '4.35', '0.000001', '8.41', '5e-1', '9.5', '0.6666666666666666', '0.6666666666666667', '0.3333333333333333', '0.33333333333333331',
    '0.333333333333333314829616256247390992939472198486328125', '0.1000000000000000055511151231257827021181583404541015625', '299792458', '6.02214076e23', '6.62607015e-34', '1.602176634e-19']) pboth(s);
  for (const s of ['+0', '+0.0', '+1', '+1.5', '+1.5e3', '+1e+3', '+1e-3', '+0.1']) pv(s);
  F.c('--- parse: the 2^53 neighbourhood');
  for (const s of ['9007199254740991', '9007199254740992', '9007199254740993', '9007199254740994', '9007199254740995', '9007199254740996', '9007199254740997', '9007199254740993.0', '9007199254740993.00000000000000000000000000000000000001',
    '9007199254740992.99999999999999999999999999999999999999', '9007199254740994.99999999999999999999999999999999999999', '9007199254740995.00000000000000000000000000000000000001', '9.007199254740993e15', '9007199254740993e0',
    '900719925474099.3e1', '90071992547409930e-1', '0.9007199254740993e16', '18014398509481986', '18014398509481990', '18014398509481985.999']) pboth(s);
  F.c('--- parse: subnormals and underflow');
  const half = dyadicDecimal([1n, P(2, 1075)]); // exact decimal text of 2^-1075
  for (const s of ['5e-324', '4.9e-324', '4.9406564584124654e-324', '4.94065645841246544e-324', '3e-324', '2.5e-324', '2.4703282292062327e-324', '2.4703282292062328e-324', '2.47032822920623272e-324', '2.4703282292062327208e-324',
    '2.4703282292062327209e-324', '2e-324', '1e-324', '1e-325', '1e-400', '1e-5000', '1e-99999999999999999999', '7.4e-324', '7.5e-324', '7.41e-324', '7.4109846876186981626e-324', '7.4109846876186981627e-324', '1e-323', '1.2e-323',
    '2.2250738585072011e-308', '2.2250738585072012e-308', '2.2250738585072014e-308', '2.2250738585072009e-308', '2.225073858507201e-308', '2.2250738585072013e-308', '2.2250738585072016e-308', '2.2250738585072018e-308', '1e-307', '1e-308', '1e-309', '1e-310',
    '1e-320', '1e-322', '0.' + '0'.repeat(400) + '1', '0.' + '0'.repeat(322) + '1', '0.' + '0'.repeat(323) + '1', '0.' + '0'.repeat(323) + '3', '0.' + '0'.repeat(320) + '49', '1' + '0'.repeat(50) + 'e-374', '0.' + '0'.repeat(400) + '1e400',
    '0.' + '0'.repeat(400) + '1e78', half, scientific(half), half + '1', half.slice(0, -1) + '4', half + '0000000000000000000000000001', scientific(half.slice(0, -1) + '4' + '9'.repeat(40)),
    dyadicDecimal([3n, P(2, 1075)]), dyadicDecimal([3n, P(2, 1075)]) + '1', dyadicDecimal([3n, P(2, 1075)]).slice(0, -1) + '4', dyadicDecimal([P(2, 53) - 1n, P(2, 1075)]), dyadicDecimal([P(2, 53) - 1n, P(2, 1075)]).slice(0, -1) + '4',
    dyadicDecimal([P(2, 53) - 3n, P(2, 1075)]), dyadicDecimal([P(2, 53) - 3n, P(2, 1075)]) + '1', dyadicDecimal([P(2, 53) - 3n, P(2, 1075)]).slice(0, -1) + '4']) pboth(s);
  F.c('--- parse: the largest double and overflow to an infinity');
  const maxd = P(2, 1024) - P(2, 971), thr = P(2, 1024) - P(2, 970);
  for (const s of ['1.7976931348623157e308', '1.7976931348623158e308', '1.79769313486231580e308', '1.7976931348623159e308', '1.797693134862315807e308', '1.797693134862315808e308', '1.7976931348623157081e308', '1.7976931348623156e308',
    '1.7976931348623155e308', '1.8e308', '2e308', '1e308', '1e309', '1e310', '1e400', '1e5000', '1e99999999999999999999', '0.1e310', '0.00001e314', '179769313486231570e291', '1' + '0'.repeat(308), '1' + '0'.repeat(309),
    '1' + '0'.repeat(400) + 'e-100', '1' + '0'.repeat(400) + 'e-91', '1' + '0'.repeat(400) + 'e-92', String(maxd), String(maxd) + '.0', String(maxd + 1n), String(thr - 1n), String(thr - 1n) + '.999999999999', String(thr), String(thr) + '.0',
    String(thr) + '.000000000000000000000000000001', String(thr + 1n), String(P(2, 1024)), scientific(String(thr)), scientific(String(thr - 1n))]) pboth(s);
  F.c('--- parse: halfway points with long tails');
  for (const [n, k] of [[P(2, 53) + 1n, 53], [P(2, 53) + 3n, 53], [P(2, 53) - 1n, 54], [P(2, 54) - 1n, 54], [P(2, 53) + 1n, 0], [P(2, 53) + 1n, 60], [P(2, 53) + 1n, 300], [3n * P(2, 53) + 3n, 600]]) {
    const t = dyadicDecimal([n, P(2, k)]);
    for (const s of [t, t.includes('.') ? t + '0000000000000000000000000000000000000000000000000001' : t + '.0000000000000000000000000000000000000000000000000001',
      t.includes('.') ? t.slice(0, -1) + '4' + '9'.repeat(60) : String(n - 1n) + '.' + '9'.repeat(60), scientific(t)]) pboth(s);
  }
  pboth('1.' + '0'.repeat(800) + '1'); pboth('0.' + '9'.repeat(800)); pboth('0.1' + '0'.repeat(1000) + '1'); pboth('1' + '0'.repeat(200) + '.' + '0'.repeat(200) + '1e-200');
  for (let i = 0; i < 100; i++) {
    let b = rbits(63); if (i % 5 === 0) b &= (1n << 55n) - 1n; if (i % 5 === 1) b = (b & ((1n << 52n) - 1n)) | (BigInt(1023 + rnd(100) - 50) << 52n); if (b >= MAXD) b = MAXD - 1n - BigInt(rnd(5));
    const t = dyadicDecimal(rmul(radd(bitsToRat(b), bitsToRat(b + 1n)), [1n, 2n])), sgn = rnd(2) ? '-' : '';
    const up = t.includes('.') ? t + '0'.repeat(rnd(30)) + '1' : t + '.' + '0'.repeat(rnd(30)) + '1';
    const down = t.includes('.') ? t.slice(0, -1) + '4' + '9'.repeat(1 + rnd(30)) : String(BigInt(t) - 1n) + '.' + '9'.repeat(1 + rnd(30));
    for (const s of [t, up, down]) pv(sgn + (rnd(3) === 0 ? scientific(s) : s));
  }
  F.c('--- parse: pseudo-random digit strings and exponents');
  for (let i = 0; i < 300; i++) {
    const digits = String(rdigits(1 + rnd(i % 4 ? 22 : 60))), cut = rnd(digits.length + 1);
    let s = cut === 0 ? pick(['0.', '0.00']) + digits : cut === digits.length ? digits : digits.slice(0, cut) + '.' + digits.slice(cut);
    if (rnd(4)) s += pick(['e', 'E']) + pick(['', '+', '-', '-']) + String(i % 3 ? rnd(30) : rnd(340));
    pv(pick(['', '', '-']) + s);
  }
  F.c('--- parse: 17-digit and shortest texts of pseudo-random doubles');
  for (let i = 0; i < 200; i++) {
    let b = rbits(64); if ((b & INF) === INF) b ^= 1n << 62n;
    const x = bitsToNum(b), s = i % 2 ? x.toExponential(16) : String(x);
    if (decBits(s) !== b && !(b === SIGN || b === 0n)) throw new Error('round trip: ' + s);
    pv(s);
  }
  F.c('--- parse: texts outside the grammar');
  for (const s of ['', '+', '-', '1.', '.5', '1e', '1e+', '1e-', '0x10', '1_000', 'nan', 'inf', 'infinity', ' 1', '1 ', '1.5.2', '1e5.0', '--1', '1/2', '1f', 'NaN', 'Infinity', '-inf', '+inf', '-Infinity', '-nan', '.', 'e5', '.e5', '1.e5',
    '-.5', '+.5', '5.', '-5.', '1.5e', '1.5e+', '1.5E-', '1e5e5', '1ee5', '1e+-5', '1e--5', '1e++5', '++1', '+-1', '-+1', '1,5', '1 e5', '1e 5', '1. 5', '1 .5', '0x1p3', '0x1.8p1', '1d5', '1D5', '1p5', '1_0.5', '1.5_0', '1e1_0', '1.5f',
    '1.5L', '1.5d', '1e5f', '1x', 'x1', 'e', 'E5', '1e5 ', '- 1', '1e.5', '1.-5', '1.+5', '1..5', '..5', '0b1', '0o7', '1e5.', '١', '1٫5', '(1)', '1%', '$1', '1.5e3.0', '0x', '-e5', '+e5', 'i', '1i', '1/0']) { if (DEC.test(s)) throw new Error('in the grammar: ' + s); F.v('parse', q(s), 'Invalid_argument'); }

  const sv = b => {
    const spec = shortestSpec(b), node = shortestNode(b);
    checkedShortest++;
    // A disagreement with Node is reported and the vector is left out: neither is picked.
    if (spec[0] !== node[0] || spec[1] !== node[1]) { divergent.push(`${hex(b)}\t${spec.join(' ')}\t${node.join(' ')}`); return; }
    F.v('shortest', hex(b), spec[0], spec[1]);
  };
  F.c('--- shortest: the examples of the interface and classic hard cases');
  for (const x of [0.1, 1, 100, 123456789, 5e-324, 1.7976931348623157e308, 2.2250738585072014e-308, 2.225073858507201e-308, 0.3, 2 / 3, 1 / 3, 1e21, 1e22, 1e23, 9.999999999999999e22, 1.0000000000000001e23, 123456.789, 0.5, 0.2, 0.7, 1.5, 2.5,
    9007199254740991, 9007199254740992, 9007199254740994, 9007199254740996, 9007199254740990, 18014398509481984, 18014398509481988, 4503599627370496, 4503599627370496.5, 4503599627370495.5, 0.1 + 0.2, 1e-7, 1e-6, 1.1, 1.0000000000000002,
    0.9999999999999999, 4.35, 8.41, 5e-323, 1e-323, 1.5e-323, 4.4501477170144023e-308, 1.2345678901234567e-300, 1.7976931348623155e308, 8.98846567431158e307, 3.141592653589793, 2.718281828459045, 1e15, 1e16, 1e17, 123, 1200, 0.00012, 1e300, 1e-300,
    9.5367431640625e-7, 2.9802322387695312e-8, 5.960464477539063e-8, 299792458, 6.02214076e23, 1.602176634e-19, 9.109383701528e-31, 4.9e-322, 1.8014398509481984e16, 7.205759403792794e16, 1.4411518807585587e17, 2.0e-308, 3e-310]) sv(numToBits(x));
  F.c('--- shortest: every power of two, 2^-1074 to 2^1023 (the rounding interval is asymmetric');
  F.c('from 2^-1021 up: the double below is twice as close as the double above)');
  for (let k = 0; k < 52; k++) sv(1n << BigInt(k)); // subnormal: 2^-1074 … 2^-1023
  for (let E = 1; E <= 0x7fe; E++) sv(BigInt(E) << 52n); // normal: 2^-1022 … 2^1023
  F.c('--- shortest: the doubles just below and just above powers of two');
  for (let E = 2; E <= 0x7fe; E += 41) { sv((BigInt(E) << 52n) - 1n); sv((BigInt(E) << 52n) + 1n); }
  F.c('--- shortest: powers of ten');
  for (let k = -323; k <= 308; k += k > -25 && k < 25 ? 1 : 13) sv(numToBits(Number(`1e${k}`)));
  F.c('--- shortest: pseudo-random bit patterns');
  for (let i = 0; i < 400; i++) { let b = rbits(63); if ((b & INF) === INF) b ^= 1n << 62n; if (i % 10 === 0) b &= (1n << 52n) - 1n; if (b === 0n) b = 1n; sv(b); }
  for (let i = 0; i < 100; i++) sv((BigInt(1023 - 30 + rnd(90)) << 52n) | rbits(52));
  for (let i = 0; i < 60; i++) sv(numToBits(Number(`${1 + rnd(999)}e${rnd(60) - 30}`)));
  F.c('--- shortest: zeros, infinities and NaN are refused');
  for (const b of [0n, SIGN, INF, SIGN | INF, NAN, SIGN | NAN, INF | 1n]) F.v('shortest', hex(b), 'Invalid_argument');
  F.close();
}

if (process.argv[3]) fs.writeFileSync(process.argv[3], divergent.map(d => d + '\n').join(''));
console.log(totals.join('\n'));
console.log(`nearest-double proofs: ${checkedNearest}; Number(BigInt) agreements: ${checkedNumber}; Number(text) agreements: ${checkedParse}; shortest derivations: ${checkedShortest}, differing from Node: ${divergent.length}`);
````

### verify.pl

````perl
#!/usr/bin/env perl
# Independent re-derivation of the vectors of tests/corpus/numbers with
# Math::BigInt / Math::BigRat and Perl's own doubles.
# Usage: perl verify.pl <corpus-directory>
use strict; use warnings;
use Math::BigInt; use Math::BigRat; use Math::BigFloat;

my $dir = shift or die "usage: perl verify.pl <corpus-directory>\n";
my $bad = 0;
sub I { Math::BigInt->new($_[0]) }
sub rows {
  my ($name, $f) = @_;
  open my $h, '<', "$dir/$name" or die "$name: $!";
  my ($n, $line) = (0, 0);
  while (<$h>) {
    $line++; chomp; next if /^#/ || $_ eq '';
    my @c = split /\t/, $_, -1; $n++;
    my $err = $f->(@c);
    if (defined $err) { $bad++; print "MISMATCH $name:$line: $err\n"; }
  }
  print "$name: $n vectors re-derived\n";
}
sub expect { my ($got, $want) = @_; "$got" eq "$want" ? undef : "expected $want, derived $got" }

# ---- doubles: [num, den] pairs of BigInt, den a power of two (or anything positive)
my $TWO = I(2);
sub bits_parts { my $h = shift; $h =~ s/^x// or die "bits: $h"; my ($hi, $lo) = (hex(substr $h, 0, 8), hex(substr $h, 8)); ($hi >> 31, ($hi >> 20) & 0x7ff, I($hi & 0xfffff) * 4294967296 + $lo) }
sub mag_value { # [num, den] of the positive double whose magnitude bits are the BigInt $m; 2^1024 for the infinity pattern
  my $m = shift; my $E = ($m >> 52)->numify; my $F = $m - (I($E) << 52);
  return [$TWO ** 1024, I(1)] if $E == 0x7ff;
  my ($s, $q) = $E == 0 ? ($F, -1074) : ($F + ($TWO ** 52), $E - 1075);
  $q >= 0 ? [$s * $TWO ** $q, I(1)] : [$s, $TWO ** -$q];
}
sub bits_exact { # (class, [num, den]) with class nan, +inf, -inf or fin
  my ($sg, $E, $F) = bits_parts(shift);
  return $F->is_zero ? ($sg ? '-inf' : '+inf') : 'nan' if $E == 0x7ff;
  my $v = mag_value((I($E) << 52) + $F); $v->[0] = -$v->[0] if $sg;
  ('fin', $v);
}
sub dist_cmp { # compare |x - a| with |x - b|
  my ($x, $a, $b) = @_;
  my $da = ($x->[0] * $a->[1] - $a->[0] * $x->[1])->babs * $b->[1];
  my $db = ($x->[0] * $b->[1] - $b->[0] * $x->[1])->babs * $a->[1];
  $da->bcmp($db);
}
my $INFM = I(0x7ff) << 52;
# Nearest double of the exact [num, den]: start from Perl's own conversion of a
# 40-digit quotient, then walk to the nearest neighbour with exact comparisons.
sub nearest_bits {
  my ($n, $d) = @_; my $neg = $n->is_neg; my $x = [$n->copy->babs, $d];
  my $guess = 0 + Math::BigFloat->new($x->[0])->bdiv($d, 40)->bsstr;
  my ($hi, $lo) = unpack 'NN', pack 'd>', $guess;
  my $m = I($hi) * 4294967296 + $lo;
  for (;;) {
    my $here = mag_value($m);
    if ($m < $INFM) { my $c = dist_cmp($x, mag_value($m + 1), $here); if ($c < 0 || ($c == 0 && $m->is_odd)) { $m++; next } }
    if ($m > 0) { my $c = dist_cmp($x, mag_value($m - 1), $here); if ($c < 0 || ($c == 0 && $m->is_odd)) { $m--; next } }
    last;
  }
  $m += I(1) << 63 if $neg && !$n->is_zero;
  my $s = substr $m->as_hex, 2; 'x' . ('0' x (16 - length $s)) . $s;
}
sub exact_pair { my ($n, $d) = split m{/}, shift; (I($n), I($d // 1)) }
sub canon { my ($n, $d) = @_; my $g = Math::BigInt::bgcd($n, $d); $g = I(1) if $g->is_zero; ($n, $d) = ($n / $g, $d / $g); $d->is_one ? "$n" : "$n/$d" }
sub dec_pair { # decimal text of the double grammar to (sign, num, den), or undef when outside the grammar
  my $s = shift; $s =~ /^([+-]?)([0-9]+)(?:\.([0-9]+))?(?:[eE]([+-]?[0-9]+))?$/ or return;
  my ($sg, $i, $f, $e) = ($1, $2, $3 // '', $4 // 0);
  my $n = I($i . $f); return ($sg, I(0), I(1)) if $n->is_zero;
  my $x = I($e) - length $f; my $mag = $x + length "$n";
  return ($sg, I(1), I(0)) if $mag > 400;                      # certainly beyond the largest double
  return ($sg, I(1), I(10) ** 2000) if $mag < -400;            # certainly below half the smallest subnormal
  $x = $x->numify;
  $x >= 0 ? ($sg, $n * I(10) ** $x, I(1)) : ($sg, $n, I(10) ** -$x);
}
sub flip { my $b = shift; my $c = hex(substr $b, 1, 1) ^ 8; 'x' . sprintf('%x', $c) . substr $b, 2 }

rows('integer.tsv', sub {
  my ($op, $a, $b, @r) = @_;
  if ($op eq 'of_decimal') {
    $a =~ /^"(.*)"$/s or return 'unquoted text'; my $t = $1;
    return expect($t =~ /^[+-]?[0-9]+$/a ? I($t) : 'None', $b);
  }
  my ($x, $y) = (I($a), I($b));
  return 'operand is not canonical' if "$x" ne $a || "$y" ne $b;
  return expect($x + $y, $r[0]) if $op eq 'add';
  return expect($x - $y, $r[0]) if $op eq 'sub';
  return expect($x * $y, $r[0]) if $op eq 'mul';
  return expect(Math::BigInt::bgcd($x, $y), $r[0]) if $op eq 'gcd';
  return expect($x <=> $y, $r[0]) if $op eq 'cmp';
  if ($op eq 'divmod') {
    return expect('Division_by_zero', $r[0]) if $y->is_zero;
    my ($q, $m) = $x->copy->btdiv($y);
    return expect("$q $m", "$r[0] $r[1]");
  }
  "unknown operation $op";
});

rows('ratio.tsv', sub {
  my ($op, $a, $b, $r) = @_;
  if ($op eq 'ratio') {
    return expect('Division_by_zero', $r) if I($b)->is_zero;
    return expect(Math::BigRat->new(I($a), I($b)), $r);
  }
  my $x = Math::BigRat->new($a); return 'operand is not canonical' if "$x" ne $a;
  return expect(-$x, $b) if $op eq 'neg';
  my $y = Math::BigRat->new($b); return 'operand is not canonical' if "$y" ne $b;
  return expect($x + $y, $r) if $op eq 'add';
  return expect($x - $y, $r) if $op eq 'sub';
  return expect($x * $y, $r) if $op eq 'mul';
  return expect($y->is_zero ? 'Division_by_zero' : $x / $y, $r) if $op eq 'div';
  "unknown operation $op";
});

rows('to_double.tsv', sub { my ($x, $bits) = @_; expect(nearest_bits(exact_pair($x)), $bits) });

rows('to_exact.tsv', sub {
  my ($bits, $r) = @_; my ($k, $v) = bits_exact($bits);
  expect($k eq 'fin' ? canon(@$v) : 'None', $r);
});

rows('compare.tsv', sub {
  my ($a, $b, $r) = @_;
  my @v = map { /^x/ ? [bits_exact($_)] : ['fin', [exact_pair($_)]] } $a, $b;
  return expect('None', $r) if grep { $_->[0] eq 'nan' } @v;
  my @rank = map { $_->[0] eq '+inf' ? 1 : $_->[0] eq '-inf' ? -1 : 0 } @v;
  return expect($rank[0] <=> $rank[1], $r) if $rank[0] || $rank[1];
  my ($p, $q) = map { $_->[1] } @v;
  expect(($p->[0] * $q->[1])->bcmp($q->[0] * $p->[1]), $r);
});

rows('mixed.tsv', sub {
  my ($op, $a, $b, $r) = @_;
  if ($a !~ /^x/ && $b !~ /^x/) {
    my ($x, $y) = (Math::BigRat->new($a), Math::BigRat->new($b));
    return expect($op eq 'add' ? $x + $y : $op eq 'sub' ? $x - $y : $op eq 'mul' ? $x * $y : $y->is_zero ? 'Division_by_zero' : $x / $y, $r);
  }
  my ($x, $y) = map { unpack 'd>', pack 'H16', substr((/^x/ ? $_ : nearest_bits(exact_pair($_))), 1) } $a, $b;
  my $z;
  if ($op eq 'div' && $y == 0) { # Perl refuses to divide by zero: IEEE 754 by hand
    my $neg = (unpack('H1', pack 'd>', $x) =~ /[89a-f]/) ^ (unpack('H1', pack 'd>', $y) =~ /[89a-f]/);
    $z = ($x != $x || $x == 0) ? 'nan' : $neg ? 'xfff0000000000000' : 'x7ff0000000000000';
  } else {
    my $v = $op eq 'add' ? $x + $y : $op eq 'sub' ? $x - $y : $op eq 'mul' ? $x * $y : $x / $y;
    $z = $v != $v ? 'nan' : 'x' . unpack 'H16', pack 'd>', $v;
    if ($v == 0) { # Perl's integer-preserving arithmetic loses the sign of a zero: IEEE 754 by hand
      my ($nx, $ny) = map { scalar(unpack('H1', pack 'd>', $_) =~ /[89a-f]/) } $x, $y;
      $ny = !$ny if $op eq 'sub';
      my $neg = ($op eq 'mul' || $op eq 'div') ? ($nx xor $ny) : ($x == 0 && $y == 0 && $nx && $ny);
      $z = $neg ? 'x8000000000000000' : 'x0000000000000000';
    }
  }
  expect($z, $r);
});

rows('decimal_double.tsv', sub {
  my ($op, $a, @r) = @_;
  if ($op eq 'parse') {
    $a =~ /^"(.*)"$/s or return 'unquoted text';
    my ($sg, $n, $d) = dec_pair($1);
    return expect('Invalid_argument', $r[0]) unless defined $sg;
    my $bits = $d->is_zero ? 'x7ff0000000000000' : nearest_bits($n, $d);
    return expect($sg eq '-' ? flip($bits) : $bits, $r[0]);
  }
  if ($op eq 'shortest') {
    my ($k, $v) = bits_exact($a);
    return expect('Invalid_argument', $r[0]) if $k ne 'fin' || $v->[0]->is_zero;
    # No interval here: only exact read-backs. Decimals reading back as x form
    # a range around x, so at each place 10^k it is enough to try the two
    # multiples of 10^k around x: if neither reads back, none of that length does.
    my ($N, $D) = ($v->[0]->copy->babs, $v->[1]); my $mag = 'x' . sprintf('%x', hex(substr $a, 1, 1) & 7) . substr $a, 2;
    my $ge = sub { my $e = shift; $e >= 0 ? $N >= $D * I(10) ** $e : $N * I(10) ** -$e >= $D };
    my $e10 = length("$N") - length("$D"); $e10-- until $ge->($e10); $e10++ while $ge->($e10 + 1);
    for my $n (1 .. 17) {
      my $p = $e10 - $n + 1;
      my ($num, $den) = $p >= 0 ? ($N, $D * I(10) ** $p) : ($N * I(10) ** -$p, $D);
      my $below = $num->copy->btdiv($den); my $exact = ($below * $den == $num);
      my @ok;
      for my $t ($below, $below + 1) {
        next if $t->is_zero;
        my ($tn, $td) = $p >= 0 ? ($t * I(10) ** $p, I(1)) : ($t, I(10) ** -$p);
        push @ok, [$t, ($t * $den - $num)->babs] if nearest_bits($tn, $td) eq $mag;
        last if $exact;
      }
      next unless @ok;
      my $best = $ok[0];
      if (@ok == 2) { my $c = $ok[1][1]->bcmp($ok[0][1]); $best = $ok[1] if $c < 0 || ($c == 0 && $ok[1][0]->is_even); }
      my $digits = "$best->[0]"; my $e = $p + length($digits) - 1; $digits =~ s/0+$//;
      return "a decimal of fewer than $n digits reads back" if length($digits) != $n;
      return expect("$digits $e", "$r[0] $r[1]");
    }
    return 'no round trip within 17 digits';
  }
  "unknown operation $op";
});

print $bad ? "$bad MISMATCHES\n" : "all vectors agree\n";
exit($bad ? 1 : 0);
````
