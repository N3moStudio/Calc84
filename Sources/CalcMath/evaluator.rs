// Bounded calculator grammar. No heap, global state, or third-party crates.
#![cfg_attr(not(test), no_std)]
use core::f64::consts::{E, PI};
use core::{slice, str};

// Use the same platform math as the original Swift evaluator. In particular,
// inverse hyperbolics must remain finite for large, representable operands.
unsafe extern "C" {
    safe fn pow(x: f64, y: f64) -> f64;
    safe fn sin(x: f64) -> f64;
    safe fn cos(x: f64) -> f64;
    safe fn tan(x: f64) -> f64;
    safe fn asin(x: f64) -> f64;
    safe fn acos(x: f64) -> f64;
    safe fn atan(x: f64) -> f64;
    safe fn sinh(x: f64) -> f64;
    safe fn cosh(x: f64) -> f64;
    safe fn tanh(x: f64) -> f64;
    safe fn asinh(x: f64) -> f64;
    safe fn acosh(x: f64) -> f64;
    safe fn atanh(x: f64) -> f64;
    safe fn log(x: f64) -> f64;
    safe fn log2(x: f64) -> f64;
    safe fn log10(x: f64) -> f64;
    safe fn cbrt(x: f64) -> f64;
    safe fn sqrt(x: f64) -> f64;
}

#[cfg(not(test))]
#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    unsafe extern "C" {
        safe fn abort() -> !;
    }
    abort()
}

const LIMIT: usize = 256;
const PI_KEY: u8 = 0x80;
const SQUARE: u8 = 0x81;
const CUBE: u8 = 0x82;

#[repr(C)]
pub struct Calc84Result {
    value: f64,
    status: i32,
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Error {
    Invalid = 1,
    Undefined = 2,
}
use Error::*;
type Value = Result<f64, Error>;

/// # Safety
/// A non-null input must reference length readable bytes for this call only.
#[no_mangle]
pub unsafe extern "C" fn calc84_evaluate(input: *const u8, length: usize, degrees: u8) -> Calc84Result {
    let result = if input.is_null() || length == 0 || length > 3 * LIMIT {
        Err(Invalid)
    } else {
        // SAFETY: the Swift caller borrows the contiguous buffer with withUTF8.
        let bytes = unsafe { slice::from_raw_parts(input, length) };
        str::from_utf8(bytes).map_err(|_| Invalid).and_then(|s| evaluate(s, degrees != 0))
    };
    match result {
        Ok(value) => Calc84Result { value: if value == 0.0 { 0.0 } else { value }, status: 0 },
        Err(e) => Calc84Result { value: 0.0, status: e as i32 },
    }
}

fn evaluate(text: &str, degrees: bool) -> Value {
    let mut tokens = [0; LIMIT];
    let mut n = 0;
    for c in text.chars() {
        let token = match c {
            '×' => b'*',
            '÷' => b'/',
            '−' => b'-',
            'π' => PI_KEY,
            '²' => SQUARE,
            '³' => CUBE,
            c if c.is_whitespace() => continue,
            c if c.is_ascii() => c as u8,
            _ => return Err(Invalid),
        };
        *tokens.get_mut(n).ok_or(Invalid)? = token;
        n += 1;
    }
    let mut parser = Parser { rest: &tokens[..n], degrees };
    let value = parser.sum()?;
    if !parser.rest.is_empty() {
        return Err(Invalid);
    }
    finite(value)
}

fn finite(value: f64) -> Value {
    if value.is_finite() {
        Ok(value)
    } else {
        Err(Undefined)
    }
}

struct Parser<'a> {
    rest: &'a [u8],
    degrees: bool,
}

impl<'a> Parser<'a> {
    fn take(&mut self, token: u8) -> bool {
        if self.rest.first() != Some(&token) {
            return false;
        }
        self.rest = &self.rest[1..];
        true
    }

    fn expect(&mut self, token: u8) -> Result<(), Error> {
        self.take(token).then_some(()).ok_or(Invalid)
    }

    fn scan(&mut self, allowed: impl Fn(&u8) -> bool) -> &'a [u8] {
        let n = self.rest.iter().take_while(|b| allowed(b)).count();
        let (prefix, rest) = self.rest.split_at(n);
        self.rest = rest;
        prefix
    }

    fn sum(&mut self) -> Value {
        let mut x = self.product()?;
        loop {
            if self.take(b'+') {
                x += self.product()?;
            } else if self.take(b'-') {
                x -= self.product()?;
            } else {
                return Ok(x);
            }
        }
    }

    fn product(&mut self) -> Value {
        let mut x = self.unary()?;
        loop {
            if self.take(b'*') {
                x *= self.unary()?;
            } else if self.take(b'/') {
                x /= self.unary()?;
            } else {
                return Ok(x);
            }
        }
    }

    fn unary(&mut self) -> Value {
        let mut negative = false;
        loop {
            if self.take(b'-') {
                negative = !negative;
            } else if !self.take(b'+') {
                break;
            }
        }
        let mut x = finite(self.primary()?)?;
        loop {
            // Reject an undefined operand before a subsequent operation can hide it.
            x = finite(if self.take(b'%') {
                x / 100.0
            } else if self.take(SQUARE) {
                x * x
            } else if self.take(CUBE) {
                x * x * x
            } else if self.take(b'!') {
                if !(0.0..=170.0).contains(&x) || x % 1.0 != 0.0 {
                    return Err(Undefined);
                }
                (2..=x as u32).fold(1.0, |v, n| v * f64::from(n))
            } else {
                break;
            })?;
        }
        if self.take(b'^') {
            x = finite(pow(x, self.unary()?))?;
        }
        Ok(if negative { -x } else { x })
    }

    fn primary(&mut self) -> Value {
        if self.take(b'(') {
            let x = self.sum()?;
            self.expect(b')')?;
            return Ok(x);
        }
        if self.take(PI_KEY) {
            return Ok(PI);
        }
        let name = self.scan(|c| c.is_ascii_alphabetic() || *c == PI_KEY);
        if name.is_empty() {
            return self.number();
        }
        if name == b"e" {
            return Ok(E);
        }
        self.expect(b'(')?;
        let x = finite(self.sum()?)?;
        if matches!(name, b"root" | b"logbase" | b"reversepower") {
            self.expect(b',')?;
            let y = self.sum()?;
            self.expect(b')')?;
            finite(y)?;
            return match name {
                b"logbase" if y <= 0.0 || y == 1.0 => Err(Undefined),
                b"logbase" => Ok(log(x) / log(y)),
                b"root" if y == 0.0 => Err(Undefined),
                b"root" if x < 0.0 && (y % 2.0).abs() == 1.0 => Ok(-pow(-x, 1.0 / y)),
                b"root" => Ok(pow(x, 1.0 / y)),
                _ => Ok(pow(y, x)),
            };
        }
        self.expect(b')')?;
        let angle = if self.degrees { x * PI / 180.0 } else { x };
        let scale = if self.degrees { 180.0 / PI } else { 1.0 };
        Ok(match name {
            b"sin" => sin(angle),
            b"cos" => cos(angle),
            b"tan" if cos(angle).abs() < 1e-14 => return Err(Undefined),
            b"tan" => tan(angle),
            b"asin" => asin(x) * scale,
            b"acos" => acos(x) * scale,
            b"atan" => atan(x) * scale,
            b"sinh" => sinh(x),
            b"cosh" => cosh(x),
            b"tanh" => tanh(x),
            b"asinh" => asinh(x),
            b"acosh" => acosh(x),
            b"atanh" => atanh(x),
            b"binarylog" => log2(x),
            b"cbrt" => cbrt(x),
            b"sqrt" => sqrt(x),
            b"ln" => log(x),
            b"log" => log10(x),
            b"abs" => x.abs(),
            _ => return Err(Invalid),
        })
    }

    fn number(&mut self) -> Value {
        let start = self.rest;
        self.scan(|c| c.is_ascii_digit() || *c == b'.');
        if self.take(b'e') || self.take(b'E') {
            if !self.take(b'+') {
                self.take(b'-');
            }
            self.scan(u8::is_ascii_digit);
        }
        str::from_utf8(&start[..start.len() - self.rest.len()])
            .map_err(|_| Invalid)?
            .parse()
            .map_err(|_| Invalid)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(bytes: &[u8]) -> Calc84Result {
        // SAFETY: the slice stays alive for the whole call.
        unsafe { calc84_evaluate(bytes.as_ptr(), bytes.len(), 1) }
    }

    #[test]
    fn malformed_bytes_and_oversized_input_are_rejected() {
        for bytes in [&b""[..], b"12\x00+4", b"\x80", b"\xf0\x80", &[b'1'; 257], &[b'-'; 769]] {
            assert_eq!(run(bytes).status, 1);
        }
        assert_eq!(run(b"0/0").status, 2);
        assert_eq!(run(b"-0").value.to_bits(), 0);
        assert_eq!(run(b"6/2").value, 3.0);
    }

    #[test]
    fn longest_chains_are_bounded() {
        for text in
            ["-".repeat(255) + "1", "1^".repeat(127) + "10", "(".repeat(127) + "42" + &")".repeat(127)]
        {
            assert_eq!(run(text.as_bytes()).status, 0);
        }
        assert_eq!(run(&[b'('; LIMIT]).status, 1);
    }
}
