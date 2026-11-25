import greeter

fn apply(g greeter.Greeter) string {
    return g.greet('module')
}

fn main() {
    mut g greeter.Greeter = greeter.English{}
    println(g.greet('direct'))
    println(apply(g))
}
