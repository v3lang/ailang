// `config`（P5 第八项）：分层配置 —— 环境变量、`.env` 文件、密钥、分环境。
//
// 设计就一句话：**配置是一个启动时装配好的只读快照**。`Settings` 建好之后不再
// 改字段，`set` / `with_default` / `load_file` 都是「用字面量重新构造一个新对象」
// 再返回（`rebuild`）。优先级在 `str`/`origin` 里实时判定，不预先合并成大表。
//
// 为什么不写 `mut out := s` 再改字段：本子集的结构体是堆对象 Value，`mut out := s`
// 只复制引用，随后 `out.entries = ...` 生成 `((S*)v_out.u.p)->f_entries = ...`，
// 改的就是**原件**（实测三份快照的 len 全是 2）。只有结构体字面量会 `v_make_*`
// 新对象，所以唯一安全的复制方式是 `rebuild`。这个坑见 v-fullstack-dev 技能。
//
// 四层，优先级从高到低：
//   1. `overrides`  —— 代码里 `set` 的值，也是命令行 flag 的落点（CLI 最高）
//   2. 环境变量      —— `<PREFIX>_<KEY>`，查找时经 `getenv` 实时读取（12-factor）
//   3. `entries`    —— `.env` 文件的值，后加载的覆盖先加载的
//   4. `defaults`   —— `with_default` 登记的兜底值
//
// 环境变量读成空串视为未设置（所以「故意为空」要显式 `set`）。密钥不进配置文件，
// 只从环境变量或密钥文件读；`summary` 会把敏感键脱敏。
module config

// Pair is one configuration entry: a key and its raw string value.
pub struct Pair {
pub:
	key   string
	value string
}

// Settings is a read-only snapshot of layered configuration. Build it through
// `new_settings` / `new_settings_with` and layer with `with_default` / `set` /
// `load_file`, which all return fresh objects.
//
// `getenv` 放在 `pub:` 段：函数类型的字段写进 `pub mut:` 段时，本后端的 C 生成
// 会把它当数据指针（实测 `error: function pointer expected`）。
pub struct Settings {
pub:
	app       string
	env       string
	prefix    string
	getenv    fn (string) string
	defaults  []Pair
	entries   []Pair
	overrides []Pair
	loaded    []string
}
