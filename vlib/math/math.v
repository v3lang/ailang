module math

#include <math.h>

pub const pi = 3.141592653589793

fn C.sqrt(x f64) f64
fn C.pow(x f64, y f64) f64
fn C.floor(x f64) f64
fn C.ceil(x f64) f64

pub fn abs(x f64) f64 {
	if x < f64(0) {
		return -x
	}
	return x
}

pub fn abs_int(x int) int {
	if x < 0 {
		return -x
	}
	return x
}

pub fn min(a int, b int) int {
	if a < b {
		return a
	}
	return b
}

pub fn max(a int, b int) int {
	if a > b {
		return a
	}
	return b
}

pub fn sqrt(x f64) f64 {
	return C.sqrt(x)
}

pub fn pow(x f64, y f64) f64 {
	return C.pow(x, y)
}

pub fn floor(x f64) f64 {
	return C.floor(x)
}

pub fn ceil(x f64) f64 {
	return C.ceil(x)
}
