// selfhost/lex.v -- token dump CLI on top of the vlex module.
//
//   lex.exe <file.v>
//
// Prints one line per token, byte-identical with tests/dump_tokens.py:
//   tok <n> kind=<kind> line=<line> pos=<byte> digits=<n> val=<escaped>
import os
import vlex

fn render_istr(t vlex.Token) string {
	mut out := 'istr('
	mut k := 0
	for k < t.pkinds.len {
		if k > 0 {
			out = out + ';'
		}
		out = out + t.pkinds[k] + ':' + vlex.escape_text(t.ptexts[k])
		k++
	}
	return out + ')'
}

fn main() {
	// The C backend injects the program's own source path as args[1], so the
	// file to lex is the first real argument.
	args := os.args()
	if args.len < 3 {
		eprintln('usage: lex.exe <file.v>')
		exit(2)
	}
	src := os.read_file(args[2])
	toks := vlex.tokenize(src)
	mut idx := 0
	for idx < toks.len {
		t := toks[idx]
		// `istr` carries its rendered parts; everything else is escaped here so
		// punctuation and string bodies follow the same rule as the Python side.
		mut val := t.val
		if t.kind == 'istr' {
			val = render_istr(t)
		} else {
			val = vlex.escape_text(t.val)
		}
		println('tok ' + str(idx) + ' kind=' + t.kind + ' line=' + str(t.line) +
			' pos=' + str(t.pos) + ' digits=' + str(t.digits) + ' val=' + val)
		idx++
	}
}