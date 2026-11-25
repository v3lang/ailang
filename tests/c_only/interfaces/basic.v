interface Speaker {
    speak() string
    add(n int) int
}

struct Dog {
    name string
}

fn (d Dog) speak() string {
    return d.name
}

fn (d Dog) add(n int) int {
    return n + 1
}

struct Cat {
    name string
}

fn (c Cat) speak() string {
    return c.name
}

fn (c Cat) add(n int) int {
    return n + 2
}

fn welcome(s Speaker) string {
    return s.speak()
}

fn pick(flag bool) Speaker {
    if flag {
        return Dog{name: 'dog'}
    }
    return Cat{name: 'cat'}
}

fn main() {
    d := Dog{name: 'dog'}
    mut s Speaker = d
    println(s.speak())
    s = Cat{name: 'cat'}
    println(s.speak())
    println(s.add(2))
    println(welcome(pick(true)))
}
