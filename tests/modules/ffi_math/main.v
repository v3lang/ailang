#include <math.h>

fn C.sqrt(x f64) f64
fn C.getenv(name string) string

fn main() {
	println(C.sqrt(25.0))
	println(C.getenv('PATH').len > 0)
}
