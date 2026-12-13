//! Scalar unkeyed BLAKE3, 32-byte output. See the upstream BLAKE3 specification.
pub type Digest = [u8; 32];
type Cv = [u32; 8];
const IV: Cv = [
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
];
const CHUNK_START: u32 = 1;
const CHUNK_END: u32 = 2;
const PARENT: u32 = 4;
const ROOT: u32 = 8;
const CHUNK: usize = 1024;
const BLOCK: usize = 64;
// At most 54 bits in a byte-size u64 divided by the 1024-byte chunk size.
const STACK: usize = 54;

#[inline]
fn mix(v: &mut [u32; 16], [a, b, c, d]: [usize; 4], x: u32, y: u32) {
    v[a] = v[a].wrapping_add(v[b]).wrapping_add(x);
    v[d] = (v[d] ^ v[a]).rotate_right(16);
    v[c] = v[c].wrapping_add(v[d]);
    v[b] = (v[b] ^ v[c]).rotate_right(12);
    v[a] = v[a].wrapping_add(v[b]).wrapping_add(y);
    v[d] = (v[d] ^ v[a]).rotate_right(8);
    v[c] = v[c].wrapping_add(v[d]);
    v[b] = (v[b] ^ v[c]).rotate_right(7);
}

struct Output {
    cv: Cv,
    block: [u32; 16],
    counter: u64,
    len: u32,
    flags: u32,
}

impl Output {
    fn compress(&self, counter: u64, flags: u32) -> Cv {
        let mut v = [0; 16];
        v[..8].copy_from_slice(&self.cv);
        v[8..12].copy_from_slice(&IV[..4]);
        v[12..].copy_from_slice(&[counter as u32, (counter >> 32) as u32, self.len, flags]);
        let mut m = self.block;
        const PERM: [usize; 16] = [2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8];
        for round in 0..7 {
            mix(&mut v, [0, 4, 8, 12], m[0], m[1]);
            mix(&mut v, [1, 5, 9, 13], m[2], m[3]);
            mix(&mut v, [2, 6, 10, 14], m[4], m[5]);
            mix(&mut v, [3, 7, 11, 15], m[6], m[7]);
            mix(&mut v, [0, 5, 10, 15], m[8], m[9]);
            mix(&mut v, [1, 6, 11, 12], m[10], m[11]);
            mix(&mut v, [2, 7, 8, 13], m[12], m[13]);
            mix(&mut v, [3, 4, 9, 14], m[14], m[15]);
            if round != 6 { m = PERM.map(|i| m[i]); }
        }
        std::array::from_fn(|i| v[i] ^ v[i + 8])
    }

    fn cv(&self) -> Cv { self.compress(self.counter, self.flags) }

    fn parent(left: Cv, right: Cv) -> Self {
        let mut block = [0; 16];
        block[..8].copy_from_slice(&left);
        block[8..].copy_from_slice(&right);
        Self { cv: IV, block, counter: 0, len: BLOCK as u32, flags: PARENT }
    }
}

fn chunk_output(chunk: &[u8], counter: u64) -> Output {
    let mut cv = IV;
    let mut rest = chunk;
    let mut flags = CHUNK_START;
    loop {
        let n = rest.len().min(BLOCK);
        let (bytes, tail) = rest.split_at(n);
        let mut raw = [0; BLOCK];
        raw[..n].copy_from_slice(bytes);
        let block = std::array::from_fn(|i| u32::from_le_bytes(raw[i * 4..][..4].try_into().unwrap()));
        let mut out = Output { cv, block, counter, len: n as u32, flags };
        if tail.is_empty() {
            out.flags |= CHUNK_END;
            return out;
        }
        cv = out.cv();
        rest = tail;
        flags = 0;
    }
}

pub struct Hasher {
    chunk: [u8; CHUNK],
    used: usize,
    chunks: u64,
    // One CV per set bit in the completed chunk count, largest subtree first.
    stack: [Cv; STACK],
    depth: usize,
}

impl Hasher {
    pub fn new() -> Self {
        Self { chunk: [0; CHUNK], used: 0, chunks: 0, stack: [[0; 8]; STACK], depth: 0 }
    }

    pub fn update(&mut self, mut bytes: &[u8]) {
        while !bytes.is_empty() {
            // Keep the last chunk (even if full) for the ROOT compression.
            if self.used == CHUNK {
                let mut cv = chunk_output(&self.chunk, self.chunks).cv();
                self.chunks += 1;
                for _ in 0..self.chunks.trailing_zeros() {
                    self.depth -= 1;
                    cv = Output::parent(self.stack[self.depth], cv).cv();
                }
                self.stack[self.depth] = cv;
                self.depth += 1;
                self.used = 0;
            }
            let n = bytes.len().min(CHUNK - self.used);
            self.chunk[self.used..self.used + n].copy_from_slice(&bytes[..n]);
            self.used += n;
            bytes = &bytes[n..];
        }
    }

    pub fn finish(self) -> Digest {
        let mut root = chunk_output(&self.chunk[..self.used], self.chunks);
        for &left in self.stack[..self.depth].iter().rev() {
            root = Output::parent(left, root.cv());
        }
        let mut digest = [0; 32];
        for (word, dest) in root.compress(0, root.flags | ROOT).into_iter().zip(digest.chunks_exact_mut(4)) {
            dest.copy_from_slice(&word.to_le_bytes());
        }
        digest
    }
}

pub fn hash(bytes: &[u8]) -> Digest {
    let mut hasher = Hasher::new();
    hasher.update(bytes);
    hasher.finish()
}
