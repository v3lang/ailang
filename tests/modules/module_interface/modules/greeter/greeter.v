module greeter

pub interface Greeter {
    greet(name string) string
}

pub struct English {}

pub fn (e English) greet(name string) string {
    return 'hello ' + name
}
