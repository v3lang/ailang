interface Speaker {
    speak() string
}

struct Dog {}

fn (d Dog) speak() string {
    return 'x'
}

fn main() {
    mut s Speaker = Dog{}
    println(s.walk())
}
